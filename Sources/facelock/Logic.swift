import CoreGraphics
import Foundation

// Pure scoring logic, kept free of camera/Vision so `facelock selftest` can check it.

struct FrameSample {
    var faceCount = 0
    var yaw: Double?        // radians, left/right turn
    var pitch: Double?      // radians, up/down tilt
    var quality: Double?    // Vision face capture quality, 0...1 (relative, not absolute)
    var embedding: [Float]?
    var frameLuma: Double?  // mean luminance of the whole frame; low = dark room
}

let minQuality = 0.2          // measured median on this Mac ≈ 0.37–0.44; 0.35 rejected half of real frames
let minFaceFrameRatio = 0.8   // exactly one face in at least 80% of frames
let turnThreshold = 0.25      // radians from your straight-ahead pose (~14°)
let tiltThreshold = 0.15      // up/down range is smaller than left/right
let holdFrames = 4            // a pose must hold this many frames, so one noisy reading can't count
// SFace cosine similarity. OpenCV's LFW cut-off is 0.363; stricter here because a false accept unlocks the Mac.
// Measured on the owner at the lock screen: 0.94 right after registering, 0.60–0.84 over the following days.
// shortcut: not yet measured against other people's faces on this camera; calibrate when spoof testing starts.
let matchThreshold: Float = 0.60
let sameFaceThreshold: Float = 0.363   // OpenCV's cut-off: only stops adding someone else's face or bad reads by mistake
let lookReads = 20                     // face reads averaged when adding a lighting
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

/// The lower middle value for an even count, so a passing median always means more than half passed (4 of 6, 3 of 4).
func median<T: Comparable>(_ xs: [T]) -> T? {
    xs.isEmpty ? nil : xs.sorted()[(xs.count - 1) / 2]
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
    var looks: [[Float]]?                 // one average per lighting, once there's more than one

    /// Adds your face in another light. Each light counts equally, however many frames it had.
    /// Measured in a dark room (26 Dec 2026): the owner scored about 0.60 with one lit registration, 0.82–0.89 with that room added.
    func adding(_ embeddings: [[Float]]) throws -> Enrollment {
        let look = meanTemplate(embeddings.map(normalized))
        guard cosine(look, template) >= sameFaceThreshold else { throw FaceLockError.differentFace }
        var new = self
        new.looks = (looks ?? [template]) + [look]
        new.template = meanTemplate(new.looks!)
        return new
    }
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
            if let e = s.embedding, (s.quality ?? 0) >= minQuality { embeddings.append(e) }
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

// MARK: - Unlock decision (shared by the lock screen and the panel's Test unlock)

let probeCount = 6          // embeddings needed for a normal match (~0.3 s at 20 fps in light; longer in the dark)
// A clear match unlocks after fewer reads. Owner's lit attempts scored 0.76–0.94, so most unlock after 3 reads.
let quickProbeCount = 3
let quickMatchThreshold: Float = 0.75
// Every extra read is another chance for someone else's face. 23 of the owner's 25 logged unlocks needed 40 or fewer.
let maxReads = 40
let scanSeconds = 10.0      // in the dark the camera takes ~2–3 s to open up its exposure, so allow more than in light
// shortcut: in the dark, frames reach Vision quality 0.12–0.14 at best (measured 21 Dec 2026), below `minQuality`.
// Matching uses them anyway; the 0.60 cut-off still has to pass on the median of 6. Re-check when impostor testing starts.
let minMatchQuality = 0.1

/// Unlocks as soon as the median of the last few face embeddings matches, in any light. Nothing is shown.
// Security trade-off chosen by the user (21 Dec 2026): there is NO liveness check, so a photo or video of the
// registered face can unlock. A dark-room photo check needs the screen to light your face, but macOS 27 draws its
// lock screen above every app window, even at the maximum window level (tested 21 Dec 2026), so nothing can show.
struct UnlockDecider {
    enum Action: Equatable { case none, unlock(score: Float), fail(String) }

    let template: [Float]
    private(set) var sawFace = false
    private var probes: [[Float]] = []
    private var lumas: [Double] = []
    private var faceFrames = 0
    private var reads = 0

    init(template: [Float]) { self.template = template }

    mutating func feed(_ s: FrameSample) -> Action {
        if let l = s.frameLuma { lumas.append(l) }
        guard s.faceCount == 1 else { return .none }
        sawFace = true
        faceFrames += 1
        guard let e = s.embedding, e.count == template.count else { return .none }
        reads += 1
        probes = Array((probes + [e]).suffix(probeCount))
        guard probes.count >= quickProbeCount, let score = matchScore(probes: probes, template: template) else { return .none }
        if score >= quickMatchThreshold || (probes.count == probeCount && score >= matchThreshold) { return .unlock(score: score) }
        return reads >= maxReads ? .fail("no match in \(maxReads) reads") : .none
    }

    var summary: String {
        let score = probes.isEmpty ? "-" : String(format: "%.2f", matchScore(probes: probes, template: template) ?? 0)
        return String(format: "frame brightness %.0f · face frames %d · face reads %d · last match %@",
                      median(lumas) ?? 0, faceFrames, reads, score)
    }
}
