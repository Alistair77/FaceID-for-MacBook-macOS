import CoreGraphics
import Foundation

// Pure scoring logic, kept free of camera/Vision so `facelock selftest` can check it.

struct FrameSample {
    var faceCount = 0
    var yaw: Double?        // radians, left/right turn
    var pitch: Double?      // radians, up/down tilt
    var quality: Double?    // Vision face capture quality, 0...1 (relative, not absolute)
    var embedding: [Float]?
    var time = 0.0          // host clock seconds, same clock as the flash schedule
    var faceCenter: Double? // mean luminance of nose/cheeks (faces the screen)
    var faceSides: Double?  // mean luminance of the sides of the face (curve away from the screen)
    var background: Double? // mean luminance of the room behind you
    var frameLuma: Double?  // mean luminance of the whole frame; low = dark room
}

let minQuality = 0.2          // measured median on this Mac ≈ 0.37–0.44; 0.35 rejected half of real frames
let minFaceFrameRatio = 0.8   // exactly one face in at least 80% of frames
let turnThreshold = 0.25      // radians from your straight-ahead pose (~14°)
let tiltThreshold = 0.15      // up/down range is smaller than left/right
let holdFrames = 4            // a pose must hold this many frames, so one noisy reading can't count
// SFace cosine similarity. OpenCV's LFW cut-off is 0.363; stricter here because a false accept unlocks the Mac.
// Measured on the owner: 0.94 at the lock screen, single frames 0.73–0.99.
// shortcut: not yet measured against other people's faces on this camera; calibrate when spoof testing starts.
let matchThreshold: Float = 0.60
let embeddingModel = "sface-2021dec"   // stored with each registration, so one made by another model is rejected

/// Where SFace expects the eyes, nose tip and mouth corners in its 112×112 input (ArcFace template, y measured up
/// like Vision and Core Image). Order: image-left eye, image-right eye, nose, image-left and image-right mouth corner.
let alignedFacePoints: [CGPoint] = [(38.2946, 51.6963), (73.5318, 51.5014), (56.0252, 71.7366),
                                    (41.5493, 92.3655), (70.7299, 92.2041)].map { CGPoint(x: $0.0, y: 112 - $0.1) }

/// Least-squares rotation + uniform scale + shift that takes `src` onto `dst`.
func similarityTransform(from src: [CGPoint], to dst: [CGPoint]) -> CGAffineTransform {
    let n = CGFloat(src.count)
    let sm = CGPoint(x: src.map(\.x).reduce(0, +) / n, y: src.map(\.y).reduce(0, +) / n)
    let dm = CGPoint(x: dst.map(\.x).reduce(0, +) / n, y: dst.map(\.y).reduce(0, +) / n)
    var dotSum: CGFloat = 0, crossSum: CGFloat = 0, norm: CGFloat = 0
    for (s, d) in zip(src, dst) {
        let sx = s.x - sm.x, sy = s.y - sm.y, dx = d.x - dm.x, dy = d.y - dm.y
        dotSum += sx * dx + sy * dy
        crossSum += sx * dy - sy * dx
        norm += sx * sx + sy * sy
    }
    let a = dotSum / norm, b = crossSum / norm
    return CGAffineTransform(a: a, b: b, c: -b, d: a, tx: dm.x - (a * sm.x - b * sm.y), ty: dm.y - (b * sm.x + a * sm.y))
}

func normalized(_ v: [Float]) -> [Float] {
    let n = sqrt(v.reduce(0) { $0 + $1 * $1 })
    return n > 0 ? v.map { $0 / n } : v
}

func cosine(_ a: [Float], _ b: [Float]) -> Float {
    precondition(a.count == b.count, "embedding size mismatch")
    return zip(normalized(a), normalized(b)).reduce(0) { $0 + $1.0 * $1.1 }
}

func meanTemplate(_ vectors: [[Float]]) -> [Float] {
    let sum = vectors.dropFirst().reduce(vectors[0]) { zip($0, $1).map(+) }
    return normalized(sum)
}

func median<T: Comparable>(_ xs: [T]) -> T? {
    xs.isEmpty ? nil : xs.sorted()[xs.count / 2]
}

/// Median similarity across probe frames, so one lucky frame can't carry a match.
func matchScore(probes: [[Float]], template: [Float]) -> Float? {
    median(probes.filter { $0.count == template.count }.map { cosine($0, template) })
}

// MARK: - Head turns (registration only)

enum Direction: String, CaseIterable, Codable { case left, right, up, down }

/// Which way Vision's yaw/pitch signs point for you, learned during registration.
struct Calibration: Codable, Equatable {
    var leftYawSign = 1.0
    var upPitchSign = 1.0
}

struct Pose { var yaw: Double; var pitch: Double }

func baselinePose(_ samples: [FrameSample]) -> Pose? {
    guard let yaw = median(samples.compactMap(\.yaw)), let pitch = median(samples.compactMap(\.pitch)) else { return nil }
    return Pose(yaw: yaw, pitch: pitch)
}

func isTurned(_ direction: Direction, _ s: FrameSample, from base: Pose, _ c: Calibration) -> Bool {
    guard s.faceCount == 1, let yaw = s.yaw, let pitch = s.pitch else { return false }
    let dy = (yaw - base.yaw) * c.leftYawSign, dp = (pitch - base.pitch) * c.upPitchSign
    switch direction {
    case .left: return dy > turnThreshold
    case .right: return dy < -turnThreshold
    case .up: return dp > tiltThreshold
    case .down: return dp < -tiltThreshold
    }
}

// MARK: - Registration

struct Enrollment: Codable {
    var template: [Float]
    var calibration: Calibration
    var model: String? = embeddingModel   // nil in registrations made before SFace
}

/// Guided setup: look straight, then turn left, right, up, down.
/// Only straight-on frames go into the template (the feature print is not pose-invariant);
/// the turns prove a live person registered and teach the left/up signs.
struct EnrollmentProgress {
    enum Step: Int, CaseIterable { case straight, left, right, up, down, done }
    private(set) var step = Step.straight
    private var embeddings: [[Float]] = []
    private var straight: [FrameSample] = []
    private var base: Pose?
    private var calibration = Calibration()
    private var held = 0

    var straightDone: Bool { step != .straight }

    var completedDirections: Set<Direction> {
        let order: [(Step, Direction)] = [(.left, .left), (.right, .right), (.up, .up), (.down, .down)]
        return Set(order.filter { $0.0.rawValue < step.rawValue }.map(\.1))
    }

    /// The direction the ring should highlight right now.
    var activeDirection: Direction? {
        [Step.left: Direction.left, .right: .right, .up: .up, .down: .down][step]
    }

    var instruction: String {
        switch step {
        case .straight: "Look straight at the camera"
        case .left: "Slowly turn your head to your left"
        case .right: "Now turn to your right"
        case .up: "Now look up"
        case .down: "Now look down"
        case .done: "Face registered ✅"
        }
    }

    var result: Enrollment? {
        step == .done ? Enrollment(template: meanTemplate(embeddings), calibration: calibration) : nil
    }

    mutating func feed(_ s: FrameSample) {
        guard step != .done, s.faceCount == 1, let yaw = s.yaw, let pitch = s.pitch else { held = 0; return }
        switch step {
        case .straight:
            straight.append(s)
            if let e = s.embedding { embeddings.append(e) }
            if straight.count >= 15, embeddings.count >= 10 { base = baselinePose(straight); advance() }
        case .left, .up:
            guard let base else { return }
            let delta = step == .left ? yaw - base.yaw : pitch - base.pitch
            held = abs(delta) > (step == .left ? turnThreshold : tiltThreshold) ? held + 1 : 0
            if held >= holdFrames {
                // Whichever way you moved when asked "left" / "up" defines that sign from now on.
                if step == .left { calibration.leftYawSign = delta > 0 ? 1 : -1 } else { calibration.upPitchSign = delta > 0 ? 1 : -1 }
                advance()
            }
        case .right, .down:
            guard let base else { return }
            held = isTurned(step == .right ? .right : .down, s, from: base, calibration) ? held + 1 : 0
            if held >= holdFrames { advance() }
        case .done: break
        }
    }

    private mutating func advance() {
        step = Step(rawValue: step.rawValue + 1)!
        held = 0
    }
}

// MARK: - Screen-flash liveness
//
// The screen flashes bright/dark in a random pattern while the camera watches your face.
// - A real face reflects the screen, so it brightens in step with the pattern.
// - A phone/laptop screen showing a photo or video emits its own light, so it barely follows the pattern.
// - A flat print reflects evenly; a 3D face doesn't: nose and cheeks face the screen, the sides curve away.

// Max 3 changes per second (WCAG 2.3.1 limit for flashing content), so slots are at least 0.34 s.
let flashSlotSeconds = 0.35
let flashSlots = 5
// Measured on your real face (4 runs, 21 Dec 2026): response 0.22–0.24, pattern 0.99–1.00, shape 0.47–0.74.
// shortcut: response/pattern cut-offs sit at under half your real values; shape still needs printed-photo results.
let minFlashResponse = 0.10   // face must brighten at least 10% when the screen goes bright
let minFlashCorrelation = 0.8 // and follow the random pattern closely
let maxFlatShape = 0.85       // sides respond less than the centre on a 3D face; a flat print is about 1.0
let faceWaitSeconds = 6.0     // no usable face by then → straight to Touch ID / password

struct FlashSlot { let start: Double; let end: Double; let bright: Bool }

struct FlashResult {
    let response: Double     // brightening of the face centre, as a fraction of its normal brightness
    let correlation: Double  // how closely the face followed the random pattern
    let shape: Double        // side response / centre response
    let lag: Double          // camera delay found, seconds
    var passed: Bool { response >= minFlashResponse && correlation >= minFlashCorrelation && shape <= maxFlatShape }
}

/// Random bright/dark steps with at least two of each, so there's something to correlate against.
func randomFlashPattern(slots: Int = flashSlots) -> [Bool] {
    var pattern: [Bool]
    repeat { pattern = (0..<slots).map { _ in Bool.random() } }
    while pattern.filter { $0 }.count < 2 || pattern.filter { !$0 }.count < 2
    return pattern
}

func mean(_ xs: [Double]) -> Double { xs.isEmpty ? 0 : xs.reduce(0, +) / Double(xs.count) }

func pearson(_ xs: [Double], _ ys: [Double]) -> Double {
    let mx = mean(xs), my = mean(ys)
    let cov = zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
    let vx = xs.reduce(0) { $0 + ($1 - mx) * ($1 - mx) }, vy = ys.reduce(0) { $0 + ($1 - my) * ($1 - my) }
    return vx > 0 && vy > 0 ? cov / sqrt(vx * vy) : 0
}

/// Tries camera delays up to 0.35 s and keeps the one where the face best follows the pattern.
func assessFlash(_ samples: [FrameSample], schedule: [FlashSlot]) -> FlashResult? {
    let usable = samples.filter { $0.faceCount == 1 && $0.faceCenter != nil && $0.faceSides != nil }
    guard usable.count >= 15 else { return nil }
    let normal = max(mean(usable.map { $0.faceCenter! }), 1)
    var best: FlashResult?
    for lag in stride(from: 0.0, through: 0.35, by: 1.0 / 30) {
        var on: [FrameSample] = [], off: [FrameSample] = []
        for s in usable {
            let t = s.time - lag
            // Skip 60 ms after each change: the screen and camera are mid-transition.
            guard let slot = schedule.first(where: { t >= $0.start + 0.06 && t < $0.end }) else { continue }
            if slot.bright { on.append(s) } else { off.append(s) }
        }
        guard on.count >= 3, off.count >= 3 else { continue }
        // Subtracting the room's brightness cancels the camera's auto-exposure drift.
        func centre(_ s: FrameSample) -> Double { s.faceCenter! - (s.background ?? 0) }
        func sides(_ s: FrameSample) -> Double { s.faceSides! - (s.background ?? 0) }
        let dCentre = (mean(on.map(centre)) - mean(off.map(centre))) / normal
        let dSides = (mean(on.map(sides)) - mean(off.map(sides))) / normal
        let r = pearson((on + off).map(centre), on.map { _ in 1.0 } + off.map { _ in 0.0 })
        let candidate = FlashResult(response: dCentre, correlation: r, shape: dCentre > 0 ? dSides / dCentre : 1, lag: lag)
        if best.map({ candidate.correlation > $0.correlation }) ?? true { best = candidate }
    }
    return best
}

// MARK: - Unlock decision (shared by the lock screen and the panel's Test unlock)

// shortcut: frames are "dark" below this mean brightness (0–255); a first guess, calibrate from the logged frameLuma.
let darkFrameLuma = 45.0
let litProbeCount = 6   // embeddings needed for an in-light match (~0.6 s at 20 fps, every 2nd frame)
let cameraWarmupSeconds = 0.6   // a just-started camera sends dark frames while auto-exposure settles (seen at the lock screen)

/// In light: unlock as soon as the median of the last few face embeddings matches. Nothing is shown.
/// In the dark: ask for the soft glow, which both lights your face and proves it's a real 3D face.
// Security trade-off chosen by the user (21 Dec 2026): in light there is NO liveness check, so a photo or video
// of the registered face can unlock. Only the dark path is photo-resistant.
struct UnlockDecider {
    enum Action: Equatable { case none, startGlow, unlock(score: Float), fail(String) }

    let template: [Float]
    private(set) var glowing = false
    private(set) var sawFace = false
    private var recent: [FrameSample] = []
    private var probes: [[Float]] = []
    private var glowSamples: [FrameSample] = []
    private var firstTime: Double?

    init(template: [Float]) { self.template = template }

    mutating func feed(_ s: FrameSample) -> Action {
        if glowing { glowSamples.append(s); return .none }
        if s.faceCount == 1 { sawFace = true }
        firstTime = firstTime ?? s.time
        if s.time - firstTime! >= cameraWarmupSeconds { recent = Array((recent + [s]).suffix(8)) }
        if s.faceCount == 1, let e = s.embedding, e.count == template.count {
            probes = Array((probes + [e]).suffix(litProbeCount))
        }
        // Judge the light BEFORE any match can unlock, or a dim-but-visible face would skip the glow's photo check.
        guard recent.count >= 4, let luma = median(recent.compactMap(\.frameLuma)) else { return .none }
        if luma < darkFrameLuma {
            glowing = true
            return .startGlow
        }
        if probes.count == litProbeCount, let score = matchScore(probes: probes, template: template), score >= matchThreshold {
            return .unlock(score: score)
        }
        return .none
    }

    /// Call when the glow has finished, with when each step was on screen.
    func glowFinished(_ schedule: [FlashSlot]) -> Action {
        let score = matchScore(probes: glowSamples.compactMap(\.embedding), template: template) ?? 0
        guard score >= matchThreshold else { return .fail(String(format: "face didn't match (%.2f)", score)) }
        guard let flash = assessFlash(glowSamples, schedule: schedule) else { return .fail("didn't look like a real 3D face (too few frames)") }
        guard flash.passed else {
            return .fail(String(format: "didn't look like a real 3D face (response %.2f, pattern %.2f, shape %.2f)",
                                flash.response, flash.correlation, flash.shape))
        }
        return .unlock(score: score)
    }

    var summary: String {
        let all = recent + glowSamples
        return String(format: "frame brightness %.0f · face frames %d · glow %@",
                      median(all.compactMap(\.frameLuma)) ?? 0, all.filter { $0.faceCount == 1 }.count, glowing ? "yes" : "no")
    }
}
