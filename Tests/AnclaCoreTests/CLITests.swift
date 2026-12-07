import Foundation
import Testing
@testable import AnclaCLI

final class Capture: @unchecked Sendable {
    private let lock = NSLock()
    private var out: [String] = []
    private var err: [String] = []

    var console: CLI.Console {
        CLI.Console(out: { line in self.lock.withLock { self.out.append(line) } },
                    err: { line in self.lock.withLock { self.err.append(line) } })
    }

    var stdout: String { lock.withLock { out.joined(separator: "\n") } }
    var stderr: String { lock.withLock { err.joined(separator: "\n") } }
}

@Suite struct CLITests {
    @Test func scanReportsJSON() throws {
        let folder = try TemporaryFolder(files: ["a.md": "# A\n\n[b](b.md) [x](x.md)\n", "b.md": "- [ ] task\n"])
        defer { folder.remove() }
        let capture = Capture()
        let status = CLI.run(["scan", folder.url.path, "--json"], console: capture.console)
        #expect(status == 0)
        let json = try JSONSerialization.jsonObject(with: Data(capture.stdout.utf8)) as! [String: Any]
        let counts = json["counts"] as! [String: Int]
        #expect(counts["notes"] == 2)
        #expect(counts["links"] == 2)
        #expect(counts["brokenLinks"] == 1)
        #expect(counts["tasks"] == 1)
        #expect(counts["unreadable"] == 0)
        let broken = json["broken"] as! [[String: Any]]
        let first = try #require(broken.first)
        let source = first["source"] as? String
        let problem = first["problem"] as? String
        let line = first["line"] as? Int
        #expect(source == "a.md")
        #expect(problem == "missing")
        #expect(line == 3)
    }

    @Test func scanReportsLinksWithUnescapedSpaces() throws {
        let folder = try TemporaryFolder(files: [
            "a.md": "# A\n\n[x](x.md) and ![Shot 1](./Shot 1.png)\n",
            "Shot 1.png": "",
        ])
        defer { folder.remove() }
        let capture = Capture()
        let status = CLI.run(["scan", folder.url.path, "--json"], console: capture.console)
        #expect(status == 0)
        let json = try JSONSerialization.jsonObject(with: Data(capture.stdout.utf8)) as! [String: Any]
        let counts = json["counts"] as! [String: Int]
        #expect(counts["links"] == 1)
        #expect(counts["brokenLinks"] == 2)
        #expect(counts["unescapedSpaces"] == 1)
        let broken = json["broken"] as! [[String: Any]]
        let problems = broken.map { $0["problem"] as? String }
        let destinations = broken.map { $0["destination"] as? String }
        let contexts = broken.map { $0["context"] as? String }
        let lines = broken.map { $0["line"] as? Int }
        #expect(problems == ["missing", "unescapedSpace"])
        #expect(destinations == ["x.md", "./Shot 1.png"])
        #expect(contexts == ["[x](x.md) and ![Shot 1](./Shot 1.png)", "[x](x.md) and ![Shot 1](./Shot 1.png)"])
        #expect(lines == [3, 3])

        let text = Capture()
        let textStatus = CLI.run(["scan", folder.url.path], console: text.console)
        #expect(textStatus == 0)
        let textLines = text.stdout.components(separatedBy: "\n")
        #expect(textLines.contains("a.md:3  ./Shot 1.png  unescapedSpace"))
    }

    @Test func scanListsUnreadableFilesWithTheirReason() throws {
        let folder = try TemporaryFolder(files: ["good.md": "# Good\n"])
        defer { folder.remove() }
        try Data([0x23, 0x20, 0xFF, 0xFE, 0x0A]).write(to: folder.url.appendingPathComponent("bad.md"))

        let capture = Capture()
        let status = CLI.run(["scan", folder.url.path, "--json"], console: capture.console)
        #expect(status == 0)
        let json = try JSONSerialization.jsonObject(with: Data(capture.stdout.utf8)) as! [String: Any]
        let counts = json["counts"] as! [String: Int]
        #expect(counts["notes"] == 1)
        #expect(counts["unreadable"] == 1)
        let unreadable = json["unreadable"] as! [[String: String]]
        #expect(unreadable == [["path": "bad.md", "reason": "notUTF8"]])

        let text = Capture()
        let textStatus = CLI.run(["scan", folder.url.path], console: text.console)
        #expect(textStatus == 0)
        let lines = text.stdout.components(separatedBy: "\n")
        #expect(lines.contains("unreadable: bad.md (not UTF-8)"))
    }

    @Test func parsePrintsTheTree() throws {
        let folder = try TemporaryFolder(files: ["n.md": "# Hi\n"])
        defer { folder.remove() }
        let capture = Capture()
        let status = CLI.run(["parse", folder.url.appendingPathComponent("n.md").path, "--tree"], console: capture.console)
        #expect(status == 0)
        #expect(capture.stdout == "(document (section (atx_heading (atx_h1_marker) (inline))))")
    }

    @Test func parseReportsJSON() throws {
        let folder = try TemporaryFolder(files: ["n.md": "# Hi there\n\n- [x] done\n\n[a](a.md)\n"])
        defer { folder.remove() }
        let capture = Capture()
        let status = CLI.run(["parse", folder.url.appendingPathComponent("n.md").path, "--json"], console: capture.console)
        #expect(status == 0)
        let json = try JSONSerialization.jsonObject(with: Data(capture.stdout.utf8)) as! [String: Any]
        let headings = json["headings"] as! [[String: Any]]
        let slug = headings.first?["slug"] as? String
        #expect(slug == "hi-there")
        let tasks = json["tasks"] as! [[String: Any]]
        let done = tasks.first?["done"] as? Bool
        #expect(done == true)
        let links = json["links"] as! [[String: Any]]
        let destination = links.first?["destination"] as? String
        let line = links.first?["line"] as? Int
        #expect(destination == "a.md")
        #expect(line == 5)
    }

    @Test func parseReportsOnlyRealMathAndTheLinksBetweenPrices() throws {
        let folder = try TemporaryFolder(files: ["n.md": "It costs $5 [a](a.md) and $10\n\nValid $x$.\n"])
        defer { folder.remove() }
        let capture = Capture()
        let status = CLI.run(["parse", folder.url.appendingPathComponent("n.md").path, "--json"], console: capture.console)
        #expect(status == 0)
        let json = try JSONSerialization.jsonObject(with: Data(capture.stdout.utf8)) as! [String: Any]
        let math = json["math"] as? Int
        #expect(math == 1)
        let links = json["links"] as! [[String: Any]]
        let destinations = links.compactMap { $0["destination"] as? String }
        #expect(destinations == ["a.md"])
    }

    @Test func usageErrors() {
        let capture = Capture()
        let missingFolder = CLI.run(["scan"], console: capture.console)
        let unknownCommand = CLI.run(["frobnicate"], console: capture.console)
        let unknownOption = CLI.run(["scan", "/x", "--nope"], console: capture.console)
        #expect(missingFolder == 2)
        #expect(unknownCommand == 2)
        #expect(unknownOption == 2)
        #expect(capture.stdout.isEmpty)
    }

    @Test func errorsInJSONGoToStdout() throws {
        let capture = Capture()
        let status = CLI.run(["scan", "/nonexistent-ancla-folder", "--json"], console: capture.console)
        #expect(status == 1)
        let json = try JSONSerialization.jsonObject(with: Data(capture.stdout.utf8)) as! [String: Any]
        let error = json["error"] as! [String: String]
        #expect(error["kind"] == "failure")
        #expect(capture.stderr.isEmpty)
    }

    @Test func errorsInTextGoToStderr() {
        let capture = Capture()
        let status = CLI.run(["parse", "/nonexistent-ancla-file.md"], console: capture.console)
        #expect(status == 1)
        #expect(capture.stdout.isEmpty)
        #expect(capture.stderr.hasPrefix("ancla-cli: "))
    }

    // MARK: - JSON contract

    @Test func optionalFieldsAreExplicitNulls() throws {
        let folder = try TemporaryFolder(files: ["n.md": "# N\n\n[x](x.md)\n\n```\ncode\n```\n"])
        defer { folder.remove() }
        let scan = Capture()
        let scanStatus = CLI.run(["scan", folder.url.path, "--json"], console: scan.console)
        #expect(scanStatus == 0)
        let scanJSON = try JSONSerialization.jsonObject(with: Data(scan.stdout.utf8)) as! [String: Any]
        let broken = scanJSON["broken"] as! [[String: Any]]
        let first = try #require(broken.first)
        let actualIsNull = first["actual"] is NSNull
        #expect(actualIsNull)

        let parse = Capture()
        let parseStatus = CLI.run(["parse", folder.url.appendingPathComponent("n.md").path, "--json"],
                                  console: parse.console)
        #expect(parseStatus == 0)
        let parseJSON = try JSONSerialization.jsonObject(with: Data(parse.stdout.utf8)) as! [String: Any]
        let frontMatterIsNull = parseJSON["frontMatter"] is NSNull
        #expect(frontMatterIsNull)
        let codeBlocks = parseJSON["codeBlocks"] as! [[String: Any]]
        let block = try #require(codeBlocks.first)
        let languageIsNull = block["language"] is NSNull
        #expect(languageIsNull)
    }

    @Test func slowestIsSortedByTimeThenPath() {
        let items = [
            ScanReport.Slow(path: "b.md", bytes: 1, milliseconds: 1),
            ScanReport.Slow(path: "c.md", bytes: 1, milliseconds: 2),
            ScanReport.Slow(path: "a.md", bytes: 1, milliseconds: 1),
        ]
        let paths = ScanReport.rank(items).map(\.path)
        #expect(paths == ["c.md", "a.md", "b.md"])
    }

    // MARK: - Text output

    @Test func printableEscapesControlsAndBackslash() {
        let escaped = CLI.printable("a\nb\tc\r\u{1b}d\\e\u{7f}\u{85}\u{0}é")
        #expect(escaped == #"a\nb\tc\r\u{1b}d\\e\u{7f}\u{85}\u{0}é"#)
    }

    @Test func textReportsEscapeNamesAndDestinations() throws {
        let folder = try TemporaryFolder(files: ["ev\nil.md": "# Bad\u{1b}title\n\n[x](mi\u{1b}ss.md)\n\n- [ ] do\u{1b}it\n"])
        defer { folder.remove() }
        let scan = Capture()
        let scanStatus = CLI.run(["scan", folder.url.path], console: scan.console)
        #expect(scanStatus == 0)
        let scanLines = scan.stdout.components(separatedBy: "\n")
        #expect(scanLines.contains(#"ev\nil.md:3  mi\u{1b}ss.md  missing"#))
        let scanHasEscape = scan.stdout.contains("\u{1b}")
        #expect(!scanHasEscape)

        let parse = Capture()
        let parseStatus = CLI.run(["parse", folder.url.appendingPathComponent("ev\nil.md").path], console: parse.console)
        #expect(parseStatus == 0)
        let parseLines = parse.stdout.components(separatedBy: "\n")
        let first = parseLines.first ?? ""
        #expect(first.contains(#"ev\nil.md: "#))
        #expect(parseLines.contains(#"# Bad\u{1b}title  (#badtitle, line 1)"#))
        #expect(parseLines.contains(#"link inline mi\u{1b}ss.md  (line 3)"#))
        #expect(parseLines.contains(#"task [ ] do\u{1b}it  (line 5)"#))
        let parseHasEscape = parse.stdout.contains("\u{1b}")
        #expect(!parseHasEscape)
    }

    @Test func unreadableAndSyntaxErrorListsUseOneLinePerFile() throws {
        let folder = try TemporaryFolder(files: [:])
        defer { folder.remove() }
        try Data([0xFF, 0x0A]).write(to: folder.url.appendingPathComponent("a, b.md"))
        try Data([0xFF, 0x0A]).write(to: folder.url.appendingPathComponent("c.md"))
        let capture = Capture()
        let status = CLI.run(["scan", folder.url.path], console: capture.console)
        #expect(status == 0)
        let lines = capture.stdout.components(separatedBy: "\n")
        #expect(lines.contains("unreadable: a, b.md (not UTF-8)"))
        #expect(lines.contains("unreadable: c.md (not UTF-8)"))
    }

    // MARK: - Writing

    @Test func aFailedWriteExitsOneSilently() throws {
        let readOnly = try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/null"))
        defer { try? readOnly.close() }
        let status = CLI.run(["--version"], console: .writing(out: readOnly, err: readOnly))
        #expect(status == 1)

        let errors = Capture()
        let failing = CLI.Console(out: { _ in throw CocoaError(.fileWriteUnknown) }, err: errors.console.err)
        let failingStatus = CLI.run(["--version"], console: failing)
        #expect(failingStatus == 1)
        #expect(errors.stderr.isEmpty)
    }

    @Test func parseBuildsTheTreeOnlyWhenAsked() throws {
        let folder = try TemporaryFolder(files: ["n.md": "# Hi\n"])
        defer { folder.remove() }
        let path = folder.url.appendingPathComponent("n.md").path
        let without = try ParseReport(file: path, tree: false)
        let with = try ParseReport(file: path, tree: true)
        #expect(without.tree == nil)
        #expect(with.tree == "(document (section (atx_heading (atx_h1_marker) (inline))))")
    }

    // MARK: - Arguments

    @Test func doubleDashEndsOptions() {
        let capture = Capture()
        let status = CLI.run(["scan", "--", "--json"], console: capture.console)
        #expect(status == 1)
        #expect(capture.stdout.isEmpty)
        #expect(capture.stderr == "ancla-cli: not a folder: --json")
    }

    @Test func shortHelpPrintsHelp() {
        let capture = Capture()
        let status = CLI.run(["-h"], console: capture.console)
        #expect(status == 0)
        #expect(capture.stdout == CLI.help)
    }

    @Test func commandHelp() {
        let scan = Capture()
        let scanStatus = CLI.run(["scan", "/x", "--help"], console: scan.console)
        #expect(scanStatus == 0)
        #expect(scan.stdout == CLI.scanHelp)

        let parse = Capture()
        let parseStatus = CLI.run(["help", "parse"], console: parse.console)
        #expect(parseStatus == 0)
        #expect(parse.stdout == CLI.parseHelp)
    }

    @Test func moreUsageErrors() {
        let capture = Capture()
        let helpTwoWords = CLI.run(["help", "scan", "foo"], console: capture.console)
        let helpUnknown = CLI.run(["help", "frobnicate"], console: capture.console)
        let jsonAndTree = CLI.run(["parse", "/x.md", "--json", "--tree"], console: capture.console)
        let jsonAlone = CLI.run(["--json"], console: capture.console)
        let helpJSON = CLI.run(["help", "--json"], console: capture.console)
        let versionAndHelp = CLI.run(["--version", "--help"], console: capture.console)
        #expect(helpTwoWords == 2)
        #expect(helpUnknown == 2)
        #expect(jsonAndTree == 2)
        #expect(jsonAlone == 2)
        #expect(helpJSON == 2)
        #expect(versionAndHelp == 2)
    }

    @Test func printableEscapesFormatCharactersAndSeparators() {
        let escaped = CLI.printable("a\u{202e}b\u{2066}c\u{200b}d\u{feff}e\u{2028}f\u{2029}g")
        #expect(escaped == #"a\u{202e}b\u{2066}c\u{200b}d\u{feff}e\u{2028}f\u{2029}g"#)
    }

    @Test func usageMessagesAreEscapedOnceInTextAndRawInJSON() throws {
        let text = Capture()
        let textStatus = CLI.run(["a\nb"], console: text.console)
        #expect(textStatus == 2)
        let first = text.stderr.components(separatedBy: "\n").first
        #expect(first == #"ancla-cli: unknown command a\nb"#)

        let json = Capture()
        let jsonStatus = CLI.run(["a\nb", "--json"], console: json.console)
        #expect(jsonStatus == 2)
        let object = try JSONSerialization.jsonObject(with: Data(json.stdout.utf8)) as! [String: Any]
        let error = object["error"] as! [String: String]
        #expect(error["message"] == "unknown command a\nb")
    }

    @Test func theCommandNamesItselfAnclaCLI() {
        let version = Capture()
        let versionStatus = CLI.run(["--version"], console: version.console)
        #expect(versionStatus == 0)
        #expect(version.stdout == "ancla-cli \(CLI.version)")

        let help = Capture()
        let helpStatus = CLI.run(["help"], console: help.console)
        #expect(helpStatus == 0)
        let lines = help.stdout.components(separatedBy: "\n")
        let usage = lines.filter { $0.hasPrefix("  ancla") }
        let allNamed = usage.allSatisfy { $0.hasPrefix("  ancla-cli ") }
        #expect(!usage.isEmpty)
        #expect(allNamed)
        let scanHelp = CLI.scanHelp
        #expect(scanHelp.hasPrefix("usage: ancla-cli scan "))
    }
}
