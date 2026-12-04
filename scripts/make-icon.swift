// Draws the app icon: an anchor in ink on a rounded square of paper, the colours of the Paper theme by day. The
// drawing is made on a 1024 canvas and rendered at every size of a macOS iconset.
// usage: swift scripts/make-icon.swift <output.iconset> [<preview.png>]
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 2 || arguments.count == 3 else {
    FileHandle.standardError.write(Data("usage: make-icon.swift <output.iconset> [<preview.png>]\n".utf8))
    exit(2)
}

func color(_ hex: UInt32) -> CGColor {
    CGColor(
        srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
        blue: CGFloat(hex & 0xff) / 255, alpha: 1)
}

let paper = color(0xf6f1e6)
let ink = color(0x2a2520)
let rule = color(0xd9cfbc)

/// The anchor's strokes, in canvas coordinates with y pointing down.
let ringCentre = CGPoint(x: 512, y: 262)
let ringRadius: CGFloat = 58
let armsCentre = CGPoint(x: 512, y: 548)
let armsRadius: CGFloat = 236
/// Where the arms end, in degrees from the arms' centre (0 is to the right, 90 straight down).
let armEnd: CGFloat = 22

func point(on centre: CGPoint, radius: CGFloat, degrees: CGFloat) -> CGPoint {
    let radians = degrees * .pi / 180
    return CGPoint(x: centre.x + radius * cos(radians), y: centre.y + radius * sin(radians))
}

let strokes: CGPath = {
    let path = CGMutablePath()
    path.addEllipse(in: CGRect(
        x: ringCentre.x - ringRadius, y: ringCentre.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
    // Shank, from the ring down to the bottom of the arms.
    path.move(to: CGPoint(x: 512, y: ringCentre.y + ringRadius))
    path.addLine(to: CGPoint(x: 512, y: armsCentre.y + armsRadius))
    // Stock, across the shank under the ring.
    path.move(to: CGPoint(x: 392, y: 384))
    path.addLine(to: CGPoint(x: 632, y: 384))
    // Arms, one arc through the base.
    path.move(to: point(on: armsCentre, radius: armsRadius, degrees: armEnd))
    path.addArc(
        center: armsCentre, radius: armsRadius, startAngle: armEnd * .pi / 180,
        endAngle: (180 - armEnd) * .pi / 180, clockwise: false)
    return path
}()

/// A fluke at the end of an arm: an arrowhead continuing the arc up and outward. `side` is 1 on the right and -1 on
/// the left.
func fluke(side: CGFloat) -> CGPath {
    let degrees = side > 0 ? armEnd : 180 - armEnd
    let radians = degrees * .pi / 180
    let tip = point(on: armsCentre, radius: armsRadius, degrees: degrees)
    // Along the arc, away from the base, and across it.
    let along = CGVector(dx: side * sin(radians), dy: -side * cos(radians))
    let across = CGVector(dx: cos(radians), dy: sin(radians))
    let path = CGMutablePath()
    path.move(to: CGPoint(x: tip.x + along.dx * 96, y: tip.y + along.dy * 96))
    path.addLine(to: CGPoint(x: tip.x - along.dx * 24 + across.dx * 62, y: tip.y - along.dy * 24 + across.dy * 62))
    path.addLine(to: CGPoint(x: tip.x - along.dx * 24 - across.dx * 62, y: tip.y - along.dy * 24 - across.dy * 62))
    path.closeSubpath()
    return path
}

func render(pixels: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)

    // The body of the macOS icon grid: 824 square, centred, 185 corner radius, with a hairline edge.
    let plate = CGPath(
        roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185,
        transform: nil)
    context.addPath(plate)
    context.setFillColor(paper)
    context.fillPath()
    context.addPath(plate)
    context.setStrokeColor(rule)
    context.setLineWidth(max(4, 1 / scale))
    context.strokePath()

    // Thick enough to stay visible at 32 pixels.
    context.addPath(strokes)
    context.setStrokeColor(ink)
    context.setLineWidth(56)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.strokePath()
    context.setFillColor(ink)
    for side: CGFloat in [-1, 1] {
        context.addPath(fluke(side: side))
        context.fillPath()
    }

    let image = context.makeImage()!
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
}

let output = URL(fileURLWithPath: arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try render(pixels: points).write(to: output.appendingPathComponent("icon_\(points)x\(points).png"))
    try render(pixels: points * 2).write(to: output.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
if arguments.count == 3 {
    try render(pixels: 1024).write(to: URL(fileURLWithPath: arguments[2]))
}
