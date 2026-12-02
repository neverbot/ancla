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
        case exact(Entry)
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
                children[folder, default: []] = children[folder] ?? []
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

    public func lookup(_ path: String) -> Lookup {
        var folder = ""
        var exact = true
        var found = Entry(name: "", isDirectory: true)
        for component in path.split(separator: "/").map(String.init) {
            guard found.isDirectory, let children = entries[folder] else { return .missing }
            let match = children.first { $0.name == component }
                ?? children.first { $0.name.lowercased() == component.lowercased() }
            guard let match else { return .missing }
            if match.name != component { exact = false }
            found = match
            folder = folder.isEmpty ? match.name : folder + "/" + match.name
        }
        return exact ? .exact(found) : .caseMismatch(actualPath: folder, found)
    }

    /// Lists a folder on disk. Names starting with `.` (`.git`, `.DS_Store`…) and symbolic links are left out, so
    /// nothing outside the folder is ever reached through a link.
    public static func scan(_ root: URL) throws -> RepositorySnapshot {
        var files: [String] = []
        var directories: [String] = []
        func walk(_ url: URL, _ path: String) throws {
            for name in try FileManager.default.contentsOfDirectory(atPath: url.path) where !name.hasPrefix(".") {
                let child = url.appendingPathComponent(name)
                let values = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values.isSymbolicLink == true { continue }
                let childPath = path.isEmpty ? name : path + "/" + name
                if values.isDirectory == true {
                    directories.append(childPath)
                    try walk(child, childPath)
                } else {
                    files.append(childPath)
                }
            }
        }
        try walk(root, "")
        return RepositorySnapshot(files: files, directories: directories)
    }
}
