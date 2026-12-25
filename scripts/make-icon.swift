// Draws the app icon and writes an .iconset folder. Usage: make-icon <output.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)

    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.addPath(tile)
    c.setFillColor(CGColor(srgbRed: 0.114, green: 0.129, blue: 0.149, alpha: 1))
    c.fillPath()

    // The jester's cap that foolscap paper is named after, in a single stroke of the pen.
    let ink = CGColor(srgbRed: 0.98, green: 0.97, blue: 0.94, alpha: 1), brass = CGColor(srgbRed: 1, green: 0.74, blue: 0.36, alpha: 1)
    c.translateBy(x: 0, y: -52)
    let cap = CGMutablePath()
    cap.move(to: CGPoint(x: 352, y: 352))
    cap.addCurve(to: CGPoint(x: 236, y: 500), control1: CGPoint(x: 372, y: 560), control2: CGPoint(x: 262, y: 640))
    cap.addCurve(to: CGPoint(x: 420, y: 566), control1: CGPoint(x: 270, y: 690), control2: CGPoint(x: 390, y: 690))
    cap.addCurve(to: CGPoint(x: 512, y: 760), control1: CGPoint(x: 440, y: 650), control2: CGPoint(x: 486, y: 690))
    cap.addCurve(to: CGPoint(x: 604, y: 566), control1: CGPoint(x: 538, y: 690), control2: CGPoint(x: 584, y: 650))
    cap.addCurve(to: CGPoint(x: 788, y: 500), control1: CGPoint(x: 634, y: 690), control2: CGPoint(x: 754, y: 690))
    cap.addCurve(to: CGPoint(x: 672, y: 352), control1: CGPoint(x: 762, y: 640), control2: CGPoint(x: 652, y: 560))
    cap.addCurve(to: CGPoint(x: 352, y: 352), control1: CGPoint(x: 580, y: 300), control2: CGPoint(x: 444, y: 300))
    c.addPath(cap)
    c.setStrokeColor(ink)
    // Bolder when small, or it would fade away.
    c.setLineWidth(px <= 32 ? 62 : 46)
    c.setLineCap(.round)
    c.setLineJoin(.round)
    c.strokePath()

    c.setFillColor(brass)
    let bell: CGFloat = px <= 32 ? 66 : 56
    for p in [CGPoint(x: 236, y: 468), CGPoint(x: 512, y: 784), CGPoint(x: 788, y: 468)] {
        c.fillEllipse(in: CGRect(x: p.x - bell, y: p.y - bell, width: bell * 2, height: bell * 2))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
