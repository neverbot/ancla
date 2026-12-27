import AnclaCore
import Foundation

public enum Visibility: Equatable, Hashable, Sendable {
    /// Visible in Muted.
    case dimmed
    /// Takes no space: tiny font, clear colour. The characters stay in the text.
    case hidden
    /// Keeps its width but is not drawn as text: something else is drawn there (a task box, a rule).
    case replaced
}

/// Markup the editor dims or hides: characters that are part of the syntax, not of the text they mark up.
public struct Marker: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case heading, emphasis, code, link, image, autolink, wiki, quote, list, task, fence, tablePipe, tableDelimiter,
             thematicBreak, escape, frontMatter, definition
        /// The four columns that indent a line of an indented code block.
        case codeIndent
    }

    public let kind: Kind
    public let range: UTF16Range
    /// The element the marker belongs to. While it touches a line covered by the selection the marker is dimmed.
    public let owner: UTF16Range
    public let offCaret: Visibility

    public init(kind: Kind, range: UTF16Range, owner: UTF16Range, offCaret: Visibility) {
        self.kind = kind
        self.range = range
        self.owner = owner
        self.offCaret = offCaret
    }
}

public enum ColumnAlignment: Equatable, Sendable { case left, center, right }

public struct StyleRun: Equatable, Sendable {
    public enum Role: Equatable, Sendable {
        case heading(level: Int)
        case emphasis, strong, strikethrough, codeSpan, math
        case codeBlock(language: String?)
        case frontMatter, blockQuote, thematicBreak
        /// Index into `StylePlan.links`; the range is the link text.
        case link(Int)
        /// Index into `StylePlan.images`; the range is the whole image.
        case image(Int)
        /// A list item's first line; `prefix` runs from the line start to the start of its content. Inside a quote
        /// the prefix includes the quote marker, so its width is not the item's hanging indent.
        case listItem(prefix: UTF16Range)
        /// The text of a task item.
        case task(done: Bool)
        /// The three characters `[ ]` or `[x]`.
        case taskBox(done: Bool)
        /// A header or body row of `StylePlan.tables[table]`.
        case tableRow(table: Int)
    }

    public let role: Role
    public let range: UTF16Range

    public init(role: Role, range: UTF16Range) {
        self.role = role
        self.range = range
    }
}

public struct PlannedLink: Equatable, Sendable {
    public let link: Link
    public let range: UTF16Range
    /// The part that stays visible when the markup hides.
    public let textRange: UTF16Range
}

public struct PlannedImage: Equatable, Sendable {
    public let link: Link
    public let range: UTF16Range
    public let altRange: UTF16Range
    /// The image is the only thing on its line, so it can be drawn as a block.
    public let isAlone: Bool
}

public struct PlannedTable: Equatable, Sendable {
    public let range: UTF16Range
    /// The header and body rows; the delimiter row is not a row.
    public let rows: [UTF16Range]
    public let alignments: [ColumnAlignment]
    /// Cell ranges per row, header first; the delimiter row is not a row.
    public let cells: [[UTF16Range]]
}

/// A formula: `$…$` or `$$…$$` math, or a fenced code block whose language is `math`.
public struct PlannedMath: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Inside a line of text.
        case inline
        /// `$$…$$` with its lines to itself.
        case display
        /// A fenced code block whose language is `math`.
        case fenced
    }

    public let kind: Kind
    /// The whole formula: dollars included, or the block's lines from fence to fence.
    public let range: UTF16Range
    /// The TeX between the delimiters.
    public let source: UTF16Range

    public init(kind: Kind, range: UTF16Range, source: UTF16Range) {
        self.kind = kind
        self.range = range
        self.source = source
    }

    /// Drawn as a block of its own, centred in the column.
    public var isBlock: Bool { kind != .inline }
}

/// A fenced code block whose language is `mermaid`: a diagram.
public struct PlannedDiagram: Equatable, Sendable {
    /// The block's lines from fence to fence.
    public let range: UTF16Range
    /// The diagram's source between the fences.
    public let source: UTF16Range

    public init(range: UTF16Range, source: UTF16Range) {
        self.range = range
        self.source = source
    }
}

public struct PlannedHeading: Equatable, Sendable {
    public let slug: String
    public let range: UTF16Range
}

/// Everything the editor styles in one note, in UTF-16 ranges of its text.
public struct StylePlan: Equatable, Sendable {
    public var runs: [StyleRun] = []
    public var markers: [Marker] = []
    public var links: [PlannedLink] = []
    public var images: [PlannedImage] = []
    public var tables: [PlannedTable] = []
    public var headings: [PlannedHeading] = []
    /// In text order.
    public var math: [PlannedMath] = []
    /// In text order.
    public var diagrams: [PlannedDiagram] = []
    public init() {}
}
