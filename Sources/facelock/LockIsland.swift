import AppKit
import SwiftUI

/// The WindowServer layer macOS uses for notifications on the lock screen. Ordinary windows are covered there at any level.
/// Private SkyLight calls, as used by github.com/Lakr233/SkyLightWindow (MIT). They change no security setting.
/// shortcut: a macOS update may drop them; then `add` does nothing and the island only shows once the desktop is back.
enum LockSpace {
    private static let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)
    private static func call<T>(_ name: String, as type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }

    private static let space: (connection: Int32, id: Int32)? = {
        guard let connect = call("SLSMainConnectionID", as: (@convention(c) () -> Int32).self),
              let create = call("SLSSpaceCreate", as: (@convention(c) (Int32, Int32, Int32) -> Int32).self),
              let setLevel = call("SLSSpaceSetAbsoluteLevel", as: (@convention(c) (Int32, Int32, Int32) -> Int32).self),
              let show = call("SLSShowSpaces", as: (@convention(c) (Int32, CFArray) -> Void).self)
        else { return nil }
        let connection = connect(), id = create(connection, 1, 0)
        guard id != 0, setLevel(connection, id, 400) == 0 else { return nil }   // the lock screen is 300
        show(connection, [id] as CFArray)
        return (connection, id)
    }()

    @discardableResult
    static func add(_ window: NSWindow) -> Bool {
        guard let space, let move = call("SLSSpaceAddWindowsAndRemoveFromSpaces",
                                         as: (@convention(c) (Int32, Int32, CFArray, Int32) -> Void).self) else { return false }
        move(space.connection, space.id, [window.windowNumber] as CFArray, 7)
        return true
    }
}

/// Grows out of the notch, on the lock screen and through the unlock. It only shows state: it never takes clicks or keys.
final class LockIsland {
    enum State { case scanning, recognised, failed }
    final class Model: ObservableObject { @Published var state = State.scanning }

    private let model = Model()
    private var window: NSWindow?
    private var generation = 0

    func show(_ state: State) {
        generation += 1
        withAnimation(.easeOut(duration: 0.25)) { model.state = state }
        // The screen you're looking at: the one with the notch and camera, even if another is the main display.
        guard window == nil, let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        let host = NSHostingView(rootView: IslandView(model: model, notch: max(screen.safeAreaInsets.top, 24)))
        let size = host.fittingSize
        let window = NSWindow(contentRect: NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                                                  width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.canBecomeVisibleWithoutLogin = true
        window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.alphaValue = 0
        let aboveLock = LockSpace.add(window)
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; window.animator().alphaValue = 1 }
        self.window = window
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            // Front to back, so ours before loginwindow's means it's drawn over the lock screen.
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            let ours = windows.firstIndex { $0[kCGWindowNumber as String] as? Int == window.windowNumber }
            let lock = windows.firstIndex { $0[kCGWindowOwnerName as String] as? String == "loginwindow" }
            let place = ours == nil ? "not on screen" : lock == nil ? "on the desktop" : ours! < lock! ? "above the lock screen" : "behind the lock screen"
            logEvent("notch status \(place) · layer \(aboveLock ? "on" : "unavailable")")
        }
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
        VStack(spacing: 6) {
            Image(systemName: model.state == .recognised ? "checkmark.circle.fill" : "faceid")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(model.state == .recognised ? Color.green : .white.opacity(model.state == .failed ? 0.5 : 1))
                .symbolEffect(.pulse, isActive: model.state == .scanning)
                .contentTransition(.symbolEffect(.replace))
                .frame(height: 32)
            Text(text).font(.caption.weight(.medium)).foregroundStyle(.white)
        }
        .frame(width: 230)   // a little wider than the notch, so it reads as the notch growing
        .padding(.top, notch + 6)
        .padding(.bottom, 12)
        .background(Color.black)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22))
        .accessibilityElement()
        .accessibilityLabel(text)
    }

    private var text: String {
        switch model.state {
        case .scanning: "Checking your face"
        case .recognised: "Face recognised"
        case .failed: "Use Touch ID or password"
        }
    }
}
