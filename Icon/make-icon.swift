// Draws FaceLock's app icon: scan-corner brackets around a minimal face whose nose is a keyhole.
// Usage: swift Icon/make-icon.swift Icon/AppIcon.png   (1024×1024)
import AppKit

let size: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// macOS icon grid: 824×824 body centred on the 1024 canvas, leaving room for the shadow.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

ctx.saveGState()
let shadow = NSShadow()
shadow.shadowColor = color(0x000000, 0.35)
shadow.shadowBlurRadius = 28
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.set()
color(0x15181E).setFill()
shape.fill()
ctx.restoreGState()

// Graphite gradient, lighter at the top like Apple's dark icons.
NSGradient(colors: [color(0x353A45), color(0x1B1E25), color(0x0E1014)], atLocations: [0, 0.55, 1],
           colorSpace: .sRGB)!.draw(in: shape, angle: -90)
// Hairline highlight on the top edge.
ctx.saveGState()
shape.addClip()
color(0xFFFFFF, 0.10).setStroke()
let rim = NSBezierPath(roundedRect: body.insetBy(dx: 2, dy: 2), xRadius: 183, yRadius: 183)
rim.lineWidth = 4
rim.stroke()
ctx.restoreGState()

// Scan-corner brackets.
let frame = NSRect(x: 292, y: 292, width: 440, height: 440)
let arm: CGFloat = 112, radius: CGFloat = 70
let brackets = NSBezierPath()
for (cx, cy, sx, sy) in [(frame.minX, frame.maxY, 1.0, -1.0), (frame.maxX, frame.maxY, -1.0, -1.0),
                         (frame.minX, frame.minY, 1.0, 1.0), (frame.maxX, frame.minY, -1.0, 1.0)] {
    let sx = CGFloat(sx), sy = CGFloat(sy)
    brackets.move(to: NSPoint(x: cx, y: cy + sy * arm))
    brackets.line(to: NSPoint(x: cx, y: cy + sy * radius))
    brackets.curve(to: NSPoint(x: cx + sx * radius, y: cy), controlPoint1: NSPoint(x: cx, y: cy + sy * radius * 0.45),
                   controlPoint2: NSPoint(x: cx + sx * radius * 0.45, y: cy))
    brackets.line(to: NSPoint(x: cx + sx * arm, y: cy))
}
brackets.lineWidth = 40
brackets.lineCapStyle = .round
brackets.lineJoinStyle = .round
color(0xF4F6FA).setStroke()
brackets.stroke()

// Face in mint green: two eyes, a keyhole nose, a smile.
let face = NSBezierPath()
for x in [frame.midX - 92, frame.midX + 92] {
    face.append(NSBezierPath(roundedRect: NSRect(x: x - 20, y: frame.midY + 36, width: 40, height: 84), xRadius: 20, yRadius: 20))
}
let keyCentre = NSPoint(x: frame.midX, y: frame.midY + 22)
face.append(NSBezierPath(ovalIn: NSRect(x: keyCentre.x - 30, y: keyCentre.y - 30, width: 60, height: 60)))
let stem = NSBezierPath()
// Counter-clockwise like the oval, so the overlap adds up instead of cancelling (non-zero winding).
stem.move(to: NSPoint(x: keyCentre.x - 14, y: keyCentre.y - 10))
stem.line(to: NSPoint(x: keyCentre.x - 24, y: keyCentre.y - 78))
stem.line(to: NSPoint(x: keyCentre.x + 24, y: keyCentre.y - 78))
stem.line(to: NSPoint(x: keyCentre.x + 14, y: keyCentre.y - 10))
stem.close()
face.append(stem)

ctx.saveGState()
face.addClip()
NSGradient(colors: [color(0x5CF2B0), color(0x18C281)])!.draw(in: frame, angle: -90)
ctx.restoreGState()

let smile = NSBezierPath()
smile.move(to: NSPoint(x: frame.midX - 112, y: frame.midY - 96))
smile.curve(to: NSPoint(x: frame.midX + 112, y: frame.midY - 96),
            controlPoint1: NSPoint(x: frame.midX - 60, y: frame.midY - 166),
            controlPoint2: NSPoint(x: frame.midX + 60, y: frame.midY - 166))
smile.lineWidth = 38
smile.lineCapStyle = .round
color(0x2FD996).setStroke()
smile.stroke()

NSGraphicsContext.current = nil
let out = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
