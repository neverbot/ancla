/// How a window shows its note: styled, with markup dimmed or hidden away from the caret, or as source, every
/// character in a monospaced font with line numbers. Kept per window and never stored.
public enum PageMode: Sendable {
    case styled, source

    /// Every window opens styled.
    public static let initial = PageMode.styled

    public var toggled: PageMode { self == .styled ? .source : .styled }

    public var showsLineNumbers: Bool { self == .source }
}
