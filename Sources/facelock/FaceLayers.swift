import AppKit
import QuartzCore

/// Who looks at you while the Mac checks your face. Every head is the same circle, so any of them can become the rings.
enum UnlockFace: String, CaseIterable {
    // In the picker's order, five to a row.
    case smiley = "Smiley", man = "Man", woman = "Woman", boy = "Boy", girl = "Girl"
    case dog = "Dog", cat = "Cat", turtle = "Turtle", dragon = "Dragon", golem = "Golem"
    case knight = "Knight", warrior = "Warrior", soldier = "Soldier", ninja = "Ninja", astronaut = "Astronaut"
    case king = "King", queen = "Queen", wizard = "Wizard", robot = "Robot", alien = "Alien"

    /// Add-ons for the plain faces; the others have no room for them.
    enum Extra: String, CaseIterable {
        case glasses = "Glasses", beard = "Beard"

        var isOn: Bool {
            get { UserDefaults.standard.bool(forKey: "unlockFace\(rawValue)") }
            nonmutating set { UserDefaults.standard.set(newValue, forKey: "unlockFace\(rawValue)") }
        }
    }

    var takesExtras: Bool { [.smiley, .man, .woman, .boy, .girl].contains(self) }

    static var chosen: UnlockFace {
        get { UserDefaults.standard.string(forKey: "unlockFace").flatMap(UnlockFace.init) ?? .smiley }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "unlockFace") }
    }
}

/// One character, drawn in the rings' units: the head has radius 32 and y runs down.
final class FaceLayers {
    enum Mood: CGFloat { case flat = 0, calm = 1, happy = 1.6 }

    let layer = CALayer()
    private let kind: UnlockFace, color: CGColor, line: CGFloat, extras: Set<UnlockFace.Extra>
    private let features = CALayer(), eyes = CAShapeLayer(), mouth = CAShapeLayer(), tongue = CAShapeLayer(), visor = CAShapeLayer()
    private var parts: [(layer: CAShapeLayer, swing: CGFloat)] = []   // ears, antennae, plume

    init(_ kind: UnlockFace, color: CGColor = CGColor(srgbRed: 0.62, green: 0.88, blue: 0.98, alpha: 1), line: CGFloat = 4.2) {
        (self.kind, self.color, self.line) = (kind, color, line)
        extras = Set(kind.takesExtras ? UnlockFace.Extra.allCases.filter(\.isOn) : [])
        let head = CGMutablePath()   // stops at a helmet or hat with a star, or it would show through
        let top = kind == .soldier || kind == .wizard ? 0.4 : 0
        head.addArc(center: .zero, radius: 32, startAngle: -top, endAngle: .pi + top + (top == 0 ? .pi : 0), clockwise: false)
        if top == 0 { head.closeSubpath() }
        layer.addSublayer(stroke(CAShapeLayer(), head))
        layer.addSublayer(features)
        [eyes, mouth].forEach { features.addSublayer(stroke($0, nil)) }
        draw()
        if extras.contains(.glasses) { drawGlasses() }
        if extras.contains(.beard) { drawBeard() }
        set(.calm, animated: false)
    }

    // MARK: Moods and movements

    func set(_ mood: Mood, animated: Bool = true) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.2)
        mouth.path = mouthPath(mood.rawValue)
        tongue.opacity = mood == .happy ? 1 : 0
        if kind == .knight {   // the visor lifts only for you
            let lifted = mood == .happy
            visor.opacity = lifted ? 0 : 1
            visor.position.y = lifted ? -14 : 0
            for part in [eyes, mouth] { part.opacity = lifted ? 1 : 0 }
        }
        if kind == .ninja { ninjaEyes(smiling: mood == .happy) }   // all you can see of him
        CATransaction.commit()
    }

    /// A glance round and a blink.
    func hello() {
        play(features, "position.x", [0, -5, 5, 0].map { $0 * reach }, 0.55, after: 0.1)
        blink(after: 0.42)
        wiggle(9, 0.6, after: 0.05)
    }

    /// Two little hops, with everything that can wiggle wiggling.
    func cheer() {
        play(layer, "position.y", [0, -5, 0, -3, 0], 0.6, after: 0.12)
        blink(after: 0.5)
        wiggle(20, 0.8, after: 0.1)
    }

    /// The features slide across a face that barely moves, which reads as a head turning side to side: "no".
    func shakeHead() {
        let turn: [CGFloat] = [0, -9, 9, -7, 4, 0]
        play(features, "position.x", turn.map { $0 * reach }, 0.85, after: 0.1)
        play(layer, "position.x", turn.map { $0 / 4 }, 0.85, after: 0.1)
        wiggle(-10, 0.95, after: 0.14)   // they trail behind the turn
    }

    /// How far the features can slide before they run into hair, a beard or a helmet.
    private var reach: CGFloat { extras.contains(.beard) || [.warrior, .king, .wizard, .ninja].contains(kind) ? 0.45 : kind.takesExtras || kind == .queen ? 0.8 : 1 }

    private func blink(after delay: Double) { play(eyes, "transform.scale.y", [1, 0.22, 1], 0.2, after: delay) }

    private func wiggle(_ degrees: CGFloat, _ duration: Double, after delay: Double) {
        for part in parts {
            play(part.layer, "transform.rotation.z", [0, 1, -0.7, 0.4, 0].map { $0 * degrees * part.swing * .pi / 180 }, duration, after: delay)
        }
    }

    private func play(_ layer: CALayer, _ key: String, _ values: [CGFloat], _ duration: Double, after delay: Double) {
        let move = CAKeyframeAnimation(keyPath: key)
        move.values = values
        move.isAdditive = key.hasPrefix("position")   // from wherever the character has been put
        move.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: values.count - 1)
        move.duration = duration
        move.beginTime = CACurrentMediaTime() + delay
        layer.add(move, forKey: key)
    }

    // MARK: Drawing

    private func draw() {
        switch kind {
        case .smiley:
            roundEyes()
        case .man:
            roundEyes(y: -4)
            solid { p in   // short hair, swept to one side
                p.move(to: CGPoint(x: -34, y: -3))
                p.addCurve(to: CGPoint(x: -8, y: -39), control1: CGPoint(x: -38, y: -24), control2: CGPoint(x: -28, y: -38))
                p.addCurve(to: CGPoint(x: 34, y: -3), control1: CGPoint(x: 18, y: -46), control2: CGPoint(x: 40, y: -28))
                p.addCurve(to: CGPoint(x: 23, y: -17), control1: CGPoint(x: 30, y: -7), control2: CGPoint(x: 28, y: -14))
                p.addCurve(to: CGPoint(x: -16, y: -20), control1: CGPoint(x: 8, y: -15), control2: CGPoint(x: -6, y: -17))
                p.addCurve(to: CGPoint(x: -34, y: -3), control1: CGPoint(x: -25, y: -17), control2: CGPoint(x: -29, y: -10))
            }
        case .boy:
            roundEyes(y: -3)
            solid { p in   // a messy fringe and a tuft that won't lie down
                p.move(to: CGPoint(x: -33, y: -5))
                p.addCurve(to: CGPoint(x: -3, y: -38), control1: CGPoint(x: -36, y: -26), control2: CGPoint(x: -22, y: -37))
                p.addQuadCurve(to: CGPoint(x: 9, y: -47), control: CGPoint(x: 0, y: -46))
                p.addQuadCurve(to: CGPoint(x: 11, y: -37), control: CGPoint(x: 6, y: -42))
                p.addCurve(to: CGPoint(x: 33, y: -5), control1: CGPoint(x: 26, y: -33), control2: CGPoint(x: 36, y: -20))
                for point in [(24.0, -18.0), (18, -11), (10, -20), (3, -12), (-5, -20), (-13, -11), (-20, -19)] { p.addLine(to: CGPoint(x: point.0, y: point.1)) }
            }
        case .woman:
            roundEyes(y: -4)
            longHair()
        case .girl:
            roundEyes(y: -4)
            solid { p in   // parted in the middle
                p.move(to: CGPoint(x: -33.5, y: -4))
                p.addCurve(to: CGPoint(x: 0, y: -37), control1: CGPoint(x: -36, y: -24), control2: CGPoint(x: -20, y: -37))
                p.addCurve(to: CGPoint(x: 33.5, y: -4), control1: CGPoint(x: 20, y: -37), control2: CGPoint(x: 36, y: -24))
                p.addQuadCurve(to: CGPoint(x: 0, y: -27), control: CGPoint(x: 22, y: -15))
                p.addQuadCurve(to: CGPoint(x: -33.5, y: -4), control: CGPoint(x: -22, y: -15))
            }
            pair(at: CGPoint(x: 32, y: -15), solid: true) { p in   // bunches
                p.move(to: .zero)
                p.addCurve(to: CGPoint(x: 13, y: 27), control1: CGPoint(x: 16, y: -14), control2: CGPoint(x: 24, y: 12))
                p.addCurve(to: .zero, control1: CGPoint(x: 6, y: 20), control2: CGPoint(x: 2, y: 10))
            }
        case .queen:
            roundEyes(y: -2)
            longHair()
            crown()
        case .king:
            roundEyes(y: -5)
            drawBeard()
            crown()
        case .turtle:
            eyePair(x: 14, y: -5, width: 7.5) { p, c in p.move(to: c); p.addLine(to: c + (0, 0.1)) }
            part(at: .zero, swing: 0.12) { p in   // a wide shell behind his head
                p.move(to: CGPoint(x: -31, y: 13))
                p.addLine(to: CGPoint(x: -53, y: 13))
                p.addCurve(to: CGPoint(x: 0, y: -52), control1: CGPoint(x: -53, y: -26), control2: CGPoint(x: -30, y: -52))
                p.addCurve(to: CGPoint(x: 53, y: 13), control1: CGPoint(x: 30, y: -52), control2: CGPoint(x: 53, y: -26))
                p.addLine(to: CGPoint(x: 31, y: 13))
                for side in [-1.0, 1.0] {
                    p.addLines(between: [CGPoint(x: side * 11, y: -32), CGPoint(x: side * 18, y: -47)])
                    p.addLines(between: [CGPoint(x: side * 32, y: -9), CGPoint(x: side * 48, y: -14)])
                }
            }
            pair(at: CGPoint(x: 27, y: 24), swing: 1.2, solid: true) { p in   // flippers
                p.move(to: CGPoint(x: 0, y: -2))
                p.addCurve(to: CGPoint(x: 27, y: 14), control1: CGPoint(x: 12, y: -8), control2: CGPoint(x: 30, y: 0))
                p.addCurve(to: CGPoint(x: -4, y: 3), control1: CGPoint(x: 22, y: 21), control2: CGPoint(x: 6, y: 14))
            }
        case .dragon:
            roundEyes(y: -6)
            nose { p in for x in [-5.0, 5] { p.addEllipse(in: CGRect(x: x - 1.5, y: 4, width: 3, height: 3)) } }
            solid { p in   // spines
                for (x, y, h) in [(0.0, -33.0, 15.0), (-11, -31, 10), (11, -31, 10)] {
                    p.addLines(between: [CGPoint(x: x - 5, y: y + 1), CGPoint(x: x * 1.25, y: y - h), CGPoint(x: x + 5, y: y + 1)])
                    p.closeSubpath()
                }
            }
            pair(at: CGPoint(x: 23, y: -23), swing: 0.3) { p in   // horns, swept back
                p.move(to: CGPoint(x: -3, y: -3))
                p.addQuadCurve(to: CGPoint(x: 21, y: -20), control: CGPoint(x: 6, y: -17))
                p.addQuadCurve(to: CGPoint(x: 4, y: 5), control: CGPoint(x: 18, y: -4))
            }
            pair(at: CGPoint(x: 32, y: 1)) { p in   // frills
                p.addLines(between: [CGPoint(x: 0, y: -7), CGPoint(x: 16, y: -9), CGPoint(x: 11, y: 0), CGPoint(x: 14, y: 9), CGPoint(x: -2, y: 9)])
            }
            let flame = CGMutablePath()   // a small one, when he's pleased
            flame.move(to: CGPoint(x: -4, y: 24))
            for (x, y, cx, cy) in [(-12.0, 45.0, -15.0, 33.0), (-5, 41, -8, 45), (0, 57, -5, 50), (5, 41, 5, 50), (12, 45, 8, 45), (4, 24, 15, 33)] {
                flame.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
            }
            tongue.path = flame
            tongue.fillColor = CGColor(srgbRed: 1, green: 0.6, blue: 0.25, alpha: 1)
            layer.addSublayer(tongue)
        case .golem:
            eyePair(x: 11, y: -4) { p, c in p.addRect(CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4)) }
            eyes.fillColor = color
            solid { p in p.addRoundedRect(in: CGRect(x: -23, y: -17, width: 46, height: 7), cornerWidth: 2, cornerHeight: 2) }   // brow
            let cracks = CGMutablePath()
            cracks.addLines(between: [CGPoint(x: 14, y: -28), CGPoint(x: 10, y: -23), CGPoint(x: 16, y: -20)])
            cracks.addLines(between: [CGPoint(x: -31, y: 5), CGPoint(x: -23, y: 7), CGPoint(x: -24, y: 13), CGPoint(x: -18, y: 16)])
            cracks.addLines(between: [CGPoint(x: 29, y: 12), CGPoint(x: 23, y: 11), CGPoint(x: 21, y: 17)])
            let crack = stroke(CAShapeLayer(), cracks)
            crack.lineWidth = line * 0.6
            layer.addSublayer(crack)
            part(at: CGPoint(x: -3, y: -32), swing: 1.2) { p in   // something has taken root
                p.move(to: .zero)
                p.addQuadCurve(to: CGPoint(x: 1, y: -13), control: CGPoint(x: -2, y: -7))
                for side in [-1.0, 1.0] {
                    p.move(to: CGPoint(x: 1, y: -13))
                    p.addQuadCurve(to: CGPoint(x: 1 + side * 14, y: -19), control: CGPoint(x: 1 + side * 4, y: -23))
                    p.addQuadCurve(to: CGPoint(x: 1, y: -13), control: CGPoint(x: 1 + side * 11, y: -10))
                }
            }
        case .ninja:
            solid { p in   // a hood with one slit
                p.addEllipse(in: CGRect(x: -33, y: -33, width: 66, height: 66))
                p.addRoundedRect(in: CGRect(x: -24, y: -14, width: 48, height: 18), cornerWidth: 9, cornerHeight: 9)
            }
            for (tilt, length) in [(-0.35, 23.0), (0.25, 19)] {   // the ends of his headband
                part(at: CGPoint(x: 31, y: -10), swing: 1.2, solid: true) { p in
                    let turn = CGAffineTransform(rotationAngle: tilt)
                    p.move(to: CGPoint(x: -2, y: -2), transform: turn)
                    p.addQuadCurve(to: CGPoint(x: length, y: -5), control: CGPoint(x: length / 2, y: -7), transform: turn)
                    p.addLine(to: CGPoint(x: length - 3, y: 3), transform: turn)
                    p.addQuadCurve(to: CGPoint(x: -2, y: 3), control: CGPoint(x: length / 2, y: 0), transform: turn)
                }
            }
            eyes.removeFromSuperlayer()
            features.addSublayer(eyes)
            layer.addSublayer(features)
        case .astronaut:
            roundEyes(y: -5)
            solid { p in   // helmet
                p.addEllipse(in: CGRect(x: -44, y: -44, width: 88, height: 88))
                p.addEllipse(in: CGRect(x: -34, y: -34, width: 68, height: 68))
            }
            let glint = CGMutablePath()
            glint.addArc(center: .zero, radius: 24, startAngle: -2.75, endAngle: -2.1, clockwise: false)
            layer.addSublayer(stroke(CAShapeLayer(), glint))
            pair(at: CGPoint(x: 45, y: 0), swing: 0, solid: true) { p in
                p.addRoundedRect(in: CGRect(x: 0, y: -11, width: 8, height: 22), cornerWidth: 4, cornerHeight: 4)
            }
            part(at: CGPoint(x: 27, y: -35), swing: 1) { p in   // aerial
                p.move(to: .zero)
                p.addLine(to: CGPoint(x: 5, y: -10))
                p.addEllipse(in: CGRect(x: 2.5, y: -17, width: 7, height: 7))
            }
        case .wizard:
            roundEyes(y: -3)
            drawBeard(tip: 55)
            part(at: CGPoint(x: 0, y: -14), swing: 0.25, solid: true) { p in   // hat, bent at the tip
                p.move(to: CGPoint(x: -43, y: 1))
                p.addQuadCurve(to: CGPoint(x: -25, y: -7), control: CGPoint(x: -36, y: -5))
                p.addQuadCurve(to: CGPoint(x: 20, y: -42), control: CGPoint(x: -10, y: -42))
                p.addQuadCurve(to: CGPoint(x: 13, y: -31), control: CGPoint(x: 11, y: -38))
                p.addQuadCurve(to: CGPoint(x: 25, y: -7), control: CGPoint(x: 17, y: -18))
                p.addQuadCurve(to: CGPoint(x: 43, y: 1), control: CGPoint(x: 36, y: -5))
                p.addQuadCurve(to: CGPoint(x: -43, y: 1), control: CGPoint(x: 0, y: -9))
                p.closeSubpath()
                star(p, at: CGPoint(x: 1, y: -18), radius: 7)
            }
            parts.last?.layer.fillRule = .evenOdd
        case .soldier:
            roundEyes(y: 0)
            frown(y: -8)
            solid { p in   // steel helmet with a star
                p.move(to: CGPoint(x: -38, y: -11))
                p.addCurve(to: CGPoint(x: 0, y: -46), control1: CGPoint(x: -36, y: -34), control2: CGPoint(x: -22, y: -46))
                p.addCurve(to: CGPoint(x: 38, y: -11), control1: CGPoint(x: 22, y: -46), control2: CGPoint(x: 36, y: -34))
                p.addQuadCurve(to: CGPoint(x: -38, y: -11), control: CGPoint(x: 0, y: -21))
                p.closeSubpath()
                star(p, at: CGPoint(x: 0, y: -30), radius: 9)
            }
            let strap = CGMutablePath()
            for side in [-1.0, 1.0] {
                strap.move(to: CGPoint(x: side * 29, y: -8))
                strap.addQuadCurve(to: CGPoint(x: side * 13, y: 28), control: CGPoint(x: side * 25, y: 14))
            }
            let straps = stroke(CAShapeLayer(), strap)
            straps.lineWidth = line * 0.6
            layer.addSublayer(straps)
        case .warrior:
            roundEyes(y: -2)
            frown(y: -9.5)
            drawBeard()
            solid { p in   // helmet with a nose guard
                p.move(to: CGPoint(x: -34, y: -13))
                p.addCurve(to: CGPoint(x: 34, y: -13), control1: CGPoint(x: -32, y: -50), control2: CGPoint(x: 32, y: -50))
                p.addLines(between: [CGPoint(x: 34, y: -13), CGPoint(x: 4, y: -15), CGPoint(x: 2.5, y: 4), CGPoint(x: -2.5, y: 4), CGPoint(x: -4, y: -15), CGPoint(x: -34, y: -13)])
            }
            pair(at: CGPoint(x: 29, y: -24), swing: 0.2) { p in   // horns
                p.move(to: CGPoint(x: 0, y: -6))
                p.addQuadCurve(to: CGPoint(x: 11, y: -18), control: CGPoint(x: 13, y: -7))
                p.addQuadCurve(to: CGPoint(x: 3, y: 7), control: CGPoint(x: 25, y: 2))
            }
        case .dog:
            eyePair(x: 11, y: -7, width: 7.5) { p, c in p.move(to: c); p.addLine(to: c + (0, 0.1)) }
            nose { $0.addEllipse(in: CGRect(x: -5, y: 2, width: 10, height: 6.5)) }
            pair(at: CGPoint(x: 24, y: -21)) { p in   // floppy ears
                p.move(to: .zero)
                p.addCurve(to: CGPoint(x: 21, y: 25), control1: CGPoint(x: 12, y: -8), control2: CGPoint(x: 25, y: 6))
                p.addCurve(to: CGPoint(x: 8, y: 19), control1: CGPoint(x: 18, y: 36), control2: CGPoint(x: 9, y: 32))
            }
            let shape = CGMutablePath()
            shape.addRoundedRect(in: CGRect(x: -4.5, y: 14, width: 9, height: 12), cornerWidth: 4.5, cornerHeight: 4.5)
            tongue.path = shape
            tongue.fillColor = CGColor(srgbRed: 1, green: 0.5, blue: 0.58, alpha: 1)
            features.insertSublayer(tongue, below: mouth)
        case .cat:
            eyePair(x: 11.5, y: -6, width: 5.5) { p, c in p.move(to: c + (0, -3)); p.addLine(to: c + (0, 3)) }
            nose { $0.addLines(between: [CGPoint(x: -3.5, y: 4), CGPoint(x: 3.5, y: 4), CGPoint(x: 0, y: 7.5)]); $0.closeSubpath() }
            pair(at: CGPoint(x: 19, y: -25.5)) { p in   // pointed ears
                p.move(to: CGPoint(x: -10, y: -5))
                p.addQuadCurve(to: CGPoint(x: 7, y: -21), control: CGPoint(x: -1, y: -16))
                p.addQuadCurve(to: CGPoint(x: 8.5, y: 8), control: CGPoint(x: 12, y: -8))
            }
            pair(at: CGPoint(x: 22, y: 8), swing: 0.4) { p in   // whiskers
                for (from, to) in [(-1.0, -4.0), (5.0, 7.0)] { p.move(to: CGPoint(x: 0, y: from)); p.addLine(to: CGPoint(x: 22, y: to)) }
            }
        case .alien:
            for side in [-1.0, 1.0] {
                let turn = CGAffineTransform(translationX: side * 12.5, y: -3).rotated(by: side * 0.5)
                let shape = CGMutablePath()
                shape.addPath(eyes.path ?? CGMutablePath())
                shape.addEllipse(in: CGRect(x: -5, y: -9, width: 10, height: 18), transform: turn)
                eyes.path = shape
            }
            eyes.fillColor = color
            eyes.lineWidth = 0
            pair(at: CGPoint(x: 13, y: -29.5), swing: 1.3) { p in   // antennae
                p.move(to: .zero)
                p.addQuadCurve(to: CGPoint(x: 6.5, y: -10), control: CGPoint(x: 1, y: -7))
                p.addEllipse(in: CGRect(x: 4.5, y: -16.5, width: 7, height: 7))
            }
        case .knight:
            eyePair(x: 10.5, y: -3) { p, c in p.move(to: c + (0, -3)); p.addLine(to: c + (0, 3)) }
            let plate = CGMutablePath()
            plate.addLines(between: [CGPoint(x: -21, y: -13), CGPoint(x: -18, y: 9), CGPoint(x: 0, y: 26), CGPoint(x: 18, y: 9), CGPoint(x: 21, y: -13)])
            plate.addLines(between: [CGPoint(x: -11, y: -4), CGPoint(x: 11, y: -4)])   // the slit he sees through
            for (x, y) in [(-6.0, 6.0), (6, 6), (0, 6), (0, 14)] { plate.move(to: CGPoint(x: x, y: y)); plate.addLine(to: CGPoint(x: x, y: y + 0.1)) }
            features.addSublayer(stroke(visor, plate))
            let brow = CGMutablePath()
            brow.move(to: CGPoint(x: -29, y: -13.5))
            brow.addQuadCurve(to: CGPoint(x: 29, y: -13.5), control: CGPoint(x: 0, y: -19))
            layer.addSublayer(stroke(CAShapeLayer(), brow))
            part(at: CGPoint(x: -3, y: -32), swing: 0.7) { p in   // plume, swept back
                p.move(to: .zero)
                p.addCurve(to: CGPoint(x: 38, y: 7), control1: CGPoint(x: 0, y: -24), control2: CGPoint(x: 38, y: -22))
                p.addCurve(to: CGPoint(x: 13, y: 1.5), control1: CGPoint(x: 31, y: -4), control2: CGPoint(x: 20, y: -6))
            }
        case .robot:
            eyePair(x: 11, y: -6) { p, c in p.addRoundedRect(in: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6), cornerWidth: 1, cornerHeight: 1) }
            eyes.fillColor = color
            part(at: CGPoint(x: 0, y: -32), swing: 1.2) { p in   // aerial
                p.move(to: .zero)
                p.addLine(to: CGPoint(x: 0, y: -10))
                p.addEllipse(in: CGRect(x: -4, y: -18, width: 8, height: 8))
            }
            pair(at: CGPoint(x: 38, y: 0), swing: 0) { p in   // bolts
                p.move(to: CGPoint(x: 0, y: -7)); p.addLine(to: CGPoint(x: 0, y: 7))
            }
        }
    }

    private func mouthPath(_ smile: CGFloat) -> CGPath {
        let p = CGMutablePath()
        switch kind {
        case .dog, .cat:
            p.move(to: CGPoint(x: -10, y: 13))
            p.addQuadCurve(to: CGPoint(x: 0, y: 13), control: CGPoint(x: -5, y: 13 + 6 * smile))
            p.addQuadCurve(to: CGPoint(x: 10, y: 13), control: CGPoint(x: 5, y: 13 + 6 * smile))
        case .robot:
            p.addLines(between: [CGPoint(x: -10, y: 13 - smile), CGPoint(x: -7, y: 13 + 3 * smile), CGPoint(x: 7, y: 13 + 3 * smile), CGPoint(x: 10, y: 13 - smile)])
        default:
            let small = [.alien, .knight, .soldier, .warrior].contains(kind), low = [.alien, .soldier, .warrior, .queen, .dragon, .golem].contains(kind)
            let half = (small ? 4.5 : 7) + 3 * smile, y: CGFloat = (low ? 17 : kind == .smiley || kind == .knight ? 12 : 14.5) - 2 * smile
            p.move(to: CGPoint(x: -half, y: y))
            p.addQuadCurve(to: CGPoint(x: half, y: y), control: CGPoint(x: 0, y: y + 8 * smile))
        }
        return p
    }

    @discardableResult
    private func stroke(_ shape: CAShapeLayer, _ path: CGPath?) -> CAShapeLayer {
        shape.path = path
        (shape.fillColor, shape.strokeColor, shape.lineWidth, shape.lineCap, shape.lineJoin) = (nil, color, line, .round, .round)
        return shape
    }

    /// Both eyes in one layer centred on them, so squashing it is a blink.
    private func eyePair(x: CGFloat, y: CGFloat, width: CGFloat? = nil, _ eye: (CGMutablePath, CGPoint) -> Void) {
        let path = CGMutablePath()
        for side in [-x, x] { eye(path, CGPoint(x: side, y: 0)) }
        eyes.path = path
        eyes.position.y = y
        if let width { eyes.lineWidth = width }
    }

    private func roundEyes(y: CGFloat = -7.5) {
        eyePair(x: 10.5, y: y) { p, c in p.move(to: c + (0, -3)); p.addLine(to: c + (0, 3)) }
    }

    private func ninjaEyes(smiling: Bool) {
        let path = CGMutablePath()
        for x in [-10.5, 10.5] {
            path.move(to: CGPoint(x: x - 4, y: smiling ? 1.5 : 0))
            path.addQuadCurve(to: CGPoint(x: x + 4, y: smiling ? 1.5 : 0), control: CGPoint(x: x, y: smiling ? -5 : 0))
        }
        eyes.path = path
        eyes.position.y = -5
    }

    private func star(_ path: CGMutablePath, at centre: CGPoint, radius: CGFloat) {
        path.addLines(between: (0..<10).map { i in
            let r = i % 2 == 0 ? radius : radius * 0.42, angle = Double(i) * .pi / 5 - .pi / 2
            return centre + (r * cos(angle), r * sin(angle))
        })
        path.closeSubpath()
    }

    private func crown() {
        part(at: CGPoint(x: 0, y: -31), swing: 0.35) { p in
            p.addLines(between: [CGPoint(x: -17, y: 0), CGPoint(x: -21, y: -17), CGPoint(x: -9, y: -9), CGPoint(x: 0, y: -21),
                                 CGPoint(x: 9, y: -9), CGPoint(x: 21, y: -17), CGPoint(x: 17, y: 0)])
            p.closeSubpath()
        }
        parts.last?.layer.fillColor = CGColor(gray: 0, alpha: color.alpha)   // in front of the hair
    }

    private func frown(y: CGFloat) {
        let path = CGMutablePath()
        for side in [-1.0, 1.0] { path.addLines(between: [CGPoint(x: side * 16, y: y - 2), CGPoint(x: side * 6.5, y: y + 1.5)]) }
        let brows = stroke(CAShapeLayer(), path)
        brows.lineWidth = line * 0.75
        features.addSublayer(brows)
    }

    /// Two locks from a centre parting, each free to swing.
    private func longHair() {
        pair(at: CGPoint(x: 0, y: -36), swing: 0.22, solid: true) { p in
            p.move(to: CGPoint(x: -1, y: -2))
            p.addCurve(to: CGPoint(x: 40, y: 38), control1: CGPoint(x: 32, y: -6), control2: CGPoint(x: 42, y: 14))
            p.addQuadCurve(to: CGPoint(x: 43, y: 66), control: CGPoint(x: 38, y: 56))
            p.addQuadCurve(to: CGPoint(x: 26, y: 57), control: CGPoint(x: 33, y: 66))
            p.addCurve(to: CGPoint(x: 27, y: 20), control1: CGPoint(x: 33, y: 46), control2: CGPoint(x: 33, y: 30))
            p.addQuadCurve(to: CGPoint(x: -1, y: 8), control: CGPoint(x: 10, y: 17))
        }
    }

    private func drawGlasses() {
        let path = CGMutablePath(), y = eyes.position.y
        for side in [-1.0, 1.0] {
            path.addEllipse(in: CGRect(x: side * 12 - 9, y: y - 9, width: 18, height: 18))
            path.move(to: CGPoint(x: side * 21, y: y - 1))
            path.addLine(to: CGPoint(x: side * 30, y: y - 3))
        }
        path.move(to: CGPoint(x: -3, y: y - 1))
        path.addQuadCurve(to: CGPoint(x: 3, y: y - 1), control: CGPoint(x: 0, y: y - 3.5))
        let frame = stroke(CAShapeLayer(), path)
        frame.lineWidth = line * 0.7
        features.addSublayer(frame)
    }

    private func drawBeard(tip: CGFloat = 42) {
        let lips = mouthPath(1.6).boundingBoxOfPath.union(mouthPath(0).boundingBoxOfPath).insetBy(dx: -4, dy: -3.6)
        let beard = solid { p in
            p.move(to: CGPoint(x: -32.5, y: 1))
            p.addCurve(to: CGPoint(x: 0, y: tip), control1: CGPoint(x: -33, y: 26), control2: CGPoint(x: -18 + (tip - 42), y: 42))
            p.addCurve(to: CGPoint(x: 32.5, y: 1), control1: CGPoint(x: 18 - (tip - 42), y: 42), control2: CGPoint(x: 33, y: 26))
            p.addCurve(to: CGPoint(x: 0, y: lips.minY - 3), control1: CGPoint(x: 25, y: 13), control2: CGPoint(x: 12, y: lips.minY - 8))
            p.addCurve(to: CGPoint(x: -32.5, y: 1), control1: CGPoint(x: -12, y: lips.minY - 8), control2: CGPoint(x: -25, y: 13))
            p.closeSubpath()
            p.addRoundedRect(in: lips, cornerWidth: min(8, lips.height / 2), cornerHeight: min(8, lips.height / 2))
        }
        layer.insertSublayer(beard, below: features)
    }

    /// Hair, helmets and beards: filled shapes, with holes where paths overlap.
    @discardableResult
    private func solid(_ shape: (CGMutablePath) -> Void) -> CAShapeLayer {
        let path = CGMutablePath()
        shape(path)
        let solid = stroke(CAShapeLayer(), path)
        (solid.fillColor, solid.fillRule, solid.lineWidth) = (color, .evenOdd, 1)
        layer.addSublayer(solid)
        return solid
    }

    private func nose(_ shape: (CGMutablePath) -> Void) {
        let path = CGMutablePath()
        shape(path)
        let nose = stroke(CAShapeLayer(), path)
        (nose.fillColor, nose.lineWidth) = (color, 2)
        features.addSublayer(nose)
    }

    /// A part that wiggles about the point where it joins the head.
    private func part(at point: CGPoint, swing: CGFloat, mirrored: Bool = false, solid: Bool = false, _ shape: (CGMutablePath) -> Void) {
        let path = CGMutablePath()
        shape(path)
        var flip = CGAffineTransform(scaleX: mirrored ? -1 : 1, y: 1)
        let part = stroke(CAShapeLayer(), path.copy(using: &flip))
        if solid { (part.fillColor, part.lineWidth) = (color, 1) }
        part.position = CGPoint(x: mirrored ? -point.x : point.x, y: point.y)
        layer.addSublayer(part)
        parts.append((part, mirrored ? -swing : swing))
    }

    private func pair(at point: CGPoint, swing: CGFloat = 1, solid: Bool = false, _ shape: (CGMutablePath) -> Void) {
        part(at: point, swing: swing, solid: solid, shape)
        part(at: point, swing: swing, mirrored: true, solid: solid, shape)
    }
}

private func + (point: CGPoint, by: (CGFloat, CGFloat)) -> CGPoint { CGPoint(x: point.x + by.0, y: point.y + by.1) }
