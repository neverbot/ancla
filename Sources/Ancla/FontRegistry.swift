import AnclaEditor
import AppKit
import CoreText
import os

/// Makes the bundled fonts available to this process and loads them by family, weight and slant.
@MainActor
enum FontRegistry {
    private static let log = Logger(subsystem: "com.neverbot.ancla", category: "fonts")
    private static var reportedMissing = false
    /// The folder the fonts were registered from and how many files it gave, once `registerBundledFonts` ran.
    private(set) static var registered: (folder: URL, count: Int)?

    /// Registers every `.ttf` and `.otf` in the bundled fonts folder for this process. Returns the number of files
    /// registered; when the folder or a file is missing the theme fonts fall back to the system faces.
    @discardableResult
    static func registerBundledFonts() -> Int {
        guard let folder = fontsFolder() else {
            log.error("Bundled fonts folder not found; using system fonts")
            return 0
        }
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        let files = (walker?.allObjects as? [URL] ?? []).filter { ["ttf", "otf"].contains($0.pathExtension.lowercased()) }
        var registered = 0
        for url in files {
            var error: Unmanaged<CFError>?
            if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                registered += 1
            } else {
                let reason = error?.takeRetainedValue().localizedDescription ?? "unknown error"
                log.error("Cannot register font \(url.lastPathComponent, privacy: .public): \(reason, privacy: .public)")
            }
        }
        Self.registered = (folder, registered)
        return registered
    }

    /// The bundled face, or a system face of the same kind when it cannot be loaded.
    static func font(_ family: FontFamily, weight: FontWeight, italic: Bool, size: CGFloat) -> NSFont {
        let name = FontFaces.postScriptName(family, weight: weight, italic: italic)
        if let font = NSFont(name: name, size: size), font.fontName == name {
            return font
        }
        if !reportedMissing {
            reportedMissing = true
            log.error("Font \(name, privacy: .public) is not available; using a system font")
        }
        let systemWeight: NSFont.Weight = switch weight {
        case .regular: .regular
        case .semibold: .semibold
        case .bold: .bold
        }
        let base = family == .mono
            ? NSFont.monospacedSystemFont(ofSize: size, weight: systemWeight)
            : NSFont.systemFont(ofSize: size, weight: systemWeight)
        return italic ? NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask) : base
    }

    /// `Contents/Resources/fonts` inside the app; for the bare executable, `packaging/fonts` in the source tree,
    /// found by walking up from the executable.
    private static func fontsFolder() -> URL? {
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        if let resources = Bundle.main.resourceURL?.appendingPathComponent("fonts"),
           manager.fileExists(atPath: resources.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return resources
        }
        if Bundle.main.bundleURL.pathExtension == "app" { return nil }
        guard var folder = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent() else {
            return nil
        }
        for _ in 0..<6 {
            let candidate = folder.appendingPathComponent("packaging/fonts")
            if manager.fileExists(atPath: candidate.path, isDirectory: &isDirectory), isDirectory.boolValue {
                return candidate
            }
            folder.deleteLastPathComponent()
        }
        return nil
    }
}
