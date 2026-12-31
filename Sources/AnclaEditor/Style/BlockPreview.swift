import Foundation

/// The press of ⌘ held alone that previews the block being edited: the preview shows once ⌘ has been held with no
/// other modifier, key or click for `delay`, and goes at once when ⌘ is released or anything else is pressed. A press
/// spent by a shortcut, a click or another modifier shows nothing until ⌘ is released and pressed again.
public struct HeldCommand: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// ⌘ is not held.
        case idle
        /// ⌘ is held alone since `since`, in seconds.
        case waiting(since: TimeInterval)
        /// ⌘ has been held alone past the delay.
        case showing
        /// ⌘ is held but took part in a shortcut, a click or a chord of modifiers.
        case spent
    }

    /// How long ⌘ must be held alone before the preview shows, in seconds: longer than the gap between ⌘ and the
    /// key of a shortcut typed at an ordinary pace, short enough to answer a deliberate hold at once.
    public static let delay: TimeInterval = 0.3

    public private(set) var phase: Phase = .idle

    public init() {}

    /// True while the preview shows.
    public var shows: Bool { phase == .showing }

    /// The modifier keys changed at `time`: whether ⌘ is held, and whether any other modifier is.
    public mutating func modifiersChanged(command: Bool, others: Bool, at time: TimeInterval) {
        guard command else {
            phase = .idle
            return
        }
        if others {
            phase = .spent
        } else if phase == .idle {
            phase = .waiting(since: time)
        }
    }

    /// A key or a mouse button went down: a press of ⌘ in progress is spent.
    public mutating func otherInput() {
        if phase != .idle { phase = .spent }
    }

    /// The time is `time`: true when the preview starts showing now.
    public mutating func tick(at time: TimeInterval) -> Bool {
        guard case .waiting(let since) = phase, time - since >= Self.delay else { return false }
        phase = .showing
        return true
    }

    /// Forgets the press: the window stopped receiving keys, so its release may never arrive.
    public mutating func reset() {
        phase = .idle
    }
}

public enum BlockPreview {
    /// Whether `block`, framed while the selection is in it, can show rendered while ⌘ is held: display math,
    /// tables, and fenced `math` and `mermaid` blocks. Other code, front matter and images cannot.
    public static func isPreviewable(_ block: FramedBlock, in plan: StylePlan) -> Bool {
        switch block.kind {
        case .math, .table:
            return true
        case .code:
            let fencedMath = plan.math.contains { $0.kind == .fenced && $0.range.intersects(block.lines) }
            return fencedMath || plan.diagrams.contains { $0.range.intersects(block.lines) }
        case .frontMatter, .image:
            return false
        }
    }

    /// The revealed lines `lines` with those of `block`, the block previewed, left out: it shows as it does with the
    /// selection elsewhere.
    public static func revealed(_ lines: [UTF16Range], previewing block: FramedBlock?) -> [UTF16Range] {
        guard let block else { return lines }
        return lines.filter { !$0.intersects(block.lines) }
    }
}
