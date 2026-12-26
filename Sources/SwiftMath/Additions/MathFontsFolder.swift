import CoreGraphics
import Foundation

// Compiled with the SwiftMath sources, in their module: SwiftPM builds this target without resources, so the
// `Bundle.module` the sources read their fonts from is declared here.

/// The `mathFonts.bundle` folder that holds the math fonts (`.otf`) and their math tables (`.plist`). Set it before
/// anything is typeset: the sources stop the process when a font they ask for is missing.
public enum MathFontsFolder {
    nonisolated(unsafe) public static var url: URL?

    /// Whether `url` holds the font file and the math table of `name` (`latinmodern-math`…).
    public static func holds(_ name: String) -> Bool {
        guard let url else { return false }
        let manager = FileManager.default
        return manager.fileExists(atPath: url.appendingPathComponent("\(name).otf").path)
            && manager.fileExists(atPath: url.appendingPathComponent("\(name).plist").path)
    }
}

extension Bundle {
    /// The folder around `MathFontsFolder.url`, as a bundle: the sources look `mathFonts.bundle` up in it.
    static var module: Bundle {
        guard let folder = MathFontsFolder.url, let bundle = Bundle(url: folder.deletingLastPathComponent()) else {
            fatalError("MathFontsFolder.url is not set")
        }
        return bundle
    }
}

/// A formula laid out by the typesetter, which the sources keep internal.
public final class TypesetFormula {
    private let display: MTMathListDisplay

    /// Distances from the baseline to the top and to the bottom, and the width, in points.
    public var ascent: CGFloat { display.ascent }
    public var descent: CGFloat { display.descent }
    public var width: CGFloat { display.width }

    private init(display: MTMathListDisplay) {
        self.display = display
    }

    /// The formula `list` typeset with `font`, in display style (a block) or text style (inside a line), where large
    /// operators keep their base size; nil when the typesetter gives nothing.
    public static func typeset(_ list: MTMathList, font: MTFont, display: Bool, color: MTColor) -> TypesetFormula? {
        let font = display ? font : font.withTextStyleOperators
        guard let laidOut = MTTypesetter.createLineForMathList(list, font: font, style: display ? .display : .text)
        else { return nil }
        laidOut.textColor = color
        return TypesetFormula(display: laidOut)
    }

    /// Draws the formula with the left end of its baseline at `origin`, in a context whose y axis points up.
    public func draw(in context: CGContext, baselineOrigin origin: CGPoint) {
        display.position = origin
        display.draw(context)
    }
}
