/// GitHub's heading anchors: lowercase, spaces become hyphens, and only letters, marks, decimal digits,
/// connector punctuation and hyphens are kept. Callers pass the heading's rendered text (markup already removed).
/// One slugger per document: repeated titles get `-1`, `-2`… appended.
public struct HeadingSlugger: Sendable {
    /// Keyed by scalar values: canonically equivalent titles stay distinct, as in GitHub.
    private var occurrences: [[UInt32]: Int] = [:]

    public init() {}

    public mutating func slug(_ title: String) -> String {
        let original = Self.baseSlug(title)
        var result = original
        var key = Self.key(result)
        while occurrences[key] != nil {
            let originalKey = Self.key(original)
            let count = (occurrences[originalKey] ?? 0) + 1
            occurrences[originalKey] = count
            result = "\(original)-\(count)"
            key = Self.key(result)
        }
        occurrences[key] = 0
        return result
    }

    /// The slug of one title, without the numbering of repeats.
    public static func baseSlug(_ title: String) -> String {
        var slug = String.UnicodeScalarView()
        for scalar in lowercase(title) where !isRemovedFromSlug(scalar) {
            if scalar == " " {
                slug.append("-")
            } else {
                slug.append(scalar)
            }
        }
        return String(slug)
    }

    /// Whether GitHub drops `scalar` from a heading's anchor.
    static func isRemovedFromSlug(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == " " || scalar == "-" { return false }
        let properties = scalar.properties
        switch properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber, .connectorPunctuation:
            return false
        case .privateUse, .unassigned:
            return true
        default:
            return !properties.isAlphabetic
        }
    }

    private static func key(_ string: String) -> [UInt32] {
        string.unicodeScalars.map(\.value)
    }

    /// Full Unicode lowercasing as JavaScript does it: no normalisation, and a capital sigma that ends a word becomes a final sigma.
    private static func lowercase(_ title: String) -> [Unicode.Scalar] {
        let scalars = Array(title.unicodeScalars)
        var result: [Unicode.Scalar] = []
        result.reserveCapacity(scalars.count)
        for (index, scalar) in scalars.enumerated() {
            if scalar == "\u{3A3}" {
                result.append(isFinalSigma(at: index, in: scalars) ? "\u{3C2}" : "\u{3C3}")
            } else {
                result.append(contentsOf: scalar.properties.lowercaseMapping.unicodeScalars)
            }
        }
        return result
    }

    /// The Final_Sigma condition: a cased letter before (ignoring case-ignorable scalars), no cased letter after.
    private static func isFinalSigma(at index: Int, in scalars: [Unicode.Scalar]) -> Bool {
        var before = index - 1
        while before >= 0, scalars[before].properties.isCaseIgnorable { before -= 1 }
        guard before >= 0, scalars[before].properties.isCased else { return false }
        var after = index + 1
        while after < scalars.count, scalars[after].properties.isCaseIgnorable { after += 1 }
        return after >= scalars.count || !scalars[after].properties.isCased
    }
}
