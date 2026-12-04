import Foundation

/// How a note's bytes were read.
public enum NoteEncoding: Hashable, Sendable {
    /// Valid UTF-8, a byte order mark included: the text gives back the exact bytes.
    case utf8
    /// UTF-8 holding some bytes that are not UTF-8; each of those is read as a Windows Latin 1 character.
    case utf8WithStrayBytes
    /// Another encoding: UTF-16 (with or without a byte order mark), or a single-byte Western encoding.
    case other(String.Encoding)
}

/// A note's bytes read as text.
public struct DecodedText: Equatable, Sendable {
    public let text: String
    public let encoding: NoteEncoding
}

/// Turns a note's bytes into text. Valid UTF-8 always reads as UTF-8; other text reads as the most plausible
/// encoding, never with replacement characters, so the user can see it and convert it. Bytes that are not text at
/// all (NUL bytes outside UTF-8 and UTF-16) are refused. Runs in time linear in the size of the note.
public enum EncodingGuess {
    /// How many bytes, at most, are scored for each reading: this many from the start and as many from the middle.
    static let sampleSize = 256 * 1024

    /// In order: UTF-16 with a byte order mark; UTF-16 without one (NUL bytes on alternate positions); UTF-8 byte for
    /// byte (byte order mark kept, NUL bytes allowed); nil when NUL bytes remain; else the most plausible of UTF-8
    /// with stray bytes, Windows Latin 1, MacRoman and ISO Latin 1 (the first wins a tie). ISO Latin 1 decodes any
    /// bytes, so the result is nil only for bytes that are not text.
    public static func decode(_ data: Data) -> DecodedText? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let text = String(data: data, encoding: .utf16) {
            return DecodedText(text: text, encoding: .other(.utf16))
        }
        let bytes = [UInt8](data)
        let hasNUL = bytes.contains(0)
        if hasNUL, let order = utf16ByteOrder(bytes) {
            guard let text = String(data: data, encoding: order) else { return nil }
            return DecodedText(text: text, encoding: .other(order))
        }
        let utf8 = String(decoding: bytes, as: UTF8.self)
        if utf8.utf8.elementsEqual(bytes) { return DecodedText(text: utf8, encoding: .utf8) }
        if hasNUL { return nil }

        var present = [Bool](repeating: false, count: 256)
        for byte in bytes { present[Int(byte)] = true }
        let sample = sampled(bytes)
        var best: (reading: Reading, score: Int)?
        func consider(_ reading: Reading, _ score: Int) {
            if best == nil || score > best!.score { best = (reading, score) }
        }
        if let mixed = mixedScore(sample) { consider(.mixed, mixed) }
        let windowsAllLetters = singleByteAllLetters(sample, table: .windowsLatin1)
        for table in SingleByteTable.all {
            if table.undefined.indices.contains(where: { present[$0] && table.undefined[$0] }) { continue }
            var score = singleByteScore(sample, table: table)
            // A Windows Latin 1 reading made only of letters is more likely right than a MacRoman one.
            if table.encoding == .macOSRoman, windowsAllLetters {
                score -= sample.reduce(0) { $0 + ($1 >= 0x80 ? 1 : 0) }
            }
            consider(.single(table), score)
        }
        switch best!.reading {
        case .mixed:
            return DecodedText(text: decodeStrayBytes(bytes), encoding: .utf8WithStrayBytes)
        case .single(let table):
            return DecodedText(text: table.decode(bytes), encoding: .other(table.encoding))
        }
    }

    private enum Reading {
        case mixed
        case single(SingleByteTable)
    }

    /// The first `sampleSize` bytes and `sampleSize` from the middle, or all of them when they are fewer. Cuts may
    /// split a UTF-8 sequence; that costs a byte or two of score, the same for every reading.
    static func sampled(_ bytes: [UInt8]) -> ArraySlice<UInt8> {
        guard bytes.count > 2 * sampleSize else { return bytes[...] }
        let middle = bytes.count / 2
        return ArraySlice(bytes[0..<sampleSize] + bytes[middle..<middle + sampleSize])
    }

    // MARK: - UTF-16 without a byte order mark

    /// Little or big endian when NUL bytes fill at least a third of one parity of positions and almost none of the
    /// other, as in UTF-16 text that is mostly Latin; nil otherwise.
    static func utf16ByteOrder(_ bytes: [UInt8]) -> String.Encoding? {
        guard bytes.count >= 2 else { return nil }
        var even = 0
        var odd = 0
        for (index, byte) in bytes.enumerated() where byte == 0 {
            if index % 2 == 0 { even += 1 } else { odd += 1 }
        }
        let half = bytes.count / 2
        if odd * 3 >= half, even * 20 <= half { return .utf16LittleEndian }
        if even * 3 >= half, odd * 20 <= half { return .utf16BigEndian }
        return nil
    }

    // MARK: - UTF-8 with stray bytes

    /// Decodes valid UTF-8 sequences as UTF-8 and every other byte as one Windows Latin 1 character (ISO Latin 1 for
    /// the five bytes Windows Latin 1 leaves undefined), copying bytes into one buffer.
    static func decodeStrayBytes(_ bytes: [UInt8]) -> String {
        let stray = SingleByteTable.windowsLatin1Lenient
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count + bytes.count / 4)
        var index = 0
        while index < bytes.count {
            let length = validSequenceLength(bytes, at: index)
            if length == 0 {
                output.append(contentsOf: stray.utf8[Int(bytes[index])])
                index += 1
            } else {
                output.append(contentsOf: bytes[index..<index + length])
                index += length
            }
        }
        return String(decoding: output, as: UTF8.self)
    }

    /// The score of the UTF-8-with-stray-bytes reading of `sample`, or nil when it holds no valid multi-byte
    /// sequence (that reading would then equal Windows Latin 1).
    private static func mixedScore(_ sample: ArraySlice<UInt8>) -> Int? {
        let stray = SingleByteTable.windowsLatin1Lenient
        var scorer = Scorer()
        var multiByte = false
        var index = sample.startIndex
        while index < sample.endIndex {
            let length = validSequenceLength(sample, at: index)
            if length <= 1 {
                scorer.feed(length == 0 ? stray.kinds[Int(sample[index])] : Kind.ascii(sample[index]))
                index += 1
                continue
            }
            multiByte = true
            let scalar = String(decoding: sample[index..<index + length], as: UTF8.self).unicodeScalars.first!
            scorer.feed(Kind(scalar))
            index += length
        }
        return multiByte ? scorer.finish() : nil
    }

    /// The length of the well-formed UTF-8 sequence starting at `index`, or 0 when the byte there starts none.
    static func validSequenceLength<Bytes: RandomAccessCollection>(_ bytes: Bytes, at index: Bytes.Index) -> Int
    where Bytes.Element == UInt8, Bytes.Index == Int {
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
        guard index + length <= bytes.endIndex, second.contains(bytes[index + 1]) else { return 0 }
        for offset in 2..<max(2, length) where !(0x80...0xBF).contains(bytes[index + offset]) { return 0 }
        return length
    }

    // MARK: - Single-byte encodings

    private static func singleByteScore(_ sample: ArraySlice<UInt8>, table: SingleByteTable) -> Int {
        var scorer = Scorer()
        for byte in sample { scorer.feed(table.kinds[Int(byte)]) }
        return scorer.finish()
    }

    private static func singleByteAllLetters(_ sample: ArraySlice<UInt8>, table: SingleByteTable) -> Bool {
        var any = false
        for byte in sample where byte >= 0x80 {
            any = true
            if !table.kinds[Int(byte)].isLetter { return false }
        }
        return any
    }
}

/// One single-byte encoding: the UTF-8 bytes and the kind of character of each byte value.
struct SingleByteTable: @unchecked Sendable {
    let encoding: String.Encoding
    let utf8: [[UInt8]]
    let kinds: [Kind]
    /// Byte values the encoding leaves undefined.
    let undefined: [Bool]

    init(_ encoding: String.Encoding, fallBackToLatin1: Bool = false) {
        self.encoding = encoding
        var utf8: [[UInt8]] = []
        var kinds: [Kind] = []
        var undefined: [Bool] = []
        for value in 0...255 {
            let byte = UInt8(value)
            var scalar = Unicode.Scalar(byte)
            var defined = true
            if byte >= 0x80 {
                if let text = String(bytes: [byte], encoding: encoding), text.unicodeScalars.count == 1 {
                    scalar = text.unicodeScalars.first!
                } else {
                    defined = fallBackToLatin1
                }
            }
            utf8.append(Array(String(Character(scalar)).utf8))
            kinds.append(Kind(scalar))
            undefined.append(!defined)
        }
        self.utf8 = utf8
        self.kinds = kinds
        self.undefined = undefined
    }

    func decode(_ bytes: [UInt8]) -> String {
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count + bytes.count / 4)
        for byte in bytes {
            if byte < 0x80 { output.append(byte) } else { output.append(contentsOf: utf8[Int(byte)]) }
        }
        return String(decoding: output, as: UTF8.self)
    }

    static let windowsLatin1 = SingleByteTable(.windowsCP1252)
    /// Windows Latin 1 with ISO Latin 1 for the five bytes it leaves undefined: how stray bytes inside UTF-8 read.
    static let windowsLatin1Lenient = SingleByteTable(.windowsCP1252, fallBackToLatin1: true)
    static let macRoman = SingleByteTable(.macOSRoman)
    static let isoLatin1 = SingleByteTable(.isoLatin1)
    /// The candidates in the order that wins a tie.
    static let all = [windowsLatin1, macRoman, isoLatin1]
}

/// What kind of character a scalar is, as far as plausibility goes.
struct Kind: Sendable {
    var isASCII = false
    var isLetter = false
    var isLowercase = false
    var isUppercase = false
    /// Common in Western European prose.
    var isCommon = false
    /// Punctuation that does not sit between two letters of a word.
    var isWordBreaking = false
    var isControl = false

    private static let common = Set("áéíóúàèìòùâêîôûäëïöüÿçñãõåæœøßÁÉÍÓÚÑÜÇ¿¡«»“”‘’„€–—…°ºª·".unicodeScalars)
    private static let wordBreaking = Set("¿¡«»“”„€–—…".unicodeScalars)
    private static let asciiKinds: [Kind] = (0...127).map { Kind(Unicode.Scalar(UInt8($0))) }

    static func ascii(_ byte: UInt8) -> Kind { asciiKinds[Int(byte)] }

    init(_ scalar: Unicode.Scalar) {
        let properties = scalar.properties
        isASCII = scalar.isASCII
        isLetter = properties.isAlphabetic
        isLowercase = properties.isLowercase
        isUppercase = properties.isUppercase
        isCommon = Self.common.contains(scalar)
        isWordBreaking = Self.wordBreaking.contains(scalar)
        isControl = properties.generalCategory == .control
    }
}

/// Scores a run of characters: higher for text that reads like prose. Common accented letters and punctuation
/// score; control characters, rare symbols, capital letters inside a lowercase word and dashes or quotes inside a
/// word (signs of the wrong code page) cost.
struct Scorer {
    private var previous: Kind = .space
    private var current: Kind?
    private var score = 0

    mutating func feed(_ next: Kind) {
        if let current { score += Self.score(current, previous: previous, next: next) ; previous = current }
        current = next
    }

    mutating func finish() -> Int {
        if let current { score += Self.score(current, previous: previous, next: .space) }
        current = nil
        return score
    }

    private static func score(_ kind: Kind, previous: Kind, next: Kind) -> Int {
        if kind.isASCII { return 0 }
        let capitalInsideWord = kind.isUppercase && previous.isLowercase
        if kind.isWordBreaking, previous.isLetter, next.isLetter { return -2 }
        if kind.isCommon { return capitalInsideWord ? -2 : 2 }
        if kind.isControl { return -4 }
        if kind.isLetter { return capitalInsideWord ? -3 : -1 }
        return -2
    }
}

extension Kind {
    static let space = Kind(" ")
}
