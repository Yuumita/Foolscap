// Draws the app icon and writes an .iconset folder. Usage: make-icon <output.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ hex: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}
let paper = color(0xFAF7F0), back = color(0xD9D3C4), edge = color(0xDDD8CB), blue = color(0x3D5AFE), ink = color(0x1D2126)

/// A line of the pen along Bézier curves: a start, then two control points and an end for each curve.
func write(_ points: [(CGFloat, CGFloat)], in c: CGContext, width: (CGFloat) -> CGFloat) {
    let curves = (points.count - 1) / 3, steps = 600
    for i in 0...curves * steps {
        let k = min(i / steps, curves - 1), t = CGFloat(i - k * steps) / CGFloat(steps), s = 1 - t
        func at(_ side: KeyPath<(CGFloat, CGFloat), CGFloat>) -> CGFloat {
            let p = (0...3).map { points[k * 3 + $0][keyPath: side] }
            return s * s * s * p[0] + 3 * s * s * t * p[1] + 3 * s * t * t * p[2] + t * t * t * p[3]
        }
        let w = width(CGFloat(i) / CGFloat(curves * steps))
        c.fillEllipse(in: CGRect(x: at(\.0) - w / 2, y: at(\.1) - w / 2, width: w, height: w))
    }
}

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)

    // A sheet of paper with one corner turned over.
    let sheet = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.addPath(sheet)
    c.clip()
    c.setFillColor(paper)
    c.fill(CGRect(x: 100, y: 100, width: 824, height: 824))
    // Keeps the sheet visible on white. Half of the line is outside and cut off.
    c.addPath(sheet)
    c.setStrokeColor(edge)
    c.setLineWidth(12)
    c.strokePath()
    let fold: CGFloat = 300
    c.setFillColor(blue)
    c.addLines(between: [CGPoint(x: 924, y: 100), CGPoint(x: 924, y: 100 + fold), CGPoint(x: 924 - fold, y: 100)])
    c.fillPath()
    c.setFillColor(back)
    c.move(to: CGPoint(x: 924 - fold, y: 100))
    c.addArc(tangent1End: CGPoint(x: 924 - fold, y: 100 + fold), tangent2End: CGPoint(x: 924, y: 100 + fold), radius: 60)
    c.addLine(to: CGPoint(x: 924, y: 100 + fold))
    c.closePath()
    c.fillPath()
    c.restoreGState()

    // A handwritten f, bolder when small.
    let bold: CGFloat = px <= 32 ? 1.35 : px <= 64 ? 1.15 : 1
    c.setFillColor(ink)
    write([(640, 742), (606, 812), (520, 828), (472, 736), (424, 640), (428, 470), (398, 352), (384, 296), (352, 262), (306, 270)], in: c) {
        bold * (42 + 34 * sin($0 * .pi))
    }
    write([(318, 540), (400, 572), (480, 536), (604, 584)], in: c) { bold * (54 - 14 * $0) }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
