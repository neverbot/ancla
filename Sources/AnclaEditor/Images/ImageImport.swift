import AnclaCore
import Darwin
import Foundation
import UniformTypeIdentifiers

/// An image to add to a note.
public enum ImageItem: Equatable, Sendable {
    /// A file on disk, inside the repository or outside it.
    case file(URL)
    /// Encoded image bytes without a file name, written with `fileExtension`.
    case data(Data, fileExtension: String)
}

public enum ImageImportError: Error, Equatable, Sendable {
    /// Something other than a folder has the name of a folder the images go to; the path is repository-relative.
    case fileInPlaceOfFolder(String)
    /// The file is larger than `ImageImport.maxBytes`.
    case tooLarge
    /// The dropped file could not be read.
    case unreadable
}

/// Names of image files written into the repository.
public enum ImageNaming {
    /// `name` usable as one file name: `/`, `:` and control characters become `-`, leading dots and surrounding
    /// spaces are dropped, and the name is cut to 255 bytes keeping its extension. Spaces and letters outside ASCII
    /// stay. `image` when nothing is left.
    public static func sanitized(_ name: String) -> String {
        var result = ""
        for scalar in name.unicodeScalars {
            if scalar == "/" || scalar == ":" || scalar.value < 0x20 || scalar.value == 0x7F {
                result.unicodeScalars.append("-")
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        result = result.trimmingCharacters(in: .whitespaces)
        let hadDot = result.unicodeScalars.first == "."
        while result.unicodeScalars.first == "." { result.unicodeScalars.removeFirst() }
        result = result.trimmingCharacters(in: .whitespaces)
        // `.png` alone is an extension without a name.
        if hadDot, !result.isEmpty, !result.contains(".") { result = "image." + result }
        let fileExtension = (result as NSString).pathExtension
        var stem = fileExtension.isEmpty ? result : (result as NSString).deletingPathExtension
        if stem.trimmingCharacters(in: .whitespaces).isEmpty { stem = "image" }
        let suffix = fileExtension.isEmpty ? "" : "." + fileExtension
        // Room for " 99" added when the name is taken.
        let room = 255 - suffix.utf8.count - 4
        if stem.utf8.count > room {
            var cut = ""
            for character in stem {
                guard cut.utf8.count + String(character).utf8.count <= room else { break }
                cut.append(character)
            }
            stem = cut
        }
        return stem + suffix
    }

    /// The name of a pasted image without one: `image-YYYYMMDD-HHMMSS.<fileExtension>`, in `timeZone`.
    public static func pasted(at date: Date, fileExtension: String, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "image-" + formatter.string(from: date) + "." + fileExtension
    }

    /// True when the file name's extension names an image type.
    public static func isImage(_ name: String) -> Bool {
        let fileExtension = (name as NSString).pathExtension
        guard !fileExtension.isEmpty, let type = UTType(filenameExtension: fileExtension) else { return false }
        return type.conforms(to: .image)
    }
}

/// Images added to a note: copied into the repository, or linked where they already are, and what was created on
/// the way, so that the addition can be taken back and done again.
public struct ImageImport: Equatable, Sendable {
    /// Files larger than this are not copied: 64 MiB.
    public static let maxBytes = 64 << 20

    public struct CreatedFile: Equatable, Sendable {
        public let path: String
        public let data: Data
    }

    /// The note the links are written in.
    public let notePath: String
    /// For each item, in order, the repository path its link points to.
    public private(set) var paths: [String] = []
    /// The files written, in order.
    public private(set) var createdFiles: [CreatedFile] = []
    /// The folders made, parents first.
    public private(set) var createdFolders: [String] = []

    init(notePath: String) {
        self.notePath = notePath
    }

    /// Copies `items` into the folder `placement` gives for the note at `notePath`, making the folders on the way.
    /// A file already inside the repository is linked where it is. Names in use get " 2", " 3"… Nothing is ever
    /// replaced; on any error what was made is removed again and the error is thrown.
    public static func run(
        _ items: [ImageItem], notePath: String, placement: ImagePlacement, files: RepositoryFiles,
        now: Date = Date(), timeZone: TimeZone = .current
    ) throws -> ImageImport {
        var result = ImageImport(notePath: notePath)
        do {
            let folder = placement.folder(forNote: notePath)
            var taken: [String]?
            for item in items {
                let name: String
                let data: Data
                switch item {
                case .file(let url):
                    if let inside = try repositoryPath(of: url, files: files) {
                        result.paths.append(inside)
                        continue
                    }
                    name = ImageNaming.sanitized(url.lastPathComponent)
                    data = try readOutside(url)
                case .data(let bytes, let fileExtension):
                    name = ImageNaming.pasted(at: now, fileExtension: fileExtension, timeZone: timeZone)
                    data = bytes
                }
                if taken == nil {
                    try result.makeFolders(folder, files: files)
                    taken = try files.names(in: folder)
                }
                let path = try result.create(data, named: name, in: folder, taken: &taken!, files: files)
                result.paths.append(path)
            }
        } catch {
            _ = result.remove(files: files, isReferenced: { _ in false }, checkBytes: false)
            throw error
        }
        return result
    }

    /// The links to the images, one per line, written from the note: `![stem](path)`.
    public func markdown(lineEnding: String = "\n") -> String {
        paths.map { path in
            let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            return "!" + LinkFormat.link(title: stem, from: notePath, to: path)
        }.joined(separator: lineEnding)
    }

    /// `markdown` as inserted between the characters `previous` and `next` (nil at the start or end of the note):
    /// a line break is added on either side that is not already at a line break, so each link stands alone on its
    /// line, where the page draws the image.
    public static func standingAlone(
        _ markdown: String, after previous: Character?, before next: Character?, lineEnding: String = "\n"
    ) -> String {
        let leading = previous.map { $0.isNewline ? "" : lineEnding } ?? ""
        let trailing = next.map { $0.isNewline ? "" : lineEnding } ?? ""
        return leading + markdown + trailing
    }

    /// Removes what the addition created, newest first: each file only when it still holds the bytes written and
    /// `isReferenced` is false for it, and each folder only when it is empty. Returns what was removed, which
    /// `restore` puts back.
    public func undo(files: RepositoryFiles, isReferenced: (String) -> Bool) -> ImageImport {
        remove(files: files, isReferenced: isReferenced, checkBytes: true)
    }

    /// Makes again the folders and files of an addition that `undo` removed. A file that is back with the same
    /// bytes is left as it is.
    public func restore(files: RepositoryFiles) throws {
        for folder in createdFolders {
            do {
                try files.createFolder(folder)
            } catch RepositoryFileError.alreadyExists {
                guard try files.kind(of: folder) == .folder else { throw ImageImportError.fileInPlaceOfFolder(folder) }
            }
        }
        for file in createdFiles {
            do {
                try files.create(file.data, at: file.path)
            } catch RepositoryFileError.alreadyExists {
                guard (try? files.read(file.path, maxSize: Self.maxBytes)) == file.data else {
                    throw RepositoryFileError.alreadyExists
                }
            }
        }
    }

    private func remove(files: RepositoryFiles, isReferenced: (String) -> Bool, checkBytes: Bool) -> ImageImport {
        var removed = ImageImport(notePath: notePath)
        removed.paths = paths
        for file in createdFiles.reversed() {
            if checkBytes {
                guard !isReferenced(file.path), (try? files.read(file.path, maxSize: Self.maxBytes)) == file.data
                else { continue }
            }
            if (try? files.removeFile(file.path)) != nil { removed.createdFiles.insert(file, at: 0) }
        }
        for folder in createdFolders.reversed() where (try? files.removeEmptyFolder(folder)) != nil {
            removed.createdFolders.insert(folder, at: 0)
        }
        return removed
    }

    /// Makes `folder` and every missing folder on the way to it, recording them.
    private mutating func makeFolders(_ folder: String, files: RepositoryFiles) throws {
        guard !folder.isEmpty else { return }
        var path = ""
        for component in folder.unicodeScalars.split(separator: "/") {
            let name = String(String.UnicodeScalarView(component))
            path = path.isEmpty ? name : path + "/" + name
            do {
                switch try files.kind(of: path) {
                case .folder: continue
                case .file: throw ImageImportError.fileInPlaceOfFolder(path)
                }
            } catch RepositoryFileError.system(ENOENT) {
                try files.createFolder(path)
                createdFolders.append(path)
            } catch RepositoryFileError.notARegularFile {
                throw ImageImportError.fileInPlaceOfFolder(path)
            }
        }
    }

    /// Writes `data` under `name`, or the first free numbered variant of it, and records it.
    private mutating func create(
        _ data: Data, named name: String, in folder: String, taken: inout [String], files: RepositoryFiles
    ) throws -> String {
        let fileExtension = (name as NSString).pathExtension
        let stem = fileExtension.isEmpty ? name : (name as NSString).deletingPathExtension
        // A name taken between the listing and the write is listed again.
        for _ in 0..<8 {
            let unique = ItemName.unique(stem, fileExtension: fileExtension.isEmpty ? nil : fileExtension, among: taken)
            let path = folder.isEmpty ? unique : folder + "/" + unique
            do {
                try files.create(data, at: path)
            } catch RepositoryFileError.alreadyExists {
                taken = try files.names(in: folder) + [unique]
                continue
            }
            taken.append(unique)
            createdFiles.append(CreatedFile(path: path, data: data))
            return path
        }
        throw RepositoryFileError.alreadyExists
    }

    /// The repository path of a file inside the repository; nil for a file outside it. A file inside it reached
    /// through a symbolic link at its own name, or one inside `.git`, is refused.
    static func repositoryPath(of url: URL, files: RepositoryFiles) throws -> String? {
        let root = files.root.resolvingSymlinksInPath().standardizedFileURL.path
        let folder = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        let name = url.lastPathComponent
        let relativeFolder: String
        if folder == root {
            relativeFolder = ""
        } else if folder.hasPrefix(root + "/") {
            relativeFolder = String(folder.dropFirst(root.count + 1))
        } else {
            return nil
        }
        let path = relativeFolder.isEmpty ? name : relativeFolder + "/" + name
        guard try files.kind(of: path) == .file else { throw RepositoryFileError.notARegularFile }
        return path
    }

    /// The bytes of a file outside the repository, up to `maxBytes`.
    static func readOutside(_ url: URL) throws -> Data {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values?.isRegularFile == true else { throw ImageImportError.unreadable }
        if let size = values?.fileSize, size > maxBytes { throw ImageImportError.tooLarge }
        guard let data = try? Data(contentsOf: url) else { throw ImageImportError.unreadable }
        guard data.count <= maxBytes else { throw ImageImportError.tooLarge }
        return data
    }
}
