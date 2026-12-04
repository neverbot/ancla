import AppKit

// AppKit owns the windows and the menus: a SwiftUI scene shows no window at all when the app is launched to open
// something.
let delegate = MainActor.assumeIsolated { AppDelegate() }
let app = NSApplication.shared
app.delegate = delegate
app.run()
