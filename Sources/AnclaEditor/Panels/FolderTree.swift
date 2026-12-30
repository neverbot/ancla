import AnclaCore
import Foundation

/// A folder, a note or another file in the note list.
public struct FolderNode: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case folder
        /// A markdown file.
        case note
        /// Any other file, listed only when the note list shows every file.
        case file
    }

    /// Repository-relative path: the folder's, or the file's with its extension.
    public let path: String
    /// What the list shows: the folder's name, a note's file name without `.md`/`.markdown`, or another file's
    /// whole name.
    public let name: String
    public let kind: Kind
    /// Folders first, then notes and files; empty for a note or a file.
    public let children: [FolderNode]
    /// A file other than a note, or a folder that the list shows only because it shows every file: one that holds
    /// something but no note at any depth.
    public let isSecondary: Bool

    public var id: String { path }
    public var isFolder: Bool { kind == .folder }
    public var isNote: Bool { kind == .note }

    public init(path: String, name: String, kind: Kind, children: [FolderNode], isSecondary: Bool = false) {
        self.path = path
        self.name = name
        self.kind = kind
        self.children = children
        self.isSecondary = isSecondary
    }
}

/// The note list: the folder's notes in their folders.
public enum FolderTree {
    /// The notes of `snapshot`, the folders that hold at least one note at any depth, and the folders that hold
    /// nothing at all; with `showingAllFiles`, every folder and file. Names starting with `.` never show. Each level
    /// lists folders first, then notes and files together, each in Finder's order (case-insensitive, numbers
    /// compared by value) of the names shown.
    public static func build(_ snapshot: RepositorySnapshot, showingAllFiles: Bool = false) -> [FolderNode] {
        children(of: "", in: snapshot, showingAllFiles: showingAllFiles)
    }

    private static func children(
        of folder: String, in snapshot: RepositorySnapshot, showingAllFiles: Bool
    ) -> [FolderNode] {
        var folders: [FolderNode] = []
        var files: [FolderNode] = []
        for entry in snapshot.entries[folder] ?? [] where entry.name.unicodeScalars.first != "." {
            let path = folder.isEmpty ? entry.name : folder + "/" + entry.name
            if entry.isDirectory {
                let inside = children(of: path, in: snapshot, showingAllFiles: showingAllFiles)
                // Without every file, the folders shown are exactly those that are not secondary.
                let isPrimary = inside.contains { !$0.isSecondary } || (snapshot.entries[path] ?? []).isEmpty
                if showingAllFiles || isPrimary {
                    folders.append(FolderNode(
                        path: path, name: entry.name, kind: .folder, children: inside, isSecondary: !isPrimary))
                }
            } else if LinkResolver.isMarkdown(entry.name) {
                let name = (entry.name as NSString).deletingPathExtension
                files.append(FolderNode(path: path, name: name, kind: .note, children: []))
            } else if showingAllFiles {
                files.append(FolderNode(path: path, name: entry.name, kind: .file, children: [], isSecondary: true))
            }
        }
        return sorted(folders) + sorted(files)
    }

    private static func sorted(_ nodes: [FolderNode]) -> [FolderNode] {
        nodes.sorted {
            switch $0.name.localizedStandardCompare($1.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: $0.path < $1.path
            }
        }
    }

    /// A line of the note list: a node and how many folders it sits in.
    public struct Row: Equatable, Sendable {
        public let node: FolderNode
        public let depth: Int
    }

    /// The nodes of `tree` that show when the folders whose paths are in `expanded` are open, in list order.
    public static func rows(_ tree: [FolderNode], expanded: Set<String>) -> [Row] {
        var result: [Row] = []
        var stack: [(node: FolderNode, depth: Int)] = tree.reversed().map { ($0, 0) }
        while let (node, depth) = stack.popLast() {
            result.append(Row(node: node, depth: depth))
            if node.isFolder, expanded.contains(node.path) {
                stack.append(contentsOf: node.children.reversed().map { ($0, depth + 1) })
            }
        }
        return result
    }

    /// Every folder of `tree`, each right after the folder holding it, in list order, with its depth.
    public static func folders(_ tree: [FolderNode]) -> [Row] {
        var result: [Row] = []
        var stack: [(node: FolderNode, depth: Int)] = tree.filter(\.isFolder).reversed().map { ($0, 0) }
        while let (node, depth) = stack.popLast() {
            result.append(Row(node: node, depth: depth))
            stack.append(contentsOf: node.children.filter(\.isFolder).reversed().map { ($0, depth + 1) })
        }
        return result
    }

    /// The note to show once the note or folder at `removed` is gone, never one in `excluded`: the next note in list
    /// order in the same folder, else the one before it there; else, one folder up at a time, the note named like
    /// the folder just left, the folder's readme, or its first note; else the first note of the whole list. Nil when
    /// no note is left.
    public static func note(replacing removed: String, in tree: [FolderNode], excluded: Set<String> = []) -> String? {
        var notesIn: [String: [String]] = [:]
        var listed: [String] = []
        var stack = Array(tree.reversed())
        while let node = stack.popLast() {
            if node.isFolder {
                stack.append(contentsOf: node.children.reversed())
            } else if node.isNote {
                notesIn[parent(of: node.path), default: []].append(node.path)
                listed.append(node.path)
            }
        }
        func isLeft(_ path: String) -> Bool {
            path != removed && !path.hasPrefix(removed + "/") && !excluded.contains(path)
        }
        var folder = parent(of: removed)
        let siblings = notesIn[folder] ?? []
        // Folders come before notes, so every note of the folder follows a removed folder.
        if let position = siblings.firstIndex(of: removed) {
            if let next = siblings[(position + 1)...].first(where: isLeft)
                ?? siblings[..<position].reversed().first(where: isLeft)
            {
                return next
            }
        } else if let next = siblings.first(where: isLeft) {
            return next
        }
        var child = folder
        while !child.isEmpty {
            folder = parent(of: child)
            let notes = (notesIn[folder] ?? []).filter(isLeft)
            let name = (child as NSString).lastPathComponent
            let companion = notes.first { path in
                let file = (path as NSString).lastPathComponent
                return (file as NSString).deletingPathExtension == name
            }
            let readme = notes.first { ($0 as NSString).lastPathComponent == "readme.md" }
                ?? notes.first { ($0 as NSString).lastPathComponent.lowercased() == "readme.md" }
            if let found = companion ?? readme ?? notes.first { return found }
            child = folder
        }
        return listed.first(where: isLeft)
    }

    private static func parent(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[..<slash])
    }

    /// The folders that hold `path`, outermost first.
    public static func ancestors(of path: String) -> [String] {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).dropLast()
        var result: [String] = []
        var current = ""
        for part in parts {
            current = current.isEmpty ? String(part) : current + "/" + part
            result.append(current)
        }
        return result
    }

    /// The open folders `expanded` plus every folder holding `path`, so its row shows; the others stay as they are.
    public static func expanded(_ expanded: Set<String>, showing path: String) -> Set<String> {
        expanded.union(ancestors(of: path))
    }
}
