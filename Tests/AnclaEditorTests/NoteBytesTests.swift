import Foundation
import Testing
@testable import AnclaEditor

@Suite struct NoteBytesTests {
    @Test func unchangedTextWritesNothing() {
        let disk = Data("\u{FEFF}---\nx: 1\n---\r\nText  \r\n".utf8)
        let text = String(decoding: disk, as: UTF8.self)
        let bytes = NoteBytes.toWrite(text: text, onDisk: disk)
        #expect(bytes == nil)
    }

    @Test func changedTextWritesItsUTF8() {
        let bytes = NoteBytes.toWrite(text: "é\r\n", onDisk: Data("e\r\n".utf8))
        #expect(bytes == Data("é\r\n".utf8))
    }

    @Test func attributedStorageKeepsEveryCharacter() {
        // The editor keeps the text in an attributed string; NSString's UTF-16 must give back the same UTF-8.
        let original = "\u{FEFF}a\r\nb\rc\u{2028}d e\u{301} 👩‍👩‍👧 \t\n"
        let storage = NSMutableAttributedString(string: original)
        storage.addAttribute(.init("x"), value: 1, range: NSRange(location: 0, length: storage.length))
        let back = Data(storage.string.utf8)
        #expect(back == Data(original.utf8))
    }
}
