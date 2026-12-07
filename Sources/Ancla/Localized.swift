import AnclaCore
import AnclaEditor
import Foundation

/// Display strings for engine values.
enum Localized {
    /// Why a link leads nowhere, in one sentence.
    static func linkProblem(_ problem: LinkProblem) -> String {
        switch problem {
        case .missing: String(localized: "No note at this path.")
        case .caseMismatch: String(localized: "The name differs only in letter case; it breaks on other systems.")
        case .outsideRepository: String(localized: "This link points outside the notes folder.")
        case .ambiguous: String(localized: "Several notes have this name.")
        case .missingAnchor: String(localized: "The note has no heading with this anchor.")
        case .unescapedSpace: String(localized: "The path has a space, so this is not a link. Put the path inside < >.")
        }
    }

    /// Why a click on a link does nothing.
    static func linkRefusal(_ refusal: LinkRefusal) -> String {
        switch refusal {
        case .broken(let problem): linkProblem(problem)
        case .unsupportedScheme: String(localized: "Links of this kind do not open.")
        }
    }

    /// The name of the encoding a note was read in.
    static func encodingName(_ encoding: NoteEncoding) -> String {
        switch encoding {
        case .utf8: String.localizedName(of: .utf8)
        case .utf8WithStrayBytes: String(localized: "UTF-8 with a few bytes that are not UTF-8")
        case .other(let other): String.localizedName(of: other)
        }
    }

    /// The name of a built-in theme.
    static func themeName(_ name: ThemeName) -> String {
        switch name {
        case .typewriter: String(localized: "Typewriter")
        case .paper: String(localized: "Paper")
        case .book: String(localized: "Book")
        case .sans: String(localized: "Sans")
        }
    }

    /// The name of an appearance choice.
    static func appearanceName(_ appearance: Appearance) -> String {
        switch appearance {
        case .system: String(localized: "System")
        case .day: String(localized: "Day")
        case .night: String(localized: "Night")
        }
    }
}
