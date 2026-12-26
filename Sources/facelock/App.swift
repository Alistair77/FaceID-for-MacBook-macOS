import AppKit
import AVFoundation
import LocalAuthentication
import SwiftUI

// MARK: - Model

final class FaceModel: ObservableObject {
    enum Mode { case idle, approving, registering, addingLook, verifying }

    @Published var mode = Mode.idle
    @Published var faceStatus = "Starting camera…"
    @Published var faceOK = false
    @Published var instruction = "Register your face, or test unlock."
    @Published var done: Set<Direction> = []
    @Published var centerDone = false
    @Published var active: Direction?
    @Published var detail = ""
    @Published var registered = false
    @Published var passwordSaved = false
    @Published var needsApproval = false
    @Published var confirmingErase = false
    @Published var password = ""   // cleared as soon as it's checked
    @Published var lockStatus = ""
    var staged = false   // README screenshots: a silhouette instead of the live camera, so no real face is published

    let capture = FaceCapture()
    private var registration = EnrollmentProgress()
    private var decider: UnlockDecider?
    private var verifyAttempt = UUID()
    private var look: [[Float]] = []
    private var lookDeadline = Date.distantPast
    private let store = FaceStore.shared
    private var asking = false
    private var declined = false

    var needsPassword: Bool { registered && !passwordSaved }
    var setupNeeded: Bool { !registered || !passwordSaved }

    func start() {
        refreshLockStatus()
        do { try capture.configure() } catch {
            faceStatus = "\(error)"
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            capture.start(embedEvery: 2) { sample in DispatchQueue.main.async { self.handle(sample) } }
        }
    }

    func stop() {
        mode = .idle
        confirmingErase = false
        DispatchQueue.global(qos: .userInitiated).async { [self] in capture.stop() }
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
            lockStatus = "Your saved face couldn't be opened. Register again."
            logEvent("could not open the saved face and password: \(error)")
        }
    }

    /// Needs Touch ID or your password first, so nobody at your unlocked Mac can add their own face.
    /// If a face is already saved, asks first: registering replaces it and every lighting added to it.
    func startRegistration(confirmed: Bool = false) {
        guard confirmed || !(registered || needsApproval) else {
            confirmingErase = true
            instruction = "This erases your saved face and every lighting you added."
            return
        }
        confirmingErase = false
        changeFace(reason: "register a face") { [self] in
            registration = EnrollmentProgress()
            mode = .registering
            refreshRing()
        }
    }

    func cancelErase() {
        confirmingErase = false
        instruction = registered ? "Nothing changed. To cover another light, use “Add this lighting”." : "Nothing changed."
    }

    /// Adds how you look in the light you're in now, so unlocking there is reliable. No head turns.
    func startAddingLook() {
        // Edge Light can't show on the lock screen, so a face learned with it on would be brighter than the one seen there.
        if #available(macOS 26.2, *), AVCaptureDevice.isEdgeLightActive {
            instruction = "Turn off Edge Light first. It doesn't show on the lock screen."
            return
        }
        changeFace(reason: "add this lighting to your registered face") { [self] in
            look = []
            lookDeadline = Date().addingTimeInterval(15)
            done = []; centerDone = false; active = nil
            instruction = "Look at the camera"
            mode = .addingLook
        }
    }

    private func changeFace(reason: String, then begin: @escaping () -> Void) {
        mode = .approving
        touchIDOrPassword(reason: reason) { [self] context, _ in
            guard mode == .approving else { return }   // panel closed meanwhile
            guard let context else { mode = .idle; instruction = "Nothing changed: Touch ID or your password is needed."; return }
            if store.needsApproval { openStore(context) }   // keeps the saved password
            begin()
        }
    }

    /// Same decision as the lock screen: unlocks on a face match, in any light.
    func startVerify() {
        guard let saved = store.enrollment else { instruction = "Register your face first."; return }
        decider = UnlockDecider(template: saved.template)
        done = []; centerDone = false; active = nil
        instruction = "Look at the camera"
        mode = .verifying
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
        lockStatus = "Checking…"
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let ok = passwordIsCorrect(candidate)
            DispatchQueue.main.async { [self] in
                guard ok else { lockStatus = "That isn't your Mac login password."; return }
                do { try store.setPassword(candidate); refreshLockStatus() } catch { lockStatus = "Could not save: \(error)" }
            }
        }
    }

    func removePassword() {
        do { try store.turnOff(); refreshLockStatus() } catch { lockStatus = "Could not turn off: \(error)" }
    }

    func refreshLockStatus() {
        needsApproval = store.needsApproval
        registered = store.enrollment != nil
        passwordSaved = store.password != nil
        lockStatus = needsApproval ? "Approve with Touch ID or your password to turn on face unlock."
            : !registered ? "Register your face to use it on the lock screen."
            : !passwordSaved ? "Enter your Mac password once to unlock the lock screen with your face."
            : !CGPreflightPostEventAccess() ? "Allow FaceLock in Privacy & Security → Accessibility."
            : "Lock screen face unlock is on ✓"
    }

    private func handle(_ s: FrameSample) {
        faceOK = s.faceCount == 1 && (s.quality ?? 0) >= minQuality
        faceStatus = switch s.faceCount {
        case 0: "No face: move into the circle"
        case 1 where !faceOK: "Face found: add light or move closer"
        case 1: "Face in frame ✓"
        default: "More than one face"
        }
        detail = String(format: "yaw %+.2f · pitch %+.2f · quality %.2f · brightness %.0f",
                        s.yaw ?? 0, s.pitch ?? 0, s.quality ?? 0, s.frameLuma ?? 0)

        switch mode {
        case .idle, .approving: break
        case .registering:
            registration.feed(s)
            refreshRing()
            if let result = registration.result {
                do {
                    try store.setFace(result)
                    logEvent("face registered (brightness \(Int(s.frameLuma ?? 0)))")
                    instruction = "Face registered ✅  Try “Test unlock”."
                } catch {
                    instruction = "Could not save: \(error)"
                }
                mode = .idle
                refreshLockStatus()
            }
        case .addingLook:
            if let e = s.embedding { look.append(e) }
            guard look.count >= lookReads || Date() > lookDeadline else { return }
            mode = .idle
            guard look.count >= lookReads, let face = store.enrollment else {
                instruction = "Couldn't see your face well enough here. Nothing was changed."
                return
            }
            do {
                try store.setFace(face.adding(look))
                centerDone = true
                instruction = "This lighting is added ✅"
                logEvent("lighting added (brightness \(Int(s.frameLuma ?? 0)))")
            } catch { instruction = "\(error)" }
        case .verifying:
            guard var current = decider else { return }
            let action = current.feed(s)
            decider = current
            if action != .none { conclude(action) }
        }
    }

    private func refreshRing() {
        centerDone = registration.straightDone
        done = registration.completedDirections
        active = registration.activeDirection
        instruction = registration.instruction
    }

    private func conclude(_ action: UnlockDecider.Action) {
        mode = .idle
        print("TEST  \(action) · \(decider?.summary ?? "")")
        switch action {
        case .unlock(let score):
            instruction = String(format: "Unlocked with your face ✅  (match %.2f)", score)
        case .fail(let reason):
            instruction = "Face not accepted (\(reason)). Trying Touch ID / password…"
            touchIDOrPassword(reason: "unlock (face not recognised)") { context, _ in
                self.instruction = context != nil ? "Unlocked with Touch ID / password ✅" : "Not unlocked ❌"
            }
        default: break
        }
    }
}

// MARK: - Views

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// A 70° arc on the side of the ring for `direction` (left is screen-left because the preview is mirrored).
struct DirectionArc: Shape {
    let direction: Direction
    func path(in rect: CGRect) -> Path {
        let center: Double = switch direction { case .right: 0; case .down: 90; case .left: 180; case .up: 270 }
        var path = Path()
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                    startAngle: .degrees(center - 35), endAngle: .degrees(center + 35), clockwise: false)
        return path
    }
}

struct PanelView: View {
    @ObservedObject var model: FaceModel
    let close: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Group {
                    if model.staged {
                        ZStack {
                            Color(white: 0.12)
                            Image(systemName: "person.fill").resizable().scaledToFit().padding(.top, 34)
                                .foregroundStyle(.white.opacity(0.22))
                        }
                    } else {
                        CameraPreview(session: model.capture.session)
                            .scaleEffect(x: -1, y: 1)   // mirror, like a selfie camera
                    }
                }
                    .frame(width: 200, height: 200)
                    .clipShape(Circle())
                Circle()
                    .stroke(model.centerDone ? Color.green : (model.faceOK ? Color.white.opacity(0.6) : Color.orange), lineWidth: 3)
                    .frame(width: 206, height: 206)
                ForEach(Direction.allCases, id: \.self) { d in
                    DirectionArc(direction: d)
                        .stroke(color(d), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .frame(width: 234, height: 234)
                        .animation(.easeOut(duration: 0.2), value: model.done)
                }
            }
            .frame(width: 250, height: 250)
            .accessibilityLabel("Camera preview. \(model.faceStatus)")

            Text(model.faceStatus)
                .font(.headline)
                .foregroundStyle(model.faceOK ? Color.green : Color.orange)
            Text(model.instruction)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 52)
            if !model.registered {
                Text("This camera can't tell a real face from a picture: a photo or video of you could also unlock this Mac.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                if model.confirmingErase {
                    Button("Erase and register", role: .destructive) { model.startRegistration(confirmed: true) }
                    Button("Keep my face") { model.cancelErase() }
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button(model.registered ? "Register again" : "Register face") { model.startRegistration() }
                        .keyboardShortcut(.defaultAction)
                    Button("Test unlock") { model.startVerify() }
                        .disabled(!model.registered)
                    Button("Close", action: close)
                        .keyboardShortcut(.cancelAction)
                }
            }
            .disabled(model.mode != .idle)
            .controlSize(.large)

            Divider().overlay(Color.white.opacity(0.15))

            VStack(spacing: 8) {
                Text(model.lockStatus)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
                if model.needsApproval {
                    Button("Turn on face unlock") { model.approve(askedByUser: true) }
                } else if model.needsPassword {
                    HStack {
                        SecureField("Mac login password", text: $model.password)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 210)
                            .onSubmit { model.savePassword() }
                        Button("Save") { model.savePassword() }
                            .disabled(model.password.isEmpty)
                    }
                    Text("Checked against your account, then stored encrypted with your face on this Mac only.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.45))
                } else if model.passwordSaved {
                    Button("Add this lighting") { model.startAddingLook() }
                        .disabled(model.mode != .idle || model.confirmingErase)
                    Text("Slow to unlock somewhere, like a dark room? Add it while you're there.")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.7))
                    Button("Turn off and delete saved face") { model.removePassword() }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }

            Text(model.detail)
                .font(.caption.monospaced())
                .foregroundStyle(.white.opacity(0.45))
        }
        .padding(.top, 44)   // clears the notch
        .padding([.horizontal, .bottom], 22)
        .frame(width: 380)
        .background(Color.black)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 30, bottomTrailingRadius: 30))
        .environment(\.colorScheme, .dark)
    }

    private func color(_ d: Direction) -> Color {
        if model.done.contains(d) { return .green }
        if model.active == d { return .yellow }
        return .white.opacity(0.18)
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
    private var testWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "faceid", accessibilityDescription: "Face unlock")
        statusItem.button?.target = self
        statusItem.button?.action = #selector(clicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        let host = NSHostingView(rootView: PanelView(model: model, close: { [weak self] in self?.hide() }))
        panel = NotchPanel(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar   // above the menu bar, so it drops out of the notch
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        watcher.onLock = { [weak self] in
            if self?.panel.isVisible == true { self?.hide() }
            self?.testWindow?.close()   // frees the camera for the lock screen
        }
        watcher.onUnlock = { [weak self] in self?.model.approve() }
        FaceStore.shared.migrate()
        watcher.start()
        model.refreshLockStatus()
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
        menu.addItem(withTitle: "Test Other Faces…", action: #selector(openFaceTest), keyEquivalent: "").target = self
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil   // so a plain click opens the panel again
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
        view.layoutSubtreeIfNeeded()
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
        try! rep.representation(using: .png, properties: [:])!.write(to: url)
        print("wrote \(url.path)")
    }
    shot("panel-register") { m in
        m.mode = .registering; m.registered = false; m.passwordSaved = false; m.faceOK = true; m.faceStatus = "Face in frame"
        m.centerDone = true; m.done = [.left, .up]; m.active = .right; m.instruction = "Now turn to your right"
        m.lockStatus = "Register your face to use it on the lock screen."; m.detail = ""
    }
    shot("panel-password") { m in
        m.registered = true; m.passwordSaved = false; m.faceOK = true; m.faceStatus = "Face in frame"
        m.centerDone = true; m.done = Set(Direction.allCases); m.instruction = "Face registered ✅"
        m.lockStatus = "Enter your Mac password once to unlock the lock screen with your face."; m.detail = ""
    }
    shot("panel-ready") { m in
        m.registered = true; m.passwordSaved = true; m.faceOK = true; m.faceStatus = "Face in frame"
        m.instruction = "Unlocked with your face ✅  (match 0.93)"
        m.lockStatus = "Lock screen face unlock is on ✓"; m.detail = ""
    }
}
