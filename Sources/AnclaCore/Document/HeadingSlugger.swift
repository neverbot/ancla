/// github-slugger 2.0.0, the algorithm GitHub uses for heading anchors; callers pass the heading's rendered text (markup already removed).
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
                let afterLetter = index > 0 && isLetter(scalars[index - 1])
                let beforeLetter = index + 1 < scalars.count && isLetter(scalars[index + 1])
                result.append(afterLetter && !beforeLetter ? "\u{3C2}" : "\u{3C3}")
            } else {
                result.append(contentsOf: scalar.properties.lowercaseMapping.unicodeScalars)
            }
        }
        return result
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }
}
