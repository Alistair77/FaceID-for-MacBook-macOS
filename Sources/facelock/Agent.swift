import AppKit
import AVFoundation
import CoreGraphics
import OpenDirectory
import SwiftUI

// MARK: - Stored login password

let passwordURL = storeURL.deletingLastPathComponent().appendingPathComponent("password.sealed")

// shortcut: sealed by the Secure Enclave but with no user-presence check, so any process running as you could unseal it
// (the same exposure as an item in your login keychain). Revisit with a privileged helper before sharing FaceLock.
func storePassword(_ password: String) throws { try writeSealed(Data(password.utf8), to: passwordURL) }

func loadPassword() -> String? {
    guard let sealed = try? Data(contentsOf: passwordURL), let plain = try? Vault.open(sealed) else { return nil }
    return String(data: plain, encoding: .utf8)
}

func deletePassword() { try? FileManager.default.removeItem(at: passwordURL) }

/// Checks against your Mac account, so a wrong or outdated password is never typed into the lock screen.
func passwordIsCorrect(_ password: String) -> Bool {
    guard let node = try? ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeAuthentication)),
          let record = try? node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil)
    else { return false }
    return (try? record.verifyPassword(password)) != nil
}

/// Types into whatever has focus. At the lock screen that's the password field (confirmed by the lock-screen probe).
/// Re-checks the lock before every keystroke, so the password can never land in an app if you unlock mid-way.
@discardableResult
func typeIntoLockScreen(_ password: String) -> Bool {
    let source = CGEventSource(stateID: .hidSystemState)
    func press(_ key: CGKeyCode) {
        guard screenIsLocked() else { return }
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = []
            event?.post(tap: .cghidEventTap)
        }
    }
    guard screenIsLocked() else { return false }
    for _ in 0..<40 { press(51) }   // Delete ×40: clear anything already typed
    for character in password {
        guard screenIsLocked() else { return false }
        var units = Array(String(character).utf16)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
            event?.flags = []
            event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
            event?.post(tap: .cghidEventTap)
        }
        usleep(10_000)
    }
    guard screenIsLocked() else { return false }
    press(36)   // Return
    return true
}

// MARK: - Log

let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/facelock.log")

/// Appends to ~/Library/Logs/facelock.log. Never pass the password here.
func logEvent(_ message: String) {
    let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
    let line = "FACELOCK \(time)  \(message)\n"
    print(line, terminator: "")
    fflush(stdout)
    if let handle = try? FileHandle(forWritingTo: logURL) {
        handle.seekToEndOfFile()
        handle.write(Data(line.utf8))
        try? handle.close()
    } else {
        try? Data(line.utf8).write(to: logURL)
    }
}

func screenIsLocked() -> Bool {
    (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
}

/// One level above the system's lock-screen shield (the probe confirmed windows here are visible while locked).
let shieldLevel = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)

// MARK: - Face ID indicator hanging from the notch

final class LockIsland {
    enum State { case scanning, success, failed }
    final class Model: ObservableObject { @Published var state = State.scanning }

    private let model = Model()
    private var window: NSWindow?
    private var generation = 0
    var isVisible: Bool { window != nil }

    func show(_ state: State) {
        generation += 1
        withAnimation(.easeOut(duration: 0.25)) { model.state = state }
        guard window == nil, let screen = NSScreen.screens.first else { return }
        let host = NSHostingView(rootView: IslandView(model: model, notch: max(screen.safeAreaInsets.top, 24)))
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                                                  width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = shieldLevel
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.alphaValue = 0
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; window.animator().alphaValue = 1 }
        self.window = window
    }

    func hide(after delay: Double = 0) {
        let expected = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, generation == expected, let window else { return }   // a newer show() wins
            self.window = nil
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; window.animator().alphaValue = 0 },
                                                 completionHandler: { window.orderOut(nil) })
        }
    }
}

struct IslandView: View {
    @ObservedObject var model: LockIsland.Model
    let notch: CGFloat

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 22, weight: .medium))
            .foregroundStyle(tint)
            .symbolEffect(.pulse, isActive: model.state == .scanning)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 210)   // a little wider than the notch, so it reads as the notch growing
            .padding(.top, notch + 6)
            .padding(.bottom, 12)
            .background(Color.black)
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22))
            .accessibilityElement()
            .accessibilityLabel(label)
    }

    private var icon: String {
        switch model.state { case .scanning: "faceid"; case .success: "checkmark.circle.fill"; case .failed: "faceid" }
    }
    private var tint: Color {
        switch model.state { case .scanning: .white; case .success: .green; case .failed: .white.opacity(0.4) }
    }
    private var label: String {
        switch model.state { case .scanning: "Face ID scanning"; case .success: "Face recognised"; case .failed: "Face not recognised" }
    }
}

// MARK: - Lock-screen watcher

/// Unlocks Apple's own lock screen with your face; Touch ID and password keep working underneath.
final class LockWatcher {
    var onLock: (() -> Void)?

    private let capture = FaceCapture()
    private let island = LockIsland()
    private let glow = FlashOverlay(level: shieldLevel)
    private var locked = false
    private var running = false
    private var decider: UnlockDecider?
    private var deadline = Date.distantPast
    private var lockedAt = Date.distantPast
    private var lastIdle = Double.infinity
    private var noNap: NSObjectProtocol?
    private var faceFailures = 0
    private var typeFailures = 0
    private var lastManualUnlock = Date()   // FaceLock starts at login, which is a password unlock
    private var lastTyped = Date.distantPast

    func start() {
        // Without this, macOS App Naps FaceLock while locked and the touch check below barely runs (seen in testing).
        noNap = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                      reason: "Watching for your face at the lock screen")
        do { try capture.configure() } catch { logEvent("camera: \(error)") }
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.setLocked(true) }
        distributed.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.setLocked(false) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.woke() }
        // Backup: the session state is reliable even when the notifications above don't arrive.
        Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            self?.setLocked(screenIsLocked())
            self?.checkForTouch()
        }
        // Asking creates the Accessibility entry for exactly this signed app (a manually added one may not match).
        if !CGPreflightPostEventAccess() { CGRequestPostEventAccess() }
        logEvent("lock screen watcher on: \(blocker() ?? "ready")")
    }

    /// Why face unlock is off right now (Touch ID-style rules); nil means allowed.
    func blocker() -> String? {
        if (try? loadEnrollment()) == nil { return "no face registered" }
        if loadPassword() == nil { return "no password saved" }
        if !CGPreflightPostEventAccess() { return "Accessibility not allowed for FaceLock" }
        if faceFailures >= 5 { return "5 failed face attempts, unlock once with Touch ID or password" }
        if typeFailures >= 2 { return "typed password didn't unlock, unlock once with Touch ID or password" }
        if Date().timeIntervalSince(lastManualUnlock) > 48 * 3600 { return "48 hours since your last Touch ID / password unlock" }
        return nil
    }

    private func setLocked(_ now: Bool) {
        guard now != locked else { return }
        locked = now
        if now {
            lockedAt = Date()
            logEvent("locked")
            onLock?()
            // One diagnostic line: if touches still aren't noticed, this shows whether input is visible while locked.
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [self] in
                guard locked else { return }
                let session = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
                logEvent(String(format: "input seen while locked: hardware %.1fs ago, session %.1fs ago", secondsSinceInput(), session))
            }
        } else {
            stopAttempt()
            island.hide()
            let byFace = Date().timeIntervalSince(lastTyped) < 6
            if !byFace { lastManualUnlock = Date(); faceFailures = 0; typeFailures = 0 }
            logEvent(byFace ? "unlocked by face" : "unlocked by Touch ID / password")
        }
    }

    private func woke() {
        guard locked else { return }
        begin("display woke")
    }

    /// Like tapping an iPhone: a key press or trackpad touch at the lock screen starts a scan.
    /// The first 2 s after locking are ignored, so the lock shortcut itself doesn't count.
    private func checkForTouch() {
        let idle = secondsSinceInput()
        defer { lastIdle = idle }
        // Skip the lock shortcut itself and FaceLock's own typed password.
        guard locked, !running, Date().timeIntervalSince(lockedAt) > 2, Date().timeIntervalSince(lastTyped) > 5 else { return }
        // Idle time dropping since the last check means new input, even if this check ran late.
        if idle < lastIdle || idle < 0.5 { begin("key or trackpad touched") }
    }

    /// Hardware-level input: the session-level source doesn't see keys pressed at the lock screen (measured on macOS 27).
    private func secondsSinceInput() -> Double {
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)   // ~0 = any input
    }

    private func begin(_ trigger: String, seconds: Double = 8) {
        guard locked, !running else { return }
        if let reason = blocker() { logEvent("face unlock off: \(reason)"); return }
        guard let enrollment = try? loadEnrollment() else { return }
        logEvent("scanning (\(trigger))")
        decider = UnlockDecider(template: enrollment.template)
        deadline = Date().addingTimeInterval(seconds)
        running = true
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            capture.start(embedEvery: 2) { sample in DispatchQueue.main.async { self.handle(sample) } }
        }
    }

    private func handle(_ s: FrameSample) {
        guard running, var current = decider else { return }
        if !current.glowing, Date() > deadline { finish("timed out", countsAsFailure: current.sawFace); return }
        if s.faceCount == 1, !island.isVisible { island.show(.scanning) }
        let action = current.feed(s)
        decider = current
        switch action {
        case .none: break
        case .startGlow:
            island.show(.scanning)
            logEvent("dark room: soft glow")
            glow.run(pattern: randomFlashPattern(), slot: flashSlotSeconds) { [self] schedule in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [self] in   // frames still in the camera pipeline
                    guard running, let finished = decider else { return }
                    act(finished.glowFinished(schedule))
                }
            }
        default: act(action)
        }
    }

    private func act(_ action: UnlockDecider.Action) {
        switch action {
        case .unlock(let score): unlock(score)
        case .fail(let reason): finish(reason, countsAsFailure: true)
        default: break
        }
    }

    private func unlock(_ score: Float) {
        let summary = decider?.summary ?? ""
        stopAttempt()
        guard let password = loadPassword(), passwordIsCorrect(password) else {
            logEvent("face matched, but the saved password no longer works. Open FaceLock and enter it again")
            typeFailures = 2   // pause until a manual unlock
            island.show(.failed)
            island.hide(after: 1.2)
            return
        }
        logEvent(String(format: "face matched (%.2f) · %@ → unlocking", score, summary))
        island.show(.success)
        lastTyped = Date()
        typeIntoLockScreen(password)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [self] in
            guard locked else { return }
            typeFailures += 1
            logEvent("typed the password but the Mac is still locked (\(typeFailures)/2)")
            island.hide()
        }
    }

    private func finish(_ reason: String, countsAsFailure: Bool) {
        let summary = decider?.summary ?? ""
        stopAttempt()
        if countsAsFailure {
            faceFailures += 1
            island.show(.failed)
            island.hide(after: 1.0)
        } else {
            island.hide()
        }
        logEvent("no unlock: \(reason) · \(summary)" + (countsAsFailure ? " (\(faceFailures)/5)" : ""))
    }

    private func stopAttempt() {
        guard running else { return }
        running = false
        decider = nil
        DispatchQueue.global(qos: .userInitiated).async { [self] in capture.stop() }
    }
}
