import Foundation
import UniformTypeIdentifiers

/// What a link to a file of the folder that is not a note does. Files cloned from a remote carry no quarantine, so
/// only documents that cannot run anything open in their default app; every other file is shown in Finder.
public enum FileOpening: Equatable, Sendable {
    case openInDefaultApp
    case revealInFinder

    /// Types that open in their default app.
    private static let documents: [UTType] = [.image, .pdf, .plainText, .audio, .movie]
    /// Types inside those that can run code or carry scripts: scripts and source code are plain text, and an SVG is
    /// an image that a browser may open.
    private static let excluded: [UTType] = [.script, .sourceCode, .svg, .executable]

    /// Decides from the file's type identifier (nil when unknown) and whether any execute bit is set.
    public static func decide(typeIdentifier: String?, isExecutable: Bool) -> FileOpening {
        guard !isExecutable, let typeIdentifier, let type = UTType(typeIdentifier) else { return .revealInFinder }
        if excluded.contains(where: { type.conforms(to: $0) }) { return .revealInFinder }
        return documents.contains(where: { type.conforms(to: $0) }) ? .openInDefaultApp : .revealInFinder
    }

    /// Decides from the file name's extension; a name without one is shown in Finder.
    public static func decide(fileName: String, isExecutable: Bool) -> FileOpening {
        let ext = (fileName as NSString).pathExtension
        let type = ext.isEmpty ? nil : UTType(filenameExtension: ext)
        return decide(typeIdentifier: type?.identifier, isExecutable: isExecutable)
    }
}
