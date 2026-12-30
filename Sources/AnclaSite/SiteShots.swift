import Foundation

/// A screenshot of the app, as a page shows it: a PNG drawn at twice its size in points, and its night version when
/// there is one.
///
/// A page names a shot with an image alone in its paragraph, `![alt](shots/<name>.png)`. The night version is the
/// file `<name>-night.png` beside it. Both go to `assets/shots/` in the output.
public struct SiteShot: Equatable, Sendable {
    /// The file name, `<name>.png`.
    public let name: String
    /// The size of the PNG in pixels.
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let hasNight: Bool

    /// A shot wider than this many points spans past the text column; a narrower one sits inside it.
    public static let wideAbove = 700

    /// The folder of the shots in the output.
    public static let outputFolder = "assets/shots/"
    /// Pictures for the repository's readme, published with the site though no page shows them.
    public static let readmePrefix = "readme-"

    public init(name: String, pixelWidth: Int, pixelHeight: Int, hasNight: Bool) {
        self.name = name
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.hasNight = hasNight
    }

    /// The size the page gives the image, in CSS pixels: half the PNG's.
    public var width: Int { pixelWidth / 2 }
    public var height: Int { pixelHeight / 2 }

    public var isWide: Bool { width > Self.wideAbove }

    /// `<name>-night.png`.
    public var nightName: String { String(name.dropLast(4)) + "-night.png" }

    /// The figure for this shot, with `src` paths starting at `prefix` (the path from the page to the shots
    /// folder) and the alternative text `alt`.
    public func figure(prefix: String, alt: String) -> String {
        let image = "<img src=\"\(escapeHTML(prefix + name))\" alt=\"\(escapeHTML(alt))\" width=\"\(width)\" "
            + "height=\"\(height)\" loading=\"lazy\" decoding=\"async\">"
        let kind = isWide ? "wide" : "detail"
        guard hasNight else { return "<figure class=\"shot \(kind)\">\(image)</figure>\n" }
        let night = "<source srcset=\"\(escapeHTML(prefix + nightName))\" media=\"(prefers-color-scheme: dark)\">"
        return "<figure class=\"shot \(kind)\"><picture>\(night)\(image)</picture></figure>\n"
    }

    /// The width and height of a PNG, read from its header; nil for anything else.
    public static func pngSize(_ data: Data) -> (width: Int, height: Int)? {
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let bytes = [UInt8](data.prefix(24))
        guard bytes.count == 24, Array(bytes[0..<8]) == signature, bytes[12..<16].elementsEqual("IHDR".utf8) else {
            return nil
        }
        func number(_ start: Int) -> Int {
            bytes[start..<(start + 4)].reduce(0) { $0 << 8 | Int($1) }
        }
        return (number(16), number(20))
    }

    /// The shots among `files` (file name and contents), keyed by file name. A `-night.png` file belongs to the shot
    /// of the same name without the suffix and is no shot of its own. A file that is not a PNG fails.
    public static func shots(_ files: [String: Data]) throws -> [String: SiteShot] {
        var shots: [String: SiteShot] = [:]
        for (name, data) in files where name.hasSuffix(".png") && !name.hasSuffix("-night.png") {
            guard let size = pngSize(data) else {
                throw SiteBuildError(path: "shots/" + name, message: "not a PNG")
            }
            let night = String(name.dropLast(4)) + "-night.png"
            if let nightData = files[night] {
                guard let nightSize = pngSize(nightData) else {
                    throw SiteBuildError(path: "shots/" + night, message: "not a PNG")
                }
                guard nightSize == size else {
                    throw SiteBuildError(
                        path: "shots/" + night,
                        message: "is \(nightSize.width)×\(nightSize.height), the day shot \(size.width)×\(size.height)")
                }
            }
            shots[name] = SiteShot(
                name: name, pixelWidth: size.width, pixelHeight: size.height, hasNight: files[night] != nil)
        }
        return shots
    }
}
