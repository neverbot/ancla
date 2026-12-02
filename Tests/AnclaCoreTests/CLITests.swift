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
        #expect(capture.stderr.hasPrefix("ancla: "))
    }
}
