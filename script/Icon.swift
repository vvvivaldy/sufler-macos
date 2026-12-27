// Run from the repository root with: swift script/Icon.swift
import AppKit

func color(_ hex: Int, _ alpha: Double = 1) -> NSColor {
    NSColor(
        srgbRed: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255,
        alpha: alpha)
}

func rounded(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ radius: Double) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: radius, yRadius: radius)
}

let dir = URL(fileURLWithPath: ".build/Sufler.iconset")
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = size * scale
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: image)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: Double(n) / 1024, y: Double(n) / 1024)
        let base = rounded(93, 93, 838, 838, 196)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 20
        shadow.shadowOffset = CGSize(width: 0, height: -14)
        shadow.shadowColor = color(0x001419, 0.28)
        shadow.set()
        color(0x07363b).setFill()
        base.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(colors: [color(0x032c36), color(0x035755), color(0x00a387)])!.draw(in: base, angle: 56)
        color(0x97ffdf, 0.32).setStroke()
        base.lineWidth = 6
        base.stroke()
        NSGraphicsContext.saveGraphicsState()
        base.addClip()
        for i in 0..<18 {
            let y = Double(i) * 9.0
            let line = NSBezierPath()
            line.move(to: NSPoint(x: 80, y: 205 + y))
            line.curve(
                to: NSPoint(x: 950, y: 400 + y * 1.6), controlPoint1: NSPoint(x: 280, y: y * 1.8 - 100),
                controlPoint2: NSPoint(x: 660, y: 120 + y))
            color(0xb3ffee, 0.14).setStroke()
            line.lineWidth = 2.5
            line.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        let speech = rounded(220, 314, 584, 428, 118)
        let tail = NSBezierPath()
        tail.move(to: NSPoint(x: 338, y: 340))
        tail.line(to: NSPoint(x: 338, y: 237))
        tail.curve(
            to: NSPoint(x: 363, y: 224), controlPoint1: NSPoint(x: 338, y: 217), controlPoint2: NSPoint(x: 351, y: 215))
        tail.line(to: NSPoint(x: 525, y: 340))
        tail.close()
        color(0xe2fff9).setFill()
        speech.fill()
        tail.fill()
        for (i, h) in [84.0, 170, 276, 184, 100].enumerated() {
            color(0x007666).setFill()
            rounded(320 + Double(i) * 83, 528 - h / 2, 52, h, 26).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try image.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name))
    }
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", dir.path, "-o", "Resources/Sufler.icns"]
try tool.run()
tool.waitUntilExit()
exit(tool.terminationStatus)
