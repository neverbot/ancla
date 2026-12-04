import Foundation
import Testing

/// Checks that every interface string of the app has a Spanish translation, and that the English table stays empty.
@Suite struct LocalizationTests {
    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The string literals the app shows: given to `String(localized:)` or to a SwiftUI view that localises them.
    static let literals: [(file: String, text: String)] = {
        let folder = repository.appendingPathComponent("Sources/Ancla")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let pattern = #"(?:String\(\s*localized:\s*|\bText\(|\bButton\(|\bPicker\(|\bToggle\(|\bLabel\()"((?:[^"\\]|\\.)*)""#
        let expression = try! NSRegularExpression(pattern: pattern)
        var found: [(String, String)] = []
        for file in files.filter({ $0.pathExtension == "swift" }).sorted(by: { $0.path < $1.path }) {
            guard let source = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let whole = NSRange(location: 0, length: (source as NSString).length)
            for match in expression.matches(in: source, range: whole) {
                found.append((file.lastPathComponent, (source as NSString).substring(with: match.range(at: 1))))
            }
        }
        return found
    }()

    static func table(_ language: String) -> [String: String]? {
        let url = repository.appendingPathComponent("packaging/\(language).lproj/Localizable.strings")
        guard let data = try? Data(contentsOf: url) else { return nil }
        if data.isEmpty { return [:] }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
    }

    /// The text a Swift literal stands for, for the escapes the app's strings use.
    static func unescape(_ literal: String) -> String {
        var result = ""
        var escaped = false
        for character in literal {
            if escaped {
                switch character {
                case "n": result.append("\n")
                case "t": result.append("\t")
                default: result.append(character)
                }
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else {
                result.append(character)
            }
        }
        return result
    }

    /// The format specifiers in a string, in order.
    static func specifiers(_ text: String) -> [String] {
        let expression = try! NSRegularExpression(pattern: #"%(?:\d+\$)?(?:@|lld|ld|d)"#)
        let range = NSRange(location: 0, length: (text as NSString).length)
        return expression.matches(in: text, range: range).map { (text as NSString).substring(with: $0.range) }
    }

    @Test func findsTheAppStrings() {
        let count = Self.literals.count
        #expect(count > 50)
    }

    @Test func noLiteralInterpolates() {
        for literal in Self.literals {
            let interpolates = literal.text.contains("\\(")
            #expect(!interpolates, "\(literal.file): \(literal.text)")
        }
    }

    @Test func everyStringHasASpanishTranslation() throws {
        let spanish = try #require(Self.table("es"))
        for literal in Self.literals {
            let key = Self.unescape(literal.text)
            let value = spanish[key] ?? ""
            #expect(!value.isEmpty, "\(literal.file): \(key)")
        }
    }

    @Test func translationsKeepTheirFormatSpecifiers() throws {
        let spanish = try #require(Self.table("es"))
        for (key, value) in spanish {
            let expected = Self.specifiers(key)
            let actual = Self.specifiers(value)
            #expect(actual == expected, "\(key)")
        }
    }

    @Test func everyTranslationIsUsed() throws {
        let spanish = try #require(Self.table("es"))
        let used = Set(Self.literals.map { Self.unescape($0.text) })
        for key in spanish.keys {
            let isUsed = used.contains(key)
            #expect(isUsed, "\(key)")
        }
    }

    @Test func englishTableIsEmpty() throws {
        let english = try #require(Self.table("en"))
        let count = english.count
        #expect(count == 0)
    }
}
