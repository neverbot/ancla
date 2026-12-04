import Foundation

/// How a note's bytes were read.
public enum NoteEncoding: Hashable, Sendable {
    /// Valid UTF-8, a byte order mark included: the text gives back the exact bytes.
    case utf8
    /// UTF-8 holding a few bytes that are not UTF-8; each of those is read as a Windows Latin 1 character.
    case utf8WithStrayBytes
    /// Another encoding: UTF-16 with a byte order mark, or a single-byte Western encoding.
    case other(String.Encoding)
}

/// Turns a note's bytes into text. Valid UTF-8 always reads as UTF-8; anything else still reads as some text, never
/// with replacement characters, so the user can see it and convert it.
public enum EncodingGuess {
    /// The single-byte encodings tried for bytes that are not UTF-8, in the order that wins a tie.
    static let candidates: [String.Encoding] = [.windowsCP1252, .macOSRoman, .isoLatin1]

    /// Byte-for-byte UTF-8 (byte order mark kept); else UTF-16 with a byte order mark; else UTF-8 with stray bytes
    /// when valid multi-byte UTF-8 sequences are at least as many as the stray bytes; else the single-byte Western
    /// encoding whose text reads most like Western European prose; ISO Latin 1, which decodes any bytes, comes last.
    public static func decode(_ data: Data) -> (text: String, encoding: NoteEncoding) {
        let utf8 = String(decoding: data, as: UTF8.self)
        if Data(utf8.utf8) == data { return (utf8, .utf8) }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let text = String(data: data, encoding: .utf16) {
            return (text, .other(.utf16))
        }
        let bytes = [UInt8](data)
        if let mixed = decodeStrayBytes(bytes) { return (mixed, .utf8WithStrayBytes) }
        var best: (text: String, encoding: String.Encoding, score: Int)?
        for encoding in candidates {
            guard let text = String(data: data, encoding: encoding) else { continue }
            let score = plausibility(text)
            if best == nil || score > best!.score { best = (text, encoding, score) }
        }
        if let best { return (best.text, .other(best.encoding)) }
        // ISO Latin 1 maps every byte to the character of the same number.
        return (String(String.UnicodeScalarView(bytes.map(Unicode.Scalar.init))), .other(.isoLatin1))
    }

    // MARK: - UTF-8 with stray bytes

    /// Decodes valid UTF-8 sequences as UTF-8 and every other byte as one Windows Latin 1 character (ISO Latin 1 for
    /// the five bytes Windows Latin 1 leaves undefined). Nil unless valid multi-byte sequences are at least as many
    /// as the stray bytes: fewer point to a single-byte encoding, or to bytes that are not text at all.
    static func decodeStrayBytes(_ bytes: [UInt8]) -> String? {
        var scalars = String.UnicodeScalarView()
        var multiByte = 0
        var stray = 0
        var index = 0
        while index < bytes.count {
            let length = validSequenceLength(bytes, at: index)
            if length == 0 {
                scalars.append(windowsLatin1(bytes[index]))
                stray += 1
                index += 1
                continue
            }
            if length > 1 { multiByte += 1 }
            let decoded = String(decoding: bytes[index..<index + length], as: UTF8.self)
            scalars.append(contentsOf: decoded.unicodeScalars)
            index += length
        }
        return multiByte > 0 && stray <= multiByte ? String(scalars) : nil
    }

    /// The length of the well-formed UTF-8 sequence starting at `index`, or 0 when the byte there starts none.
    static func validSequenceLength(_ bytes: [UInt8], at index: Int) -> Int {
        let lead = bytes[index]
        let second: ClosedRange<UInt8>
        let length: Int
        switch lead {
        case 0x00...0x7F: return 1
        case 0xC2...0xDF: (length, second) = (2, 0x80...0xBF)
        case 0xE0: (length, second) = (3, 0xA0...0xBF)
        case 0xE1...0xEC, 0xEE...0xEF: (length, second) = (3, 0x80...0xBF)
        case 0xED: (length, second) = (3, 0x80...0x9F)
        case 0xF0: (length, second) = (4, 0x90...0xBF)
        case 0xF1...0xF3: (length, second) = (4, 0x80...0xBF)
        case 0xF4: (length, second) = (4, 0x80...0x8F)
        default: return 0
        }
        guard index + length <= bytes.count, second.contains(bytes[index + 1]) else { return 0 }
        for offset in 2..<max(2, length) where !(0x80...0xBF).contains(bytes[index + offset]) { return 0 }
        return length
    }

    private static func windowsLatin1(_ byte: UInt8) -> Unicode.Scalar {
        if let text = String(bytes: [byte], encoding: .windowsCP1252), let scalar = text.unicodeScalars.first,
           text.unicodeScalars.count == 1 {
            return scalar
        }
        return Unicode.Scalar(byte)
    }

    // MARK: - Single-byte encodings

    /// Characters common in Western European prose outside ASCII.
    private static let common: Set<Character> = Set(
        "áéíóúàèìòùâêîôûäëïöüÿçñãõåæœøßÁÉÍÓÚÑÜÇ¿¡«»“”‘’„€–—…°ºª·")

    /// Punctuation that does not sit between two letters of a word.
    private static let wordBreaking: Set<Character> = Set("¿¡«»“”„€–—…")

    /// Higher for text that reads like prose: common accented letters and punctuation score; control characters,
    /// rare symbols, capital letters inside a lowercase word and dashes or quotes inside a word (signs of the wrong
    /// code page) cost.
    static func plausibility(_ text: String) -> Int {
        let characters = Array(text)
        var score = 0
        for (index, character) in characters.enumerated() where !character.isASCII {
            let previous = index > 0 ? characters[index - 1] : " "
            let next = index + 1 < characters.count ? characters[index + 1] : " "
            let capitalInsideWord = character.isUppercase && previous.isLowercase
            if wordBreaking.contains(character), previous.isLetter, next.isLetter {
                score -= 2
            } else if common.contains(character) {
                score += capitalInsideWord ? -2 : 2
            } else if character.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
                score -= 4
            } else if character.isLetter {
                score -= capitalInsideWord ? 3 : 1
            } else {
                score -= 2
            }
        }
        return score
    }
}
