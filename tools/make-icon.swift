// Draws the app icon: swift tools/make-icon.swift Resources/AppIcon.icns
import AppKit

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let plate = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(red: 0.17, green: 0.18, blue: 0.27, alpha: 1), ending: NSColor(red: 0.05, green: 0.05, blue: 0.10, alpha: 1))!.draw(in: plate, angle: -90)

    // One mark per note, in the colors the lamp shows.
    let colors: [(CGFloat, CGFloat, CGFloat)] = [
        (1.00, 0.18, 0.16), (1.00, 0.36, 0.14), (1.00, 0.55, 0.12), (1.00, 0.70, 0.15), (1.00, 0.88, 0.20), (0.70, 0.92, 0.22),
        (0.20, 0.85, 0.35), (0.15, 0.85, 0.78), (0.22, 0.66, 1.00), (0.22, 0.36, 1.00), (0.55, 0.32, 1.00), (0.95, 0.28, 0.85)]
    for (i, color) in colors.enumerated() {
        c.saveGState()
        c.translateBy(x: 512, y: 512)
        c.rotate(by: -CGFloat(i) * .pi / 6)
        NSColor(red: color.0, green: color.1, blue: color.2, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: -27, y: 282, width: 54, height: 78), xRadius: 27, yRadius: 27).fill()
        c.restoreGState()
    }

    // Bulb: a round glass that narrows into the base.
    let glass = NSBezierPath()
    glass.move(to: NSPoint(x: 446, y: 372))
    glass.curve(to: NSPoint(x: 352, y: 562), controlPoint1: NSPoint(x: 446, y: 452), controlPoint2: NSPoint(x: 352, y: 462))
    glass.curve(to: NSPoint(x: 512, y: 722), controlPoint1: NSPoint(x: 352, y: 650), controlPoint2: NSPoint(x: 424, y: 722))
    glass.curve(to: NSPoint(x: 672, y: 562), controlPoint1: NSPoint(x: 600, y: 722), controlPoint2: NSPoint(x: 672, y: 650))
    glass.curve(to: NSPoint(x: 578, y: 372), controlPoint1: NSPoint(x: 672, y: 462), controlPoint2: NSPoint(x: 578, y: 452))
    glass.close()
    NSColor(red: 1, green: 0.96, blue: 0.86, alpha: 1).setFill()
    glass.fill()
    NSColor(red: 0.72, green: 0.74, blue: 0.82, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 446, y: 328, width: 132, height: 30), xRadius: 15, yRadius: 15).fill()
    NSBezierPath(roundedRect: NSRect(x: 464, y: 288, width: 96, height: 28), xRadius: 14, yRadius: 14).fill()

    // Two joined eighth notes inside the glass.
    NSColor(red: 0.10, green: 0.10, blue: 0.18, alpha: 1).setFill()
    for x in [CGFloat(434), 540] {
        c.saveGState()
        c.translateBy(x: x + 27, y: x == 434 ? 500 : 520)
        c.rotate(by: 0.35)
        NSBezierPath(ovalIn: NSRect(x: -33, y: -25, width: 66, height: 50)).fill()
        c.restoreGState()
    }
    let stems = NSBezierPath()
    stems.move(to: NSPoint(x: 474, y: 504)); stems.line(to: NSPoint(x: 474, y: 640)); stems.line(to: NSPoint(x: 598, y: 664))
    stems.line(to: NSPoint(x: 598, y: 524)); stems.line(to: NSPoint(x: 580, y: 524)); stems.line(to: NSPoint(x: 580, y: 616))
    stems.line(to: NSPoint(x: 492, y: 599)); stems.line(to: NSPoint(x: 492, y: 504)); stems.close()
    stems.fill()
    NSGraphicsContext.current!.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", CommandLine.arguments[1]]
try tool.run(); tool.waitUntilExit()
exit(tool.terminationStatus)
