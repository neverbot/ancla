import AnclaEditor
import AppKit

/// Images of the open folder, read through `RepositoryFiles` (no symbolic links, size cap) and decoded off the main
/// thread by `ImageDecoder`, which refuses anything but the inline raster formats and sizes within its limits.
/// Each image is decoded at the size it is drawn, times the screen's scale. Decoded images take at most
/// `byteLimit` bytes, the least recently drawn dropped first, and all of them are dropped under memory pressure;
/// a dropped image is decoded again when it is next drawn. Images placed or drawn in the last `inUseInterval` are
/// never dropped for room, so a page whose visible images exceed the limit overshoots it instead of decoding them
/// in turn forever. Headers (an image's size) are kept, so a line keeps its height while its image reloads. At
/// most `concurrentDecodes` images decode at once, the others wait in order. Posts `didLoad` with the path when an
/// image is ready.
@MainActor
final class ImageCache {
    static let didLoad = Notification.Name("ImageCacheDidLoad")
    static let pathKey = "path"
    static let byteLimit = 64 << 20
    /// Headers kept, decoded or not.
    static let headerLimit = 2048
    static let concurrentDecodes = 2
    static let inUseInterval: Duration = .seconds(2)

    /// How a line shows an image: its drawn size, and a number that changes whenever a new decode is ready, so
    /// the line is drawn again.
    struct Placement: Equatable {
        let size: CGSize
        let version: Int
    }

    private struct Entry {
        let modified: Date
        /// Nil when the file cannot be decoded (refused, unreadable, not an image); retried when its date changes.
        let header: ImageHeader?
        var image: CGImage?
        /// The longest side the image was decoded at.
        var decodedPixels = 0
        /// The longest side asked for when it was last placed.
        var wantedPixels = 0
        var version = 0
        var bytes: Int { image.map { $0.bytesPerRow * $0.height } ?? 0 }
    }

    private let files: RepositoryFiles
    private var entries: [String: Entry] = [:]
    /// Paths by use, least recent first.
    private var recent: [String] = []
    private var bytes = 0
    /// Paths being decoded or waiting to be.
    private var loading: Set<String> = []
    /// Decodes waiting for a free slot, oldest first.
    private var queued: [(path: String, pixels: @Sendable (ImageHeader) -> Int)] = []
    private var running = 0
    /// When each path was last placed or drawn.
    private var lastUse: [String: ContinuousClock.Instant] = [:]
    private var generation = 0
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)

    init(files: RepositoryFiles) {
        self.files = files
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.dropImages() }
        }
        pressure.activate()
    }

    deinit {
        pressure.cancel()
    }

    /// Where the image at `path` goes on a column `columnWidth` wide, or nil while it shows as text: not read yet
    /// (a load starts), or refused. A load also starts when the decoded image is smaller than the drawn size needs.
    func placement(for path: String, columnWidth: CGFloat, maxHeight: CGFloat, scale: CGFloat) -> Placement? {
        guard let modified = try? files.modificationDate(path) else {
            forget(path)
            return nil
        }
        guard var entry = entries[path], entry.modified == modified else {
            load(path, columnWidth: columnWidth, maxHeight: maxHeight, scale: scale)
            return nil
        }
        guard let header = entry.header else { return nil }
        let size = ImageSizing.drawnSize(
            pixelWidth: header.pixelWidth, pixelHeight: header.pixelHeight, columnWidth: columnWidth,
            maxHeight: maxHeight)
        let wanted = ImageSizing.decodePixels(
            pixelWidth: header.pixelWidth, pixelHeight: header.pixelHeight, drawn: size, scale: scale)
        entry.wantedPixels = wanted
        entries[path] = entry
        touch(path)
        if entry.image == nil || entry.decodedPixels < wanted {
            load(path, columnWidth: columnWidth, maxHeight: maxHeight, scale: scale)
        }
        return Placement(size: size, version: entry.version)
    }

    /// The decoded image to draw for `path`, at whatever size it was decoded. When it was dropped, a decode starts
    /// and the line is drawn again when it is ready.
    func image(for path: String) -> CGImage? {
        guard let entry = entries[path] else { return nil }
        touch(path)
        if let image = entry.image { return image }
        if entry.header != nil, entry.wantedPixels > 0 { load(path, pixels: entry.wantedPixels) }
        return nil
    }

    private func load(_ path: String, columnWidth: CGFloat, maxHeight: CGFloat, scale: CGFloat) {
        load(path) { header in
            let size = ImageSizing.drawnSize(
                pixelWidth: header.pixelWidth, pixelHeight: header.pixelHeight, columnWidth: columnWidth,
                maxHeight: maxHeight)
            return ImageSizing.decodePixels(
                pixelWidth: header.pixelWidth, pixelHeight: header.pixelHeight, drawn: size, scale: scale)
        }
    }

    private func load(_ path: String, pixels: Int) {
        load(path) { _ in pixels }
    }

    /// Reads and decodes `path` off the main thread at the size `pixels` gives for its header, when a decode slot
    /// is free.
    private func load(_ path: String, pixels: @escaping @Sendable (ImageHeader) -> Int) {
        guard !loading.contains(path) else { return }
        loading.insert(path)
        queued.append((path, pixels))
        startQueued()
    }

    private func startQueued() {
        while running < Self.concurrentDecodes, !queued.isEmpty {
            let (path, pixels) = queued.removeFirst()
            running += 1
            let files = files
            let generation = generation
            Task.detached(priority: .userInitiated) {
                let result = Self.decode(path, files: files, pixels: pixels)
                await self.finish(path, generation: generation, result: result)
            }
        }
    }

    private func finish(
        _ path: String, generation: Int, result: (modified: Date, header: ImageHeader?, image: CGImage?, pixels: Int)?
    ) {
        loading.remove(path)
        running -= 1
        defer { startQueued() }
        guard let result else {
            forget(path)
            return
        }
        let old = entries[path]
        // An image decoded before a memory warning is not kept.
        let image = generation == self.generation ? result.image : nil
        var entry = Entry(modified: result.modified, header: result.header, image: image,
                          decodedPixels: image == nil ? 0 : result.pixels)
        entry.wantedPixels = old?.wantedPixels ?? 0
        entry.version = (old?.version ?? 0) + 1
        bytes += entry.bytes - (old?.bytes ?? 0)
        entries[path] = entry
        touch(path)
        trim(keeping: path)
        NotificationCenter.default.post(name: Self.didLoad, object: self, userInfo: [Self.pathKey: path])
    }

    /// Drops the least recently used images until they fit in `byteLimit`, and the oldest headers past
    /// `headerLimit`. The image just decoded and the images in use stay.
    private func trim(keeping path: String) {
        let recentUse = ContinuousClock.now - Self.inUseInterval
        lastUse = lastUse.filter { $0.value > recentUse }
        var index = 0
        while bytes > Self.byteLimit, index < recent.count {
            let candidate = recent[index]
            index += 1
            guard candidate != path, lastUse[candidate] == nil, var entry = entries[candidate], entry.image != nil
            else { continue }
            bytes -= entry.bytes
            entry.image = nil
            entry.decodedPixels = 0
            entries[candidate] = entry
        }
        while entries.count > Self.headerLimit, let oldest = recent.first, oldest != path {
            forget(oldest)
        }
    }

    private func dropImages() {
        generation += 1
        for (path, var entry) in entries where entry.image != nil {
            entry.image = nil
            entry.decodedPixels = 0
            entries[path] = entry
        }
        bytes = 0
    }

    private func touch(_ path: String) {
        lastUse[path] = ContinuousClock.now
        if let position = recent.lastIndex(of: path) { recent.remove(at: position) }
        recent.append(path)
    }

    private func forget(_ path: String) {
        if let entry = entries.removeValue(forKey: path) { bytes -= entry.bytes }
        lastUse[path] = nil
        recent.removeAll { $0 == path }
    }

    /// Nil when the file cannot be reached at all; a nil header when it was read but may not be decoded.
    private nonisolated static func decode(
        _ path: String, files: RepositoryFiles, pixels: (ImageHeader) -> Int
    ) -> (modified: Date, header: ImageHeader?, image: CGImage?, pixels: Int)? {
        guard let modified = try? files.modificationDate(path) else { return nil }
        guard let data = try? files.read(path, maxSize: ImageSource.maxBytes),
              let header = ImageDecoder.header(of: data)
        else { return (modified, nil, nil, 0) }
        let wanted = pixels(header)
        guard let image = ImageDecoder.decode(data, maxPixelSize: wanted) else { return (modified, nil, nil, 0) }
        return (modified, header, image, wanted)
    }
}
