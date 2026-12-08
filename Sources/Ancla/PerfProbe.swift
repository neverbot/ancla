#if ANCLA_DEVELOPMENT
import AppKit

/// Development aid: with `ANCLA_PERF=1` in snapshot mode, types into the middle of a long note, a long table and a
/// long code block, and writes how long each part of a keystroke takes to `<snapshot dir>/perf-<note>.txt`, then
/// times the caret entering and leaving tables and scrolling a long one; `ANCLA_PERF=tables` times only those. Timings
/// come from an optimised build with the development aids compiled in:
/// `scripts/build.sh -c release --product Ancla -Xswiftc -DANCLA_DEVELOPMENT`.
@MainActor
final class PerfProbe {
    nonisolated static var isRequested: Bool { ["1", "tables"].contains(ProcessInfo.processInfo.environment["ANCLA_PERF"]) }

    /// Set while the probe runs.
    static var shared: PerfProbe?

    private var keystrokes: [Duration] = []
    private var displays: [Duration] = []
    private var applies: [Duration] = []
    private var latencies: [Duration] = []
    private var parses: [Duration] = []
    private var typedAt: [Int: ContinuousClock.Instant] = [:]
    private let clock = ContinuousClock()

    func recordApply(_ duration: Duration) {
        applies.append(duration)
    }

    private var named: [String: [Duration]] = [:]

    /// Records one sample of a named part of the work, reported by `report(_:)`.
    func record(_ name: String, _ duration: Duration) {
        named[name, default: []].append(duration)
    }

    /// One line per named part, in the order given, and a line for `samples` under `title`.
    func report(_ names: [String], extra: [(title: String, samples: [Duration])] = []) -> String {
        (names.map { line($0, named[$0] ?? []) } + extra.map { line($0.title, $0.samples) }).joined(separator: "\n")
    }

    /// Types `count` characters in the middle of `editor`'s note, or right after the first `after` in it, one every
    /// `interval`. With `erasing`, every other keystroke deletes the character typed before it.
    func run(
        on editor: EditorViewController, count: Int, interval: Duration, output: URL, name: String,
        after: String? = nil, erasing: Bool = false
    ) async {
        let textView = editor.textView
        editor.onApply = { [weak self, weak editor] version in
            guard let self, let start = self.typedAt.removeValue(forKey: version) else { return }
            self.latencies.append(self.clock.now - start)
            if let duration = editor?.applier.rendering?.duration { self.parses.append(duration) }
        }
        let text = textView.string as NSString
        if let after, case let found = text.range(of: after), found.location != NSNotFound {
            textView.setSelectedRange(NSRange(location: NSMaxRange(found), length: 0))
        } else {
            let point = text.paragraphRange(for: NSRange(location: text.length / 2, length: 0)).location
            textView.setSelectedRange(NSRange(location: point + 1, length: 0))
        }
        textView.scrollRangeToVisible(textView.selectedRange())
        try? await Task.sleep(for: .milliseconds(500))
        applies.removeAll()
        for key in 0..<count {
            try? await Task.sleep(for: interval)
            let start = clock.now
            if erasing, key % 2 == 1 {
                textView.deleteBackward(nil)
            } else {
                textView.insertText("a", replacementRange: textView.selectedRange())
            }
            let typed = clock.now
            typedAt[editor.version] = start
            keystrokes.append(typed - start)
            textView.displayIfNeeded()
            displays.append(clock.now - start)
        }
        try? await Task.sleep(for: .milliseconds(500))
        editor.onApply = nil
        let report = [
            "\(name): keystrokes: \(count), interval \(interval), note \((textView.string as NSString).length) UTF-16 units",
            line("(a) insertText on the main thread", keystrokes),
            line("(a') insertText + display", displays),
            line("(b) StyleApplier.apply", applies),
            line("(c) keystroke to applied rendering", latencies),
            line("    background parse + plan", parses),
        ].joined(separator: "\n") + "\n"
        print(report)
        try? Data(report.utf8).write(to: output.appendingPathComponent("perf-\(name).txt"))
    }

    private func line(_ name: String, _ samples: [Duration]) -> String {
        let millis = samples.map { Double($0.components.attoseconds) / 1e15 + Double($0.components.seconds) * 1000 }
            .sorted()
        guard !millis.isEmpty else { return "\(name): no samples" }
        func at(_ fraction: Double) -> Double { millis[min(millis.count - 1, Int(Double(millis.count) * fraction))] }
        return String(format: "%@: n=%d median %.2f ms, p95 %.2f ms, max %.2f ms", name, millis.count, at(0.5),
                      at(0.95), millis.last!)
    }
}
#endif
