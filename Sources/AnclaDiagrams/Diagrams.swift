import AnclaEditor
import AppKit
import MermaidLayout
import MermaidRender

/// Why a diagram's source shows as written.
public enum DiagramFailure: Error, Equatable, Sendable {
    /// Longer than `Diagrams.maxSourceLength`.
    case tooLong
    /// The first line names no diagram type the renderer knows; it may suggest a close one.
    case unknownType(String, suggestion: String?)
    /// The first line names a type the renderer knows, but the lines after it describe nothing it can draw.
    case unreadable(type: String)
    /// More connections than the renderer lays out.
    case tooManyConnections
    /// Blank, or a diagram with nothing in it.
    case nothingToDraw
    /// Laid out wider or taller than the renderer draws.
    case tooLarge
}

/// A diagram laid out and ready to draw. Its drawing is kept as vector instructions, run straight into the page's
/// context each time it is drawn, so it holds no bitmap and draws none.
public final class RenderedDiagram: @unchecked Sendable {
    /// In points at scale 1.
    public let size: CGSize
    /// What assistive apps read for it: its type and leading content.
    public let accessibilityLabel: String
    // Never mutated after init; it only reads the finished layout. Draws the diagram in `size`, from the origin, into
    // the current graphics context, whose y axis points down.
    private let drawing: (NSRect) -> Bool

    init?(image: NSImage) {
        // The renderer's image is a single drawing handler. Drawing the image itself makes AppKit keep a bitmap copy
        // of it for as long as the image lives.
        guard let handler = image.representations.lazy.compactMap({ $0 as? NSCustomImageRep }).first?.drawingHandler
        else { return nil }
        drawing = handler
        size = image.size
        accessibilityLabel = image.accessibilityDescription ?? ""
    }

    /// The scale that fits the diagram in `width` points: 1 when it fits, smaller when it is wider; never larger
    /// than 1.
    public func scale(toFit width: CGFloat) -> CGFloat {
        Diagrams.scale(width: size.width, toFit: width)
    }

    /// Draws the diagram filling `rect`, in a context whose y axis points down (a text view's).
    public func draw(in context: CGContext, rect: CGRect) {
        guard size.width > 0, size.height > 0 else { return }
        context.saveGState()
        context.clip(to: rect)
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: rect.width / size.width, y: rect.height / size.height)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        _ = drawing(NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }
}

/// Lays out diagram sources with the bundled renderer. Safe to call from any thread.
public enum Diagrams {
    /// Longer sources, in UTF-16 units, show as written, never laid out: layout time grows faster than the source.
    public static let maxSourceLength = 20_000

    /// The scale that fits `width` points in `available`: 1 when it fits, smaller when it is wider.
    public static func scale(width: CGFloat, toFit available: CGFloat) -> CGFloat {
        width > available && width > 0 ? max(available, 0) / width : 1
    }

    /// `source` laid out in `style`, or why it shows as written.
    public static func render(_ source: String, style: DiagramStyle) -> Result<RenderedDiagram, DiagramFailure> {
        guard source.utf16.count <= maxSourceLength else { return .failure(.tooLong) }
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(.nothingToDraw)
        }
        guard let (diagram, metadata) = MermaidParser.parseWithMetadata(source) else {
            return .failure(failure(source))
        }
        let theme = Self.theme(style)
        let spacing = DiagramSpacing(textScale: CGFloat(style.textScale))
        guard let string = MermaidRenderer.attachmentString(
                  diagram: diagram, title: metadata.title, theme: theme, spacing: spacing),
              string.length > 0,
              let attachment = string.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment,
              let image = attachment.image,
              image.size.width > 0, image.size.height > 0, image.size.width.isFinite, image.size.height.isFinite
        else {
            let empty = MermaidParser.diagnose(source).contains { $0.message.contains("nothing to draw") }
            return .failure(empty ? .nothingToDraw : .tooLarge)
        }
        guard let rendered = RenderedDiagram(image: image) else { return .failure(.tooLarge) }
        return .success(rendered)
    }

    /// Why the parser refuses `source`, read from its diagnostics.
    static func failure(_ source: String) -> DiagramFailure {
        let problem = MermaidParser.diagnose(source).first { $0.severity == .error }
        let message = problem?.message ?? ""
        if message.hasPrefix("source is empty") || message.hasPrefix("source contains only") { return .nothingToDraw }
        if message.hasPrefix("source is") { return .tooLong }
        if message.contains("edges; the cap is") { return .tooManyConnections }
        // The diagnostics quote the type as written, and a suggested type after it.
        let quoted = message.split(separator: "'", omittingEmptySubsequences: false).map(String.init)
        let name = quoted.count > 1 ? quoted[1] : Self.typeName(source)
        if message.hasPrefix("unknown diagram type") {
            let suggestion = message.contains("did you mean") && quoted.count > 3 ? quoted[3] : nil
            return .unknownType(name, suggestion: suggestion)
        }
        return .unreadable(type: name)
    }

    /// The first word of the first line that is neither blank nor a comment.
    static func typeName(_ source: String) -> String {
        let lines = source.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let header = lines.first { !$0.isEmpty && !$0.hasPrefix("%%") } ?? ""
        return String(header.split(separator: " ").first ?? "")
    }

    private static func theme(_ style: DiagramStyle) -> DiagramTheme {
        DiagramTheme(
            ink: color(style.ink), secondaryTextColor: color(style.secondaryText),
            tertiaryTextColor: color(style.tertiaryText), canvas: color(style.canvas), accent: color(style.accent),
            hairline: color(style.hairline), prefersDark: style.isDark, palette: style.series.map(color),
            fontFamily: style.fontFamily)
    }

    private static func color(_ rgb: RGB) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb.red) / 255, green: CGFloat(rgb.green) / 255, blue: CGFloat(rgb.blue) / 255,
                alpha: 1)
    }
}
