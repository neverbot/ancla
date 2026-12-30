// Draws a window screenshot the way macOS shows a window: rounded corners, a hairline edge and a soft shadow, on
// a transparent margin. Snapshot mode photographs a window's content only, which shows as a flat rectangle on a
// page of the same colour.
// usage: swift scripts/frame-window.swift <input.png> <output.png> day|night
import AppKit

let arguments = CommandLine.arguments
guard arguments.count == 4, arguments[3] == "day" || arguments[3] == "night",
      let image = NSImage(contentsOfFile: arguments[1]),
      let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
else {
    FileHandle.standardError.write(Data("usage: frame-window.swift <input.png> <output.png> day|night\n".utf8))
    exit(2)
}
let night = arguments[3] == "night"

// Pixel sizes for a 2x picture.
let radius: CGFloat = 32
let margin: CGFloat = 96
let width = CGFloat(source.width), height = CGFloat(source.height)
let canvas = CGSize(width: width + 2 * margin, height: height + 2 * margin)
let window = CGRect(x: margin, y: margin, width: width, height: height)
let shape = CGPath(roundedRect: window, cornerWidth: radius, cornerHeight: radius, transform: nil)

guard let context = CGContext(
    data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { exit(1) }

// The shadow, drawn under an opaque copy of the window's shape.
context.saveGState()
context.setShadow(
    offset: CGSize(width: 0, height: -36), blur: 110,
    color: CGColor(gray: 0, alpha: night ? 0.55 : 0.28))
context.addPath(shape)
context.setFillColor(CGColor(gray: night ? 0.1 : 1, alpha: 1))
context.fillPath()
context.restoreGState()

// The content, clipped to the rounded shape.
context.saveGState()
context.addPath(shape)
context.clip()
context.draw(source, in: window)
context.restoreGState()

// The hairline edge: dark by day, light by night, as macOS draws it.
context.addPath(CGPath(
    roundedRect: window.insetBy(dx: 1, dy: 1), cornerWidth: radius - 1, cornerHeight: radius - 1, transform: nil))
context.setStrokeColor(night ? CGColor(gray: 1, alpha: 0.16) : CGColor(gray: 0, alpha: 0.14))
context.setLineWidth(2)
context.strokePath()

guard let framed = context.makeImage(),
      let data = NSBitmapImageRep(cgImage: framed).representation(using: .png, properties: [:])
else { exit(1) }
try data.write(to: URL(fileURLWithPath: arguments[2]))
