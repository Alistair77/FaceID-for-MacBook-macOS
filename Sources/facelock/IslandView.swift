import AppKit
import QuartzCore

/// The notch, widened like the Dynamic Island: a padlock on the left, turning rings or a tick on the right.
/// Timings are measured from the animations macOS ships; the brief is docs/UNLOCK-DESIGN.md. All artwork is drawn here.
/// Core Animation, so the motion stays smooth while the app is busy reading faces.
final class IslandView: NSView {
    enum State { case hidden, scanning, recognised, unlocked, failed }

    private let notch: CGFloat, side: CGFloat, still: Bool
    private let shape = CAShapeLayer(), cutout = CAShapeLayer(), lock = CALayer(), shackle = CAShapeLayer(), rings = CALayer(), tick = CALayer()
    private var isOpen = false
    private static let shoulder: CGFloat = 6

    static func size(notch: CGFloat, height: CGFloat) -> CGSize { CGSize(width: notch + 2 * (height + shoulder), height: height) }

    override var isFlipped: Bool { true }   // y runs down. AppKit resets the layer's own flip, so it must be set here

    /// `still` is Reduce Motion: only fades.
    init(notch: CGFloat, height: CGFloat, scale: CGFloat, still: Bool) {
        (self.notch, side, self.still) = (notch, height, still)
        super.init(frame: CGRect(origin: .zero, size: Self.size(notch: notch, height: height)))
        let root = CALayer()
        layer = root
        wantsLayer = true
        let symbols = CALayer()
        symbols.mask = cutout   // nothing shows outside the black while it opens and closes
        for layer in [shape, cutout] { layer.path = outline(open: still) }
        root.opacity = still ? 0 : 1
        [shape, symbols].forEach(root.addSublayer)

        // Each side is as wide as the notch is tall, so the symbols sit with even margins all round.
        let left = CGPoint(x: Self.shoulder + side / 2, y: side / 2), right = CGPoint(x: bounds.width - left.x, y: side / 2)
        for (layer, position, units) in [(lock, left, 67.0), (rings, right, 71.0), (tick, right, 71.0)] {
            layer.position = position
            layer.opacity = 0
            let fit = CALayer()   // draw in the measured units, then scale to 56% of the notch's height
            fit.transform = CATransform3DMakeScale(side * 0.56 / units, side * 0.56 / units, 1)
            fit.position = position
            layer.position = .zero
            fit.addSublayer(layer)
            symbols.addSublayer(fit)
        }
        drawLock()
        drawRings()
        drawTick()
        func sharpen(_ layer: CALayer) { layer.contentsScale = scale; layer.sublayers?.forEach(sharpen) }
        sharpen(root)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(_ state: State) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        setAccessibilityLabel(["Face Unlock", "Checking your face", "Face recognised", "Mac unlocked", "Face not recognised. Use Touch ID or your password"][
            [.hidden, .scanning, .recognised, .unlocked, .failed].firstIndex(of: state)!])

        let open = state != .hidden
        if open != isOpen {
            isOpen = open
            if still, let root = layer {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = root.presentation()?.opacity ?? root.opacity
                fade.duration = 0.25
                root.opacity = open ? 1 : 0
                root.add(fade, forKey: "opacity")
            } else {
                for layer in [shape, cutout] {
                    layer.add(spring("path", from: layer.presentation()?.path ?? layer.path, mass: 1, stiffness: 300, damping: open ? 28 : 35), forKey: "path")
                    layer.path = outline(open: open)
                }
            }
            if open { shackle.path = Self.shackle(lift: 0, swing: 0) }
            for key in still ? ["opacity"] : ["opacity", "transform.scale.xy"] {
                let ease = CABasicAnimation(keyPath: key)
                ease.fromValue = lock.presentation()?.value(forKeyPath: key) ?? lock.value(forKeyPath: key)
                ease.duration = open ? 0.25 : 0.15
                lock.setValue(key == "opacity" ? (open ? 1 : 0) : (open ? 1 : 0.75), forKeyPath: key)
                lock.add(ease, forKey: key)
            }
        }
        state == .scanning ? focus(rings, scale: 1, blur: 1.9, damping: 30, speed: 1.2, delay: 0.07) : blurAway(rings)
        state == .recognised || state == .unlocked ? focus(tick, scale: 0.87, blur: 0, damping: 50) : blurAway(tick)
        if state == .unlocked { openLock() }
        if state == .failed, !still { shake() }
    }

    // MARK: Motion

    private func spring(_ key: String, from: Any?, mass: CGFloat, stiffness: CGFloat, damping: CGFloat, speed: Float = 1, delay: Double = 0) -> CAAnimation {
        let s = CASpringAnimation(keyPath: key)
        (s.mass, s.stiffness, s.damping, s.speed) = (mass, stiffness, damping, speed)
        s.fromValue = from
        s.duration = s.settlingDuration
        s.fillMode = .backwards
        if delay > 0 { s.beginTime = CACurrentMediaTime() + delay }
        return s
    }

    private func move(_ layer: CALayer, _ key: String, to value: CGFloat, damping: CGFloat, speed: Float, delay: Double) {
        guard (layer.value(forKeyPath: key) as? CGFloat) != value else { return }
        let from = (layer.presentation() ?? layer).value(forKeyPath: key)
        layer.setValue(value, forKeyPath: key)
        layer.add(spring(key, from: from, mass: 2, stiffness: 300, damping: damping, speed: speed, delay: delay), forKey: key)
    }

    private func focus(_ layer: CALayer, scale: CGFloat, blur: CGFloat, damping: CGFloat, speed: Float = 1, delay: Double = 0) {
        if !still { move(layer, "transform.scale.xy", to: scale, damping: damping, speed: speed, delay: 0) }
        move(layer, "filters.blur.inputRadius", to: blur, damping: 50, speed: 1, delay: delay)
        move(layer, "opacity", to: 1, damping: 50, speed: 1, delay: delay)
    }

    private func blurAway(_ layer: CALayer) {
        if !still { move(layer, "transform.scale.xy", to: 0.75, damping: 50, speed: 1, delay: 0) }
        move(layer, "filters.blur.inputRadius", to: 14, damping: 50, speed: 1, delay: 0)
        move(layer, "opacity", to: 0, damping: 50, speed: 1, delay: 0)
    }

    private func openLock() {
        let end = Self.shackle(lift: 1, swing: 1)
        if !still {
            let opening = CAKeyframeAnimation(keyPath: "path")
            opening.duration = 0.27
            opening.values = (0...32).map { Self.shackle(at: 0.27 * Double($0) / 32) }
            shackle.add(opening, forKey: "path")
        }
        shackle.path = end
    }

    private func shake() {
        let swing = CAKeyframeAnimation(keyPath: "position.x")
        swing.duration = 0.9
        swing.values = (0...90).map { Self.shake(at: Double($0) / 100) }
        lock.add(swing, forKey: "shake")
    }

    // MARK: Drawing

    private func outline(open: Bool) -> CGPath {
        let half = notch / 2 + (open ? side : 0), mid = bounds.midX, r = Self.shoulder * (open ? 1 : 0.01), corner = side * (open ? 0.42 : 0.28)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: mid - half - r, y: 0))
        p.addQuadCurve(to: CGPoint(x: mid - half, y: r), control: CGPoint(x: mid - half, y: 0))
        p.addLine(to: CGPoint(x: mid - half, y: side - corner))
        p.addQuadCurve(to: CGPoint(x: mid - half + corner, y: side), control: CGPoint(x: mid - half, y: side))
        p.addLine(to: CGPoint(x: mid + half - corner, y: side))
        p.addQuadCurve(to: CGPoint(x: mid + half, y: side - corner), control: CGPoint(x: mid + half, y: side))
        p.addLine(to: CGPoint(x: mid + half, y: r))
        p.addQuadCurve(to: CGPoint(x: mid + half + r, y: 0), control: CGPoint(x: mid + half, y: 0))
        p.closeSubpath()
        return p
    }

    private func drawLock() {
        let body = CAShapeLayer()
        body.path = CGPath(roundedRect: CGRect(x: -23, y: -6.5, width: 46, height: 40), cornerWidth: 9, cornerHeight: 9, transform: nil)
        body.fillColor = .white
        shackle.path = Self.shackle(lift: 0, swing: 0)
        shackle.fillColor = nil
        shackle.strokeColor = .white
        shackle.lineWidth = 6.2
        shackle.lineCap = .round
        [shackle, body].forEach(lock.addSublayer)
        if !still { lock.setValue(0.75, forKeyPath: "transform.scale.xy") }
    }

    private func drawRings() {
        rings.sublayerTransform.m34 = -1 / 310
        // Sweeps of the tilt (x) and turn (y) in degrees; the first ring stays flat as the edge of the sphere.
        let sweeps: [(x: [Double], y: [Double], start: Double)] = [
            ([], [], 0), ([-22, -40, -71, -22], [-44, 17, -38, -7], 1.9), ([-22, -40, -80, -22], [-44, 40, -60, -7], 0), ([-22, -40, -71, -22], [-44, -10, -60, -7], 3.2),
        ]
        for sweep in sweeps {
            let ring = circle(radius: 32, width: 5, color: CGColor(srgbRed: 0.44, green: 0.77, blue: 0.91, alpha: 1))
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

    private func drawTick() {
        let green = CGColor(srgbRed: 0.19, green: 0.82, blue: 0.35, alpha: 1)
        let mark = CAShapeLayer(), path = CGMutablePath()
        path.addLines(between: [CGPoint(x: -13, y: 1.5), CGPoint(x: -4, y: 12), CGPoint(x: 13, y: -13)])
        mark.path = path
        (mark.fillColor, mark.strokeColor, mark.lineWidth, mark.lineCap, mark.lineJoin) = (nil, green, 6, .round, .round)
        [circle(radius: 32, width: 6, color: green), mark].forEach(tick.addSublayer)
        blurred(tick, scale: 0.5, radius: 12.5)
    }

    private func circle(radius: CGFloat, width: CGFloat, color: CGColor) -> CAShapeLayer {
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: -radius, y: -radius, width: 2 * radius, height: 2 * radius), transform: nil)
        (ring.fillColor, ring.strokeColor, ring.lineWidth) = (nil, color, width)
        return ring
    }

    /// Starts small and out of focus.
    private func blurred(_ layer: CALayer, scale: CGFloat, radius: CGFloat) {
        if let blur = Self.filter("gaussianBlur") { blur.setValue("blur", forKey: "name"); layer.filters = [blur] }
        layer.setValue(radius, forKeyPath: "filters.blur.inputRadius")
        if !still { layer.setValue(scale, forKeyPath: "transform.scale.xy") }
    }

    /// Core Animation's own filters, which the window server draws. shortcut: private class; without it things fade but don't blur.
    private static func filter(_ type: String) -> NSObject? {
        let make = NSSelectorFromString("filterWithType:")
        guard let filters = NSClassFromString("CAFilter") as? NSObject.Type, filters.responds(to: make) else { return nil }
        return filters.perform(make, with: type)?.takeUnretainedValue() as? NSObject
    }

    // MARK: The padlock's shackle

    /// Lifts clear of the body, then swings over its right leg. Within 2.5% of Apple's padlock at every 1/60 s.
    static func opening(at time: Double) -> (lift: Double, swing: Double) {
        (bezier(time / 0.15, 0.2, 0.3), bezier((time - 0.05) / 0.21, 0.7, 0.4))
    }

    /// Pulled left, then let go on a stiff spring (mass 3, stiffness 2200, damping 40, 1.4 times speed): a few quick swings.
    static func shake(at time: Double) -> Double {
        let t = max(0, time - 0.075) * 1.4, decay = 40.0 / 6, swing = (2200.0 / 3 - decay * decay).squareRoot()
        let released = 1 - exp(-decay * t) * (cos(swing * t) + decay / swing * sin(swing * t))
        return 26.7 * (released - bezier(time / 0.2, 0.25, 0.25, start: 0.1))
    }

    private static func shackle(at time: Double) -> CGPath { let o = opening(at: time); return shackle(lift: o.lift, swing: o.swing) }

    private static func shackle(lift: Double, swing: Double) -> CGPath {
        let up = -9 * lift, far = -15 + 60 * swing, mid = (15 + far) / 2, bend = (15 - far) / 2 * 0.39
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 15, y: 5.5 + up))
        p.addLine(to: CGPoint(x: 15, y: -13.3 + up))
        p.addCurve(to: CGPoint(x: mid, y: -30.4 + up), control1: CGPoint(x: 15, y: -26.5 + up), control2: CGPoint(x: mid + bend, y: -30.4 + up))
        p.addCurve(to: CGPoint(x: far, y: -13.3 + up), control1: CGPoint(x: mid - bend, y: -30.4 + up), control2: CGPoint(x: far, y: -26.5 + up))
        p.addLine(to: CGPoint(x: far, y: -3.5 + up))
        return p
    }

    /// An ease curve from (0,0) to (1,1) with control points (a,start) and (c,1).
    private static func bezier(_ x: Double, _ a: Double, _ c: Double, start: Double = 0) -> Double {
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
