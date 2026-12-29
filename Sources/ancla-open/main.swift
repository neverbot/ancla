import AnclaOpen
import AppKit

// A closed pipe reports a write error instead of ending the process.
signal(SIGPIPE, SIG_IGN)

/// The path this process was started from, through any symbolic link (the command is usually run through a link in
/// the `PATH`), resolved to the file itself.
@Sendable func runningExecutable() -> URL? {
    var size: UInt32 = 0
    _ = _NSGetExecutablePath(nil, &size)
    var buffer = [CChar](repeating: 0, count: Int(size) + 1)
    guard _NSGetExecutablePath(&buffer, &size) == 0, let resolved = realpath(buffer, nil) else { return nil }
    defer { free(resolved) }
    return URL(fileURLWithPath: String(cString: resolved))
}

let environment = OpenCommand.Environment(
    executable: runningExecutable,
    currentDirectory: { URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true) },
    itemKind: { url in
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return .missing }
        return isDirectory.boolValue ? .folder : .other
    },
    appVersion: { app in
        let info = app.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: info),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return plist["CFBundleShortVersionString"] as? String
    },
    open: { folder, app in
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: configuration)
    },
    out: { line in try? FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8)) },
    err: { line in try? FileHandle.standardError.write(contentsOf: Data((line + "\n").utf8)) }
)

exit(await OpenCommand.run(Array(CommandLine.arguments.dropFirst()), environment: environment))
