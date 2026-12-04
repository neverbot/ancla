import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import AnclaEditor

@Suite struct ImageDecoderTests {
    static func png(width: Int, height: Int) -> Data {
        image(width: width, height: height, type: .png)
    }

    /// An image of `width` × `height` pixels in `type`, half of it filled.
    static func image(width: Int, height: Int, type: UTType) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.5, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    /// A PNG whose header claims `width` × `height` pixels, with a single tiny compressed row: a few hundred bytes on
    /// disk for an image that would take gigabytes decoded.
    static func hugePNGHeader(width: UInt32, height: UInt32) -> Data {
        var data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        var header = Data()
        header.append(contentsOf: bigEndian(width))
        header.append(contentsOf: bigEndian(height))
        header.append(contentsOf: [8, 0, 0, 0, 0])  // 8-bit greyscale, deflate, no filter, no interlace
        data.append(chunk("IHDR", header))
        // A zlib stream of a few zero bytes; the decoder would need far more.
        data.append(chunk("IDAT", Data([0x78, 0x9C, 0x63, 0x00, 0x00, 0x00, 0x01, 0x00, 0x01])))
        data.append(chunk("IEND", Data()))
        return data
    }

    /// A 4 × 4 GIF whose screen and only frame are made to claim `width` × `height` pixels.
    static func hugeGIFHeader(width: UInt16, height: UInt16) -> Data {
        var bytes: [UInt8] = [
            0x47, 0x49, 0x46, 0x38, 0x37, 0x61, 0x04, 0x00, 0x04, 0x00, 0x91, 0x00, 0x00,
            0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x21, 0xF9, 0x04, 0x09, 0x00, 0x00, 0x02, 0x00,
            0x2C, 0x00, 0x00, 0x00, 0x00, 0x04, 0x00, 0x04, 0x00, 0x00,
            0x02, 0x04, 0x94, 0x8F, 0x29, 0x05, 0x00, 0x3B,
        ]
        let size = littleEndian(width) + littleEndian(height)
        bytes.replaceSubrange(6..<10, with: size)
        bytes.replaceSubrange(38..<42, with: size)
        return Data(bytes)
    }

    static func pdf() -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 100, height: 100)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.fill(CGRect(x: 10, y: 10, width: 50, height: 50))
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    @Test func readsTheSizeFromTheHeader() {
        let header = ImageDecoder.header(of: Self.png(width: 300, height: 120))
        #expect(header?.pixelWidth == 300)
        #expect(header?.pixelHeight == 120)
    }

    @Test func refusesHugeDimensionsBeforeDecoding() {
        let png = Self.hugePNGHeader(width: 20_000, height: 20_000)
        let gif = Self.hugeGIFHeader(width: 20_000, height: 20_000)
        let wide = Self.hugePNGHeader(width: 16_385, height: 10)
        // 12000 × 12000 is under the side limit but over 100 megapixels.
        let area = Self.hugePNGHeader(width: 12_000, height: 12_000)
        let pngSize = png.count
        #expect(pngSize < 1024)
        #expect(ImageDecoder.header(of: png) == nil)
        #expect(ImageDecoder.header(of: gif) == nil)
        #expect(ImageDecoder.header(of: wide) == nil)
        #expect(ImageDecoder.header(of: area) == nil)
        let decoded = ImageDecoder.decode(png, maxPixelSize: 64)
        #expect(decoded == nil)
    }

    @Test func acceptsTheLargestAllowedSides() {
        let tall = Self.hugePNGHeader(width: 10, height: 16_384)
        let gif = Self.image(width: 40, height: 30, type: .gif)
        let header = ImageDecoder.header(of: tall)
        let gifHeader = ImageDecoder.header(of: gif)
        #expect(header?.pixelHeight == 16_384)
        #expect(gifHeader?.pixelHeight == 30)
    }

    @Test func refusesFormatsThatAreNotRaster() {
        let pdf = Self.pdf()
        let text = Data("not an image".utf8)
        #expect(ImageDecoder.header(of: pdf) == nil)
        #expect(ImageDecoder.decode(pdf, maxPixelSize: 64) == nil)
        #expect(ImageDecoder.header(of: text) == nil)
    }

    @Test func decodesAtTheAskedSize() {
        let image = ImageDecoder.decode(Self.png(width: 400, height: 200), maxPixelSize: 100)
        #expect(image?.width == 100)
        #expect(image?.height == 50)
    }

    @Test func drawnSizeIsHalfThePixelsWithinTheColumnAndHeight() {
        let natural = ImageSizing.drawnSize(pixelWidth: 400, pixelHeight: 200, columnWidth: 600, maxHeight: 800)
        let narrow = ImageSizing.drawnSize(pixelWidth: 2000, pixelHeight: 1000, columnWidth: 500, maxHeight: 800)
        let tall = ImageSizing.drawnSize(pixelWidth: 200, pixelHeight: 4000, columnWidth: 500, maxHeight: 800)
        #expect(natural == CGSize(width: 200, height: 100))
        #expect(narrow == CGSize(width: 500, height: 250))
        #expect(tall == CGSize(width: 40, height: 800))
    }

    @Test func decodeSizeFollowsTheDrawnSizeAndScale() {
        let pixels = ImageSizing.decodePixels(pixelWidth: 2000, pixelHeight: 1000, drawn: CGSize(width: 500, height: 250),
                                              scale: 2)
        let small = ImageSizing.decodePixels(pixelWidth: 300, pixelHeight: 100, drawn: CGSize(width: 150, height: 50),
                                             scale: 3)
        #expect(pixels == 1000)
        #expect(small == 300)
    }

    private static func chunk(_ type: String, _ body: Data) -> Data {
        var typed = Data(type.utf8)
        typed.append(body)
        var data = Data(bigEndian(UInt32(body.count)))
        data.append(typed)
        data.append(contentsOf: bigEndian(crc32(typed)))
        return data
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return ~crc
    }

    private static func bigEndian(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    }

    private static func littleEndian(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8(value >> 8)]
    }
}

extension ImageDecoderTests {
    /// A flat grey image of `width` × `height` pixels in `type`, compressed where the format allows.
    static func flatImage(width: Int, height: Int, type: UTType) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        let properties = [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5]] as CFDictionary
        CGImageDestinationAddImage(destination, context.makeImage()!, properties)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    /// GIF and TIFF decoders build the whole image before downsampling it, so they get a lower pixel cap than PNG.
    @Test func formatsDecodedWholeHaveALowerCap() {
        let gif = Self.flatImage(width: 4_200, height: 4_000, type: .gif)
        let tiff = Self.flatImage(width: 4_200, height: 4_000, type: .tiff)
        let png = Self.flatImage(width: 4_200, height: 4_000, type: .png)
        let smallGIF = Self.flatImage(width: 400, height: 300, type: .gif)
        let gifHeader = ImageDecoder.header(of: gif)
        let tiffHeader = ImageDecoder.header(of: tiff)
        let pngHeader = ImageDecoder.header(of: png)
        let smallHeader = ImageDecoder.header(of: smallGIF)
        // The files themselves are sound: their headers state the size, which only the cap refuses.
        let gifWidth = Self.statedWidth(gif)
        let tiffWidth = Self.statedWidth(tiff)
        #expect(gifWidth == 4_200)
        #expect(tiffWidth == 4_200)
        #expect(gifHeader == nil)
        #expect(tiffHeader == nil)
        #expect(pngHeader?.pixelWidth == 4_200)
        #expect(smallHeader?.pixelWidth == 400)
    }

    static func statedWidth(_ data: Data) -> Int? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }
        return (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue
    }

    @Test func pixelCapsPerFormat() {
        let gif = ImageDecoder.maxPixels(forType: UTType.gif.identifier)
        let bmp = ImageDecoder.maxPixels(forType: UTType.bmp.identifier)
        let tiff = ImageDecoder.maxPixels(forType: UTType.tiff.identifier)
        let png = ImageDecoder.maxPixels(forType: UTType.png.identifier)
        #expect(gif == 16_000_000)
        #expect(bmp == 16_000_000)
        #expect(tiff == 16_000_000)
        #expect(png == 100_000_000)
    }
}
