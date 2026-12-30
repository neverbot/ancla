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

// Pixel sizes for a 2x picture. The margin holds the whole shadow, so it fades out before the picture's edge.
let radius: CGFloat = 32
let edge: CGFloat = 2
let blur: CGFloat = 40
let drop: CGFloat = 14
let margin: CGFloat = 96
let width = CGFloat(source.width), height = CGFloat(source.height)
let canvas = CGSize(width: width + 2 * margin, height: height + 2 * margin)
let window = CGRect(x: margin, y: margin, width: width, height: height)
let shape = CGPath(roundedRect: window, cornerWidth: radius, cornerHeight: radius, transform: nil)
let inner = CGPath(
    roundedRect: window.insetBy(dx: edge, dy: edge), cornerWidth: radius - edge, cornerHeight: radius - edge,
    transform: nil)

guard let context = CGContext(
    data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { exit(1) }

// The window's shape in its edge colour, casting the shadow: dark by day, light by night, as macOS draws it.
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -drop), blur: blur, color: CGColor(gray: 0, alpha: night ? 0.5 : 0.22))
context.addPath(shape)
context.setFillColor(night ? CGColor(gray: 0.30, alpha: 1) : CGColor(gray: 0.80, alpha: 1))
context.fillPath()
context.restoreGState()

// The content inside the edge, so nothing of it shows outside the edge line.
context.saveGState()
context.addPath(inner)
context.clip()
context.draw(source, in: window)
context.restoreGState()

guard let framed = context.makeImage(),
      let data = NSBitmapImageRep(cgImage: framed).representation(using: .png, properties: [:])
else { exit(1) }
try data.write(to: URL(fileURLWithPath: arguments[2]))
