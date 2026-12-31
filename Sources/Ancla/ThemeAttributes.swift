import AnclaEditor
import AppKit

extension NSAttributedString.Key {
    /// On link text: the index of the link in the rendering's plan.
    static let anclaLink = NSAttributedString.Key("anclaLink")
    /// On the characters of a code span, delimiters included: the background colour drawn behind them.
    static let anclaCodeSpan = NSAttributedString.Key("anclaCodeSpan")
}

/// A theme in one variant and text scale, as fonts, colours and paragraph styles. One per window, rebuilt when the
/// theme, variant, scale or contrast setting changes.
@MainActor
struct ThemeAttributes {
    let theme: Theme
    let variant: Variant
    let scale: Double
    let palette: Palette

    let paper, ink, muted, code, rule, amber: NSColor
    /// Muted, readable on the Code background.
    let codeLabel: NSColor

    let bodyFont: NSFont
    /// Code spans, code blocks, front matter and tables shown as their rows.
    let codeFont: NSFont
    /// Hidden markers: next to nothing wide or tall.
    let hiddenFont: NSFont
    /// Hidden characters: the hidden font, no colour, and marked so no line breaks inside or right after them.
    let hidden: [NSAttributedString.Key: Any]
    /// The three characters under a drawn task box: monospaced at body size, so a done box and an open one take
    /// the same width and their items line up.
    let taskBoxFont: NSFont
    let bodyParagraph: NSParagraphStyle
    /// A line made only of hidden characters (a fence line, a table row drawn as a grid): it takes no height.
    let collapsedParagraph: NSParagraphStyle
    /// Body font, ink and body paragraph style: what every character starts with.
    let base: [NSAttributedString.Key: Any]
    /// Every character of the source view: the code font, ink, lines spaced as the body's.
    let sourceFont: NSFont
    let source: [NSAttributedString.Key: Any]

    private let headingFonts: [NSFont]
    private let headingParagraphs: [NSParagraphStyle]

    init(theme: Theme, variant: Variant, scale: Double, increasedContrast: Bool) {
        self.theme = theme
        self.variant = variant
        self.scale = scale
        let palette = theme.palette(variant, increasedContrast: increasedContrast)
        self.palette = palette
        paper = Self.color(palette.paper)
        ink = Self.color(palette.ink)
        muted = Self.color(palette.muted)
        code = Self.color(palette.code)
        rule = Self.color(palette.rule)
        amber = Self.color(palette.amber)
        codeLabel = Self.color(palette.mutedOnCode)

        let type = theme.typography
        let bodySize = CGFloat(type.bodySize * scale)
        bodyFont = FontRegistry.font(type.body, weight: .regular, italic: false, size: bodySize)
        codeFont = FontRegistry.font(.mono, weight: .regular, italic: false, size: bodySize * CGFloat(type.codeScale))
        hiddenFont = FontRegistry.font(type.body, weight: .regular, italic: false, size: 0.01)
        hidden = [.font: hiddenFont, .foregroundColor: NSColor.clear, .anclaHidden: true]
        taskBoxFont = FontRegistry.font(.mono, weight: .regular, italic: false, size: bodySize)
        let body = Self.lineStyle(font: bodyFont, lineHeight: bodySize * CGFloat(type.lineHeight))
        bodyParagraph = body.copy() as! NSParagraphStyle

        let collapsed = NSMutableParagraphStyle()
        collapsed.minimumLineHeight = 0.01
        collapsed.maximumLineHeight = 0.01
        collapsedParagraph = collapsed

        var fonts: [NSFont] = []
        var paragraphs: [NSParagraphStyle] = []
        for level in 1...6 {
            let size = bodySize * CGFloat(type.headingScales[level - 1])
            let font = FontRegistry.font(type.body, weight: type.headingWeight, italic: false, size: size)
            let lineHeight = size * CGFloat(type.headingLineHeight)
            let style = Self.lineStyle(font: font, lineHeight: lineHeight)
            style.alignment = type.centersHeadings ? .center : .natural
            style.paragraphSpacingBefore = 0.6 * lineHeight
            style.paragraphSpacing = 0.3 * lineHeight
            fonts.append(font)
            paragraphs.append(style)
        }
        headingFonts = fonts
        headingParagraphs = paragraphs
        base = [.font: bodyFont, .foregroundColor: ink, .paragraphStyle: bodyParagraph]
        // The source view's text size.
        let sourceSize = codeFont.pointSize
        sourceFont = codeFont
        let sourceParagraph = Self.lineStyle(font: sourceFont, lineHeight: sourceSize * CGFloat(type.lineHeight))
        source = [.font: sourceFont, .foregroundColor: ink, .paragraphStyle: sourceParagraph.copy() as! NSParagraphStyle]
    }

    func headingFont(level: Int) -> NSFont {
        headingFonts[min(max(level, 1), 6) - 1]
    }

    func headingParagraph(level: Int) -> NSParagraphStyle {
        headingParagraphs[min(max(level, 1), 6) - 1]
    }

    /// One em of body text.
    var em: CGFloat { bodyFont.pointSize }

    /// The height of an empty line of body text: the room a blank line leaves between two paragraphs.
    var blankLine: CGFloat { bodyParagraph.minimumLineHeight + bodyParagraph.lineSpacing }

    /// A paragraph style whose lines are `lineHeight` apart with the text centred in each line. TextKit 2 places
    /// the room that a minimum line height adds above the text and ignores a negative baseline offset (a positive
    /// one shortens the line), so half the room comes from the line height and half from the spacing after it.
    static func lineStyle(font: NSFont, lineHeight: CGFloat) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        let natural = font.ascender - font.descender + font.leading
        if lineHeight > natural {
            let room = lineHeight - natural
            style.minimumLineHeight = natural + room / 2
            style.maximumLineHeight = natural + room / 2
            style.lineSpacing = room / 2
        } else {
            style.minimumLineHeight = lineHeight
            style.maximumLineHeight = lineHeight
        }
        return style
    }

    static func color(_ rgb: RGB) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb.red) / 255, green: CGFloat(rgb.green) / 255, blue: CGFloat(rgb.blue) / 255, alpha: 1)
    }

    /// Same theme, variant, scale and colours: restyling with `other` would change nothing.
    func looksLike(_ other: ThemeAttributes) -> Bool {
        theme == other.theme && variant == other.variant && scale == other.scale && palette == other.palette
    }

    /// The variant `appearance` asks for, reading the system's for `.system`.
    static func variant(for appearance: Appearance) -> Variant {
        switch appearance {
        case .day: .day
        case .night: .night
        case .system: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .night : .day
        }
    }

    /// The attributes for the window's preferences.
    static func current(_ preferences: Preferences) -> ThemeAttributes {
        ThemeAttributes(
            theme: .builtIn(preferences.theme), variant: variant(for: preferences.appearance),
            scale: preferences.textScale,
            increasedContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast)
    }
}
