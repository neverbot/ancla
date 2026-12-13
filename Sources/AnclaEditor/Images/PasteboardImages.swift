import AppKit
import UniformTypeIdentifiers

/// What a paste or a drop offers as images, decided from the pasteboard's types alone, never from the network.
public enum PasteboardImages {
    public enum Content: Equatable {
        /// Image files on disk.
        case files([URL])
        /// Encoded image bytes, written as they are with `fileExtension`.
        case data(Data, fileExtension: String)
        /// Files promised by the source (a browser), whose promised types are images.
        case promisedFiles
        /// Only the address of an image: nothing is inserted, the user is told to copy the image itself.
        case linkOnly
        /// Nothing image-like: the paste or drop goes on as text.
        case none
    }

    /// Encoded formats kept byte for byte, richest first, with the extension they are written with.
    public static let encodedTypes: [(type: NSPasteboard.PasteboardType, fileExtension: String)] = [
        (NSPasteboard.PasteboardType(UTType.png.identifier), "png"),
        (NSPasteboard.PasteboardType(UTType.jpeg.identifier), "jpg"),
        (NSPasteboard.PasteboardType(UTType.gif.identifier), "gif"),
        (NSPasteboard.PasteboardType(UTType.webP.identifier), "webp"),
        (NSPasteboard.PasteboardType(UTType.heic.identifier), "heic"),
    ]

    /// Bitmap formats that are encoded to PNG.
    public static let bitmapTypes: [NSPasteboard.PasteboardType] = [
        .tiff, NSPasteboard.PasteboardType(UTType.bmp.identifier),
    ]

    /// The type a promise written by `NSFilePromiseProvider` names its file's type with.
    public static let promisedContentType = NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-content-type")
    /// The older promise type, whose value is a list of file extensions.
    public static let legacyPromiseType = NSPasteboard.PasteboardType("Apple files promise pasteboard type")

    /// The types a text view must accept for the drops `classify` handles.
    public static var draggedTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, .URL, promisedContentType, legacyPromiseType] + encodedTypes.map(\.type) + bitmapTypes
            + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    }

    /// What `pasteboard` offers, in this order: file URLs (all of them images, else `none`); image bytes in an
    /// encoded format; promised image files; bitmap bytes, encoded to PNG; for a drop (`isDrop`), or for a paste
    /// with no plain text, an address of an image (`public.url` whose path ends in an image extension) is
    /// `linkOnly`; anything else is `none`.
    public static func classify(_ pasteboard: NSPasteboard, isDrop: Bool) -> Content {
        let types = Set(pasteboard.types ?? [])
        let fileURLs = (pasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !fileURLs.isEmpty {
            let allImages = fileURLs.allSatisfy { ImageNaming.isImage($0.lastPathComponent) }
            return allImages ? .files(fileURLs) : .none
        }
        for (type, fileExtension) in encodedTypes where types.contains(type) {
            if let data = pasteboard.data(forType: type), !data.isEmpty { return .data(data, fileExtension: fileExtension) }
        }
        if promisesImages(pasteboard, types: types) { return .promisedFiles }
        for type in bitmapTypes where types.contains(type) {
            if let data = pasteboard.data(forType: type), let png = pngData(from: data) {
                return .data(png, fileExtension: "png")
            }
        }
        if types.contains(.URL), isDrop || !types.contains(.string),
           let url = NSURL(from: pasteboard).map({ $0 as URL }), !url.isFileURL,
           ImageNaming.isImage(url.lastPathComponent)
        {
            return .linkOnly
        }
        return .none
    }

    /// True when a paste of `pasteboard` would add images, read from its types without decoding anything.
    public static func offersImages(_ pasteboard: NSPasteboard) -> Bool {
        let types = Set(pasteboard.types ?? [])
        if types.contains(.fileURL) {
            let urls = (pasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
            return !urls.isEmpty && urls.allSatisfy { ImageNaming.isImage($0.lastPathComponent) }
        }
        return encodedTypes.contains { types.contains($0.type) } || bitmapTypes.contains { types.contains($0) }
    }

    /// True when the pasteboard promises files and every promised type it names is an image.
    static func promisesImages(_ pasteboard: NSPasteboard, types: Set<NSPasteboard.PasteboardType>) -> Bool {
        var promised: [String] = []
        if types.contains(promisedContentType) {
            for item in pasteboard.pasteboardItems ?? [] {
                if let type = item.string(forType: promisedContentType) { promised.append(type) }
            }
        }
        if types.contains(legacyPromiseType),
           let extensions = pasteboard.propertyList(forType: legacyPromiseType) as? [String]
        {
            promised += extensions.compactMap { UTType(filenameExtension: $0)?.identifier ?? UTType($0)?.identifier }
        }
        guard !promised.isEmpty else { return false }
        return promised.allSatisfy { UTType($0)?.conforms(to: .image) == true }
    }

    /// PNG bytes for TIFF or BMP bytes; nil when they are not an image.
    public static func pngData(from data: Data) -> Data? {
        guard let bitmap = NSBitmapImageRep(data: data) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
}
