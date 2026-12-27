import AnclaEditor
import Foundation

/// The colours, font and text size a diagram is drawn in, taken from a theme's palette in one variant.
public struct DiagramStyle: Hashable, Sendable {
    /// Labels, borders and arrows.
    public let ink: RGB
    /// Text one step quieter than ink: member rows, message text, legends.
    public let secondaryText: RGB
    /// The quietest text: ticks, section headers, indices.
    public let tertiaryText: RGB
    /// What the diagram sits on: the page, which shapes that cut out of lines are filled with.
    public let canvas: RGB
    /// Node tints (at low opacity), filled markers and the one filled shape some diagrams have, which carries
    /// white text.
    public let accent: RGB
    /// Gridlines, lifelines and dividers.
    public let hairline: RGB
    /// Colours of series, slices, sections and branches, in order.
    public let series: [RGB]
    public let isDark: Bool
    /// The family of every label; nil is the system font.
    public let fontFamily: String?
    /// The size of labels relative to the renderer's own sizes, which suit 12-point text.
    public let textScale: Double

    /// The text size the renderer's own label sizes suit.
    public static let baseTextSize = 12.0

    /// The style for `palette` in `variant`, labels in `fontFamily` scaled for text of `textSize` points.
    public init(palette: Palette, variant: Variant, fontFamily: String?, textSize: Double) {
        ink = palette.ink
        secondaryText = palette.ink.mixed(toward: palette.muted, fraction: 0.5)
        tertiaryText = palette.muted
        canvas = palette.paper
        accent = Self.accent(palette)
        hairline = palette.rule
        series = Self.seriesFractions.map { palette.ink.mixed(toward: palette.paper, fraction: $0) }
        isDark = variant == .night
        self.fontFamily = fontFamily
        textScale = textSize > 0 && textSize.isFinite ? textSize / Self.baseTextSize : 1
    }

    /// Ink, while white text on it stays readable (4.5:1); otherwise (dark pages) Muted moved toward Paper in steps
    /// of 5 % until it is.
    static func accent(_ palette: Palette) -> RGB {
        let white = RGB(hex: 0xffffff)
        if RGB.contrast(palette.ink, white) >= 4.5 { return palette.ink }
        var fraction = 0.0
        var result = palette.muted
        while RGB.contrast(result, white) < 4.5, fraction < 1 {
            fraction = min(fraction + 0.05, 1)
            result = palette.muted.mixed(toward: palette.paper, fraction: fraction)
        }
        return result
    }

    /// How far each series colour sits from Ink toward Paper: tones of the ink, neighbours far apart.
    static let seriesFractions: [Double] = [0, 0.45, 0.22, 0.6, 0.1, 0.34]
}
