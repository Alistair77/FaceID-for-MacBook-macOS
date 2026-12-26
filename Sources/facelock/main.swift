import AppKit
import CoreML
import CoreVideo
import Foundation
import LocalAuthentication
import ServiceManagement

enum FaceLockError: Error, CustomStringConvertible {
    case cameraDenied, noBuiltInCamera, cameraSetup, noSecureEnclave, notEnrolled, corruptTemplate, differentFace
    var description: String {
        switch self {
        case .cameraDenied: "FaceLock needs the camera. Turn it on in System Settings → Privacy & Security → Camera."
        case .noBuiltInCamera: "FaceLock only works with a Mac's built-in camera, and this Mac doesn't have one it can use."
        case .cameraSetup: "Could not set up the camera session."
        case .noSecureEnclave: "This Mac doesn't have the security chip FaceLock needs to protect your face."
        case .notEnrolled: "No face registered yet. Run: facelock app"
        case .differentFace: "That doesn't look like the registered face. Nothing was changed."
        case .corruptTemplate: "The stored face data is from an older version or was tampered with. Register again: facelock app"
        }
    }
}

/// Same fallback macOS uses today: Touch ID if available, otherwise (or after it fails) your login password.
/// On success the context can also open the vault. Completes on the main thread.
func touchIDOrPassword(reason: String, completion: @escaping (LAContext?, Error?) -> Void) {
    let context = LAContext()
    context.evaluateAccessControl(Vault.access, operation: .useKeyKeyExchange, localizedReason: reason) { success, error in
        DispatchQueue.main.async { completion(success ? context : nil, error) }
    }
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

    // Unlock decision: a match unlocks in any light; nothing else does.
    func seen(_ n: Int, embedding: [Float]? = [1, 0], luma: Double = 120) -> [FrameSample] {
        frames(n).map { var s = $0; s.embedding = embedding; s.frameLuma = luma; return s }
    }
    func run(_ decider: inout UnlockDecider, _ samples: [FrameSample]) -> UnlockDecider.Action {
        for s in samples { let a = decider.feed(s); if a != .none { return a } }
        return .none
    }
    var me = UnlockDecider(template: [1, 0])
    check(run(&me, seen(12)) == .unlock(score: 1), "in light: your face unlocks within a few frames")
    var quick = UnlockDecider(template: [1, 0])
    check(run(&quick, seen(3)) == .unlock(score: 1), "a clear match unlocks after 3 reads")
    var borderline = UnlockDecider(template: [1, 0])
    let fair: [Float] = [0.65, sqrt(1 - 0.65 * 0.65)]   // scores 0.65: passes the cut-off, not clear enough for 3 reads
    check(run(&borderline, seen(5, embedding: fair)) == .none && borderline.feed(seen(1, embedding: fair)[0]) != .none,
          "a borderline match waits for 6 reads")
    var dark = UnlockDecider(template: [1, 0])
    check(run(&dark, seen(12, luma: 20)) == .unlock(score: 1), "in the dark: your face unlocks the same way, no glow")
    var stranger = UnlockDecider(template: [1, 0])
    check(run(&stranger, seen(maxReads - 1, embedding: [0, 1])) == .none
          && stranger.feed(seen(1, embedding: [0, 1])[0]) == .fail("no match in \(maxReads) reads"),
          "someone else's face never unlocks, and the scan stops after \(maxReads) reads")
    var close = UnlockDecider(template: [1, 0])
    _ = run(&close, seen(6, embedding: [0, 1]) + seen(4, embedding: [0.5, sqrt(0.75)]) + seen(6, embedding: [0, 1]))
    check(close.best.map { abs($0 - 0.5) < 1e-6 } == true, "a face test keeps the highest score a scan reached")
    func test(_ who: FaceTest.Who, _ name: String, _ best: Float, _ unlocked: Bool = false) -> FaceTest {
        FaceTest(date: Date(), who: who, name: name, unlocked: unlocked, best: best, scores: [], brightness: 0, registration: "")
    }
    check(summarise([test(.stranger, "A", 0.2), test(.stranger, "a", 0.4), test(.stranger, "B", 0.7, true), test(.me, "", 0.8, true)])
          == [FaceTestSummary(who: .stranger, people: 2, scans: 3, unlocked: 1, lowest: 0.2, highest: 0.7),
              FaceTestSummary(who: .me, people: 1, scans: 1, unlocked: 1, lowest: 0.8, highest: 0.8)],
          "face test results count people, not just scans")
    check(abs(highestPossibleRate(people: 10) - 0.26) < 0.005, "10 people kept out still allows up to 26%")
    var half = UnlockDecider(template: [1, 0])
    check(run(&half, seen(3, embedding: [0, 1]) + seen(3)) == .none && half.feed(seen(1)[0]) != .none,
          "3 matching reads of 6 are not enough, 4 are")
    var quickHalf = UnlockDecider(template: [1, 0])
    check(run(&quickHalf, seen(2, embedding: [0, 1]) + seen(2)) == .none, "2 clear reads of 4 are not enough")
    var unread = UnlockDecider(template: [1, 0])
    check(run(&unread, seen(60, embedding: nil)) == .none && unread.summary.contains("face reads 0"),
          "a face too dark to read never unlocks, and the log says so")
    let turn = CGAffineTransform(a: 0.8 * cos(0.3), b: 0.8 * sin(0.3), c: -0.8 * sin(0.3), d: 0.8 * cos(0.3), tx: 12, ty: -7)
    let seen = alignedFacePoints.map { $0.applying(turn.inverted()) }
    let align = similarityTransform(from: seen, to: alignedFacePoints)
    check(zip(seen, alignedFacePoints).allSatisfy { hypot($0.applying(align).x - $1.x, $0.applying(align).y - $1.y) < 1e-6 },
          "face alignment undoes a tilted, scaled, shifted face")
    let blank = try! MLMultiArray(shape: [1, 3, 112, 112], dataType: .float32)
    let out = FaceCapture.sface.flatMap { try? $0.prediction(from: MLDictionaryFeatureProvider(dictionary: ["face": blank])) }
    check(out?.featureValue(for: "embedding")?.multiArrayValue?.count == 128, "face model loads and gives 128 numbers")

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

    _ = NSApplication.shared
    let probe = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1, height: 1), styleMask: .borderless, backing: .buffered, defer: false)
    check(LockSpace.add(probe), "macOS accepts a window into its lock-screen layer")

    let openings = (0...30).map { IslandView.opening(at: Double($0) / 60) }
    check(openings[0] == (0, 0) && openings[30] == (1, 1), "the padlock starts closed and ends open")
    check(zip(openings, openings.dropFirst()).allSatisfy { $0.lift <= $1.lift && $0.swing <= $1.swing }, "the padlock never moves back while opening")

    check(UnlockView.shake(at: 0) == 0 && abs(UnlockView.shake(at: 0.9)) < 0.5, "the padlock's shake starts and ends at rest")
    check(UnlockFace.allCases.count % 5 == 0 && UnlockFace.allCases.prefix(5).allSatisfy(\.takesExtras), "the picker's rows are full, people first")
    for view in [IslandView(notch: 200, height: 38, scale: 2, still: false), CentreView(.smiley, soft: false, scale: 2, still: false)] {
        let shown = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        shown.contentView = view
        check(view.layer?.isGeometryFlipped == true, "\(type(of: view)) is the right way up in a real window")
    }

    var reg = EnrollmentProgress()
    for s in frames(15) + frames(5, yaw: -0.4) + frames(5, yaw: 0.4) + frames(5, pitch: 0.3) + frames(5, pitch: -0.3) { reg.feed(s) }
    check(reg.result?.calibration == Calibration(leftYawSign: -1, upPitchSign: 1), "registration learns your left and up")
    check(reg.result.map { abs(cosine($0.template, [1, 0]) - 1) < 1e-6 } == true, "registration builds the template")
    let lit = Enrollment(template: [1, 0], calibration: Calibration())
    let twoLights = try? lit.adding([[Float]](repeating: [3, 4], count: 9))   // scores 0.6 against `lit`
    let threeLights = try? twoLights?.adding([[1, 0]])
    check(twoLights.map { cosine($0.template, [3, 4]) > 0.89 && cosine($0.template, [1, 0]) > 0.89 } == true,
          "adding a lighting matches in both lights")
    check(threeLights?.looks?.count == 3 && threeLights.map { abs(cosine($0.template, [2.6, 0.8]) - 1) < 1e-6 } == true,
          "every lighting counts equally")
    check((try? lit.adding([[0, 1]])) == nil, "someone else's face can't be added as a lighting")
    let saved = Data(#"{"template":[1,0],"calibration":{"leftYawSign":1,"upPitchSign":1},"model":"sface-2021dec"}"#.utf8)
    check((try? JSONDecoder().decode(Enrollment.self, from: saved))?.template == [1, 0], "registrations saved before this still open")
    var stuck = EnrollmentProgress()
    for s in frames(15) + frames(20, yaw: 0.05) { stuck.feed(s) }
    check(stuck.result == nil && stuck.activeDirection == .left, "registration waits until you actually turn")

    do {
        let secret = Data("template".utf8)
        let sealed = try Vault.seal(secret, access: nil)
        check(try Vault.open(sealed, with: LAContext()) == secret, "Secure Enclave vault round-trips")
        var json = try JSONSerialization.jsonObject(with: sealed) as! [String: String]
        var ct = Data(base64Encoded: json["ciphertext"]!)!
        ct[ct.count - 1] ^= 0xFF
        json["ciphertext"] = ct.base64EncodedString()
        check((try? Vault.open(JSONSerialization.data(withJSONObject: json), with: LAContext())) == nil, "tampered template is rejected")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("facelock-selftest-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = FaceStore(folder: folder)
        try store.setFace(Enrollment(template: [1, 0], calibration: Calibration()))
        check(!FaceStore(folder: folder).needsApproval, "a face alone is never saved without the password")
        try store.setPassword("test only")
        let restarted = FaceStore(folder: folder)
        check(restarted.needsApproval && (try? restarted.open(with: LAContext())) == nil && restarted.password == nil,
              "the saved file refuses to open without Touch ID or password")
        try store.turnOff()
        check(!FaceStore(folder: folder).needsApproval, "turning off deletes the saved file")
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
