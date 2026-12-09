/// Sizes of the side panels' text and rows, derived from the theme's body size at the current text scale.
public struct PanelType: Equatable, Sendable {
    /// Panel text against the body text.
    public static let ratio = 0.85
    /// Each step down from the panel text: backlink snippets one step, headers two.
    public static let step = 0.9
    /// Header letterspacing, in ems.
    public static let headerTracking = 0.08

    /// Note and folder names.
    public let size: Double
    /// Backlink snippets, folders beside a backlink and notices.
    public let smallSize: Double
    /// Panel headers, in capitals.
    public let headerSize: Double
    /// Height of a row in the note list.
    public let rowHeight: Double
    /// Indentation of each folder level in the note list.
    public let indent: Double
    /// Width of the column holding a folder's disclosure arrow.
    public let chevronWidth: Double
    /// Size of the disclosure arrow's symbol.
    public let chevronSize: Double
    /// Least width of the folder beside a backlink's note name when the name is cut to fit the row.
    public let folderMinimumWidth: Double

    /// `bodySize` is the theme's body size at scale 1.
    public init(bodySize: Double, scale: Double) {
        let size = (bodySize * scale * Self.ratio * 10).rounded() / 10
        self.size = size
        smallSize = (size * Self.step * 10).rounded() / 10
        headerSize = (size * Self.step * Self.step * 10).rounded() / 10
        rowHeight = (size * 1.6).rounded()
        indent = (size * 1.1).rounded()
        chevronWidth = (size * 1.1).rounded()
        chevronSize = (size * 0.72 * 10).rounded() / 10
        folderMinimumWidth = (smallSize * 6).rounded()
    }

    /// Letterspacing of a header, in points.
    public var headerKerning: Double { headerSize * Self.headerTracking }
}
