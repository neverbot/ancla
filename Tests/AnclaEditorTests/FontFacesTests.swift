import AnclaEditor
import CoreText
import Foundation
import Testing

@Suite struct FontFacesTests {
    /// Every font file in `packaging/fonts`, found from this source file's location.
    static let fontFiles: [URL] = {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = repository.appendingPathComponent("packaging/fonts")
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        let files = (walker?.allObjects as? [URL]) ?? []
        return files.filter { ["ttf", "otf"].contains($0.pathExtension) }.sorted { $0.path < $1.path }
    }()

    /// Registers the bundled files once for the test process; a file already registered is not an error here.
    static let registered: Bool = {
        for url in fontFiles {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return true
    }()

    static func names(in url: URL) -> [String] {
        let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] ?? []
        return descriptors.compactMap { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }
    }

    static var everyFace: [(FontFamily, FontWeight, Bool)] {
        FontFamily.allCases.flatMap { family in
            FontWeight.allCases.flatMap { weight in [(family, weight, false), (family, weight, true)] }
        }
    }

    @Test func everyFaceLoadsTheFontAskedFor() {
        let ready = Self.registered
        #expect(ready)
        for (family, weight, italic) in Self.everyFace {
            let name = FontFaces.postScriptName(family, weight: weight, italic: italic)
            let font = CTFontCreateWithName(name as CFString, 12, nil)
            let loaded = CTFontCopyPostScriptName(font) as String
            #expect(loaded == name, "\(family) \(weight) italic: \(italic)")
        }
    }

    @Test func everyBundledFileIsUsed() {
        let used = Set(Self.everyFace.map { FontFaces.postScriptName($0.0, weight: $0.1, italic: $0.2) })
        let count = Self.fontFiles.count
        #expect(count == 20)
        for url in Self.fontFiles {
            let names = Self.names(in: url)
            #expect(names.count == 1, "\(url.lastPathComponent)")
            for name in names {
                #expect(used.contains(name), "\(url.lastPathComponent) holds \(name)")
            }
        }
    }

    @Test func missingSemiboldFallsBackToBold() {
        let duo = FontFaces.postScriptName(.duo, weight: .semibold, italic: false)
        let duoBold = FontFaces.postScriptName(.duo, weight: .bold, italic: false)
        let mono = FontFaces.postScriptName(.mono, weight: .semibold, italic: true)
        let monoBold = FontFaces.postScriptName(.mono, weight: .bold, italic: true)
        #expect(duo == duoBold)
        #expect(mono == monoBold)
    }
}
