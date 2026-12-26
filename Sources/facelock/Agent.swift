import AppKit
import AVFoundation
import CoreGraphics
import OpenDirectory
import SwiftUI

// MARK: - Login password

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

// MARK: - Lock-screen watcher

/// Unlocks Apple's own lock screen with your face; Touch ID and password keep working underneath.
final class LockWatcher {
    var onLock: (() -> Void)?
    var onUnlock: (() -> Void)?

    private let capture = FaceCapture()
    let island = LockIsland()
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
    private var scanStarted = Date.distantPast
    private var scanID = 0
    private var password: String?          // checked while the camera looks, so a match types at once
    private var passwordChecked = false
    private var waitingMatch: (score: Float, summary: String)?   // a match that beat the password check

    func start() {
        // Without this, macOS App Naps FaceLock while locked and the touch check below barely runs (seen in testing).
        noNap = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                      reason: "Watching for your face at the lock screen")
        // On a new Mac the first camera question comes with "Get Started", not the moment FaceLock opens.
        if AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
            do { try capture.configure() } catch { logEvent("camera: \(error)") }
        }
        DispatchQueue.global(qos: .utility).async { _ = FaceCapture.sface }   // compile now, not during the first scan
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.setLocked(true) }
        distributed.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.setLocked(false) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.woke() }
        // Backup: the session state is reliable even when the notifications above don't arrive.
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.setLocked(screenIsLocked())
            self?.checkForTouch()
        }
        // Already set up, but the permission is gone (say, after an update): ask again. During setup the panel asks.
        if FaceStore.shared.needsApproval, !CGPreflightPostEventAccess() { CGRequestPostEventAccess() }
        logEvent("lock screen watcher on: \(blocker() ?? "ready")")
    }

    /// Why face unlock is off right now (Touch ID-style rules); nil means allowed.
    func blocker() -> String? {
        let store = FaceStore.shared
        if store.needsApproval { return "waiting for your Touch ID or password (FaceLock asks once each time it starts)" }
        if store.enrollment == nil { return "no face registered" }
        if store.password == nil { return "no password saved" }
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
            island.hide()
            onLock?()
            // One diagnostic line: if touches still aren't noticed, this shows whether input is visible while locked.
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [self] in
                guard locked else { return }
                let session = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
                logEvent(String(format: "input seen while locked: hardware %.1fs ago, session %.1fs ago", secondsSinceInput(), session))
            }
        } else {
            stopAttempt()
            forgetPassword()
            let byFace = Date().timeIntervalSince(lastTyped) < 6
            if !byFace { lastManualUnlock = Date(); faceFailures = 0; typeFailures = 0 }
            logEvent(byFace ? "unlocked by face" : "unlocked by Touch ID / password")
            byFace ? island.finish() : island.hide()   // the padlock opens only now, when the Mac really is unlocked
            onUnlock?()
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

    private func begin(_ trigger: String, seconds: Double = scanSeconds) {
        guard locked, !running else { return }
        if let reason = blocker() { logEvent("face unlock off: \(reason)"); return }
        guard let enrollment = FaceStore.shared.enrollment, let saved = FaceStore.shared.password else { return }
        do { try capture.configure() } catch { logEvent("camera: \(error)"); return }   // first scan since setup
        logEvent("scanning (\(trigger))")
        island.show(.scanning)
        decider = UnlockDecider(template: enrollment.template)
        scanStarted = Date()
        deadline = scanStarted.addingTimeInterval(seconds)
        running = true
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            capture.start(embedEvery: 1) { sample in DispatchQueue.main.async { self.handle(sample) } }
        }
        forgetPassword()
        let id = scanID
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let ok = passwordIsCorrect(saved)
            DispatchQueue.main.async { [self] in
                guard id == scanID else { return }   // a newer scan or an unlock happened meanwhile
                password = ok ? saved : nil
                passwordChecked = true
                if let match = waitingMatch { waitingMatch = nil; typePassword(match.score, match.summary) }
            }
        }
    }

    private func handle(_ s: FrameSample) {
        guard running, var current = decider else { return }
        if Date() > deadline { finish("timed out", countsAsFailure: current.sawFace); return }
        let action = current.feed(s)
        decider = current
        act(action)
    }

    private func act(_ action: UnlockDecider.Action) {
        switch action {
        case .unlock(let score): unlock(score)
        case .fail(let reason): finish(reason, countsAsFailure: true)
        default: break
        }
    }

    private func unlock(_ score: Float) {
        let summary = (decider?.summary ?? "") + String(format: " · %.1fs after the touch", Date().timeIntervalSince(scanStarted))
        stopAttempt()
        if passwordChecked { typePassword(score, summary) } else { waitingMatch = (score, summary) }
    }

    private func typePassword(_ score: Float, _ summary: String) {
        defer { forgetPassword() }
        guard let password else {
            logEvent("face matched, but the saved password no longer works. Open FaceLock and enter it again")
            typeFailures = 2   // pause until a manual unlock
            showFailure()
            return
        }
        logEvent(String(format: "face matched (%.2f) · %@ → unlocking", score, summary))
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)   // felt if a finger is on the trackpad
        island.show(.recognised)
        lastTyped = Date()
        typeIntoLockScreen(password)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [self] in
            guard locked else { return }
            typeFailures += 1
            showFailure()
            logEvent("typed the password but the Mac is still locked (\(typeFailures)/2)")
        }
    }

    /// Drops this scan's checked password and cancels any check still running.
    /// The padlock or face shakes, with two taps if a finger is on the trackpad.
    private func showFailure() {
        island.show(.failed)
        island.hide(after: 1.2)
        for delay in [0, 0.12] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
        }
    }

    private func forgetPassword() {
        scanID += 1
        password = nil
        passwordChecked = false
        waitingMatch = nil
    }

    private func finish(_ reason: String, countsAsFailure: Bool) {
        let summary = decider?.summary ?? ""
        stopAttempt()
        forgetPassword()
        if countsAsFailure {
            faceFailures += 1
            showFailure()
        } else {
            island.hide()   // nobody there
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
