import AppKit

/// Development aid: with `ANCLA_SNAPSHOT=<dir>` set, the app runs each step in `steps`, waits for the window to
/// settle, writes `<dir>/<NN>-<name>.png` of the key window, and quits. Lets the interface be checked without
/// screen-recording permission.
@MainActor
enum SnapshotMode {
    /// A named change to the interface, photographed after it settles.
    struct Step {
        let name: String
        let setup: @MainActor () async -> Void
    }

    static var steps: [Step] = [
        Step(name: "empty", setup: {})
    ]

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
            for (index, step) in steps.enumerated() {
                await step.setup()
                try? await Task.sleep(for: .milliseconds(800))
                snap(String(format: "%02d-%@", index + 1, step.name), window: nil)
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
