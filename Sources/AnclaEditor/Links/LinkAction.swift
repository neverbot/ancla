import AnclaCore
import Foundation

/// Why a link click does nothing.
public enum LinkRefusal: Equatable, Sendable {
    /// The link does not lead anywhere in the folder.
    case broken(LinkProblem)
    /// An external link whose scheme the app never opens.
    case unsupportedScheme
}

/// What a click on a link does.
public enum LinkAction: Equatable, Sendable {
    case openNote(path: String, fragment: String?)
    /// A file in the folder that is not a note; it opens in its default app.
    case openFile(path: String)
    /// A folder without a readme.
    case revealFolder(path: String)
    case openURL(URL)
    case refuse(LinkRefusal)

    /// The only schemes of external links that open.
    public static let openableSchemes: Set<String> = ["http", "https", "mailto"]

    /// A folder whose name matches only ignoring case opens its readme, as the disk does, while its problem stays
    /// reported where problems are shown.
    public static func `for`(_ check: RepositoryIndex.LinkCheck) -> LinkAction {
        if let readme = check.resolution.caseMismatchedReadme { return .openNote(path: readme, fragment: nil) }
        if let problem = check.problem { return .refuse(.broken(problem)) }
        switch check.resolution {
        case .note(let path, let fragment): return .openNote(path: path, fragment: fragment)
        case .file(let path): return .openFile(path: path)
        case .directory(let path): return .revealFolder(path: path)
        case .external(let raw):
            guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
                  openableSchemes.contains(scheme)
            else { return .refuse(.unsupportedScheme) }
            return .openURL(url)
        case .caseMismatch: return .refuse(.broken(.caseMismatch))
        case .missing: return .refuse(.broken(.missing))
        case .ambiguous: return .refuse(.broken(.ambiguous))
        case .outsideRepository: return .refuse(.broken(.outsideRepository))
        }
    }
}
