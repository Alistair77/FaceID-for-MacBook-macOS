import AppKit
import AVFoundation
import SwiftUI

/// The panel that drops from the notch. One thing at a time: a picture, a line saying what to do, and one main button.
struct PanelView: View {
    @ObservedObject var model: FaceModel
    let close: () -> Void
    var chooseLook: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var still

    private enum Screen: Equatable { case move, welcome, camera, success, confirm, approve, password, access, home }

    private var screen: Screen {
        if model.misplaced { return .move }
        if model.success != nil { return .success }
        if model.mode != .idle { return .camera }
        if model.confirming != nil { return .confirm }
        if model.needsApproval { return .approve }
        if !model.registered { return .welcome }
        if !model.passwordSaved { return .password }
        return model.accessNeeded ? .access : .home
    }

    /// Smaller where there's more to do.
    private var pictureScale: CGFloat { screen == .home ? 0.5 : screen == .password || screen == .welcome ? 0.66 : 1 }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if screen == .camera { camera.transition(.opacity) } else { character.transition(.opacity) }
            }
            .frame(height: 256 * pictureScale)
            VStack(spacing: 8) {
                Text(title).font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                Text(subtitle).font(.system(size: 14)).foregroundStyle(.white.opacity(0.65)).lineSpacing(2)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .id(title)
            .transition(still ? .opacity : AnyTransition(.blurReplace))
            .padding(.top, 14)
            Spacer(minLength: 16)
            actions.id(screen).transition(.opacity)
        }
        .padding(.top, 52)   // clears the notch
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
        .frame(width: 380, height: 580)
        .background(Color.black)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 40, bottomTrailingRadius: 40, style: .continuous))
        .animation(.smooth(duration: 0.4), value: screen)
        .animation(.smooth(duration: 0.3), value: title)
        .environment(\.colorScheme, .dark)
        .onChange(of: title) { _, now in AccessibilityNotification.Announcement(now).post() }   // head turns, without looking
    }

    // MARK: Words

    private var title: String {
        switch screen {
        case .move: "Move me to Applications"
        case .welcome: "Unlock with a look"
        case .camera: model.instruction
        case .success: model.success ?? ""
        case .confirm: model.confirming == .erase ? "Replace your saved face?" : "Turn off Face Unlock?"
        case .approve: "Turn on Face Unlock"
        case .password: "One last thing"
        case .access: "Let FaceLock unlock your Mac"
        case .home: "Face Unlock is on"
        }
    }

    private var subtitle: String {
        if !model.notice.isEmpty, screen != .camera, screen != .success, screen != .confirm { return model.notice }
        return switch screen {
        case .move: "Drag FaceLock onto the Applications folder, then open it from there."
        case .welcome: "Lock your Mac, look at it, and you're in."
        case .camera: model.hint
        case .success: " "
        case .confirm: model.confirming == .erase
            ? "This erases your face and every lighting you added. To cover another room, use Add This Lighting instead."
            : "This deletes your saved face and password from this Mac. Touch ID and your password still work."
        case .approve: "FaceLock asks once each time it starts."
        case .password: "Enter your Mac password. FaceLock types it for you after it sees your face."
        case .access: "Switch on FaceLock in Accessibility, so it can type your password for you. It reopens by itself."
        case .home: "Lock your Mac, then look at the screen."
        }
    }

    // MARK: Buttons

    @ViewBuilder private var actions: some View {
        VStack(spacing: 10) {
            switch screen {
            case .move:
                main("Quit FaceLock") { NSApp.terminate(nil) }
            case .welcome:
                VStack(alignment: .leading, spacing: 11) {
                    point("sun.max", "Works in daylight and dim rooms, not in the dark")
                    point("lock.fill", "Your face stays on this Mac, encrypted")
                    point("touchid", "Touch ID and your password still work")
                    point("exclamationmark.triangle", "Less secure than Face ID: a good photo or video of you could also unlock it")
                }
                .padding(.bottom, 10)
                main("Get Started") { model.startRegistration() }
                quiet("Not Now", close)
            case .camera:
                quiet("Cancel") { model.cancel() }
            case .success:
                EmptyView()
            case .confirm:
                Button(model.confirming == .erase ? "Erase and Start Again" : "Turn Off and Delete", role: .destructive) { model.confirm() }
                    .buttonStyle(MainButton(fill: Color(red: 1, green: 0.27, blue: 0.23), text: .white))
                quiet("Keep My Face") { model.confirming = nil }
            case .approve:
                main("Turn On") { model.approve(askedByUser: true) }
                HStack(spacing: 24) {
                    Button("Register Again") { model.startRegistration() }.buttonStyle(QuietButton())
                    quiet("Not Now", close)
                }
            case .password:
                SecureField("Mac password", text: $model.password)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onSubmit { model.savePassword() }
                Label("Encrypted on this Mac. Never sent anywhere.", systemImage: "lock.fill")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).padding(.bottom, 4)
                Toggle("Open FaceLock when I log in", isOn: $model.wantsLogin)
                    .toggleStyle(.switch).controlSize(.small).tint(.done)
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.85)).padding(.bottom, 6)
                main("Continue") { model.savePassword() }.disabled(model.password.isEmpty)
                quiet("Later", close)
            case .access:
                main("Open Settings") { model.askForAccess() }
                quiet("Later", close)
            case .home:
                VStack(spacing: 0) {
                    row("Test Unlock", "faceid") { model.startVerify() }
                    row("Add This Lighting", "sun.max", "For rooms where unlocking is slow") { model.startAddingLook() }
                    row("Choose Your Look", "sparkles", action: chooseLook)
                    row("Register Again", "arrow.counterclockwise") { model.startRegistration() }
                    HStack(spacing: 12) {
                        Image(systemName: "power").font(.system(size: 15, weight: .medium)).foregroundStyle(Color.look).frame(width: 22)
                        Toggle(isOn: Binding(get: { model.opensAtLogin }, set: { model.openAtLogin($0) })) {
                            Text("Open at Login").font(.system(size: 14, weight: .medium)).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(.switch).controlSize(.small).tint(.done)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 42)
                }
                .background(.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                HStack(spacing: 24) {
                    Button("Turn Off…") { model.confirming = .turnOff }.buttonStyle(QuietButton(color: Color(red: 1, green: 0.45, blue: 0.42)))
                    quiet("Done", close)
                }
            }
        }
    }

    private func main(_ name: String, _ action: @escaping () -> Void) -> some View {
        Button(name, action: action).buttonStyle(MainButton()).keyboardShortcut(.defaultAction)
    }

    private func quiet(_ name: String, _ action: @escaping () -> Void) -> some View {
        Button(name, action: action).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
    }

    private func point(_ symbol: String, _ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.look).frame(width: 20).accessibilityHidden(true)
            Text(words).font(.system(size: 13)).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func row(_ name: String, _ symbol: String, _ note: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(Color.look).frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                    if let note { Text(note).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)) }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.3))
            }
            .padding(.horizontal, 14)
            .frame(height: note == nil ? 42 : 50)
            .overlay(alignment: .bottom) { Color.white.opacity(0.08).frame(height: 1).padding(.leading, 48) }
        }
        .buttonStyle(RowButton())
    }

    // MARK: Picture

    private var character: some View {
        CharacterPicture(happy: screen == .success || screen == .home, still: still)
            .frame(width: 256, height: 256)
            .background(RadialGradient(colors: [Color.look.opacity(0.16), .clear], center: .center, startRadius: 20, endRadius: 128))
            .scaleEffect(pictureScale)
            .accessibilityHidden(true)
    }

    private var camera: some View {
        ZStack {
            Group {
                if model.staged {
                    ZStack {
                        Color(white: 0.13)
                        Image(systemName: "person.fill").resizable().scaledToFit().padding(.top, 40).foregroundStyle(.white.opacity(0.2))
                    }
                } else {
                    CameraPreview(session: model.capture.session).scaleEffect(x: -1, y: 1)   // mirror, like a selfie camera
                }
            }
            .frame(width: 216, height: 216)
            .clipShape(Circle())
            .overlay { if model.mode == .approving { Circle().fill(.black.opacity(0.6)) } }

            ForEach(Direction.allCases, id: \.self) { side in
                let done = model.done.contains(side), next = model.active == side
                SideArc(side: side)
                    .stroke(done ? Color.done : next || model.reading ? Color.look : .white.opacity(0.16),
                            style: StrokeStyle(lineWidth: next || done ? 7 : 5, lineCap: .round))
                    .shadow(color: next ? Color.look.opacity(0.8) : done ? Color.done.opacity(0.4) : .clear, radius: next ? 9 : 5)
                    .modifier(Breathing(on: (next || model.reading) && !done && !still))
                    .frame(width: 242, height: 242)
                    .animation(.smooth(duration: 0.35), value: done)
                    .animation(.smooth(duration: 0.35), value: next)
            }
            if let side = model.active {
                Image(systemName: "chevron.compact.\(side.rawValue)")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 4)
                    .modifier(Breathing(on: !still))
                    .offset(x: side == .left ? -88 : side == .right ? 88 : 0, y: side == .up ? -88 : side == .down ? 88 : 0)
                    .id(side)
                    .transition(.opacity)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Camera preview. \(model.hint)")
    }
}

// MARK: - Pieces

private extension Color {
    static let look = Color(red: 0.62, green: 0.88, blue: 0.98)   // the characters' own blue
    static let done = Color(red: 0.19, green: 0.82, blue: 0.35)
}

/// A quarter of the ring (left is screen-left, because the preview is mirrored).
private struct SideArc: Shape {
    let side: Direction
    func path(in rect: CGRect) -> Path {
        let middle: Double = switch side { case .right: 0; case .down: 90; case .left: 180; case .up: 270 }
        var path = Path()
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                    startAngle: .degrees(middle - 39), endAngle: .degrees(middle + 39), clockwise: false)
        return path
    }
}

/// Slowly brighter and dimmer: the part that's waiting for you.
private struct Breathing: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on {
            content.phaseAnimator([1.0, 0.55]) { view, light in view.opacity(light) } animation: { _ in .easeInOut(duration: 0.8) }
        } else { content }
    }
}

private struct MainButton: ButtonStyle {
    var fill = Color.look, text = Color.black
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(text)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(fill.opacity(enabled ? 1 : 0.35), in: Capsule())
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .brightness(configuration.isPressed ? -0.1 : 0)
            .animation(.smooth(duration: 0.15), value: configuration.isPressed)
    }
}

private struct QuietButton: ButtonStyle {
    var color = Color.white.opacity(0.75)
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

private struct RowButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).background(.white.opacity(configuration.isPressed ? 0.1 : 0))
    }
}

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

/// The character you chose. It says hello now and then, and celebrates when something went well.
private struct CharacterPicture: NSViewRepresentable {
    let happy: Bool, still: Bool

    func makeNSView(context: Context) -> Picture { Picture() }
    func updateNSView(_ view: Picture, context: Context) { view.show(happy: happy, still: still) }

    final class Picture: NSView {
        private var character: FaceLayers?, kind: UnlockFace?, happy = false, timer: Timer?
        override var isFlipped: Bool { true }

        func show(happy: Bool, still: Bool) {
            wantsLayer = true
            if kind != .chosen || character == nil {
                character?.layer.removeFromSuperlayer()
                kind = .chosen
                let new = FaceLayers(.chosen)
                new.layer.sharpen(4)
                new.layer.transform = CATransform3DMakeScale(1.75, 1.75, 1)
                layer?.addSublayer(new.layer)
                character = new
                needsLayout = true
            }
            character?.set(happy ? .happy : .calm)
            if !still, happy, !self.happy { character?.cheer() }
            self.happy = happy
            timer?.invalidate()
            guard !still else { return }
            timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
                if self?.window?.isVisible == true { self?.character?.hello() }
            }
        }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)   // or it flies in from the corner
            character?.layer.position = CGPoint(x: bounds.midX, y: bounds.midY + 8)
            CATransaction.commit()
        }

        deinit { timer?.invalidate() }
    }
}
