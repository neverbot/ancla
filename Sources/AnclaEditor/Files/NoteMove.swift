import AnclaCore
import Foundation

/// A note or folder of the notes folder moving into another folder: where it may go, what moves along with it, and
/// the record that takes the move back and makes it again.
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
    /// can.
    public static func problem(moving path: String, to folder: String) -> Problem? {
        if folder == path || folder.hasPrefix(path + "/") { return .intoItself }
        if ImagePlacement.parent(of: path) == folder { return .sameFolder }
        return nil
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

    /// The move of the item at `path` into `folder`. A note takes along the folder named after it beside it, where
    /// its images go by default, when that folder holds only images and `folder` has no item with its name.
    /// `readmeOf` is the folder whose links open the note. Throws `Problem`, or the error of reading a folder.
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
        if kind == .file, let images = imageFolder(of: path, files: files), problem(moving: images, to: folder) == nil,
           !isTaken(lastComponent(images), among: taken)
        {
            items.append(LinkRewriter.Move.Item(path: images, newPath: join(folder, lastComponent(images))))
        }
        return NoteMove(move: LinkRewriter.Move(items))
    }

    /// The folder named after the note at `note`, beside it, when it holds images and nothing else but hidden files.
    public static func imageFolder(of note: String, files: RepositoryFiles) -> String? {
        let folder = ImagePlacement(choice: .namedAfterNote).folder(forNote: note)
        guard folder != note, (try? files.kind(of: folder)) == .folder, let names = try? files.names(in: folder) else {
            return nil
        }
        let shown = names.filter { $0.unicodeScalars.first != "." }
        guard !shown.isEmpty else { return nil }
        for name in shown {
            guard ImageNaming.isImage(name), (try? files.kind(of: folder + "/" + name)) == .file else { return nil }
        }
        return folder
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
                    try files.move(item.path, to: item.newPath)
                    done.append(item)
                }
            } catch {
                for item in done.reversed() { try? files.move(item.newPath, to: item.path) }
                throw error
            }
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
