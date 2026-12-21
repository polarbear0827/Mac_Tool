// Renders the app icon (Terroir: olive block, brass arch) to a 1024px PNG.
// Usage: swift scripts/make-icon.swift out.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments[1]
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func hex(_ v: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
}
// macOS icon grid: 824pt body, ~185pt corner radius.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
hex(0x445243).setFill()
NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185).fill()

// Brass arch (Terroir's signature shape): rounded top, square base.
let archW: CGFloat = 360, archH: CGFloat = 430
let archX = (size - archW) / 2, archY: CGFloat = 300
let arch = NSBezierPath()
arch.move(to: NSPoint(x: archX, y: archY))
arch.line(to: NSPoint(x: archX, y: archY + archH - archW / 2))
arch.appendArc(withCenter: NSPoint(x: size / 2, y: archY + archH - archW / 2), radius: archW / 2, startAngle: 180, endAngle: 0, clockwise: true)
arch.line(to: NSPoint(x: archX + archW, y: archY))
arch.close()
hex(0xcdb08f).setFill()
arch.fill()

// Gauge needle inside the arch, in the olive of the block.
let center = NSPoint(x: size / 2, y: archY + 120)
let needle = NSBezierPath()
needle.lineWidth = 28
needle.lineCapStyle = .round
needle.move(to: center)
needle.line(to: NSPoint(x: center.x + 105, y: center.y + 165))
hex(0x445243).setStroke()
needle.stroke()
hex(0x445243).setFill()
NSBezierPath(ovalIn: NSRect(x: center.x - 30, y: center.y - 30, width: 60, height: 60)).fill()

// Thin horizon line.
hex(0xf3eee4).withAlphaComponent(0.55).setFill()
NSRect(x: 230, y: 270, width: 564, height: 6).fill()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
