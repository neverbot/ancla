import AnclaCore
import Foundation

/// The excerpt of a linked note and its styling, read off the main thread. The last few previews are kept, keyed
/// by path, anchor and a stamp of the text they were read from (the file’s modification date, or the
/// unsaved text of an open window), so resting on the same link again reads nothing.
public actor LinkPreviewLoader {
    public struct Preview: Sendable {
        public let path: String
        public let excerpt: LinkPreviewExcerpt
        /// The styling of `excerpt.text`.
        public let rendering: EditorRendering
    }

    private struct Key: Hashable {
        let path: String
        let fragment: String?
        let stamp: String
    }

    private let parser = MarkdownParser()
    private let capacity: Int
    /// Most recently used last.
    private var cache: [(key: Key, preview: Preview)] = []

    public init(capacity: Int = 8) {
        self.capacity = capacity
    }

    /// The preview of the note at `path` for a link anchored at `fragment`: of `unsaved` when the note is open with
    /// unsaved edits, else of the file, read through `files`. Nil when the file cannot be read or is not text.
    public func preview(
        of path: String, fragment: String?, unsaved: String?, files: RepositoryFiles, index: RepositoryIndex?
    ) -> Preview? {
        let stamp: String
        if let unsaved {
            stamp = "text \(unsaved.hashValue) \(unsaved.utf8.count)"
        } else {
            guard let date = try? files.modificationDate(path) else { return nil }
            stamp = "file \(date.timeIntervalSince1970)"
        }
        let key = Key(path: path, fragment: fragment, stamp: stamp)
        if let position = cache.firstIndex(where: { $0.key == key }) {
            let entry = cache.remove(at: position)
            cache.append(entry)
            return entry.preview
        }
        let text: String
        if let unsaved {
            text = unsaved
        } else {
            guard let file = try? NoteFile.load(path, from: files) else { return nil }
            switch file.problem {
            case nil, .otherEncoding?: text = file.text
            default: return nil
            }
        }
        let excerpt = LinkPreviewExcerpt.make(text, fragment: fragment, parser: parser)
        let source = SourceText(excerpt.text)
        let tree = parser.parse(source)
        let document = MarkdownDocument(text: source, tree: tree)
        let plan = StylePlanner().plan(document, tree: tree)
        // Anchors are checked against the note's headings in the index: the excerpt holds only some of them.
        let checks = plan.links.map { index?.check($0.link, from: path) }
        let rendering = EditorRendering(
            version: 0, utf16Length: excerpt.text.utf16.count, plan: plan, linkChecks: checks,
            imagePaths: plan.images.map { _ in nil }, duration: .zero)
        let preview = Preview(path: path, excerpt: excerpt, rendering: rendering)
        cache.append((key, preview))
        if cache.count > capacity { cache.removeFirst(cache.count - capacity) }
        return preview
    }
}
