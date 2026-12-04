import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An image's size as its header states it, upright (EXIF orientation applied).
public struct ImageHeader: Equatable, Sendable {
    public let pixelWidth: Int
    public let pixelHeight: Int
}

/// Decodes images from untrusted files. The header is read first and the image is refused before any pixel is
/// decoded unless it is one of the raster formats drawn inline and its size stays within the limits, so a small
/// file that claims a huge size cannot exhaust memory.
public enum ImageDecoder {
    /// The longest side accepted, in pixels.
    public static let maxSide = 16_384
    /// The largest area accepted, in pixels: 100 megapixels.
    public static let maxPixels = 100_000_000
    /// The largest area accepted for formats whose decoder builds the whole image before downsampling it (GIF,
    /// BMP, TIFF), in pixels: 16 megapixels.
    public static let maxPixelsDecodedWhole = 16_000_000
    static let decodedWhole: Set<String> = [
        UTType.gif.identifier, UTType.bmp.identifier, "com.microsoft.bmp", UTType.tiff.identifier,
    ]

    /// The largest area accepted for an image of type `type`.
    public static func maxPixels(forType type: String) -> Int {
        decodedWhole.contains(type) ? maxPixelsDecodedWhole : maxPixels
    }

    /// Image types decoded, matching `ImageSource.rasterExtensions`.
    public static let allowedTypes: Set<String> = [
        UTType.png.identifier, UTType.jpeg.identifier, UTType.gif.identifier, UTType.heic.identifier,
        UTType.heif.identifier, UTType.webP.identifier, UTType.tiff.identifier, UTType.bmp.identifier,
        "com.microsoft.bmp",
    ]

    /// The header of `data` when it may be decoded; nil otherwise.
    public static func header(of data: Data) -> ImageHeader? {
        guard let source = source(of: data) else { return nil }
        return header(of: source)
    }

    /// The first frame of `data`, at most `maxPixelSize` pixels on its longest side, upright; nil when the header
    /// refuses it or it cannot be decoded.
    public static func decode(_ data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = source(of: data), header(of: source) != nil else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func source(of data: Data) -> CGImageSource? {
        // Decoding is deferred: nothing beyond the header is read until a thumbnail is asked for.
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              let type = CGImageSourceGetType(source) as String?, allowedTypes.contains(type),
              CGImageSourceGetCount(source) > 0
        else { return nil }
        return source
    }

    private static func header(of source: CGImageSource) -> ImageHeader? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0, width <= maxSide, height <= maxSide,
              let type = CGImageSourceGetType(source) as String?, width * height <= maxPixels(forType: type)
        else { return nil }
        // Orientations 5 to 8 turn the image a quarter.
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return orientation >= 5 && orientation <= 8
            ? ImageHeader(pixelWidth: height, pixelHeight: width)
            : ImageHeader(pixelWidth: width, pixelHeight: height)
    }
}

/// The size an image is drawn at, and the size it is decoded at for that.
public enum ImageSizing {
    /// Half the pixel size (an image is taken to be made for a high-resolution screen), shrunk to fit
    /// `columnWidth` and `maxHeight`, keeping its proportions; rounded to whole points.
    public static func drawnSize(pixelWidth: Int, pixelHeight: Int, columnWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        let width = CGFloat(max(pixelWidth, 1)) / 2
        let height = CGFloat(max(pixelHeight, 1)) / 2
        let factor = min(1, columnWidth / width, maxHeight / height)
        return CGSize(width: (width * factor).rounded(), height: (height * factor).rounded())
    }

    /// The longest side to decode, in pixels: the drawn size at `scale` pixels per point, never more than the
    /// image has.
    public static func decodePixels(pixelWidth: Int, pixelHeight: Int, drawn: CGSize, scale: CGFloat) -> Int {
        let wanted = Int((max(drawn.width, drawn.height) * scale).rounded(.up))
        return max(1, min(wanted, max(pixelWidth, pixelHeight)))
    }
}
