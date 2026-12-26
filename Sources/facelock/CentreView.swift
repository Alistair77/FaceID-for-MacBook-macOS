import AppKit
import QuartzCore

/// The large styles, in the middle of the screen: a character looks at you, its head becomes the turning rings, the
/// rings become a tick, and the character pops back as the desktop appears.
/// The rest of the screen stays bright because it helps light your face.
final class CentreView: UnlockView {
    private static let disc: CGFloat = 224, symbol: CGFloat = 124

    private let orb = CALayer(), face = CALayer(), ripple: CAShapeLayer, character: FaceLayers
    private var isOpen = false

    override var linger: Double { 1.1 }

    /// `soft` swaps the disc for a shadow that fades into the wallpaper.
    init(_ kind: UnlockFace, soft: Bool, scale: CGFloat, still: Bool) {
        character = FaceLayers(kind)
        ripple = Self.circle(radius: 32, width: 2.5, color: CGColor(srgbRed: 0.19, green: 0.82, blue: 0.35, alpha: 1))
        let side = soft ? 460 : Self.disc + 88   // room for the shadow and the spring
        super.init(size: CGSize(width: side, height: side), still: still)
        let fit = CALayer()   // the rings are 69 units across
        fit.transform = CATransform3DMakeScale(Self.symbol / 69, Self.symbol / 69, 1)
        orb.position = CGPoint(x: bounds.midX, y: bounds.midY)
        orb.opacity = 0
        if !still { orb.setValue(0.4, forKeyPath: "transform.scale.xy") }
        [soft ? Self.shadow(side) : Self.solid(), fit].forEach(orb.addSublayer)
        root.addSublayer(orb)
        face.addSublayer(character.layer)
        blurred(face, scale: 0.6, radius: 12)
        drawRings()
        drawTick()
        for layer in [ripple, face, rings, tick] {
            layer.opacity = 0
            fit.addSublayer(layer)
        }
        root.sharpen(scale * 2)   // drawn small, shown about twice the size
    }

    required init?(coder: NSCoder) { fatalError() }

    override func change(to state: State) {
        if isOpen != (state != .hidden) {
            isOpen.toggle()
            // Everything arrives and leaves as one object.
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = orb.presentation()?.opacity ?? orb.opacity
            fade.duration = isOpen ? 0.15 : 0.22
            fade.fillMode = .backwards
            orb.opacity = isOpen ? 1 : 0
            orb.add(fade, forKey: "opacity")
            if !still {
                let key = "transform.scale.xy", from = (orb.presentation() ?? orb).value(forKeyPath: key)
                orb.setValue(isOpen ? 1 : 0.6, forKeyPath: key)
                orb.add(spring(key, from: from, mass: 1, stiffness: 300, damping: isOpen ? 25 : 35), forKey: key)
            }
        }
        switch state {
        case .hidden: break
        case .scanning:
            character.set(.calm, animated: false)
            focus(face, scale: 1, blur: 0, damping: 30, speed: 1.2)
            [rings, tick].forEach(blurAway)
            if !still { character.hello() }
            // It looks at you, then its head becomes the rings.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                guard let self, self.state == .scanning else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                if !still { rings.setValue(0.94, forKeyPath: "transform.scale.xy") }
                rings.setValue(5, forKeyPath: "filters.blur.inputRadius")
                focus(rings, scale: 1, blur: 1.3, damping: 40)
                move(face, "filters.blur.inputRadius", to: 7, damping: 50, speed: 1, delay: 0)
                move(face, "opacity", to: 0, damping: 50, speed: 1, delay: 0)
                CATransaction.commit()
            }
        case .recognised:
            [face, rings].forEach(blurAway)
            focus(tick, scale: 0.98, blur: 0, damping: 50)
            if !still { drawOn() }
        case .unlocked:
            character.set(.happy, animated: false)
            [rings, tick].forEach(blurAway)
            focus(face, scale: 1, blur: 0, damping: 26, speed: 1.6)
            if !still { character.cheer() }
        case .failed:
            character.set(.flat, animated: false)
            [rings, tick].forEach(blurAway)
            focus(face, scale: 1, blur: 0, damping: 50, speed: 1.4)
            if !still { character.shakeHead() }
        }
    }

    /// The tick writes itself, and a ripple runs out from it.
    private func drawOn() {
        let write = CABasicAnimation(keyPath: "strokeEnd")
        write.fromValue = 0
        write.duration = 0.32
        write.beginTime = CACurrentMediaTime() + 0.1
        write.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        write.fillMode = .backwards
        tickMark.add(write, forKey: "write")
        for (key, from, to) in [("transform.scale.xy", 1.0, 1.75), ("opacity", 0.8, 0.0)] {
            let spread = CABasicAnimation(keyPath: key)
            (spread.fromValue, spread.toValue) = (from, to)
            spread.duration = 0.6
            spread.beginTime = CACurrentMediaTime() + 0.16
            spread.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ripple.add(spread, forKey: key)
        }
    }

    private static func solid() -> CALayer {
        let shape = CAShapeLayer()
        shape.path = CGPath(ellipseIn: CGRect(x: -disc / 2, y: -disc / 2, width: disc, height: disc), transform: nil)
        (shape.shadowPath, shape.shadowOpacity, shape.shadowRadius, shape.shadowOffset) = (shape.path, 0.3, 16, CGSize(width: 0, height: 6))
        return shape
    }

    private static func shadow(_ side: CGFloat) -> CALayer {
        let shade = CAGradientLayer()
        shade.type = .radial
        shade.frame = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
        (shade.startPoint, shade.endPoint) = (CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1))
        shade.colors = [0.68, 0.62, 0.34, 0.09, 0].map { CGColor(gray: 0, alpha: $0) }
        shade.locations = [0, 0.34, 0.62, 0.84, 1]
        return shade
    }
}
