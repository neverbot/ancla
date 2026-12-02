import Foundation

/// The files and folders of a notes repository, as repository-relative paths: `""` is the root, `/` separates
/// components. Names compare by canonical equivalence, so a decomposed `é` on disk matches a composed one in a link.
public struct RepositorySnapshot: Sendable, Equatable {
    public struct Entry: Hashable, Sendable {
        public let name: String
        public let isDirectory: Bool

        public init(name: String, isDirectory: Bool) {
            self.name = name
            self.isDirectory = isDirectory
        }
    }

    public enum Lookup: Equatable, Sendable {
        /// `path` is spelled as stored on disk.
        case exact(path: String, Entry)
        /// Found only by ignoring case: works on a case-insensitive disk, breaks on GitHub.
        case caseMismatch(actualPath: String, Entry)
        case missing
    }

    /// Children of each folder, sorted by name.
    public let entries: [String: [Entry]]

    public init(files: [String], directories: [String]) {
        var children: [String: Set<Entry>] = ["": []]
        func add(_ path: String, isDirectory: Bool) {
            let parts = path.split(separator: "/").map(String.init)
            var folder = ""
            for (index, part) in parts.enumerated() {
                let partIsDirectory = isDirectory || index < parts.count - 1
                children[folder, default: []].insert(Entry(name: part, isDirectory: partIsDirectory))
                guard partIsDirectory else { break }
                folder = folder.isEmpty ? part : folder + "/" + part
                if children[folder] == nil { children[folder] = [] }
            }
        }
        files.forEach { add($0, isDirectory: false) }
        directories.forEach { add($0, isDirectory: true) }
        entries = children.mapValues { $0.sorted { $0.name < $1.name } }
    }

    /// Every file path, sorted.
    public var files: [String] {
        var result: [String] = []
        for (folder, children) in entries {
            for child in children where !child.isDirectory {
                result.append(folder.isEmpty ? child.name : folder + "/" + child.name)
            }
        }
        return result.sorted()
    }

    /// Finds a repository-relative path: normalised, with no `.` or `..` and no empty components. A trailing `/`
    /// is accepted after a folder and gives `.missing` after a file. When no name matches exactly, the single
    /// name that matches ignoring case is reported as a case mismatch; several such names give `.missing`.
    public func lookup(_ path: String) -> Lookup {
        var folder = ""
        var exact = true
        var found = Entry(name: "", isDirectory: true)
        for component in path.split(separator: "/").map(String.init) {
            guard found.isDirectory, let children = entries[folder] else { return .missing }
            let match: Entry
            if let same = children.first(where: { $0.name == component }) {
                match = same
            } else {
                let folded = Self.fold(component)
                let candidates = children.filter { Self.fold($0.name) == folded }
                guard candidates.count == 1 else { return .missing }
                match = candidates[0]
                exact = false
            }
            found = match
            folder = folder.isEmpty ? match.name : folder + "/" + match.name
        }
        if path.hasSuffix("/") && !found.isDirectory { return .missing }
        return exact ? .exact(path: folder, found) : .caseMismatch(actualPath: folder, found)
    }

    private static func fold(_ name: String) -> String {
        name.folding(options: [.caseInsensitive], locale: nil)
    }

    /// Lists a folder on disk. Only regular files and folders are kept: names starting with `.` (`.git`,
    /// `.DS_Store`…), symbolic links and special files are left out, so nothing outside the folder is ever reached
    /// through a link. Only the root listing can throw; an entry that cannot be read is skipped.
    public static func scan(_ root: URL) throws -> RepositorySnapshot {
        var files: [String] = []
        var directories: [String] = []
        var pending: [(url: URL, path: String)] = [(root, "")]
        var isRoot = true
        while let (url, path) = pending.popLast() {
            let names: [String]
            if isRoot {
                names = try FileManager.default.contentsOfDirectory(atPath: url.path)
                isRoot = false
            } else {
                guard let listed = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { continue }
                names = listed
            }
            for name in names where !name.hasPrefix(".") {
                let child = url.appendingPathComponent(name)
                guard let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]),
                      values.isSymbolicLink != true else { continue }
                let childPath = path.isEmpty ? name : path + "/" + name
                if values.isDirectory == true {
                    directories.append(childPath)
                    pending.append((child, childPath))
                } else if values.isRegularFile == true {
                    files.append(childPath)
                }
            }
        }
        return RepositorySnapshot(files: files, directories: directories)
    }
}
