// Draws Joy's icon: a disk gauge with a smile. Run: swift Tools/icon.swift <folder.iconset>
import AppKit

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform()
    t.scale(by: CGFloat(pixels) / 1024)
    t.concat()

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(white: 0.24, alpha: 1), ending: NSColor(white: 0.09, alpha: 1))!.draw(in: tile, angle: -90)

    let center = NSPoint(x: 512, y: 512)
    func arc(_ radius: CGFloat, _ from: CGFloat, _ to: CGFloat, _ width: CGFloat, _ color: NSColor, clockwise: Bool = false) {
        let path = NSBezierPath()
        path.appendArc(withCenter: center, radius: radius, startAngle: from, endAngle: to, clockwise: clockwise)
        path.lineWidth = width
        path.lineCapStyle = .round
        color.setStroke()
        path.stroke()
    }
    let green = NSColor(red: 0.30, green: 0.85, blue: 0.45, alpha: 1)
    arc(270, 0, 360, 62, NSColor(white: 1, alpha: 0.14))
    arc(270, 90, -160, 62, green, clockwise: true)
    arc(135, 205, 335, 42, .white)
    NSColor.white.setFill()
    for x in [430.0, 594.0] { NSBezierPath(ovalIn: NSRect(x: x - 31, y: 545, width: 62, height: 62)).fill() }
    return rep.representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: folder.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: folder.appending(path: "icon_\(size)x\(size)@2x.png"))
}
