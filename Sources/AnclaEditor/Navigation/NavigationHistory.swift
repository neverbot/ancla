/// A place in a note: its path, the caret and the first visible character, both as UTF-16 offsets.
public struct NoteLocation: Equatable, Sendable {
    public let path: String
    public let selection: Int
    public let scrollOffset: Int

    public init(path: String, selection: Int, scrollOffset: Int) {
        self.path = path
        self.selection = selection
        self.scrollOffset = scrollOffset
    }
}

/// The places a window left, for Back and Forward. Keeps at most `limit` places behind.
public struct NavigationHistory: Equatable, Sendable {
    public static let limit = 100

    private var backStack: [NoteLocation] = []
    private var forwardStack: [NoteLocation] = []

    public init() {}

    public var canGoBack: Bool { !backStack.isEmpty }
    public var canGoForward: Bool { !forwardStack.isEmpty }
    public var backCount: Int { backStack.count }

    /// Records `location` as left for somewhere new; the places ahead are dropped.
    public mutating func leave(_ location: NoteLocation) {
        backStack.append(location)
        if backStack.count > Self.limit { backStack.removeFirst(backStack.count - Self.limit) }
        forwardStack.removeAll()
    }

    /// Points every place at the path `moved` gives for its note, after a note or folder was renamed.
    public mutating func movePaths(_ moved: (String) -> String) {
        func move(_ location: NoteLocation) -> NoteLocation {
            NoteLocation(path: moved(location.path), selection: location.selection, scrollOffset: location.scrollOffset)
        }
        backStack = backStack.map(move)
        forwardStack = forwardStack.map(move)
    }

    /// Drops every place whose note `isRemoved` says is gone, behind and ahead, so Back and Forward skip it.
    public mutating func removePaths(where isRemoved: (String) -> Bool) {
        backStack.removeAll { isRemoved($0.path) }
        forwardStack.removeAll { isRemoved($0.path) }
    }

    /// The place before `current`, which becomes the first place ahead; nil when there is none.
    public mutating func back(from current: NoteLocation) -> NoteLocation? {
        guard let target = backStack.popLast() else { return nil }
        forwardStack.append(current)
        return target
    }

    /// The place ahead of `current`, which becomes the last place behind; nil when there is none.
    public mutating func forward(from current: NoteLocation) -> NoteLocation? {
        guard let target = forwardStack.popLast() else { return nil }
        backStack.append(current)
        if backStack.count > Self.limit { backStack.removeFirst(backStack.count - Self.limit) }
        return target
    }
}
