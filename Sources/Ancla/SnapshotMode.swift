import AppKit

/// Development aid: with `ANCLA_SNAPSHOT=<dir>` set, the app runs each step in `steps`, waits for the window to
/// settle, writes `<dir>/<NN>-<name>.png` of the key window, and quits. Lets the interface be checked without
/// screen-recording permission. The run never reads the saved preferences: it opens fixture folders written under
/// `<dir>`.
@MainActor
enum SnapshotMode {
    /// A named change to the interface, photographed after it settles.
    struct Step {
        let name: String
        /// False for a step that only changes state, photographed by the steps after it.
        var snaps = true
        let setup: @MainActor () async -> Void
    }

    static var steps: [Step] = [
        Step(name: "welcome", setup: {}),
        Step(name: "welcome-no-notes") {
            await open { try SnapshotFixtures.makeEmptyFolder(in: $0) }
        },
        Step(name: "open-fixture", snaps: false) {
            await open { try SnapshotFixtures.makeFolder(in: $0) }
        },
        Step(name: "note-plain", setup: {}),
        Step(name: "note-edited") {
            guard let editor = workspace?.windows.values.first?.editor else { return }
            let end = NSRange(location: (editor.textView.string as NSString).length, length: 0)
            editor.textView.insertText("Typed.", replacementRange: end)
        },
        Step(name: "styled-typewriter-day") {
            guard let editor = readmeEditor else { return }
            let end = (editor.textView.string as NSString).length
            editor.textView.setSelectedRange(NSRange(location: end, length: 0))
            await settle(editor)
        },
        Step(name: "styled-caret-on-link") {
            guard let editor = readmeEditor else { return }
            let link = (editor.textView.string as NSString).range(of: "the setup guide")
            editor.textView.setSelectedRange(NSRange(location: link.location + 4, length: 0))
            await settle(editor)
        },
        Step(name: "styled-caret-in-code") {
            guard let editor = readmeEditor else { return }
            let code = (editor.textView.string as NSString).range(of: "water --bed")
            editor.textView.setSelectedRange(NSRange(location: code.location + 2, length: 0))
            await settle(editor)
        },
        Step(name: "perf", snaps: false) {
            guard PerfProbe.isRequested, let output, let workspace else { return }
            workspace.openNote(path: "long.md")
            guard let editor = workspace.windows["long.md"]?.editor else { return }
            await settle(editor)
            let probe = PerfProbe()
            PerfProbe.shared = probe
            await probe.run(on: editor, count: 200, interval: .milliseconds(80), output: output)
            PerfProbe.shared = nil
        },
    ]

    private static var readmeEditor: EditorViewController? { workspace?.windows["readme.md"]?.editor }

    /// Waits until the editor's text has its rendering applied.
    private static func settle(_ editor: EditorViewController) async {
        for _ in 0..<100 where editor.applier.rendering?.version != editor.version {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private static var workspace: Workspace? { (NSApp.delegate as? AppDelegate)?.workspace }

    /// Writes a folder with `make` under the output folder, opens it and waits for its index.
    private static func open(_ make: (URL) throws -> URL) async {
        guard let output, let workspace else { return }
        do {
            workspace.open(folder: try make(output))
        } catch {
            print("snapshot: cannot write the fixture: \(error.localizedDescription)")
            return
        }
        for _ in 0..<100 where workspace.index == nil || workspace.isIndexing {
            try? await Task.sleep(for: .milliseconds(50))
        }
        print("snapshot: indexed \(workspace.index?.notes.count ?? 0) notes, showing \(workspace.preferences.lastNotePath ?? "none")")
    }

    /// The folder named by `ANCLA_SNAPSHOT`; an empty value counts as unset.
    static var directory: String? {
        guard let value = ProcessInfo.processInfo.environment["ANCLA_SNAPSHOT"], !value.isEmpty else { return nil }
        return value
    }

    static var isActive: Bool { directory != nil }

    private static var output: URL?

    static func runIfRequested() {
        guard let dir = directory else { return }
        let url = URL(fileURLWithPath: dir, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            print("snapshot: cannot create \(url.path): \(error.localizedDescription)")
            NSApp.terminate(nil)
            return
        }
        output = url
        Task { @MainActor in
            var number = 0
            for step in steps {
                await step.setup()
                guard step.snaps else { continue }
                number += 1
                try? await Task.sleep(for: .milliseconds(800))
                snap(String(format: "%02d-%@", number, step.name), window: nil)
            }
            NSApp.terminate(nil)
        }
    }

    /// Writes a PNG of `window` (the key window, or the first visible one, when nil), title bar included.
    static func snap(_ name: String, window chosen: NSWindow?) {
        guard let output else { return }
        guard
            let window = chosen ?? NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
            let view = window.contentView?.superview ?? window.contentView,
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else {
            print("snapshot \(name): no window")
            return
        }
        // cacheDisplay leaves glass materials transparent; enough to check layout and drawing.
        view.cacheDisplay(in: view.bounds, to: rep)
        let file = output.appendingPathComponent("\(name).png")
        do {
            guard let png = rep.representation(using: .png, properties: [:]) else {
                print("snapshot \(name): no PNG")
                return
            }
            try png.write(to: file)
            print("snapshot: \(file.path)")
        } catch {
            print("snapshot \(name): \(error.localizedDescription)")
        }
    }
}
