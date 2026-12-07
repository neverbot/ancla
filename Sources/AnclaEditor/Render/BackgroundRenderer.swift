import AnclaCore
import Foundation
import os

/// Parses and plans notes off the main thread. Only the newest announced version is worth rendering: a request
/// for an older one returns nil without parsing, so a burst of keystrokes costs one parse, not one per key.
public actor BackgroundRenderer {
    private let parser = MarkdownParser()
    private let newest = OSAllocatedUnfairLock(initialState: 0)

    public init() {}

    /// Records that `version` exists; requests for older versions are skipped from now on.
    public nonisolated func announce(_ version: Int) {
        newest.withLock { $0 = max($0, version) }
    }

    /// The rendering of `request`, or nil when a newer version was announced before it started.
    public func render(_ request: RenderRequest) -> EditorRendering? {
        guard newest.withLock({ $0 }) <= request.version else { return nil }
        let clock = ContinuousClock()
        let start = clock.now
        let text = SourceText(request.text)
        let tree = parser.parse(text)
        let document = MarkdownDocument(text: text, tree: tree)
        let plan = StylePlanner(hidesHeadingMarkers: request.hidesHeadingMarkers).plan(document, tree: tree)
        // Links to the note itself are checked against the headings it has now, saved or not.
        let checks = plan.links.map { request.index?.check($0.link, from: request.notePath, current: document.summary) }
        let imagePaths = plan.images.map { image in
            request.index.flatMap { ImageSource.loadablePath($0.check(image.link, from: request.notePath).resolution) }
        }
        let marks = request.listsSourceMarks ? SourceMarkers.ranges(in: plan, text: request.text as NSString) : nil
        return EditorRendering(
            version: request.version, utf16Length: request.text.utf16.count, plan: plan, linkChecks: checks,
            imagePaths: imagePaths, sourceMarks: marks, duration: clock.now - start)
    }
}
