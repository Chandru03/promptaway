// Draws the app icon: an office window left lit at dusk. Usage: swift scripts/make-icon.swift <output folder>
import AppKit
let out = URL(fileURLWithPath: CommandLine.arguments[1])
func color(_ hex: Int) -> NSColor { NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
func png(_ pixels: Int, inset: CGFloat, alpha: Bool = true, to file: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: alpha ? 4 : 3, hasAlpha: alpha, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let size = CGFloat(pixels), box = NSRect(x: 0, y: 0, width: size, height: size).insetBy(dx: size * inset, dy: size * inset)
    let shape = inset > 0 ? NSBezierPath(roundedRect: box, xRadius: box.width * 0.225, yRadius: box.width * 0.225) : NSBezierPath(rect: box)
    NSGradient(starting: color(0x4A5FA6), ending: color(0x232E5C))!.draw(in: shape, angle: -90)
    let area = box.insetBy(dx: box.width * 0.24, dy: box.width * 0.24), gap = area.width * 0.09, side = (area.width - gap) / 2
    for index in 0..<4 {
        let pane = NSRect(x: area.minX + CGFloat(index % 2) * (side + gap), y: area.minY + CGFloat(index / 2) * (side + gap), width: side, height: side)
        (index == 2 ? color(0x7487C9) : color(0xFFC247)).setFill()   // one dark pane: someone has gone home
        NSBezierPath(roundedRect: pane, xRadius: side * 0.22, yRadius: side * 0.22).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(file))
}
let set = out.appendingPathComponent("AppIcon.iconset")
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    png(base, inset: 0.098, to: "AppIcon.iconset/icon_\(base)x\(base).png")
    png(base * 2, inset: 0.098, to: "AppIcon.iconset/icon_\(base)x\(base)@2x.png")
}
png(512, inset: 0, to: "web-icon.png")
png(1024, inset: 0, alpha: false, to: "ios-icon.png")     // the App Store refuses icons with transparency
