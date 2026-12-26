import AppKit
import QuartzCore

/// The notch, widened like the Dynamic Island: a padlock on the left, turning rings or a tick on the right.
/// Timings are measured from the animations macOS ships; the brief is docs/UNLOCK-DESIGN.md. All artwork is drawn here.
final class IslandView: UnlockView {
    private let notch: CGFloat, side: CGFloat
    private let shape = CAShapeLayer(), cutout = CAShapeLayer(), lock = CALayer(), shackle = CAShapeLayer()
    private var isOpen = false
    private static let shoulder: CGFloat = 6

    static func size(notch: CGFloat, height: CGFloat) -> CGSize { CGSize(width: notch + 2 * (height + shoulder), height: height) }

    init(notch: CGFloat, height: CGFloat, scale: CGFloat, still: Bool) {
        (self.notch, side) = (notch, height)
        super.init(size: Self.size(notch: notch, height: height), still: still)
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
        root.sharpen(scale)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func change(to state: State) {
        let open = state != .hidden
        if open != isOpen {
            isOpen = open
            if still {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = root.presentation()?.opacity ?? root.opacity
                fade.duration = 0.25
                fade.fillMode = .backwards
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
                ease.fillMode = .backwards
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

    private func openLock() {
        let end = Self.shackle(lift: 1, swing: 1)
        if !still {
            let opening = CAKeyframeAnimation(keyPath: "path")
            opening.duration = 0.27
            opening.fillMode = .backwards   // or the open padlock flashes for a frame first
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

    // MARK: The padlock's shackle

    /// Lifts clear of the body, then swings over its right leg. Within 2.5% of Apple's padlock at every 1/60 s.
    static func opening(at time: Double) -> (lift: Double, swing: Double) {
        (bezier(time / 0.15, 0.2, 0.3), bezier((time - 0.05) / 0.21, 0.7, 0.4))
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

}
