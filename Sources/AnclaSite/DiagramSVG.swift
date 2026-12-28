import AnclaDiagrams
import AnclaEditor
import CoreText
import Foundation
import MermaidLayout

public enum DiagramSVGError: Error, CustomStringConvertible {
    case cannotDraw(firstLine: String, reason: String)

    public var description: String {
        switch self {
        case .cannotDraw(let firstLine, let reason): "the diagram \"\(firstLine)\" cannot be drawn: \(reason)"
        }
    }
}

/// Draws `mermaid` blocks as inline SVG in the default theme's day and night tones, labels measured in the page's
/// font, so the page shows the one that matches the reader's appearance.
public struct DiagramSVG {
    /// The point size of labels, close to the page's text.
    public static let textSize = 13.0
    let fontName: String

    /// Labels are measured in the face named `fontName`, which must be registered with Core Text.
    public init(fontName: String = "IBMPlexMono") {
        self.fontName = fontName
    }

    /// A figure holding the day and the night drawing of `source`.
    public func figure(_ source: String) throws -> String {
        guard source.utf16.count <= Diagrams.maxSourceLength else {
            throw DiagramSVGError.cannotDraw(firstLine: Self.firstLine(source), reason: "too long")
        }
        guard let diagram = MermaidParser.parse(source) else {
            let reason = MermaidParser.diagnose(source).first { $0.severity == .error }?.message ?? "unreadable"
            throw DiagramSVGError.cannotDraw(firstLine: Self.firstLine(source), reason: reason)
        }
        let label = MermaidAltText.describe(diagram)
        var html = "<figure class=\"diagram\">\n"
        for variant in Variant.allCases {
            guard let svg = svg(diagram, variant: variant) else {
                throw DiagramSVGError.cannotDraw(firstLine: Self.firstLine(source), reason: "nothing to draw")
            }
            let opening = "<svg class=\"\(variant.rawValue)\" role=\"img\" aria-label=\"\(escapeHTML(label))\""
            html += svg.replacingOccurrences(of: "<svg", with: opening, options: .anchored) + "\n"
        }
        return html + "</figure>\n"
    }

    func svg(_ diagram: MermaidDiagram, variant: Variant) -> String? {
        let palette = Theme.builtIn(.typewriter).palette(variant, increasedContrast: false)
        let style = DiagramStyle(palette: palette, variant: variant, fontFamily: nil, textSize: Self.textSize)
        let theme = RenderTheme(
            ink: Self.color(style.ink), accent: Self.color(style.accent), canvas: Self.color(style.canvas),
            hairline: Self.color(style.hairline), secondaryText: Self.color(style.secondaryText),
            tertiaryText: Self.color(style.tertiaryText), palette: style.series.map(Self.color),
            prefersDark: style.isDark)
        let fontName = fontName
        let measure: DiagramTextMeasurer = { text, size in Self.measure(text, size: size, fontName: fontName) }
        let spacing = DiagramSpacing(textScale: CGFloat(style.textScale))
        guard let scene = RenderScene.from(diagram, theme: theme, measure: measure, spacing: spacing),
              scene.size.width > 0, scene.size.height > 0 else { return nil }
        return SVGRenderer.svg(scene)
    }

    /// The size of `text` set in `fontName` at `size` points; `<br>` and line breaks start new lines.
    static func measure(_ text: String, size: Double, fontName: String) -> CGSize {
        let font = CTFontCreateWithName(fontName as CFString, CGFloat(size), nil)
        var normalized = text
        for breakTag in ["<br/>", "<br />", "<br>"] {
            normalized = normalized.replacingOccurrences(of: breakTag, with: "\n", options: .caseInsensitive)
        }
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font), leading = CTFontGetLeading(font)
        var width: CGFloat = 0
        for line in lines {
            let attributed = NSAttributedString(
                string: String(line), attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            let ctLine = CTLineCreateWithAttributedString(attributed)
            width = max(width, CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil)))
        }
        return CGSize(width: ceil(width), height: ceil(CGFloat(lines.count) * (ascent + descent + leading)))
    }

    static func color(_ rgb: RGB) -> DiagramColor {
        DiagramColor(red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255)
    }

    static func firstLine(_ source: String) -> String {
        source.split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }
}
