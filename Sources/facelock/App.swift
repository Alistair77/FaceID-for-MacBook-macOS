import AppKit
import AVFoundation
import LocalAuthentication
import ServiceManagement
import SwiftUI

// MARK: - Model

final class FaceModel: ObservableObject {
    enum Mode { case idle, approving, registering, addingLook, verifying }

    enum Question { case erase, turnOff }

    @Published var mode = Mode.idle
    @Published var instruction = ""        // what to do right now, while the camera is on
    @Published var hint = " "              // what's in the way, if anything
    @Published var notice = ""             // how the last thing went, when it needs saying
    @Published var success: String?        // shown for a moment, with the character celebrating
    @Published var confirming: Question?
    @Published var done: Set<Direction> = []
    @Published var active: Direction?
    @Published var registered = false
    @Published var passwordSaved = false
    @Published var needsApproval = false
    @Published var accessNeeded = false
    @Published var opensAtLogin = SMAppService.mainApp.status == .enabled
    @Published var wantsLogin = true       // the switch on the password screen
    /// Opened from the download itself. Permissions and Open at Login only stick once it's in Applications.
    var misplaced = Bundle.main.bundleURL.pathExtension == "app" && !Bundle.main.bundlePath.contains("/Applications/")
    @Published var password = ""   // cleared as soon as it's checked
    var staged = false   // README screenshots: a silhouette instead of the live camera, so no real face is published

    /// Your face is being read, rather than waiting for a head turn: the whole ring glows.
    var reading: Bool { mode == .addingLook || mode == .verifying || (mode == .registering && active == nil && done.isEmpty) }

    let capture = FaceCapture()
    private var registration = EnrollmentProgress()
    private var decider: UnlockDecider?
    private var verifyAttempt = UUID()
    private var look: [[Float]] = []
    private var lookDeadline = Date.distantPast
    private let store = FaceStore.shared
    private var asking = false
    private var declined = false
    static let finishSetup = "--finish-setup"
    private var accessTimer: Timer?
    private let cameraQueue = DispatchQueue(label: "facelock.panel-camera")   // starts and stops in order

    var setupNeeded: Bool { !registered || !passwordSaved }

    /// The panel opened. The camera stays off until something needs it.
    func start() {
        notice = ""
        refreshLockStatus()
    }

    func stop() {
        cancel()
        (confirming, success) = (nil, nil)
        password = ""
    }

    func cancel() {
        mode = .idle
        cameraQueue.async { [capture] in capture.stop() }
    }

    /// Turns the camera on for `mode`.
    private func begin(_ mode: Mode, _ instruction: String) -> Bool {
        do { try capture.configure() } catch {
            self.mode = .idle
            notice = "\(error)"
            return false
        }
        (done, active, hint, notice) = ([], nil, " ", "")
        self.instruction = instruction
        self.mode = mode
        cameraQueue.async { [self] in
            capture.start(embedEvery: 2) { sample in DispatchQueue.main.async { self.handle(sample) } }
        }
        return true
    }

    private func celebrate(_ words: String) {
        cancel()
        success = words
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if self?.success == words { self?.success = nil }
        }
    }

    /// Opens the saved face and password. Asked once each time FaceLock starts, and again after an unlock
    /// if macOS closed the prompt (say, the screen locked), but not after you cancelled it yourself.
    func approve(askedByUser: Bool = false) {
        guard store.needsApproval, !asking, askedByUser || !declined else { return }
        asking = true
        touchIDOrPassword(reason: "turn on face unlock") { [self] context, error in
            asking = false
            declined = (error as? LAError)?.code == .userCancel
            if let error { logEvent("face unlock not turned on: \(error.localizedDescription)") }
            if let context { openStore(context) }
        }
    }

    private func openStore(_ context: LAContext) {
        do {
            try store.open(with: context)
            refreshLockStatus()
            logEvent("face unlock turned on")
        } catch {
            refreshLockStatus()
            notice = "Your saved face couldn't be opened. Please register again."
            logEvent("could not open the saved face and password: \(error)")
        }
    }

    /// Needs Touch ID or your password first, so nobody at your unlocked Mac can add their own face.
    /// If a face is already saved, asks first: registering replaces it and every lighting added to it.
    func startRegistration(confirmed: Bool = false) {
        guard confirmed || !(registered || needsApproval) else { confirming = .erase; return }
        changeFace(reason: "register a face") { [self] in
            registration = EnrollmentProgress()
            mode = .registering
            refreshRing()
        }
    }

    func confirm() {
        let question = confirming
        confirming = nil
        if question == .erase { startRegistration(confirmed: true) } else { turnOff() }
    }

    /// Adds how you look in the light you're in now, so unlocking there is reliable. No head turns.
    func startAddingLook() {
        // Edge Light can't show on the lock screen, so a face learned with it on would be brighter than the one seen there.
        if #available(macOS 26.2, *), AVCaptureDevice.isEdgeLightActive {
            notice = "Turn off Edge Light first. It doesn't show on the lock screen."
            return
        }
        changeFace(reason: "add this lighting to your registered face") { [self] in
            look = []
            lookDeadline = Date().addingTimeInterval(15)
            instruction = "Look at the camera"
            mode = .addingLook
        }
    }

    private func changeFace(reason: String, then begin: @escaping () -> Void) {
        guard self.begin(.approving, "Confirm it's you") else { return }   // the camera warms up meanwhile
        hint = "Use Touch ID or your password."
        touchIDOrPassword(reason: reason) { [self] context, _ in
            guard mode == .approving else { return }   // panel closed meanwhile
            guard let context else { cancel(); notice = "Nothing changed. Touch ID or your password is needed first."; return }
            hint = " "
            if store.needsApproval { openStore(context) }   // keeps the saved password
            begin()
        }
    }

    /// Same decision as the lock screen: unlocks on a face match, in any light.
    func startVerify() {
        guard let saved = store.enrollment, begin(.verifying, "Look at the camera") else { return }
        decider = UnlockDecider(template: saved.template)
        let attempt = UUID()
        verifyAttempt = attempt
        DispatchQueue.main.asyncAfter(deadline: .now() + scanSeconds) { [self] in
            guard verifyAttempt == attempt, mode == .verifying else { return }
            conclude(.fail("no match within \(Int(scanSeconds))s"))
        }
    }

    func savePassword() {
        let candidate = password
        password = ""
        guard !candidate.isEmpty else { return }
        notice = "Checking…"
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let ok = passwordIsCorrect(candidate)
            DispatchQueue.main.async { [self] in
                guard ok else { notice = "That isn't your Mac password. Try again."; return }
                do {
                    try store.setPassword(candidate)
                    notice = ""
                    if wantsLogin { openAtLogin(true) }
                    refreshLockStatus()
                    celebrate(accessNeeded ? "Nearly there" : "You're all set")
                } catch { notice = "Couldn't save it: \(error)" }
            }
        }
    }

    func openAtLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { logEvent("login item: \(error)") }
        opensAtLogin = SMAppService.mainApp.status == .enabled
        if on, !opensAtLogin { notice = "Allow FaceLock in System Settings → General → Login Items." }
    }

    /// Asking first adds FaceLock to the list, so there's only a switch to turn on.
    func askForAccess() {
        CGRequestPostEventAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        accessTimer?.invalidate()
        accessTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            guard AXIsProcessTrusted() else { return }
            timer.invalidate()
            self?.reopen()   // macOS only applies the permission to a fresh start
        }
    }

    private func reopen() {
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        options.arguments = [Self.finishSetup]
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options) { app, error in
            DispatchQueue.main.async {
                if app != nil { NSApp.terminate(nil) } else { self.notice = "Quit FaceLock and open it again to finish." }
            }
        }
    }

    private func turnOff() {
        do { try store.turnOff(); refreshLockStatus() } catch { notice = "Couldn't turn it off: \(error)" }
    }

    func refreshLockStatus() {
        needsApproval = store.needsApproval
        registered = store.enrollment != nil
        passwordSaved = store.password != nil
        accessNeeded = !CGPreflightPostEventAccess()
    }

    private func handle(_ s: FrameSample) {
        guard mode != .idle, mode != .approving else { return }
        // Head turns lower the quality, so light only matters while your face is being read.
        let dim = reading && (s.quality ?? 0) < (mode == .registering ? minQuality : minMatchQuality)
        hint = switch s.faceCount {
        case 0: "Move your face into the circle."
        case 1: dim ? "Find a little more light, or move closer." : active == nil ? "Hold on a moment." : "Slowly, until the ring turns green."
        default: "Only one person at a time."
        }

        switch mode {
        case .idle, .approving: break
        case .registering:
            registration.feed(s)
            refreshRing()
            if let result = registration.result {
                do {
                    try store.setFace(result)
                    logEvent("face registered (brightness \(Int(s.frameLuma ?? 0)))")
                    refreshLockStatus()
                    celebrate("That's your face")
                } catch {
                    cancel()
                    notice = "Couldn't save it: \(error)"
                }
            }
        case .addingLook:
            if let e = s.embedding { look.append(e) }
            guard look.count >= lookReads || Date() > lookDeadline else { return }
            cancel()
            guard look.count >= lookReads, let face = store.enrollment else {
                notice = "It's too dark to see your face well here. Nothing changed."
                return
            }
            do {
                try store.setFace(face.adding(look))
                celebrate("Lighting added")
                logEvent("lighting added (brightness \(Int(s.frameLuma ?? 0)))")
            } catch { notice = "\(error)" }
        case .verifying:
            guard var current = decider else { return }
            let action = current.feed(s)
            decider = current
            if action != .none { conclude(action) }
        }
    }

    private func refreshRing() {
        if registration.completedDirections != done { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        done = registration.completedDirections
        active = registration.activeDirection
        instruction = registration.instruction
    }

    private func conclude(_ action: UnlockDecider.Action) {
        cancel()
        print("TEST  \(action) · \(decider?.summary ?? "")")
        switch action {
        case .unlock:
            celebrate("Hello, it's you")
        case .fail:
            notice = "No match this time. Trying Touch ID or your password…"
            touchIDOrPassword(reason: "unlock (face not recognised)") { context, _ in
                self.notice = context != nil ? "Your face didn't match, but Touch ID or your password did. In a dark room, try Add This Lighting."
                    : "Not unlocked."
            }
        default: break
        }
    }
}

// MARK: - Notch panel

/// Borderless panels can't take clicks on buttons as key unless told they may.
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var panel: NotchPanel!
    private let model = FaceModel()
    private let watcher = LockWatcher()
    private let faceTest = FaceTestModel()
    private var testWindow: NSWindow?, pickerWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "faceid", accessibilityDescription: "Face unlock")
        statusItem.button?.target = self
        statusItem.button?.action = #selector(clicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        let host = NSHostingView(rootView: PanelView(model: model, close: { [weak self] in self?.hide() },
                                                       chooseLook: { [weak self] in self?.openPicker() }))
        panel = NotchPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar   // above the menu bar, so it drops out of the notch
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        guard !model.misplaced else { show(); return }
        watcher.onLock = { [weak self] in
            if self?.panel.isVisible == true { self?.hide() }
            self?.testWindow?.close()   // frees the camera for the lock screen
        }
        watcher.onUnlock = { [weak self] in self?.model.approve() }
        FaceStore.shared.migrate()
        watcher.start()
        model.refreshLockStatus()
        if CommandLine.arguments.contains(FaceModel.finishSetup) { show() }
        if model.needsApproval { model.approve() }
        else if model.setupNeeded { show() }   // otherwise stay quietly in the menu bar
    }

    /// Click for the panel; right-click (or Control-click) for the menu.
    @objc private func clicked() {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true else {
            panel.isVisible ? hide() : show()
            return
        }
        let menu = NSMenu()
        menu.addItem(withTitle: "Choose Your Look…", action: #selector(openPicker), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Test Other Faces…", action: #selector(openFaceTest), keyEquivalent: "").target = self
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil   // so a plain click opens the panel again
    }

    /// How the unlock looks: style, character, glasses and beard.
    @objc private func openPicker() {
        if panel.isVisible { hide() }
        if pickerWindow == nil {
            let view = PickerView()
            let window = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Choose Your Look"
            window.contentView = view
            window.initialFirstResponder = view   // so the arrow keys work straight away
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(white: 0.09, alpha: 1)
            window.isReleasedWhenClosed = false
            window.center()
            pickerWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        pickerWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func openFaceTest() {
        if panel.isVisible { hide() }
        if testWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: FaceTestView(model: faceTest)))
            window.title = "Test Other Faces"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            testWindow = window
            faceTest.open()
        }
        NSApp.activate(ignoringOtherApps: true)
        testWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === testWindow else { return }
        faceTest.close()
        testWindow = nil
    }

    private func frames() -> (hidden: NSRect, shown: NSRect)? {
        guard let screen = NSScreen.screens.first else { return nil }   // the built-in display, where the notch is
        let size = panel.contentView!.fittingSize
        let x = screen.frame.midX - size.width / 2
        return (NSRect(x: x, y: screen.frame.maxY, width: size.width, height: size.height),
                NSRect(x: x, y: screen.frame.maxY - size.height, width: size.width, height: size.height))
    }

    private func show() {
        guard let f = frames() else { return }
        panel.setFrame(f.hidden, display: false)
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(f.shown, display: true)
        }
        model.start()
    }

    private func hide() {
        model.stop()
        guard let f = frames() else { panel.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            panel.animator().setFrame(f.hidden, display: true)
        }, completionHandler: { [weak self] in self?.panel.orderOut(nil) })
    }
}

func runApp() -> Never {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)   // menu-bar only, no Dock icon
    withExtendedLifetime(delegate) { app.run() }
    exit(0)
}

/// Renders the real panel in staged states to PNGs for the README (`facelock screenshots <folder>`).
func renderScreenshots(to folder: String) {
    _ = NSApplication.shared
    func shot(_ name: String, _ setup: (FaceModel) -> Void) {
        let model = FaceModel()
        model.staged = true
        setup(model)
        let view = NSHostingView(rootView: PanelView(model: model, close: {}))
        view.frame.size = view.fittingSize
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = view
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(1))   // the character is drawn by Core Animation, so ask the window server
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let capture = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")!, to: Capture.self)
        let image = capture(.null, 8, UInt32(window.windowNumber), 1)!.takeRetainedValue()   // this window only
        window.orderOut(nil)
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
        try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: url)
        print("wrote \(url.path)")
    }
    shot("panel-welcome") { _ in }
    shot("panel-register") { m in
        m.mode = .registering; m.done = [.left]; m.active = .right
        m.instruction = "Now turn right"; m.hint = "Slowly, until the ring turns green."
    }
    shot("panel-password") { m in m.registered = true }
    shot("panel-ready") { m in m.registered = true; m.passwordSaved = true; m.opensAtLogin = true }
}
