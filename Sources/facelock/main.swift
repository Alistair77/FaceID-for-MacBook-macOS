import CoreML
import CoreVideo
import Foundation
import LocalAuthentication
import ServiceManagement

enum FaceLockError: Error, CustomStringConvertible {
    case cameraDenied, noBuiltInCamera, cameraSetup, noSecureEnclave, notEnrolled, corruptTemplate
    var description: String {
        switch self {
        case .cameraDenied: "Camera access denied. Allow it in System Settings → Privacy & Security → Camera for the app you ran this from."
        case .noBuiltInCamera: "No built-in camera found (external, virtual and Continuity cameras are refused on purpose)."
        case .cameraSetup: "Could not set up the camera session."
        case .noSecureEnclave: "This Mac has no Secure Enclave."
        case .notEnrolled: "No face registered yet. Run: facelock app"
        case .corruptTemplate: "The stored face data is from an older version or was tampered with. Register again: facelock app"
        }
    }
}

let storeURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/facelock/template.sealed")

/// Seals with the Secure Enclave and writes owner-only (0600) in a 0700 folder.
func writeSealed(_ data: Data, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    try Vault.seal(data).write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}

func saveEnrollment(_ enrollment: Enrollment) throws {
    try writeSealed(JSONEncoder().encode(enrollment), to: storeURL)
}

func loadEnrollment() throws -> Enrollment {
    guard let sealed = try? Data(contentsOf: storeURL) else { throw FaceLockError.notEnrolled }
    guard let plain = try? Vault.open(sealed), let enrollment = try? JSONDecoder().decode(Enrollment.self, from: plain),
          enrollment.model == embeddingModel
    else { throw FaceLockError.corruptTemplate }
    return enrollment
}

/// Same fallback macOS uses today: Touch ID if available, otherwise (or after it fails) your login password.
func touchIDOrPassword(reason: String, completion: @escaping (Bool) -> Void) {
    let context = LAContext()
    var error: NSError?
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { completion(false); return }
    context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in completion(success) }
}

var failures = 0
func check(_ ok: Bool, _ name: String) {
    print("\(ok ? "ok  " : "FAIL") \(name)")
    if !ok { failures += 1 }
}

func selftest() -> Bool {
    check(abs(cosine([1, 0], [2, 0]) - 1) < 1e-6, "cosine: same direction = 1")
    check(abs(cosine([1, 0], [0, 3])) < 1e-6, "cosine: orthogonal = 0")
    let t = meanTemplate([[1, 0], [0, 1]])
    check(abs(t[0] - t[1]) < 1e-6 && abs(cosine(t, t) - 1) < 1e-6, "mean template is normalised")
    check(matchScore(probes: [[1, 0], [1, 0.1], [0, 1]], template: [1, 0])! > 0.99, "match score uses median, not one frame")
    check(matchScore(probes: [[1, 0, 0]], template: [1, 0]) == nil, "mismatched embedding sizes are ignored")

    func frames(_ n: Int, yaw: Double = 0, pitch: Double = 0, faces: Int = 1) -> [FrameSample] {
        Array(repeating: FrameSample(faceCount: faces, yaw: yaw, pitch: pitch, quality: 0.4, embedding: [1, 0]), count: n)
    }

    // Flash liveness: simulate 30 fps over a schedule, 0.1 s camera delay, brightening like your measured runs.
    let pattern = [false, true, false, true, true]
    let schedule = pattern.enumerated().map { FlashSlot(start: Double($0) * 0.35, end: Double($0 + 1) * 0.35, bright: $1) }
    func flashFrames(centre: Double, sides: Double, follows: [Bool] = pattern, faces: Int = 1) -> [FrameSample] {
        (0..<66).map { i in
            let t = Double(i) / 30, slot = min(Int((t - 0.1) / 0.35), follows.count - 1)
            let lit = t >= 0.1 && follows[max(slot, 0)]
            return FrameSample(faceCount: faces, embedding: [1, 0], time: t, faceCenter: 100 + (lit ? centre : 0) + Double.random(in: -0.5...0.5),
                               faceSides: 100 + (lit ? sides : 0) + Double.random(in: -0.5...0.5), background: 40 + (lit ? 1 : 0))
        }
    }
    let real = assessFlash(flashFrames(centre: 23, sides: 12), schedule: schedule)
    check(real?.passed == true, "real 3D face: brightens with the pattern, sides less than centre → pass")
    // Any delay from ~0.04 to 0.1 s fits equally (60 ms after each change is skipped), so noise picks within that range.
    check(real.map { (0.03...0.12).contains($0.lag) } == true, "finds the camera delay")
    check(assessFlash(flashFrames(centre: 0.3, sides: 0.3), schedule: schedule)?.passed == false,
          "photo or video on a phone screen: barely reflects the flash → fail")
    check(assessFlash(flashFrames(centre: 23, sides: 23), schedule: schedule)?.passed == false,
          "flat printed photo: sides brighten as much as the centre → fail")
    check(assessFlash(flashFrames(centre: 23, sides: 12, follows: pattern.map { !$0 }), schedule: schedule)?.passed == false,
          "brightening that doesn't follow the random pattern → fail")
    check(assessFlash(flashFrames(centre: 23, sides: 12, faces: 2), schedule: schedule) == nil, "two faces → no result")
    let p = randomFlashPattern()
    check(p.count == flashSlots && p.filter { $0 }.count >= 2 && p.filter { !$0 }.count >= 2, "random pattern has ≥2 bright and ≥2 dark steps")
    check(flashSlotSeconds >= 1.0 / 3, "flash stays within 3 changes per second (photosensitivity limit)")

    // Unlock decision: instant in light, glow only in the dark.
    func lit(_ n: Int, embedding: [Float] = [1, 0], luma: Double = 120, start: Double = 0) -> [FrameSample] {
        frames(n).enumerated().map { i, f in
            var s = f; s.embedding = embedding; s.frameLuma = luma; s.time = start + Double(i) * 0.15; return s
        }
    }
    func run(_ decider: inout UnlockDecider, _ samples: [FrameSample]) -> UnlockDecider.Action {
        for s in samples { let a = decider.feed(s); if a != .none { return a } }
        return .none
    }
    var me = UnlockDecider(template: [1, 0])
    if case .unlock = run(&me, lit(12)) { check(!me.glowing, "in light: your face unlocks within a few frames, no glow") }
    else { check(false, "in light: your face unlocks within a few frames, no glow") }
    var stranger = UnlockDecider(template: [1, 0])
    check(run(&stranger, lit(60, embedding: [0, 1])) == .none, "in light: someone else's face never unlocks")
    var dark = UnlockDecider(template: [1, 0])
    check(run(&dark, lit(8, luma: 20)) == .startGlow, "in the dark: asks for the glow")
    for s in flashFrames(centre: 23, sides: 12) { _ = dark.feed(s) }
    if case .unlock = dark.glowFinished(schedule) { check(true, "in the dark: real 3D face under the glow unlocks") }
    else { check(false, "in the dark: real 3D face under the glow unlocks") }
    var printed = UnlockDecider(template: [1, 0])
    _ = run(&printed, lit(8, luma: 20))
    for s in flashFrames(centre: 23, sides: 23) { _ = printed.feed(s) }
    if case .fail(let reason) = printed.glowFinished(schedule) { check(reason.hasPrefix("didn't look like a real 3D face"), "in the dark: flat photo under the glow fails") }
    else { check(false, "in the dark: flat photo under the glow fails") }
    let turn = CGAffineTransform(a: 0.8 * cos(0.3), b: 0.8 * sin(0.3), c: -0.8 * sin(0.3), d: 0.8 * cos(0.3), tx: 12, ty: -7)
    let seen = alignedFacePoints.map { $0.applying(turn.inverted()) }
    let align = similarityTransform(from: seen, to: alignedFacePoints)
    check(zip(seen, alignedFacePoints).allSatisfy { hypot($0.applying(align).x - $1.x, $0.applying(align).y - $1.y) < 1e-6 },
          "face alignment undoes a tilted, scaled, shifted face")
    let blank = try! MLMultiArray(shape: [1, 3, 112, 112], dataType: .float32)
    let out = FaceCapture.sface.flatMap { try? $0.prediction(from: MLDictionaryFeatureProvider(dictionary: ["face": blank])) }
    check(out?.featureValue(for: "embedding")?.multiArrayValue?.count == 128, "face model loads and gives 128 numbers")
    var warming = UnlockDecider(template: [1, 0])
    let warmup = run(&warming, lit(4, luma: 15) + lit(12, start: 0.6))
    if case .unlock = warmup { check(!warming.glowing, "camera's dark first frames don't trigger the glow in a lit room") }
    else { check(false, "camera's dark first frames don't trigger the glow in a lit room") }

    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, 8, 8, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, nil, &pb)
    if let pb {
        CVPixelBufferLockBaseAddress(pb, [])
        let luma = CVPixelBufferGetBaseAddressOfPlane(pb, 0)!.assumingMemoryBound(to: UInt8.self)
        let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
        for y in 0..<8 { for x in 0..<8 { luma[y * rowBytes + x] = y < 2 ? 200 : 0 } }   // bright top two rows
        CVPixelBufferUnlockBaseAddress(pb, [])
        // Vision's origin is bottom-left, so y 6...8 is the top of the image.
        check(lumaStats(pb, CGRect(x: 0, y: 6, width: 8, height: 2))?.mean == 200, "luma: Vision coords flip to image rows")
        check(lumaStats(pb, CGRect(x: 20, y: 20, width: 4, height: 4)) == nil, "luma: rect outside the frame is rejected")
    } else {
        check(false, "could not create test pixel buffer")
    }
    check(backgroundRect(face: CGRect(x: 300, y: 100, width: 200, height: 250), width: 640, height: 480)?.minX == 0,
          "background strip is taken beside the head")
    check(backgroundRect(face: CGRect(x: 0, y: 0, width: 640, height: 480), width: 640, height: 480) == nil,
          "no background strip when the face fills the frame")

    var reg = EnrollmentProgress()
    for s in frames(15) + frames(5, yaw: -0.4) + frames(5, yaw: 0.4) + frames(5, pitch: 0.3) + frames(5, pitch: -0.3) { reg.feed(s) }
    check(reg.result?.calibration == Calibration(leftYawSign: -1, upPitchSign: 1), "registration learns your left and up")
    check(reg.result.map { abs(cosine($0.template, [1, 0]) - 1) < 1e-6 } == true, "registration builds the template")
    var stuck = EnrollmentProgress()
    for s in frames(15) + frames(20, yaw: 0.05) { stuck.feed(s) }
    check(stuck.result == nil && stuck.activeDirection == .left, "registration waits until you actually turn")

    do {
        let secret = Data("template".utf8)
        let sealed = try Vault.seal(secret)
        check(try Vault.open(sealed) == secret, "Secure Enclave vault round-trips")
        var json = try JSONSerialization.jsonObject(with: sealed) as! [String: String]
        var ct = Data(base64Encoded: json["ciphertext"]!)!
        ct[ct.count - 1] ^= 0xFF
        json["ciphertext"] = ct.base64EncodedString()
        check((try? Vault.open(JSONSerialization.data(withJSONObject: json))) == nil, "tampered template is rejected")
    } catch {
        check(false, "Secure Enclave vault: \(error)")
    }
    print(failures == 0 ? "selftest: all checks passed" : "selftest: \(failures) failed")
    return failures == 0
}

switch CommandLine.arguments.dropFirst().first {
case "app": runApp()
case "selftest": exit(selftest() ? 0 : 1)
case "screenshots": renderScreenshots(to: CommandLine.arguments.dropFirst(2).first ?? "docs")
case "login-item":   // run as FaceLock.app/Contents/MacOS/facelock login-item on|off
    let on = CommandLine.arguments.dropFirst(2).first != "off"
    do {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        let status: String = switch SMAppService.mainApp.status {
        case .enabled: "on"
        case .requiresApproval: "waiting for your approval in System Settings → General → Login Items"
        case .notRegistered: "off"
        default: "not found (run it from inside FaceLock.app)"
        }
        print("FaceLock login item: \(status)")
    } catch {
        print("error: \(error)")
        exit(1)
    }
case _ where Bundle.main.bundleURL.pathExtension == "app": runApp()   // opened as FaceLock.app
default:
    print("""
    facelock: face unlock for the Mac lock screen (build FaceLock.app with ./make-app.sh)
      facelock app       menu-bar panel under the notch: live preview, register your face, test unlock
      facelock selftest  check scoring logic and the vault
      FaceLock.app/Contents/MacOS/facelock login-item on|off   start FaceLock at login
    """)
}
