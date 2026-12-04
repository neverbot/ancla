import AnclaCore
import Foundation

/// Which images the editor may draw: raster files inside the folder, read through `RepositoryFiles`. Remote images,
/// vector images and links whose letter case does not match the file on disk show their alternative text.
public enum ImageSource {
    /// Images larger than this many bytes are not read: 32 MiB.
    public static let maxBytes = 32 << 20

    /// Lowercased file extensions of the formats drawn inline.
    public static let rasterExtensions: Set<String> = [
        "png", "jpg", "jpeg", "jpe", "gif", "heic", "webp", "tiff", "tif", "bmp",
    ]

    /// The repository-relative path to read for an image whose link resolved to `resolution`, or nil when the image
    /// is not drawn.
    public static func loadablePath(_ resolution: LinkResolution) -> String? {
        guard case .file(let path) = resolution else { return nil }
        let name = path.split(separator: "/").last.map(String.init) ?? path
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        let pathExtension = name[name.index(after: dot)...].lowercased()
        return rasterExtensions.contains(pathExtension) ? path : nil
    }
}
