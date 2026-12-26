import AppKit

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

/// Where Face Unlock shows itself on the lock screen.
enum UnlockStyle: String, CaseIterable {
    case centre = "Centre of the Screen", soft = "Centre, Soft Shadow", notch = "Small, at the Notch"

    /// Short names for the picker. The raw values are saved, so they stay as they are.
    var title: String { switch self { case .centre: "Disc"; case .soft: "Blur"; case .notch: "Notch" } }

    static var chosen: UnlockStyle {
        get { UserDefaults.standard.string(forKey: "unlockStyle").flatMap(UnlockStyle.init) ?? .centre }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "unlockStyle") }
    }
}

/// Face Unlock's status, on the lock screen and through the unlock. It only shows state: it never takes clicks or keys.
final class LockIsland {
    private var view: UnlockView?
    private var window: NSWindow?
    private var generation = 0

    func show(_ state: UnlockView.State) {
        generation += 1
        if window == nil { open() }
        view?.set(state)
    }

    private func open() {
        // The screen you're looking at: the one with the notch and camera, even if another is the main display.
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, view: UnlockView, top: CGFloat
        switch UnlockStyle.chosen {
        case .centre, .soft:
            view = CentreView(.chosen, soft: UnlockStyle.chosen == .soft, scale: screen.backingScaleFactor, still: still)
            top = (screen.frame.height - view.frame.height) / 2
        case .notch:
            let sides = (screen.auxiliaryTopLeftArea?.width ?? 0) + (screen.auxiliaryTopRightArea?.width ?? 0)
            view = IslandView(notch: sides > 0 ? screen.frame.width - sides : 0, height: max(screen.safeAreaInsets.top, 28),
                              scale: screen.backingScaleFactor, still: still)
            top = 0
        }
        let size = view.frame.size
        let window = NSWindow(contentRect: NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - top - size.height,
                                                  width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.canBecomeVisibleWithoutLogin = true
        window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let aboveLock = LockSpace.add(window)
        window.orderFrontRegardless()
        self.window = window
        self.view = view
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            // Front to back, so ours before loginwindow's means it's drawn over the lock screen.
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
            let ours = windows.firstIndex { $0[kCGWindowNumber as String] as? Int == window.windowNumber }
            let lock = windows.firstIndex { $0[kCGWindowOwnerName as String] as? String == "loginwindow" }
            let place = ours == nil ? "not on screen" : lock == nil ? "on the desktop" : ours! < lock! ? "above the lock screen" : "behind the lock screen"
            logEvent("status (\(UnlockStyle.chosen)) \(place) · layer \(aboveLock ? "on" : "unavailable")")
        }
    }

    /// The Mac really is unlocked: say so, then get out of the way.
    func finish() {
        show(.unlocked)
        hide(after: view?.linger ?? 0)
    }

    func hide(after delay: Double = 0) {
        let expected = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, generation == expected, let window else { return }   // a newer show() wins
            view?.set(.hidden)
            (self.window, view) = (nil, nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { window.orderOut(nil) }   // once it has faded or closed
        }
    }
}
