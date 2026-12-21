import AnclaCore
import Foundation

/// A note or folder of the notes folder moving into another folder, or getting a new name in its own: where it may
/// go, what moves along with it, and the record that takes the move back and makes it again.
public struct NoteMove: Sendable, Equatable {
    public enum Problem: Error, Equatable, Sendable {
        /// The item already sits in that folder.
        case sameFolder
        /// A folder into itself or into a folder it holds.
        case intoItself
        /// The folder holds an item with this name, letter case aside.
        case exists(String)
    }

    public let move: LinkRewriter.Move

    public init(move: LinkRewriter.Move) {
        self.move = move
    }

    /// Why the item at `path` cannot move into `folder` (`""` is the root), whatever the folder holds; nil when it
    /// can. A note cannot move into the folder named after it beside it, which moves with it, or into a folder
    /// inside that one.
    public static func problem(moving path: String, to folder: String) -> Problem? {
        if folder == path || folder.hasPrefix(path + "/") { return .intoItself }
        if let companion = companionPath(of: path), folder == companion || folder.hasPrefix(companion + "/") {
            return .intoItself
        }
        if ImagePlacement.parent(of: path) == folder { return .sameFolder }
        return nil
    }

    /// The path of the folder named after the note at `path`, beside it: `garden/beans` for `garden/beans.md`.
    /// Nil when `path` is not a markdown note or its name has nothing before the extension.
    public static func companionPath(of path: String) -> String? {
        guard LinkResolver.isMarkdown(path) else { return nil }
        var stem = (lastComponent(path) as NSString).deletingPathExtension
        while stem.unicodeScalars.first == "." { stem.unicodeScalars.removeFirst() }
        guard !stem.isEmpty else { return nil }
        return join(ImagePlacement.parent(of: path), stem)
    }

    /// The folders of `folders` that the item at `path` can move to, in their order, keeping those whose path
    /// holds `filter` (letter case and accents aside) when it is not empty. `""`, the root, is kept when it is in
    /// `folders` and `filter` is empty or `rootName` holds it.
    public static func destinations(
        moving path: String, among folders: [String], filter: String = "", rootName: String = ""
    ) -> [String] {
        let wanted = filter.trimmingCharacters(in: .whitespaces)
        func matches(_ text: String) -> Bool {
            wanted.isEmpty || text.range(of: wanted, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return folders.filter { folder in
            problem(moving: path, to: folder) == nil && matches(folder.isEmpty ? rootName : folder)
        }
    }

    /// The move of the item at `path` into `folder`. A note takes along the folder named after it beside it,
    /// whatever that folder holds, and a folder takes along the note named after it beside it; when `folder` has an
    /// item named like either of them, nothing moves. `readmeOf` is the folder whose links open the note that
    /// moves: the item itself, or the note moving with a folder. Throws `Problem`, or the error of reading a folder.
    public static func plan(
        moving path: String, to folder: String, readmeOf: String? = nil, files: RepositoryFiles
    ) throws -> NoteMove {
        if let problem = problem(moving: path, to: folder) { throw problem }
        let kind = try files.kind(of: path)
        let taken = try files.names(in: folder)
        let name = lastComponent(path)
        if isTaken(name, among: taken) { throw Problem.exists(name) }
        var items = [LinkRewriter.Move.Item(
            path: path, newPath: join(folder, name), readmeOf: kind == .file ? readmeOf : nil)]
        if kind == .file, let companion = try companionFolder(of: path, files: files) {
            let companionName = lastComponent(companion)
            if isTaken(companionName, among: taken) { throw Problem.exists(companionName) }
            items.append(LinkRewriter.Move.Item(path: companion, newPath: join(folder, companionName)))
        } else if kind == .folder, let companion = try companionNote(of: path, files: files) {
            let companionName = lastComponent(companion)
            if isTaken(companionName, among: taken) { throw Problem.exists(companionName) }
            items.append(LinkRewriter.Move.Item(
                path: companion, newPath: join(folder, companionName), readmeOf: readmeOf))
        }
        return NoteMove(move: LinkRewriter.Move(items))
    }

    /// The rename of the item at `path` to `name`, in the same folder: a move within its parent. A note's folder
    /// named after it beside it gets the note's new name without its extension, and a folder's note named after
    /// it gets the folder's new name followed by the note's own extension. When either new name cannot be used,
    /// nothing is renamed. `readmeOf` is the folder whose links open the note that is renamed: the item itself, or
    /// the note renamed with a folder. Throws `Problem.exists` for a name in use, letter case aside, unless it is the
    /// item's own name; `ItemName.Problem` for another unusable name; or the error of reading a folder.
    public static func plan(
        renaming path: String, to name: String, readmeOf: String? = nil, files: RepositoryFiles
    ) throws -> NoteMove {
        let parent = ImagePlacement.parent(of: path)
        let kind = try files.kind(of: path)
        let siblings = try files.names(in: parent)
        func check(_ name: String, current: String) throws {
            switch ItemName.problem(name, siblings: siblings, current: current) {
            case nil: return
            case .exists: throw Problem.exists(name)
            case let problem?: throw problem
            }
        }
        try check(name, current: lastComponent(path))
        let newPath = join(parent, name)
        var items = [LinkRewriter.Move.Item(path: path, newPath: newPath, readmeOf: kind == .file ? readmeOf : nil)]
        if kind == .file, let companion = try companionFolder(of: path, files: files),
           let newCompanion = companionPath(of: newPath)
        {
            try check(lastComponent(newCompanion), current: lastComponent(companion))
            items.append(LinkRewriter.Move.Item(path: companion, newPath: newCompanion))
        } else if kind == .folder, let companion = try companionNote(of: path, files: files) {
            let companionName = name + "." + (lastComponent(companion) as NSString).pathExtension
            try check(companionName, current: lastComponent(companion))
            items.append(LinkRewriter.Move.Item(path: companion, newPath: join(parent, companionName), readmeOf: readmeOf))
        }
        return NoteMove(move: LinkRewriter.Move(items))
    }

    /// The name of a new note in `folder`: `base` with `fileExtension`, numbered when needed, taken by no item of the
    /// folder and by no folder named like it without its extension, so the new note has no folder named after it.
    /// Throws the error of reading the folder.
    public static func newNoteName(
        _ base: String, fileExtension: String = "md", in folder: String, files: RepositoryFiles
    ) throws -> String {
        let names = try files.names(in: folder)
        let folders = names.filter { (try? files.kind(of: join(folder, $0))) == .folder }
        return ItemName.unique(base, fileExtension: fileExtension, among: names, avoidingStems: folders)
    }

    /// The name of a new folder in `folder`: `base`, numbered when needed, taken by no item of the folder and by no
    /// markdown note named like it followed by an extension, so the new folder has no note named after it. Throws
    /// the error of reading the folder.
    public static func newFolderName(_ base: String, in folder: String, files: RepositoryFiles) throws -> String {
        let names = try files.names(in: folder)
        let notes = names.filter { name in
            LinkResolver.isMarkdown(name) && (try? files.kind(of: join(folder, name))) == .file
        }
        return ItemName.unique(base, among: names, avoidingStems: notes.map { ($0 as NSString).deletingPathExtension })
    }

    /// The folder named after the note at `note`, beside it, when there is one with exactly that name. Throws the
    /// error of reading the note's folder.
    public static func companionFolder(of note: String, files: RepositoryFiles) throws -> String? {
        guard let companion = companionPath(of: note),
              try files.names(in: ImagePlacement.parent(of: note)).contains(lastComponent(companion)),
              (try? files.kind(of: companion)) == .folder
        else { return nil }
        return companion
    }

    /// The note named after the folder at `folder`, beside it: `garden/beans.md` for `garden/beans`. A markdown
    /// note whose name is exactly the folder's followed by an extension; `.md` is preferred when there are several.
    /// Throws the error of reading the folder's parent.
    public static func companionNote(of folder: String, files: RepositoryFiles) throws -> String? {
        let parent = ImagePlacement.parent(of: folder)
        let name = lastComponent(folder)
        let candidates = try files.names(in: parent).filter { candidate in
            candidate.unicodeScalars.first != "." && candidate != name
                && (candidate as NSString).deletingPathExtension == name
                && LinkResolver.isMarkdown(candidate)
                && (try? files.kind(of: join(parent, candidate))) == .file
        }.sorted()
        guard let note = candidates.first(where: { $0 == name + ".md" }) ?? candidates.first else { return nil }
        return join(parent, note)
    }

    /// What a move changed: enough to take it back and make it again.
    public struct Record: Sendable, Equatable {
        /// A note whose links the move rewrote.
        public struct Rewrite: Sendable, Equatable {
            /// The note's path after the move.
            public let path: String
            public let before: Data
            public let after: Data
        }

        public let move: LinkRewriter.Move
        public let rewrites: [Rewrite]
        /// Notes whose links were left as they were because they could not be read, written or parsed as UTF-8.
        public let failed: Int

        /// Every path the move touched, before and after it.
        public var changedPaths: [String] {
            move.items.flatMap { [$0.path, $0.newPath] } + rewrites.map(\.path)
        }

        /// Moves the items back, then gives the rewritten notes their bytes from before the move, except those that
        /// changed since. Returns how many notes were left as they are. Throws when an item cannot move back; the
        /// items that did go back move again, so the folder stays as it was.
        public func undo(files: RepositoryFiles) throws -> Int {
            try Self.apply(move.reversed, files: files)
            let back = move.reversed
            var skipped = 0
            for rewrite in rewrites {
                let path = back.moved(rewrite.path)
                guard (try? files.read(path)) == rewrite.after, (try? files.write(rewrite.before, to: path)) != nil else {
                    skipped += 1
                    continue
                }
            }
            return skipped
        }

        /// Moves the items again, then rewrites the notes again, except those that changed since. Returns how many
        /// notes were left as they are.
        public func redo(files: RepositoryFiles) throws -> Int {
            try Self.apply(move, files: files)
            var skipped = 0
            for rewrite in rewrites {
                guard (try? files.read(rewrite.path)) == rewrite.before,
                      (try? files.write(rewrite.after, to: rewrite.path)) != nil
                else {
                    skipped += 1
                    continue
                }
            }
            return skipped
        }

        /// Moves every item, or none: the items moved before one that fails go back.
        static func apply(_ move: LinkRewriter.Move, files: RepositoryFiles) throws {
            var done: [LinkRewriter.Move.Item] = []
            do {
                for item in move.items {
                    try NoteMove.place(item.path, at: item.newPath, files: files)
                    done.append(item)
                }
            } catch {
                for item in done.reversed() { try? NoteMove.place(item.newPath, at: item.path, files: files) }
                throw error
            }
        }
    }

    /// Moves the item at `path` to `newPath`. Within one folder this is a rename, which also takes a new spelling
    /// of the same name's letter case.
    private static func place(_ path: String, at newPath: String, files: RepositoryFiles) throws {
        if ImagePlacement.parent(of: path) == ImagePlacement.parent(of: newPath) {
            try files.rename(path, to: lastComponent(newPath))
        } else {
            try files.move(path, to: newPath)
        }
    }

    /// Moves the items, then rewrites the links of `notes`, given by their paths before the move: the notes that
    /// move, whose relative links are written from their new folder, and notes linking to what moves. Nothing
    /// moves when one item cannot.
    public func run(rewriting notes: [String], files: RepositoryFiles, parser: MarkdownParser = MarkdownParser()) throws
        -> Record
    {
        try Record.apply(move, files: files)
        var rewrites: [Record.Rewrite] = []
        var failed = 0
        for note in Set(notes).sorted() {
            let path = move.moved(note)
            do {
                let bytes = try files.read(path)
                guard let result = LinkRewriter.rewrite(bytes, notePath: note, move: move, parser: parser) else {
                    failed += 1
                    continue
                }
                guard result.changes > 0 else { continue }
                try files.write(result.bytes, to: path)
                rewrites.append(Record.Rewrite(path: path, before: bytes, after: result.bytes))
            } catch {
                failed += 1
            }
        }
        return Record(move: move, rewrites: rewrites, failed: failed)
    }

    private static func lastComponent(_ path: String) -> String {
        guard let slash = path.unicodeScalars.lastIndex(of: "/") else { return path }
        return String(String.UnicodeScalarView(path.unicodeScalars[path.unicodeScalars.index(after: slash)...]))
    }

    private static func join(_ folder: String, _ name: String) -> String {
        folder.isEmpty ? name : folder + "/" + name
    }

    private static func isTaken(_ name: String, among taken: [String]) -> Bool {
        let folded = fold(name)
        return taken.contains { fold($0) == folded }
    }

    private static func fold(_ name: String) -> String {
        name.folding(options: [.caseInsensitive], locale: nil).precomposedStringWithCanonicalMapping
    }
}
