import Foundation
import Testing
@testable import AnclaOpen

/// What one run of the command did: its output and the folders it asked the app to open.
private final class OpenRun: @unchecked Sendable {
    private let lock = NSLock()
    private var outLines: [String] = []
    private var errLines: [String] = []
    private var openedItems: [(folder: URL, app: URL)] = []

    var stdout: String { lock.withLock { outLines.joined(separator: "\n") } }
    var stderr: String { lock.withLock { errLines.joined(separator: "\n") } }
    var opened: [(folder: URL, app: URL)] { lock.withLock { openedItems } }

    /// An environment where the command runs from `executable`, in `/Users/someone/notes`, with `items` on disk.
    func environment(
        executable: URL? = URL(fileURLWithPath: "/Applications/Ancla.app/Contents/SharedSupport/bin/ancla"),
        items: [String: OpenCommand.ItemKind] = [:], version: String? = "1.2.3", openFails: Bool = false
    ) -> OpenCommand.Environment {
        OpenCommand.Environment(
            executable: { executable },
            currentDirectory: { URL(fileURLWithPath: "/Users/someone/notes", isDirectory: true) },
            itemKind: { url in items[url.path] ?? .missing },
            appVersion: { _ in version },
            open: { folder, app in
                if openFails { throw CocoaError(.fileReadNoPermission) }
                self.lock.withLock { self.openedItems.append((folder, app)) }
            },
            out: { line in self.lock.withLock { self.outLines.append(line) } },
            err: { line in self.lock.withLock { self.errLines.append(line) } })
    }
}

@Suite struct OpenCommandTests {
    @Test func parsesNoArgumentsAsTheCurrentFolder() {
        let request = try? OpenCommand.parse([]).get()
        #expect(request == .open(nil))
    }

    @Test func parsesOnePath() {
        let request = try? OpenCommand.parse(["notes"]).get()
        #expect(request == .open("notes"))
    }

    @Test func parsesHelpAndVersion() {
        let long = try? OpenCommand.parse(["--help"]).get()
        let short = try? OpenCommand.parse(["-h"]).get()
        let version = try? OpenCommand.parse(["--version"]).get()
        #expect(long == .help)
        #expect(short == .help)
        #expect(version == .version)
    }

    @Test func doubleDashEndsTheOptions() {
        let request = try? OpenCommand.parse(["--", "-folder"]).get()
        #expect(request == .open("-folder"))
    }

    @Test func refusesTwoPathsAndUnknownOptions() {
        let two = OpenCommand.parse(["a", "b"])
        let unknown = OpenCommand.parse(["--wait"])
        let helpWithPath = OpenCommand.parse(["--help", "a"])
        #expect(two == .failure(.usage("one folder at most")))
        #expect(unknown == .failure(.usage("unknown option --wait")))
        #expect(helpWithPath == .failure(.usage("--help takes no folder")))
    }

    @Test func resolvesPathsAgainstTheCurrentFolder() {
        let current = URL(fileURLWithPath: "/Users/someone/notes", isDirectory: true)
        let none = OpenCommand.folderURL(nil, currentDirectory: current).path
        let dot = OpenCommand.folderURL(".", currentDirectory: current).path
        let relative = OpenCommand.folderURL("garden/../seeds", currentDirectory: current).path
        let parent = OpenCommand.folderURL("..", currentDirectory: current).path
        let absolute = OpenCommand.folderURL("/tmp/x/", currentDirectory: current).path
        #expect(none == "/Users/someone/notes")
        #expect(dot == "/Users/someone/notes")
        #expect(relative == "/Users/someone/notes/seeds")
        #expect(parent == "/Users/someone")
        #expect(absolute == "/tmp/x")
    }

    @Test func findsTheEnclosingApp() {
        let helper = URL(fileURLWithPath: "/Applications/Ancla.app/Contents/SharedSupport/bin/ancla")
        let app = OpenCommand.enclosingApp(of: helper)?.path
        let nested = OpenCommand.enclosingApp(
            of: URL(fileURLWithPath: "/Volumes/Disk/Tools.app/Contents/Ancla.app/Contents/SharedSupport/bin/ancla"))?.path
        let loose = OpenCommand.enclosingApp(of: URL(fileURLWithPath: "/usr/local/bin/ancla"))
        #expect(app == "/Applications/Ancla.app")
        #expect(nested == "/Volumes/Disk/Tools.app/Contents/Ancla.app")
        #expect(loose == nil)
    }

    @Test func linkCommandQuotesThePath() {
        let plain = OpenCommand.linkCommand(app: URL(fileURLWithPath: "/Applications/Ancla.app"))
        let odd = OpenCommand.linkCommand(app: URL(fileURLWithPath: "/Users/someone/My \"Apps\" $1/Ancla.app"))
        #expect(plain == #"sudo mkdir -p /usr/local/bin && sudo ln -sf "/Applications/Ancla.app/Contents/SharedSupport/bin/ancla" /usr/local/bin/ancla"#)
        #expect(odd.contains(#""/Users/someone/My \"Apps\" \$1/Ancla.app/Contents/SharedSupport/bin/ancla""#))
    }

    @Test func translocatedAppIsDetected() {
        let underPrivate = OpenCommand.isTranslocated(
            app: URL(fileURLWithPath: "/private/var/folders/xy/abc123/T/AppTranslocation/0A1B2C3D/d/Ancla.app"))
        let short = OpenCommand.isTranslocated(
            app: URL(fileURLWithPath: "/var/folders/xy/abc123/T/AppTranslocation/0A1B2C3D/d/Ancla.app"))
        let installed = OpenCommand.isTranslocated(app: URL(fileURLWithPath: "/Applications/Ancla.app"))
        let downloads = OpenCommand.isTranslocated(app: URL(fileURLWithPath: "/Users/someone/Downloads/Ancla.app"))
        let elsewhere = OpenCommand.isTranslocated(
            app: URL(fileURLWithPath: "/Users/someone/AppTranslocation/Ancla.app"))
        let lookalike = OpenCommand.isTranslocated(
            app: URL(fileURLWithPath: "/private/var/folders/xy/abc123/T/AppTranslocations/Ancla.app"))
        #expect(underPrivate)
        #expect(short)
        #expect(!installed)
        #expect(!downloads)
        #expect(!elsewhere)
        #expect(!lookalike)
    }

    @Test func opensTheCurrentFolder() async {
        let run = OpenRun()
        let status = await OpenCommand.run([], environment: run.environment(items: ["/Users/someone/notes": .folder]))
        let opened = run.opened.map { [$0.folder.path, $0.app.path] }
        #expect(status == 0)
        #expect(opened == [["/Users/someone/notes", "/Applications/Ancla.app"]])
        #expect(run.stderr.isEmpty)
    }

    @Test func opensARelativeFolder() async {
        let run = OpenRun()
        let status = await OpenCommand.run(
            ["garden"], environment: run.environment(items: ["/Users/someone/notes/garden": .folder]))
        let opened = run.opened.map(\.folder.path)
        #expect(status == 0)
        #expect(opened == ["/Users/someone/notes/garden"])
    }

    @Test func failsOnAMissingPathOrAFile() async {
        let missing = OpenRun()
        let missingStatus = await OpenCommand.run(["nowhere"], environment: missing.environment())
        let file = OpenRun()
        let fileStatus = await OpenCommand.run(
            ["a.md"], environment: file.environment(items: ["/Users/someone/notes/a.md": .other]))
        let nothingOpened = missing.opened.isEmpty && file.opened.isEmpty
        #expect(missingStatus == 1)
        #expect(missing.stderr == "ancla: no such folder: nowhere")
        #expect(fileStatus == 1)
        #expect(file.stderr == "ancla: not a folder: a.md")
        #expect(nothingOpened)
    }

    @Test func failsOutsideAnApp() async {
        let run = OpenRun()
        let status = await OpenCommand.run(
            [], environment: run.environment(
                executable: URL(fileURLWithPath: "/usr/local/bin/ancla"), items: ["/Users/someone/notes": .folder]))
        let saysSo = run.stderr.hasPrefix("ancla: Ancla not found")
        #expect(status == 1)
        #expect(saysSo)
        #expect(run.opened.isEmpty)
    }

    @Test func reportsAFailedOpen() async {
        let run = OpenRun()
        let status = await OpenCommand.run(
            [], environment: run.environment(items: ["/Users/someone/notes": .folder], openFails: true))
        let saysSo = run.stderr.hasPrefix("ancla: Ancla could not open /Users/someone/notes: ")
        #expect(status == 1)
        #expect(saysSo)
    }

    @Test func printsHelpAndVersion() async {
        let help = OpenRun()
        let helpStatus = await OpenCommand.run(["--help"], environment: help.environment())
        let version = OpenRun()
        let versionStatus = await OpenCommand.run(["--version"], environment: version.environment())
        let usage = help.stdout.hasPrefix("usage:")
        #expect(helpStatus == 0)
        #expect(usage)
        #expect(versionStatus == 0)
        #expect(version.stdout == "ancla 1.2.3")
    }

    @Test func usageErrorsExitWithTwo() async {
        let run = OpenRun()
        let status = await OpenCommand.run(["a", "b"], environment: run.environment())
        let first = run.stderr.split(separator: "\n").first.map(String.init)
        #expect(status == 2)
        #expect(first == "ancla: one folder at most")
    }
}
