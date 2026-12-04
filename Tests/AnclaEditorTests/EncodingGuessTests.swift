import Foundation
import Testing
@testable import AnclaEditor

@Suite struct EncodingGuessTests {
    static let spanish = "¿Qué año tan raro? “Sí”, dijo la niña: cuesta 5 € la canción.\n"
    static let spanishLatin1 = "¿Qué año tan raro? «Sí», dijo la niña junto al pingüino.\n"

    @Test func utf8StaysUTF8WithItsBOM() {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data("café\r\n".utf8)
        let decoded = EncodingGuess.decode(data)
        let back = Data(decoded.text.utf8)
        #expect(decoded.encoding == .utf8)
        #expect(back == data)
    }

    @Test func emptyAndPlainASCIIAreUTF8() {
        #expect(EncodingGuess.decode(Data()).encoding == .utf8)
        #expect(EncodingGuess.decode(Data("plain\n".utf8)).encoding == .utf8)
    }

    @Test func windowsLatin1() {
        let data = Data([0x63, 0x61, 0x66, 0xE9, 0x20, 0x93, 0x71, 0x94])   // café “q”
        let decoded = EncodingGuess.decode(data)
        #expect(decoded.text == "café “q”")
        #expect(decoded.encoding != .utf8)
    }

    @Test func spanishInWindowsLatin1() throws {
        let data = try #require(Self.spanish.data(using: .windowsCP1252))
        let decoded = EncodingGuess.decode(data)
        #expect(decoded.text == Self.spanish)
        #expect(decoded.encoding == .other(.windowsCP1252))
    }

    @Test func spanishInISOLatin1() throws {
        let data = try #require(Self.spanishLatin1.data(using: .isoLatin1))
        let decoded = EncodingGuess.decode(data)
        #expect(decoded.text == Self.spanishLatin1)
        #expect(decoded.encoding != .utf8)
    }

    @Test func spanishInMacRoman() throws {
        let data = try #require(Self.spanish.data(using: .macOSRoman))
        let decoded = EncodingGuess.decode(data)
        #expect(decoded.text == Self.spanish)
        #expect(decoded.encoding == .other(.macOSRoman))
    }

    @Test func shortWordsInMacRoman() throws {
        let data = try #require("La niña y el año.".data(using: .macOSRoman))
        let decoded = EncodingGuess.decode(data)
        #expect(decoded.text == "La niña y el año.")
    }

    @Test func utf16WithBOM() {
        let data = Data([0xFF, 0xFE, 0x68, 0x00, 0x69, 0x00])
        let decoded = EncodingGuess.decode(data)
        #expect(decoded.text == "hi")
        #expect(decoded.encoding == .other(.utf16))
    }

    @Test func bigEndianUTF16WithBOM() throws {
        let data = Data([0xFE, 0xFF]) + (try #require(Self.spanish.data(using: .utf16BigEndian)))
        let decoded = EncodingGuess.decode(data)
        #expect(decoded.text == Self.spanish)
        #expect(decoded.encoding == .other(.utf16))
    }

    @Test func anythingDecodes() {
        let data = Data((0...255).map(UInt8.init))
        let decoded = EncodingGuess.decode(data)
        #expect(decoded.encoding != .utf8)
        #expect(!decoded.text.isEmpty)
    }

    @Test func binaryLookingDataDecodes() {
        var bytes: [UInt8] = []
        var seed: UInt32 = 7
        for _ in 0..<4096 {
            seed = seed &* 1_103_515_245 &+ 12345
            bytes.append(UInt8(truncatingIfNeeded: seed >> 16))
        }
        let decoded = EncodingGuess.decode(Data(bytes))
        let characters = decoded.text.unicodeScalars.count
        let replaced = decoded.text.unicodeScalars.contains("\u{FFFD}")
        #expect(decoded.encoding != .utf8)
        #expect(decoded.encoding != .utf8WithStrayBytes)
        #expect(characters == 4096)
        #expect(!replaced)
    }

    /// UTF-8 text with one byte that is not UTF-8: the valid characters stay as they are and the stray byte is read
    /// as Windows Latin 1, so nothing is replaced and nothing else turns into the wrong letters.
    @Test func strayByteInsideUTF8() {
        let data = Data("Canción “uno” ".utf8) + Data([0xE9]) + Data(" fin\n".utf8)
        let decoded = EncodingGuess.decode(data)
        #expect(decoded.encoding == .utf8WithStrayBytes)
        #expect(decoded.text == "Canción “uno” é fin\n")
    }

    @Test func strayBytesWithoutAWindowsCharacterKeepTheirLatin1Character() {
        let data = Data("El año del ñandú ".utf8) + Data([0x81, 0xE2, 0x82]) + Data("x".utf8)
        let decoded = EncodingGuess.decode(data)
        #expect(decoded.encoding == .utf8WithStrayBytes)
        #expect(decoded.text == "El año del ñandú \u{81}â‚x")
    }
}
