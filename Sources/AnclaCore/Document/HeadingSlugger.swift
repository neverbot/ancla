/// Heading anchors as GitHub generates them, so `note.md#section` links resolve the same in the app and on GitHub.
/// One slugger per document: repeated titles get `-1`, `-2`… appended.
public struct HeadingSlugger: Sendable {
    private var occurrences: [String: Int] = [:]

    public init() {}

    public mutating func slug(_ title: String) -> String {
        let original = Self.baseSlug(title)
        var result = original
        while occurrences[result] != nil {
            let count = (occurrences[original] ?? 0) + 1
            occurrences[original] = count
            result = "\(original)-\(count)"
        }
        occurrences[result] = 0
        return result
    }

    /// The slug of one title, without the numbering of repeats.
    public static func baseSlug(_ title: String) -> String {
        var slug = String.UnicodeScalarView()
        for scalar in title.lowercased().unicodeScalars {
            switch scalar {
            case " ":
                slug.append("-")
            case "-", "_":
                slug.append(scalar)
            default:
                switch scalar.properties.generalCategory {
                case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                     .nonspacingMark, .spacingMark, .enclosingMark,
                     .decimalNumber, .letterNumber, .otherNumber:
                    slug.append(scalar)
                default:
                    break
                }
            }
        }
        return String(slug)
    }
}
