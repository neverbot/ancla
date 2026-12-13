import Foundation

/// Where images added to a note are written, relative to the note or to the repository.
public enum ImageFolderChoice: String, CaseIterable, Sendable {
    /// `posts/hello.md` → `posts/hello/`.
    case namedAfterNote
    /// `posts/hello.md` → `posts/`.
    case besideNote
    /// `posts/hello.md` → `posts/<subfolder>/`.
    case subfolder
    /// Every note → `<folder>/` from the repository root.
    case repositoryFolder
}

/// The folder images go to: the choice, and the folder names typed for the choices that take one.
public struct ImagePlacement: Equatable, Sendable {
    public static let defaultSubfolder = "assets"
    public static let defaultRepositoryFolder = "images"

    public enum FolderProblem: Error, Equatable, Sendable {
        case empty
        case absolute
        /// A component that is empty, `.` or `..`, or that starts with a dot.
        case dotComponent
        case gitMetadata
        /// `:` or a control character.
        case forbiddenCharacter
    }

    public var choice: ImageFolderChoice
    /// The subfolder as typed; nil or invalid means `defaultSubfolder`.
    public var subfolder: String?
    /// The repository folder as typed; nil or invalid means `defaultRepositoryFolder`.
    public var repositoryFolder: String?

    public init(choice: ImageFolderChoice = .namedAfterNote, subfolder: String? = nil, repositoryFolder: String? = nil) {
        self.choice = choice
        self.subfolder = subfolder
        self.repositoryFolder = repositoryFolder
    }

    /// The folder path `typed` stands for: trimmed, without trailing slashes.
    public static func normalized(_ typed: String) -> String {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// Why `typed` cannot name a folder inside the repository; nil when it can.
    public static func problem(_ typed: String) -> FolderProblem? {
        let text = normalized(typed)
        if text.isEmpty { return .empty }
        if text.hasPrefix("/") { return .absolute }
        for component in text.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false) {
            let name = String(String.UnicodeScalarView(component))
            if name.lowercased() == ".git" { return .gitMetadata }
            if name.isEmpty || name.unicodeScalars.first == "." { return .dotComponent }
            if name.unicodeScalars.contains(where: { $0 == ":" || $0.value < 0x20 || $0.value == 0x7F }) {
                return .forbiddenCharacter
            }
            if name.trimmingCharacters(in: .whitespaces).isEmpty { return .dotComponent }
        }
        return nil
    }

    /// The subfolder used: the typed one when valid, else the default.
    public var effectiveSubfolder: String { Self.valid(subfolder) ?? Self.defaultSubfolder }

    /// The repository folder used: the typed one when valid, else the default.
    public var effectiveRepositoryFolder: String { Self.valid(repositoryFolder) ?? Self.defaultRepositoryFolder }

    private static func valid(_ typed: String?) -> String? {
        guard let typed, problem(typed) == nil else { return nil }
        return normalized(typed)
    }

    /// The repository-relative folder images of the note at `notePath` go to; `""` is the root.
    public func folder(forNote notePath: String) -> String {
        let parent = Self.parent(of: notePath)
        func join(_ folder: String, _ name: String) -> String { folder.isEmpty ? name : folder + "/" + name }
        switch choice {
        case .namedAfterNote:
            let name = (notePath as NSString).lastPathComponent
            var stem = (name as NSString).deletingPathExtension
            while stem.unicodeScalars.first == "." { stem.unicodeScalars.removeFirst() }
            return join(parent, stem.isEmpty ? Self.defaultRepositoryFolder : stem)
        case .besideNote:
            return parent
        case .subfolder:
            return join(parent, effectiveSubfolder)
        case .repositoryFolder:
            return effectiveRepositoryFolder
        }
    }

    /// The folder holding `path`, `""` for the root.
    public static func parent(of path: String) -> String {
        guard let slash = path.unicodeScalars.lastIndex(of: "/") else { return "" }
        return String(String.UnicodeScalarView(path.unicodeScalars[..<slash]))
    }
}
