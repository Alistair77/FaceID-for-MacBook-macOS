import AppKit
import QuartzCore

/// What both unlock styles share: the turning rings, the tick and the way things come into focus.
/// Timings are measured from the animations macOS ships; the brief is docs/UNLOCK-DESIGN.md. All artwork is drawn here.
/// Core Animation, so the motion stays smooth while the app is busy reading faces.
class UnlockView: NSView {
    enum State { case hidden, scanning, recognised, unlocked, failed }

    let root = CALayer(), rings = CALayer(), tick = CALayer(), tickMark = CAShapeLayer(), still: Bool
    private(set) var state = State.hidden
    /// How long the unlocked state stays up; the lock screen takes 0.3 s of it to fade.
    var linger: Double { 1.2 }

    override var isFlipped: Bool { true }   // y runs down. AppKit resets the layer's own flip, so it must be set here

    /// `still` is Reduce Motion: only fades.
    init(size: CGSize, still: Bool) {
        self.still = still
        super.init(frame: CGRect(origin: .zero, size: size))
        layer = root
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { fatalError() }

    final func set(_ state: State) {
        self.state = state
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change(to: state)
        CATransaction.commit()
        let label = switch state {
        case .hidden: "Face Unlock"
        case .scanning: "Checking your face"
        case .recognised: "Face recognised"
        case .unlocked: "Mac unlocked"
        case .failed: "Face not recognised. Use Touch ID or your password"
        }
        setAccessibilityLabel(label)
    }

    /// Each style moves its own layers here.
    func change(to state: State) {}

    // MARK: Motion

    func spring(_ key: String, from: Any?, mass: CGFloat, stiffness: CGFloat, damping: CGFloat, speed: Float = 1, delay: Double = 0) -> CAAnimation {
        let s = CASpringAnimation(keyPath: key)
        (s.mass, s.stiffness, s.damping, s.speed) = (mass, stiffness, damping, speed)
        s.fromValue = from
        s.duration = s.settlingDuration
        s.fillMode = .backwards
        if delay > 0 { s.beginTime = CACurrentMediaTime() + delay }
        return s
    }

    func move(_ layer: CALayer, _ key: String, to value: CGFloat, damping: CGFloat, speed: Float, delay: Double) {
        guard (layer.value(forKeyPath: key) as? CGFloat) != value else { return }
        let from = (layer.presentation() ?? layer).value(forKeyPath: key)
        layer.setValue(value, forKeyPath: key)
        layer.add(spring(key, from: from, mass: 2, stiffness: 300, damping: damping, speed: speed, delay: delay), forKey: key)
    }

    func focus(_ layer: CALayer, scale: CGFloat, blur: CGFloat, damping: CGFloat, speed: Float = 1, delay: Double = 0) {
        if !still { move(layer, "transform.scale.xy", to: scale, damping: damping, speed: speed, delay: 0) }
        move(layer, "filters.blur.inputRadius", to: blur, damping: 50, speed: 1, delay: delay)
        move(layer, "opacity", to: 1, damping: 50, speed: 1, delay: delay)
    }

    func blurAway(_ layer: CALayer) {
        if !still { move(layer, "transform.scale.xy", to: 0.75, damping: 50, speed: 1, delay: 0) }
        move(layer, "filters.blur.inputRadius", to: 14, damping: 50, speed: 1, delay: 0)
        move(layer, "opacity", to: 0, damping: 50, speed: 1, delay: 0)
    }

    /// Pulled left, then let go on a stiff spring (mass 3, stiffness 2200, damping 40, 1.4 times speed): a few quick swings.
    static func shake(at time: Double) -> Double {
        let t = max(0, time - 0.075) * 1.4, decay = 40.0 / 6, swing = (2200.0 / 3 - decay * decay).squareRoot()
        let released = 1 - exp(-decay * t) * (cos(swing * t) + decay / swing * sin(swing * t))
        return 26.7 * (released - bezier(time / 0.2, 0.25, 0.25, start: 0.1))
    }

    // MARK: Drawing

    func drawRings() {
        rings.sublayerTransform.m34 = -1 / 310
        // Sweeps of the tilt (x) and turn (y) in degrees; the first ring stays flat as the edge of the sphere.
        let sweeps: [(x: [Double], y: [Double], start: Double)] = [
            ([], [], 0), ([-22, -40, -71, -22], [-44, 17, -38, -7], 1.9), ([-22, -40, -80, -22], [-44, 40, -60, -7], 0), ([-22, -40, -71, -22], [-44, -10, -60, -7], 3.2),
        ]
        for sweep in sweeps {
            let ring = Self.circle(radius: 32, width: 5, color: CGColor(srgbRed: 0.44, green: 0.77, blue: 0.91, alpha: 1))
            ring.opacity = 0.62
            ring.compositingFilter = Self.filter("plusL")   // crossings glow
            for (axis, degrees, length) in [("x", sweep.x, 2.3), ("y", sweep.y, 2.7)] where !degrees.isEmpty {
                ring.setValue(degrees[1] * .pi / 180, forKeyPath: "transform.rotation.\(axis)")
                guard !still else { continue }
                let turn = CAKeyframeAnimation(keyPath: "transform.rotation.\(axis)")
                turn.values = degrees.map { $0 * .pi / 180 }
                turn.keyTimes = [0, 0.35, 0.68, 1]
                turn.timingFunctions = Array(repeating: CAMediaTimingFunction(controlPoints: 0.42, 0, 0.55, 1), count: 3)
                turn.duration = length
                turn.autoreverses = true
                turn.repeatCount = .infinity
                turn.timeOffset = sweep.start
                turn.isRemovedOnCompletion = false
                ring.add(turn, forKey: axis)
            }
            rings.addSublayer(ring)
        }
        blurred(rings, scale: 0.4, radius: 14)
    }

    func drawTick() {
        let green = CGColor(srgbRed: 0.19, green: 0.82, blue: 0.35, alpha: 1)
        let mark = tickMark, path = CGMutablePath()
        path.addLines(between: [CGPoint(x: -13, y: 1.5), CGPoint(x: -4, y: 12), CGPoint(x: 13, y: -13)])
        mark.path = path
        (mark.fillColor, mark.strokeColor, mark.lineWidth, mark.lineCap, mark.lineJoin) = (nil, green, 6, .round, .round)
        [Self.circle(radius: 32, width: 6, color: green), mark].forEach(tick.addSublayer)
        blurred(tick, scale: 0.5, radius: 12.5)
    }

    static func circle(radius: CGFloat, width: CGFloat, color: CGColor) -> CAShapeLayer {
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius), transform: nil)
        (ring.fillColor, ring.strokeColor, ring.lineWidth) = (nil, color, width)
        return ring
    }

    /// Starts small and out of focus.
    func blurred(_ layer: CALayer, scale: CGFloat, radius: CGFloat) {
        if let blur = Self.filter("gaussianBlur") { blur.setValue("blur", forKey: "name"); layer.filters = [blur] }
        layer.setValue(radius, forKeyPath: "filters.blur.inputRadius")
        if !still { layer.setValue(scale, forKeyPath: "transform.scale.xy") }
    }

    /// Core Animation's own filters, which the window server draws. shortcut: private class; without it things fade but don't blur.
    static func filter(_ type: String) -> NSObject? {
        let make = NSSelectorFromString("filterWithType:")
        guard let filters = NSClassFromString("CAFilter") as? NSObject.Type, filters.responds(to: make) else { return nil }
        return filters.perform(make, with: type)?.takeUnretainedValue() as? NSObject
    }

    /// An ease curve from (0,0) to (1,1) with control points (a,start) and (c,1).
    static func bezier(_ x: Double, _ a: Double, _ c: Double, start: Double = 0) -> Double {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        var low = 0.0, high = 1.0
        for _ in 0..<30 {
            let t = (low + high) / 2, u = 1 - t
            if 3 * u * u * t * a + 3 * u * t * t * c + t * t * t < x { low = t } else { high = t }
        }
        return 3 * (1 - low) * (1 - low) * low * start + 3 * (1 - low) * low * low + low * low * low
    }
}

extension CALayer {
    func sharpen(_ scale: CGFloat) { contentsScale = scale; sublayers?.forEach { $0.sharpen(scale) } }
}
