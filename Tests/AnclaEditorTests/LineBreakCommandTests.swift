import AppKit
import Testing
@testable import AnclaEditor

@Suite struct LineBreakCommandTests {
    @Test func everyBreakCommandInsertsTheNoteEnding() {
        for selector in LineBreakCommand.selectors {
            let crlf = LineBreakCommand.text(for: selector, in: .crlf)
            let cr = LineBreakCommand.text(for: selector, in: .cr)
            #expect(crlf == "\r\n")
            #expect(cr == "\r")
        }
        let other = LineBreakCommand.text(for: "insertTab:", in: .crlf)
        #expect(other == nil)
    }

    /// The names must be real text-view commands, or the editor's overrides would never be reached.
    @Test @MainActor func selectorsAreTextViewCommands() {
        let view = NSTextView()
        for name in LineBreakCommand.selectors {
            let responds = view.responds(to: Selector(name))
            #expect(responds, "\(name)")
        }
    }

    /// Text inserted into a TextKit 2 view after conversion keeps the note's ending byte for byte.
    @Test @MainActor func convertedInsertionKeepsTheEnding() {
        let content = NSTextContentStorage()
        let layout = NSTextLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude))
        layout.textContainer = container
        content.addTextLayoutManager(layout)
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400), textContainer: container)
        view.isRichText = false
        view.string = "a\r\n"
        let ending = LineEnding.dominant(in: view.string)
        let end = NSRange(location: (view.string as NSString).length, length: 0)
        view.insertText(ending.normalize("b\nc\u{2028}d\re"), replacementRange: end)
        let bytes = Data(view.string.utf8)
        #expect(bytes == Data("a\r\nb\r\nc\u{2028}d\r\ne".utf8))
    }
}
