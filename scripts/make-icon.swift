import AppKit

// Original vector artwork, rasterized at each macOS icon size.
let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let context = NSGraphicsContext.current!.cgContext
        context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        let background = NSBezierPath(roundedRect: NSRect(x: 64, y: 64, width: 896, height: 896), xRadius: 200, yRadius: 200)
        NSGradient(starting: NSColor(calibratedRed: 0.15, green: 0.5, blue: 0.98, alpha: 1),
                   ending: NSColor(calibratedRed: 0.12, green: 0.22, blue: 0.65, alpha: 1))!.draw(in: background, angle: -60)
        NSColor.white.setStroke()
        let frame = NSBezierPath()
        frame.lineWidth = 48
        frame.lineCapStyle = .round
        frame.lineJoinStyle = .round
        for (x, y, dx, dy) in [(280.0, 280.0, 1.0, 1.0), (744, 280, -1, 1), (280, 744, 1, -1), (744, 744, -1, -1)] {
            frame.move(to: NSPoint(x: x, y: y + dy * 130))
            frame.line(to: NSPoint(x: x, y: y))
            frame.line(to: NSPoint(x: x + dx * 130, y: y))
        }
        frame.stroke()
        let arrow = NSBezierPath()
        arrow.lineWidth = 44
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        arrow.move(to: NSPoint(x: 410, y: 410))
        arrow.line(to: NSPoint(x: 610, y: 610))
        arrow.move(to: NSPoint(x: 470, y: 610))
        arrow.line(to: NSPoint(x: 610, y: 610))
        arrow.line(to: NSPoint(x: 610, y: 470))
        arrow.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try bitmap.representation(using: .png, properties: [:])!.write(to: destination.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
