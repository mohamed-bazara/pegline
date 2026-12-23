// Draws the Pegline app icon: one wooden clothes peg holding a sheet of paper
// on a line, over deep green.
// Usage: swift scripts/make-pegline-icon.swift out.png
import AppKit

let out = CommandLine.arguments.dropFirst().first ?? "icon.png"
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024,
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

/// Draws with a shadow under it, and leaves the state as it was.
func shadowed(_ alpha: CGFloat, blur: CGFloat, y: CGFloat, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let s = NSShadow()
    s.shadowColor = color(0x03201A, alpha)
    s.shadowBlurRadius = blur
    s.shadowOffset = NSSize(width: 0, height: y)
    s.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

// Body, on the macOS icon grid: 824pt square, 100pt margin.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
shadowed(0.35, blur: 26, y: -12) { color(0x0F5B4B).setFill(); shape.fill() }
ctx.saveGState()
shape.addClip()
NSGradient(starting: color(0x1F8A70), ending: color(0x0B4038))!.draw(in: body, angle: -90)

// The sheet, tilted a little, hanging from the peg.
ctx.saveGState()
ctx.translateBy(x: 512, y: 600)
ctx.rotate(by: -4 * .pi / 180)
let sheet = NSRect(x: -235, y: -400, width: 470, height: 430)
let sheetPath = NSBezierPath(roundedRect: sheet, xRadius: 34, yRadius: 34)
shadowed(0.45, blur: 40, y: -18) { color(0xFFF8EA).setFill(); sheetPath.fill() }
for (i, width) in [CGFloat(330), 270, 170].enumerated() {
    color(i == 0 ? 0x1F8A70 : 0xD9CDB6).setFill()
    NSBezierPath(roundedRect: NSRect(x: -165, y: -190 - CGFloat(i) * 72, width: width, height: 30),
                 xRadius: 15, yRadius: 15).fill()
}
ctx.restoreGState()

// The line, straight across, behind the peg.
shadowed(0.4, blur: 8, y: -6) {
    color(0xF3E3C3).setFill()
    NSRect(x: 60, y: 640, width: 904, height: 16).fill()
}

// The peg: two wooden legs that part towards the top, and a steel spring.
ctx.saveGState()
ctx.translateBy(x: 512, y: 648)
for side in [CGFloat(-1), 1] {
    let leg = NSBezierPath()
    leg.move(to: NSPoint(x: side * 3, y: -150))
    leg.line(to: NSPoint(x: side * 50, y: -138))
    leg.line(to: NSPoint(x: side * 74, y: 60))
    leg.line(to: NSPoint(x: side * 88, y: 186))
    leg.line(to: NSPoint(x: side * 34, y: 196))
    leg.line(to: NSPoint(x: side * 3, y: 40))
    leg.close()
    leg.lineJoinStyle = .round
    leg.lineWidth = 14
    let wood = side < 0 ? color(0xF2B661) : color(0xDD9440)
    shadowed(0.45, blur: 16, y: -8) { wood.setFill(); wood.setStroke(); leg.fill(); leg.stroke() }
}
shadowed(0.4, blur: 8, y: -4) {
    color(0xE9EDF0).setFill()
    NSBezierPath(roundedRect: NSRect(x: -88, y: 14, width: 176, height: 24), xRadius: 12, yRadius: 12).fill()
    NSBezierPath(roundedRect: NSRect(x: -84, y: -20, width: 168, height: 24), xRadius: 12, yRadius: 12).fill()
}
ctx.restoreGState()

// Top-lit rim.
color(0xFFFFFF, 0.22).setStroke()
shape.lineWidth = 5
shape.stroke()
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
