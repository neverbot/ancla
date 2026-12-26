import CoreGraphics
import CoreText
import Foundation

// Compiled with the SwiftMath sources, in their module, to reach the font and math table types they keep internal.

/// A math font whose large operators (`\sum`, `\int`, `\prod`…) keep their base glyph in text style, as in TeX: inside
/// a line an operator is as tall as the text, and display style still picks a larger variant. Its copies at other
/// sizes, which the typesetter makes for each style, keep the rule.
final class TextStyleOperatorsFont: MTFont {
    init(_ font: MTFont, size: CGFloat) {
        super.init()
        defaultCGFont = font.defaultCGFont
        ctFont = CTFontCreateWithGraphicsFont(font.defaultCGFont, size, nil, nil)
        rawMathTable = font.rawMathTable
        fallbackFont = font.fallbackFont
        if let raw = font.rawMathTable {
            mathTable = TextStyleOperatorsTable(withFont: self, mathTable: raw)
        }
    }

    override func copy(withSize size: CGFloat) -> MTFont {
        TextStyleOperatorsFont(self, size: size)
    }
}

/// The math table of a `TextStyleOperatorsFont`.
final class TextStyleOperatorsTable: MTFontMathTable {
    override func getLargerGlyph(_ glyph: CGGlyph, forDisplayStyle: Bool = false) -> CGGlyph {
        forDisplayStyle ? super.getLargerGlyph(glyph, forDisplayStyle: true) : glyph
    }
}

extension MTFont {
    /// This font with large operators at their base size in text style, as `TextStyleOperatorsFont` describes.
    var withTextStyleOperators: MTFont {
        self is TextStyleOperatorsFont ? self : TextStyleOperatorsFont(self, size: fontSize)
    }
}
