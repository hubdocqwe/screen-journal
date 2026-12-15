import AppKit

let size = 1024
guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0
) else { fatalError("failed to create bitmap") }

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let rect = NSRect(x: 0, y: 0, width: CGFloat(size), height: CGFloat(size))
NSColor.clear.setFill()
rect.fill()

let inset: CGFloat = 100
let card = NSBezierPath(roundedRect: rect.insetBy(dx: inset, dy: inset), xRadius: 220, yRadius: 220)
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.16, green: 0.48, blue: 0.96, alpha: 1),
    NSColor(calibratedRed: 0.34, green: 0.20, blue: 0.84, alpha: 1)
])!
gradient.draw(in: card, angle: -55)

// Viewfinder corner brackets
NSColor.white.withAlphaComponent(0.96).setStroke()
let bracket = NSBezierPath()
bracket.lineWidth = 46
bracket.lineCapStyle = .round
bracket.lineJoinStyle = .round
let b = rect.insetBy(dx: 268, dy: 268)
let len: CGFloat = 112
bracket.move(to: NSPoint(x: b.minX, y: b.minY + len))
bracket.line(to: NSPoint(x: b.minX, y: b.minY))
bracket.line(to: NSPoint(x: b.minX + len, y: b.minY))
bracket.move(to: NSPoint(x: b.maxX - len, y: b.minY))
bracket.line(to: NSPoint(x: b.maxX, y: b.minY))
bracket.line(to: NSPoint(x: b.maxX, y: b.minY + len))
bracket.move(to: NSPoint(x: b.maxX, y: b.maxY - len))
bracket.line(to: NSPoint(x: b.maxX, y: b.maxY))
bracket.line(to: NSPoint(x: b.maxX - len, y: b.maxY))
bracket.move(to: NSPoint(x: b.minX + len, y: b.maxY))
bracket.line(to: NSPoint(x: b.minX, y: b.maxY))
bracket.line(to: NSPoint(x: b.minX, y: b.maxY - len))
bracket.stroke()

// Center lens
NSColor.white.withAlphaComponent(0.96).setFill()
NSBezierPath(ovalIn: NSRect(x: rect.midX - 66, y: rect.midY - 66, width: 132, height: 132)).fill()
NSColor(calibratedRed: 0.24, green: 0.36, blue: 0.92, alpha: 1).setFill()
NSBezierPath(ovalIn: NSRect(x: rect.midX - 28, y: rect.midY - 28, width: 56, height: 56)).fill()

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else { fatalError("failed to encode png") }
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
try png.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
