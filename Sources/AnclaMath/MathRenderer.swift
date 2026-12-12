import AnclaEditor
import AppKit
import CoreText
import SwiftMath

/// A formula typeset and ready to draw. Its sizes are in points, at scale 1.
public final class RenderedMath {
    /// The TeX it was typeset from, as written between its delimiters.
    public let source: String
    public let width: CGFloat
    /// Distances from the baseline to the top and to the bottom of the ink.
    public let ascent: CGFloat
    public let descent: CGFloat
    private let formula: TypesetFormula

    init(source: String, formula: TypesetFormula) {
        self.source = source
        self.formula = formula
        width = formula.width
        ascent = formula.ascent
        descent = formula.descent
    }

    public var height: CGFloat { ascent + descent }

    /// The scale that fits the formula in `width` points: 1 when it fits, smaller when it is wider.
    public func scale(toFit width: CGFloat) -> CGFloat {
        self.width > width && self.width > 0 ? max(width, 0) / self.width : 1
    }

    /// What assistive apps read for it: its TeX, without surrounding blanks.
    public var accessibilityLabel: String { source.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Draws the formula, scaled by `scale`, with the left end of its baseline at `origin`, in a context whose y axis
    /// points down (a text view's).
    public func draw(in context: CGContext, baselineOrigin origin: CGPoint, scale: CGFloat = 1) {
        context.saveGState()
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: scale, y: -scale)
        context.textMatrix = .identity
        formula.draw(in: context, baselineOrigin: .zero)
        context.restoreGState()
    }
}

/// Typesets TeX with the bundled math fonts and keeps the most recent results, failures included. Typesetting reads
/// shared tables that are not safe to use from two threads at once, so it runs on the main thread only.
@MainActor
public final class MathRenderer {
    public static let shared = MathRenderer()

    /// Longer sources are shown as they are written, never typeset.
    public nonisolated static let maxSourceLength = 2000
    /// Deeper nesting of groups (`{`, `\left`, `\begin`) is shown as written: the parser and the typesetter recurse
    /// once per level.
    public nonisolated static let maxDepth = 16
    /// More commands than this are shown as written.
    public nonisolated static let maxCommands = 400
    /// More commands that take arguments (`\frac`, `\sqrt`…) than this are shown as written: they nest without braces
    /// (`\frac1\frac1…`), and typesetting slows with their depth.
    public nonisolated static let maxArgumentCommands = 100

    private struct Key: Hashable {
        let source: String
        let family: MathFamily
        let size: CGFloat
        let color: [CGFloat]
        let display: Bool
    }

    private struct FontKey: Hashable {
        let family: MathFamily
        let size: CGFloat
    }

    private var results = RecentValues<Key, RenderedMath?>(limit: 512)
    private var fonts = RecentValues<FontKey, MTFont>(limit: 16)
    private var xHeights: [MathFamily: CGFloat] = [:]
    /// How many sources were typeset, as opposed to found among the kept results.
    public private(set) var typesetCount = 0

    /// Typesets with TeX's conventions: inside a line, fractions take smaller numerators and denominators, and the
    /// limits of operators go to their side, so formulas stay close to the height of the text around them.
    public init() {
        MTLayoutConventions.current = .tex
    }

    /// The `mathFonts.bundle` folder the fonts are read from; until it is set, and for a family whose files it
    /// lacks, nothing is typeset.
    public static var fontsFolder: URL? {
        get { MathFontsFolder.url }
        set { MathFontsFolder.url = newValue }
    }

    /// The name of `family`'s font file and math table in the fonts folder.
    public static func fileName(_ family: MathFamily) -> String {
        switch family {
        case .latinModern: "latinmodern-math"
        case .libertinus: "LibertinusMath-Regular"
        case .fira: "FiraMath-Regular"
        }
    }

    /// Whether `family` can be typeset: the fonts folder holds its files.
    public static func isAvailable(_ family: MathFamily) -> Bool {
        MathFontsFolder.holds(fileName(family))
    }

    /// `source` typeset in `family` at `size` points and `color`, in display style (a block) or text style (inside
    /// a line); nil when it is blank, past the limits, not valid TeX for the typesetter, or the family is missing.
    public func render(
        _ source: String, family: MathFamily, size: CGFloat, color: NSColor, display: Bool
    ) -> RenderedMath? {
        let components = Self.components(color)
        let key = Key(source: source, family: family, size: size, color: components, display: display)
        if let kept = results[key] { return kept }
        let rendered = typeset(source, family: family, size: size, color: color, display: display)
        results.keep(rendered, for: key)
        return rendered
    }

    private func typeset(
        _ source: String, family: MathFamily, size: CGFloat, color: NSColor, display: Bool
    ) -> RenderedMath? {
        guard size > 0, Self.isWithinLimits(source),
              !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let font = font(family, size: size)
        else { return nil }
        typesetCount += 1
        var error: NSError?
        guard let list = MTMathListBuilder.build(fromString: source, error: &error), error == nil,
              let formula = TypesetFormula.typeset(list, font: font, display: display, color: color),
              formula.width > 0, formula.ascent + formula.descent > 0,
              formula.width.isFinite, formula.ascent.isFinite, formula.descent.isFinite
        else { return nil }
        return RenderedMath(source: source, formula: formula)
    }

    private func font(_ family: MathFamily, size: CGFloat) -> MTFont? {
        let key = FontKey(family: family, size: size)
        if let kept = fonts[key] { return kept }
        guard Self.isAvailable(family),
              let font = MTFontManager.manager.font(withName: Self.fileName(family), size: size)
        else { return nil }
        fonts.keep(font, for: key)
        return font
    }

    /// The size at which `family` has the x-height of `textFont`, so formulas sit in the line as tall as its
    /// lowercase letters; within 0.9 and 1.25 times the text's size.
    public func size(matching textFont: NSFont, family: MathFamily) -> CGFloat {
        let text = textFont.pointSize
        guard text > 0, textFont.xHeight > 0, let unit = xHeight(of: family), unit > 0 else { return text }
        let ratio = (textFont.xHeight / text) / unit
        return (text * min(max(ratio, 0.9), 1.25) * 4).rounded() / 4
    }

    /// The x-height of `family` per point of size.
    private func xHeight(of family: MathFamily) -> CGFloat? {
        if let known = xHeights[family] { return known }
        guard Self.isAvailable(family), let folder = MathFontsFolder.url else { return nil }
        let url = folder.appendingPathComponent("\(Self.fileName(family)).otf")
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.first
        else { return nil }
        let font = CTFontCreateWithFontDescriptor(descriptor, 100, nil)
        let unit = CTFontGetXHeight(font) / 100
        xHeights[family] = unit
        return unit
    }

    /// Commands that take their arguments after them: written one after the other without braces
    /// (`\sqrt\sqrt x`), each nests inside the one before it.
    private nonisolated static let argumentCommands: Set<String> = [
        "frac", "dfrac", "tfrac", "cfrac", "sqrt", "binom", "dbinom", "tbinom", "hat", "bar", "vec", "dot", "ddot",
        "tilde", "check", "breve", "acute", "grave", "widehat", "widetilde", "overline", "underline", "overbrace",
        "underbrace", "overset", "underset", "stackrel", "mathbb", "mathbf", "mathrm", "mathit", "mathcal",
        "mathfrak", "mathsf", "mathtt", "boldsymbol", "text", "operatorname", "boxed", "color", "textcolor",
    ]

    /// Whether `source` is short and shallow enough to typeset: at most `maxSourceLength` UTF-16 units, groups
    /// (`{`, `\left`, `\begin`, and argument commands written one after the other) nested at most `maxDepth` deep,
    /// at most `maxCommands` commands, `maxArgumentCommands` of them taking arguments.
    public nonisolated static func isWithinLimits(_ source: String) -> Bool {
        let units = Array(source.utf16)
        guard units.count <= maxSourceLength else { return false }
        let backslash = UInt16(UInt8(ascii: "\\"))
        let open = UInt16(UInt8(ascii: "{"))
        let close = UInt16(UInt8(ascii: "}"))
        let space = UInt16(UInt8(ascii: " "))
        let isLetter = { (unit: UInt16) in
            (UInt16(UInt8(ascii: "a"))...UInt16(UInt8(ascii: "z"))).contains(unit)
                || (UInt16(UInt8(ascii: "A"))...UInt16(UInt8(ascii: "Z"))).contains(unit)
        }
        var depth = 0
        var chain = 0
        var commands = 0
        var argumentCommands = 0
        var index = 0
        while index < units.count {
            let unit = units[index]
            if unit == backslash {
                // A command is a backslash and letters; `\{` and `\\` are one escaped character.
                var end = index + 1
                while end < units.count, isLetter(units[end]) { end += 1 }
                if end == index + 1 {
                    index = min(end + 1, units.count)
                    chain = 0
                    continue
                }
                commands += 1
                let name = String(decoding: units[(index + 1)..<end], as: UTF16.self)
                switch name {
                case "left", "begin": depth += 1
                case "right", "end": depth -= 1
                default: break
                }
                var next = end
                while next < units.count, units[next] == space { next += 1 }
                let takesArguments = Self.argumentCommands.contains(name)
                if takesArguments { argumentCommands += 1 }
                if takesArguments, next < units.count, units[next] == backslash {
                    chain += 1
                } else {
                    chain = 0
                }
                index = end
            } else {
                if unit == open { depth += 1 } else if unit == close { depth -= 1 }
                if unit != space { chain = 0 }
                index += 1
            }
            if depth + chain > maxDepth || commands > maxCommands || argumentCommands > maxArgumentCommands {
                return false
            }
        }
        return true
    }

    private static func components(_ color: NSColor) -> [CGFloat] {
        guard let srgb = color.usingColorSpace(.sRGB) else { return [0, 0, 0, 1] }
        return [srgb.redComponent, srgb.greenComponent, srgb.blueComponent, srgb.alphaComponent]
    }
}
