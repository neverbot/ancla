import AnclaCore
import Foundation

/// Images left in the image folders of saved notes that no note links to any more. Only the folders images of those
/// notes go to are looked at, never the rest of the repository, and only raster images that are regular files there.
/// Nothing here decides on its own to delete: `remove` deletes what the user chose.
public enum UnusedImages {
    /// Notes the index left out are searched for image names up to this size; a larger one stops the offer.
    public static let maxUnreadNoteSize = 64 << 20

    /// What links reach: the paths every readable link resolves to, and the bytes of the notes the index could not
    /// read (another encoding, too large), in which any mention of an image's name counts as a link.
    public struct Linked: Sendable {
        /// Paths as `key(_:)` spells them.
        public var paths: Set<String>
        /// The bytes of the unread notes, ASCII letters lowercased.
        public var unreadNotes: [Data]

        public init(paths: Set<String> = [], unreadNotes: [Data] = []) {
            self.paths = paths
            self.unreadNotes = unreadNotes.map(UnusedImages.lowercasedASCII)
        }

        /// Whether a link reaches `path`, or an unread note mentions its name, plainly or percent-encoded.
        public func contains(_ path: String) -> Bool {
            if paths.contains(UnusedImages.key(path)) { return true }
            guard !unreadNotes.isEmpty else { return false }
            let name = (path as NSString).lastPathComponent
            var needles = [UnusedImages.lowercasedASCII(Data(name.utf8))]
            if let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), encoded != name {
                needles.append(UnusedImages.lowercasedASCII(Data(encoded.utf8)))
            }
            return unreadNotes.contains { note in needles.contains { note.range(of: $0) != nil } }
        }
    }

    /// What links reach now: the indexed notes' links and the links of `openTexts`, the current text of notes open
    /// in the app by path, resolved against the index, and the bytes of the notes the index left out, read with
    /// `read`. Nil when one of those cannot be read, since it may link to any image.
    public static func linkedPaths(
        index: RepositoryIndex, openTexts: [String: String], parser: MarkdownParser = MarkdownParser(),
        read: (String) throws -> Data
    ) -> Linked? {
        var unread: [Data] = []
        for file in index.unreadable where openTexts[file.path] == nil {
            guard let data = try? read(file.path) else { return nil }
            unread.append(data)
        }
        var linked: Set<String> = []
        func add(_ resolution: LinkResolution) {
            switch resolution {
            case .file(let path), .note(let path, _), .directory(let path), .missing(let path):
                linked.insert(key(path))
            case .caseMismatch(let written, let actual):
                linked.insert(key(written))
                linked.insert(key(actual))
            case .ambiguous(let paths):
                for path in paths { linked.insert(key(path)) }
            case .external, .outsideRepository:
                break
            }
        }
        // Text shaped like a link with an unescaped space in its destination counts too: it names the file.
        for link in index.links + index.unescapedSpaces { add(link.resolution) }
        for (path, text) in openTexts {
            let summary = MarkdownDocument(text: SourceText(text), parser: parser).summary
            for link in summary.links + summary.unescapedSpaces { add(index.resolver.resolve(link, from: path)) }
        }
        return Linked(paths: linked, unreadNotes: unread)
    }

    /// The folders images of `notes` go to: the one `placement` gives each markdown note, and the folder named after
    /// it beside it. Sorted, each once.
    public static func folders(of notes: [String], placement: ImagePlacement) -> [String] {
        var folders: Set<String> = []
        for note in notes where LinkResolver.isMarkdown(note) {
            folders.insert(placement.folder(forNote: note))
            if let companion = NoteMove.companionPath(of: note) { folders.insert(companion) }
        }
        return folders.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    /// The images directly inside the image folders of `notes` that nothing in `linked` reaches, sorted. A folder
    /// that cannot be listed (missing, or a symbolic link) offers nothing; neither do symbolic links, folders,
    /// hidden files and files of other types. `excluding` lists images the user chose to keep.
    public static func candidates(
        notes: [String], placement: ImagePlacement, linked: Linked, files: RepositoryFiles,
        excluding kept: Set<String> = []
    ) -> [String] {
        var found: [String] = []
        for folder in folders(of: notes, placement: placement) {
            guard let names = try? files.names(in: folder) else { continue }
            for name in names where isImageName(name) {
                let path = folder.isEmpty ? name : folder + "/" + name
                guard !kept.contains(path), !linked.contains(path),
                      (try? files.kind(of: path)) == .file
                else { continue }
                found.append(path)
            }
        }
        return found.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    /// The paths of `paths` that are still raster images on disk, as regular files, that nothing in `linked` reaches.
    public static func stillUnused(_ paths: [String], linked: Linked, files: RepositoryFiles) -> [String] {
        paths.filter { path in
            let name = (path as NSString).lastPathComponent
            return isImageName(name) && !linked.contains(path) && (try? files.kind(of: path)) == .file
        }
    }

    /// Deletes the regular files at `paths`, then each folder that held them once it is empty (never the root).
    /// Returns the paths of what was removed, files and folders. A file that is now a symbolic link or anything but
    /// a regular file is left alone.
    public static func remove(_ paths: [String], files: RepositoryFiles) -> [String] {
        var removed: [String] = []
        var folders: Set<String> = []
        for path in paths where (try? files.removeFile(path)) != nil {
            removed.append(path)
            let folder = ImagePlacement.parent(of: path)
            if !folder.isEmpty { folders.insert(folder) }
        }
        for folder in folders.sorted(by: { $0.utf8.count > $1.utf8.count })
        where (try? files.removeEmptyFolder(folder)) != nil {
            removed.append(folder)
        }
        return removed
    }

    /// Whether `name` is a raster image the editor draws, and not hidden.
    public static func isImageName(_ name: String) -> Bool {
        guard name.unicodeScalars.first != ".", let dot = name.lastIndex(of: ".") else { return false }
        return ImageSource.rasterExtensions.contains(name[name.index(after: dot)...].lowercased())
    }

    static func lowercasedASCII(_ data: Data) -> Data {
        Data(data.map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 0x20 : $0 })
    }

    /// `path` compared without letter case and with composed accents, as a case-insensitive disk finds it.
    public static func key(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.folding(options: [.caseInsensitive], locale: nil)
    }
}
