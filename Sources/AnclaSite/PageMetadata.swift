import AnclaCore
import Foundation

/// The parts of the site's index, in the order the index lists them.
public enum SiteSection: String, CaseIterable, Sendable, Comparable {
    case start = "Start"
    case guide = "Guide"
    case reference = "Reference"

    public static func < (lhs: SiteSection, rhs: SiteSection) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

/// What a page's front matter says about it: its title, the section that lists it and its place in that section.
public struct PageMetadata: Equatable, Sendable {
    public let title: String
    public let section: SiteSection
    public let order: Int

    public init(title: String, section: SiteSection, order: Int) {
        self.title = title
        self.section = section
        self.order = order
    }
}

public enum PageMetadataError: Error, Equatable, CustomStringConvertible {
    case noFrontMatter
    case missing(key: String)
    case invalid(key: String, value: String)

    public var description: String {
        switch self {
        case .noFrontMatter: "the page has no YAML front matter"
        case .missing(let key): "the front matter has no `\(key)`"
        case .invalid(let key, let value): "the front matter's `\(key)` cannot be \"\(value)\""
        }
    }
}

extension PageMetadata {
    /// Reads `title`, `section` and `order` from the YAML front matter of `document`. Each is one `key: value` line;
    /// a value may be wrapped in single or double quotes. Other keys are ignored.
    public init(_ document: MarkdownDocument) throws(PageMetadataError) {
        guard let frontMatter = document.frontMatter, frontMatter.format == .yaml else { throw .noFrontMatter }
        let values = Self.values(document.text.substring(frontMatter.range))
        guard let title = values["title"], !title.isEmpty else { throw .missing(key: "title") }
        guard let sectionName = values["section"] else { throw .missing(key: "section") }
        guard let section = SiteSection(rawValue: sectionName) else {
            throw .invalid(key: "section", value: sectionName)
        }
        guard let orderText = values["order"] else { throw .missing(key: "order") }
        guard let order = Int(orderText) else { throw .invalid(key: "order", value: orderText) }
        self.init(title: title, section: section, order: order)
    }

    /// The `key: value` lines between the `---` fences, values trimmed and unquoted.
    static func values(_ frontMatter: String) -> [String: String] {
        var values: [String: String] = [:]
        for rawLine in frontMatter.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line != "---", !line.hasPrefix("#"), let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == "\"" || first == "'", value.last == first {
                value = String(value.dropFirst().dropLast())
            }
            if !key.isEmpty, values[key] == nil { values[key] = value }
        }
        return values
    }
}
