import AnclaEditor
import AppKit
import ImageIO

/// A decoded image, downsampled for the page.
struct CachedImage: Sendable {
    let image: CGImage
    /// The image's size in points at its natural resolution: half its pixel size, as for a picture taken on a
    /// high-resolution screen.
    let naturalSize: CGSize
}

/// Images of the open folder, read through `RepositoryFiles` (no symbolic links, size cap), decoded and downsampled
/// off the main thread, kept by path and modification date. Holds at most `capacity` images, dropping the least
/// recently used. Posts `didLoad` with the path when an image is ready, so windows showing it style it again.
@MainActor
final class ImageCache {
    static let didLoad = Notification.Name("ImageCacheDidLoad")
    static let pathKey = "path"
    static let capacity = 64

    private struct Entry {
        let modified: Date
        /// Nil when the file could not be read or decoded; it is tried again when its date changes.
        let image: CachedImage?
        /// The largest side the decode was asked for, and whether the source was larger than that.
        let pixelLimit: Int
        let wasReduced: Bool
    }

    private let files: RepositoryFiles
    private var entries: [String: Entry] = [:]
    /// Paths by use, least recent first.
    private var recent: [String] = []
    /// Paths being decoded, with the limit asked for.
    private var loading: [String: Int] = [:]

    init(files: RepositoryFiles) {
        self.files = files
    }

    /// The image at `path` when it is decoded for at least `maxPixelSize` pixels on its longest side; otherwise
    /// starts a load and returns nil. A file whose date changed is decoded again.
    func image(for path: String, maxPixelSize: Int) -> CachedImage? {
        guard let modified = try? files.modificationDate(path) else {
            forget(path)
            return nil
        }
        // Rounded up, so small changes of the column width do not decode the image again.
        let limit = max(256, (maxPixelSize + 255) / 256 * 256)
        if let entry = entries[path], entry.modified == modified {
            touch(path)
            if entry.image == nil || !entry.wasReduced || entry.pixelLimit >= limit { return entry.image }
            load(path, limit: limit)
            return entry.image
        }
        load(path, limit: limit)
        return nil
    }

    private func load(_ path: String, limit: Int) {
        if let pending = loading[path], pending >= limit { return }
        loading[path] = limit
        let files = files
        Task.detached(priority: .userInitiated) {
            let result = Self.decode(path, files: files, limit: limit)
            await self.finish(path, limit: limit, result: result)
        }
    }

    private func finish(_ path: String, limit: Int, result: (modified: Date, image: CachedImage?, reduced: Bool)?) {
        guard loading[path] == limit else { return }
        loading[path] = nil
        guard let result else {
            forget(path)
            return
        }
        entries[path] = Entry(modified: result.modified, image: result.image, pixelLimit: limit,
                              wasReduced: result.reduced)
        touch(path)
        while recent.count > Self.capacity { entries[recent.removeFirst()] = nil }
        NotificationCenter.default.post(name: Self.didLoad, object: self, userInfo: [Self.pathKey: path])
    }

    private func touch(_ path: String) {
        if let position = recent.lastIndex(of: path) { recent.remove(at: position) }
        recent.append(path)
    }

    private func forget(_ path: String) {
        entries[path] = nil
        recent.removeAll { $0 == path }
    }

    /// Reads and decodes `path`. Nil when the file cannot be reached at all; a nil image when it was read but is not
    /// an image this system can decode, or is too large.
    private nonisolated static func decode(
        _ path: String, files: RepositoryFiles, limit: Int
    ) -> (modified: Date, image: CachedImage?, reduced: Bool)? {
        guard let modified = try? files.modificationDate(path) else { return nil }
        guard let data = try? files.read(path, maxSize: ImageSource.maxBytes),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0
        else { return (modified, nil, false) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return (modified, nil, false)
        }
        // The source's longest side, to size the downsampled image as the original would be.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let sourceWidth = properties?[kCGImagePropertyPixelWidth] as? Int ?? image.width
        let sourceHeight = properties?[kCGImagePropertyPixelHeight] as? Int ?? image.height
        let sourceLongest = CGFloat(max(sourceWidth, sourceHeight, 1))
        let decodedLongest = CGFloat(max(image.width, image.height, 1))
        let factor = max(sourceLongest, decodedLongest) / decodedLongest / 2
        let size = CGSize(width: CGFloat(image.width) * factor, height: CGFloat(image.height) * factor)
        return (modified, CachedImage(image: image, naturalSize: size), sourceLongest > decodedLongest)
    }
}
