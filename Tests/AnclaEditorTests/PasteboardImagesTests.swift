import AnclaEditor
import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers

/// Every pasteboard here is a named one made for the test and released after it.
@Suite @MainActor struct PasteboardImagesTests {
    private func pasteboard(_ fill: (NSPasteboard) -> Void) -> NSPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("ancla-tests-\(UUID().uuidString)"))
        pasteboard.clearContents()
        fill(pasteboard)
        return pasteboard
    }

    private static let png = Data([0x89, 0x50, 0x4E, 0x47, 1])
    private static let jpeg = Data([0xFF, 0xD8, 0xFF, 2])

    private static var tiff: Data {
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return bitmap.tiffRepresentation!
    }

    @Test func imageFilesFromADrop() {
        let urls = [URL(fileURLWithPath: "/tmp/a.png"), URL(fileURLWithPath: "/tmp/b photo.HEIC")]
        let board = pasteboard { $0.writeObjects(urls as [NSURL]) }
        defer { board.releaseGlobally() }
        let content = PasteboardImages.classify(board, isDrop: true)
        #expect(content == .files(urls))
    }

    @Test func aNonImageFileLeavesTheDropAsItIs() {
        let urls = [URL(fileURLWithPath: "/tmp/a.png"), URL(fileURLWithPath: "/tmp/notes.pdf")]
        let board = pasteboard { $0.writeObjects(urls as [NSURL]) }
        defer { board.releaseGlobally() }
        let content = PasteboardImages.classify(board, isDrop: true)
        #expect(content == .none)
    }

    @Test func aCopiedFileWinsOverItsIcon() {
        let url = URL(fileURLWithPath: "/tmp/shot.jpg")
        let board = pasteboard { board in
            board.writeObjects([url as NSURL])
            board.setData(Self.tiff, forType: .tiff)
            board.setString("shot.jpg", forType: .string)
        }
        defer { board.releaseGlobally() }
        let content = PasteboardImages.classify(board, isDrop: false)
        #expect(content == .files([url]))
    }

    @Test func prefersTheOriginalEncoding() {
        let board = pasteboard { board in
            board.declareTypes([.tiff, NSPasteboard.PasteboardType(UTType.jpeg.identifier)], owner: nil)
            board.setData(Self.tiff, forType: .tiff)
            board.setData(Self.jpeg, forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier))
        }
        defer { board.releaseGlobally() }
        let content = PasteboardImages.classify(board, isDrop: false)
        #expect(content == .data(Self.jpeg, fileExtension: "jpg"))
    }

    @Test func aScreenshotPastesAsPNG() {
        let board = pasteboard { $0.setData(Self.png, forType: .png) }
        defer { board.releaseGlobally() }
        let content = PasteboardImages.classify(board, isDrop: false)
        #expect(content == .data(Self.png, fileExtension: "png"))
    }

    @Test func bitmapsAreEncodedToPNG() throws {
        let board = pasteboard { $0.setData(Self.tiff, forType: .tiff) }
        defer { board.releaseGlobally() }
        guard case .data(let data, let fileExtension) = PasteboardImages.classify(board, isDrop: false) else {
            Issue.record("no image data")
            return
        }
        #expect(fileExtension == "png")
        let signature = Array(data.prefix(4))
        #expect(signature == [0x89, 0x50, 0x4E, 0x47])
    }

    @Test func promisedImagesComeBeforeBitmaps() {
        let board = pasteboard { board in
            let item = NSPasteboardItem()
            item.setString(UTType.jpeg.identifier, forType: PasteboardImages.promisedContentType)
            item.setData(Self.tiff, forType: .tiff)
            item.setString("https://example.com/a.jpg", forType: .URL)
            board.writeObjects([item])
        }
        defer { board.releaseGlobally() }
        let content = PasteboardImages.classify(board, isDrop: true)
        #expect(content == .promisedFiles)
    }

    @Test func promisedDocumentsAreNotImages() {
        let board = pasteboard { board in
            let item = NSPasteboardItem()
            item.setString(UTType.pdf.identifier, forType: PasteboardImages.promisedContentType)
            board.writeObjects([item])
        }
        defer { board.releaseGlobally() }
        let content = PasteboardImages.classify(board, isDrop: true)
        #expect(content == .none)
    }

    @Test func aDraggedImageAddressIsOnlyALink() {
        let board = pasteboard { board in
            let item = NSPasteboardItem()
            item.setString("https://example.com/pics/cat.webp?size=2", forType: .URL)
            item.setString("https://example.com/pics/cat.webp?size=2", forType: .string)
            board.writeObjects([item])
        }
        defer { board.releaseGlobally() }
        let dropped = PasteboardImages.classify(board, isDrop: true)
        #expect(dropped == .linkOnly)
        // Pasted with its text, the address is text.
        let pasted = PasteboardImages.classify(board, isDrop: false)
        #expect(pasted == .none)
    }

    @Test func aPastedImageAddressWithoutTextIsOnlyALink() {
        let board = pasteboard { $0.setString("https://example.com/cat.png", forType: .URL) }
        defer { board.releaseGlobally() }
        let content = PasteboardImages.classify(board, isDrop: false)
        #expect(content == .linkOnly)
    }

    @Test func otherAddressesAndTextAreText() {
        let page = pasteboard { board in
            let item = NSPasteboardItem()
            item.setString("https://example.com/article", forType: .URL)
            item.setString("https://example.com/article", forType: .string)
            board.writeObjects([item])
        }
        defer { page.releaseGlobally() }
        let dropped = PasteboardImages.classify(page, isDrop: true)
        #expect(dropped == .none)
        let text = pasteboard { $0.setString("see https://example.com/cat.png", forType: .string) }
        defer { text.releaseGlobally() }
        let typed = PasteboardImages.classify(text, isDrop: true)
        #expect(typed == .none)
    }
}
