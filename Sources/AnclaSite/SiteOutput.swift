import Foundation

public struct SiteOutputError: Error, CustomStringConvertible {
    public let message: String

    public var description: String { message }
}

/// Writes the site into a folder that may hold other things.
///
/// The folder's manifest (`.site-files`) lists every file the last build wrote. A build removes exactly those files,
/// writes the new ones and records them in a new manifest. It refuses to touch the folder when it finds a file that
/// is in no manifest, so it never deletes or replaces anything it did not write. Paths in `leave` (folders end in
/// `/`) are never entered, read, written or removed.
public struct SiteOutput {
    public static let manifestName = ".site-files"

    public let folder: URL
    public let leave: [String]

    public init(folder: URL, leave: [String] = []) {
        self.folder = folder.standardizedFileURL
        self.leave = leave.map { $0.hasPrefix("./") ? String($0.dropFirst(2)) : $0 }
    }

    /// Replaces the files of the last build with `files`, keyed by path relative to the folder.
    public func write(_ files: [String: Data]) throws {
        for path in files.keys {
            guard Self.isSafe(path), path != Self.manifestName else {
                throw SiteOutputError(message: "the site cannot write \(path)")
            }
            guard !isLeft(path) else { throw SiteOutputError(message: "\(path) is a path the site must leave alone") }
        }
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        let previous = try manifest()
        let unexpected = try existingFiles().filter { $0 != Self.manifestName && !previous.contains($0) }
        guard unexpected.isEmpty else {
            throw SiteOutputError(
                message: "\(folder.path) holds files the site did not write; move them away first:\n  "
                    + unexpected.sorted().joined(separator: "\n  "))
        }

        var folders: Set<String> = []
        for path in previous {
            let url = folder.appendingPathComponent(path)
            if (try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map({
                $0.isRegularFile == true || $0.isSymbolicLink == true
            }) == true {
                try fileManager.removeItem(at: url)
            }
            var parent = (path as NSString).deletingLastPathComponent
            while !parent.isEmpty {
                folders.insert(parent)
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        // Deepest first, so a folder is checked after its subfolders are gone.
        for path in folders.sorted(by: { $0.split(separator: "/").count > $1.split(separator: "/").count }) {
            let url = folder.appendingPathComponent(path)
            if let contents = try? fileManager.contentsOfDirectory(atPath: url.path), contents.isEmpty {
                try fileManager.removeItem(at: url)
            }
        }

        for (path, data) in files {
            let url = folder.appendingPathComponent(path)
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        let manifest = files.keys.sorted().joined(separator: "\n") + "\n"
        try Data(manifest.utf8).write(to: folder.appendingPathComponent(Self.manifestName))
    }

    /// Removes the files of the last build and the manifest.
    public func clean() throws {
        try write([:])
        try FileManager.default.removeItem(at: folder.appendingPathComponent(Self.manifestName))
        if let contents = try? FileManager.default.contentsOfDirectory(atPath: folder.path), contents.isEmpty {
            try FileManager.default.removeItem(at: folder)
        }
    }

    /// The paths the last build recorded.
    func manifest() throws -> Set<String> {
        let url = folder.appendingPathComponent(Self.manifestName)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
        for line in lines where !Self.isSafe(line) || isLeft(line) {
            throw SiteOutputError(message: "\(url.path) lists a path the site cannot remove: \(line)")
        }
        return Set(lines)
    }

    /// Every file and symbolic link in the folder, relative to it, outside the paths to leave alone.
    func existingFiles() throws -> [String] {
        var found: [String] = []
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [],
            errorHandler: nil) else { return [] }
        let base = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
        for case let url as URL in enumerator {
            let path = String(url.standardizedFileURL.path.dropFirst(base.count))
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let isFolder = values.isDirectory == true && values.isSymbolicLink != true
            if isLeft(isFolder ? path + "/" : path) {
                if isFolder { enumerator.skipDescendants() }
                continue
            }
            if !isFolder { found.append(path) }
        }
        return found
    }

    /// Whether `path` is one of the paths to leave alone or inside one of them.
    func isLeft(_ path: String) -> Bool {
        leave.contains { left in
            left.hasSuffix("/") ? (path == left || path.hasPrefix(left) || path + "/" == left) : path == left
        }
    }

    /// A relative path with no empty, `.` or `..` component.
    static func isSafe(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/") else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".."
        }
    }
}
