import Foundation
import Testing
@testable import AnclaEditor

@Suite struct EncodingGuessTests {
    static let spanish = "¿Qué año tan raro? “Sí”, dijo la niña: cuesta 5 € la canción.\n"
    static let spanishLatin1 = "¿Qué año tan raro? «Sí», dijo la niña junto al pingüino.\n"

    static func random(count: Int, seed: UInt32, noZero: Bool) -> Data {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(count)
        var state = seed
        for _ in 0..<count {
            state = state &* 1_103_515_245 &+ 12345
            let byte = UInt8(truncatingIfNeeded: state >> 16)
            bytes.append(noZero && byte == 0 ? 0x20 : byte)
        }
        return Data(bytes)
    }

    @Test func utf8StaysUTF8WithItsBOM() throws {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data("café\r\n".utf8)
        let decoded = try #require(EncodingGuess.decode(data))
        let back = Data(decoded.text.utf8)
        #expect(decoded.encoding == .utf8)
        #expect(back == data)
    }

    @Test func emptyAndPlainASCIIAreUTF8() throws {
        let empty = try #require(EncodingGuess.decode(Data()))
        let plain = try #require(EncodingGuess.decode(Data("plain\n".utf8)))
        #expect(empty.encoding == .utf8)
        #expect(plain.encoding == .utf8)
    }

    @Test func windowsLatin1() throws {
        let data = Data([0x63, 0x61, 0x66, 0xE9, 0x20, 0x93, 0x71, 0x94])   // café “q”
        let decoded = try #require(EncodingGuess.decode(data))
        #expect(decoded.text == "café “q”")
        #expect(decoded.encoding != .utf8)
    }

    @Test func spanishInWindowsLatin1() throws {
        let data = try #require(Self.spanish.data(using: .windowsCP1252))
        let decoded = try #require(EncodingGuess.decode(data))
        #expect(decoded.text == Self.spanish)
        #expect(decoded.encoding == .other(.windowsCP1252))
    }

    @Test func capitalsInWindowsLatin1() throws {
        let text = "ÉL ESTÁ AQUÍ: CAFÉ, AÑO, NIÑO, CANCIÓN.\n"
        let data = try #require(text.data(using: .windowsCP1252))
        let decoded = try #require(EncodingGuess.decode(data))
        #expect(decoded.text == text)
        #expect(decoded.encoding == .other(.windowsCP1252))
    }

    @Test func spanishInISOLatin1() throws {
        let data = try #require(Self.spanishLatin1.data(using: .isoLatin1))
        let decoded = try #require(EncodingGuess.decode(data))
        #expect(decoded.text == Self.spanishLatin1)
        #expect(decoded.encoding != .utf8)
    }

    @Test func spanishInMacRoman() throws {
        let data = try #require(Self.spanish.data(using: .macOSRoman))
        let decoded = try #require(EncodingGuess.decode(data))
        #expect(decoded.text == Self.spanish)
        #expect(decoded.encoding == .other(.macOSRoman))
    }

    @Test func shortWordsInMacRoman() throws {
        let data = try #require("La niña y el año. Qué.".data(using: .macOSRoman))
        let decoded = try #require(EncodingGuess.decode(data))
        #expect(decoded.text == "La niña y el año. Qué.")
    }

    @Test func utf16WithBOM() throws {
        let data = Data([0xFF, 0xFE, 0x68, 0x00, 0x69, 0x00])
        let decoded = try #require(EncodingGuess.decode(data))
        #expect(decoded.text == "hi")
        #expect(decoded.encoding == .other(.utf16))
    }

    @Test func bigEndianUTF16WithBOM() throws {
        let data = Data([0xFE, 0xFF]) + (try #require(Self.spanish.data(using: .utf16BigEndian)))
        let decoded = try #require(EncodingGuess.decode(data))
        #expect(decoded.text == Self.spanish)
        #expect(decoded.encoding == .other(.utf16))
    }

    @Test func utf16WithoutBOM() throws {
        let little = try #require(Self.spanish.data(using: .utf16LittleEndian))
        let big = try #require(Self.spanish.data(using: .utf16BigEndian))
        let fromLittle = try #require(EncodingGuess.decode(little))
        let fromBig = try #require(EncodingGuess.decode(big))
        #expect(fromLittle.text == Self.spanish)
        #expect(fromLittle.encoding == .other(.utf16LittleEndian))
        #expect(fromBig.text == Self.spanish)
        #expect(fromBig.encoding == .other(.utf16BigEndian))
    }

    @Test func bytesWithNULsAreNotText() {
        let data = Data("abc".utf8) + Data([0x00, 0x00, 0xE9, 0xFF]) + Data("def".utf8)
        #expect(EncodingGuess.decode(data) == nil)
        #expect(EncodingGuess.decode(Self.random(count: 4096, seed: 7, noZero: false)) == nil)
        #expect(EncodingGuess.decode(Data((0...255).map(UInt8.init))) == nil)
    }

    @Test func anyBytesWithoutNULsDecode() throws {
        let decoded = try #require(EncodingGuess.decode(Data((1...255).map(UInt8.init))))
        #expect(decoded.encoding != .utf8)
        #expect(!decoded.text.isEmpty)
    }

    @Test func binaryLookingDataWithoutNULsDecodesWithoutReplacements() throws {
        let decoded = try #require(EncodingGuess.decode(Self.random(count: 4096, seed: 7, noZero: true)))
        let replaced = decoded.text.unicodeScalars.contains("\u{FFFD}")
        #expect(decoded.encoding != .utf8)
        #expect(!replaced)
    }

    /// UTF-8 text with one byte that is not UTF-8: the valid characters stay as they are and the stray byte is read
    /// as Windows Latin 1, so nothing is replaced and nothing else turns into the wrong letters.
    @Test func strayByteInsideUTF8() throws {
        let data = Data("Canción “uno” ".utf8) + Data([0xE9]) + Data(" fin\n".utf8)
        let decoded = try #require(EncodingGuess.decode(data))
        #expect(decoded.encoding == .utf8WithStrayBytes)
        #expect(decoded.text == "Canción “uno” é fin\n")
    }

    @Test func strayBytesWithoutAWindowsCharacterKeepTheirLatin1Character() throws {
        let data = Data("El año del ñandú ".utf8) + Data([0x81, 0xE2, 0x82]) + Data("x".utf8)
        let decoded = try #require(EncodingGuess.decode(data))
        #expect(decoded.encoding == .utf8WithStrayBytes)
        #expect(decoded.text == "El año del ñandú \u{81}â‚x")
    }

    /// More stray bytes than UTF-8 characters still read as UTF-8 when that reading makes more sense.
    @Test func manyStrayBytesAroundOneUTF8Character() throws {
        let data = Data("Él dijo ".utf8) + Data([0xE9, 0xE9, 0xE9]) + Data("\n".utf8)
        let decoded = try #require(EncodingGuess.decode(data))
        #expect(decoded.encoding == .utf8WithStrayBytes)
        #expect(decoded.text == "Él dijo ééé\n")
    }

    @Test func largeSingleByteNoteDecodesQuickly() throws {
        let line = try #require("¿Qué año? “Sí”, la niña pagó 5 € por la canción.\n".data(using: .windowsCP1252))
        var data = Data()
        while data.count < 4 * 1024 * 1024 { data.append(line) }
        let started = ContinuousClock.now
        let decoded = try #require(EncodingGuess.decode(data))
        let elapsed = ContinuousClock.now - started
        #expect(decoded.encoding == .other(.windowsCP1252))
        #expect(elapsed < .seconds(5))
    }

    @Test func largeUTF8NoteWithStrayBytesDecodesQuickly() throws {
        var data = Data()
        while data.count < 4 * 1024 * 1024 { data.append(Data("Canción del año, ñandú.\n".utf8) + Data([0xE9])) }
        let started = ContinuousClock.now
        let decoded = try #require(EncodingGuess.decode(data))
        let elapsed = ContinuousClock.now - started
        #expect(decoded.encoding == .utf8WithStrayBytes)
        #expect(elapsed < .seconds(5))
    }
}
