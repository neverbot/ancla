import Foundation

/// Repository-relative paths read at the Unicode scalar level. A `/` followed by a combining mark is a single
/// `Character`, yet the file system still reads it as a separator, so paths are never split on characters.
enum RepositoryPath {
    static let separator: Unicode.Scalar = "/"

    /// The non-empty components between separators.
    static func components(_ path: String) -> [String] {
        path.unicodeScalars.split(separator: separator).map { String(String.UnicodeScalarView($0)) }
    }

    static func isRooted(_ path: String) -> Bool {
        path.unicodeScalars.first == separator
    }

    static func hasTrailingSeparator(_ path: String) -> Bool {
        path.unicodeScalars.last == separator
    }

    static func containsSeparator(_ path: String) -> Bool {
        path.unicodeScalars.contains(separator)
    }

    static func containsNul(_ path: String) -> Bool {
        path.utf8.contains(0)
    }

    /// `.` exactly, scalar for scalar.
    static func isCurrent(_ component: String) -> Bool {
        component.unicodeScalars.elementsEqual(".".unicodeScalars)
    }

    /// `..` exactly, scalar for scalar.
    static func isParent(_ component: String) -> Bool {
        component.unicodeScalars.elementsEqual("..".unicodeScalars)
    }

    /// The key two names share when they differ only in case.
    static func fold(_ name: String) -> String {
        name.folding(options: [.caseInsensitive], locale: nil)
    }
}
