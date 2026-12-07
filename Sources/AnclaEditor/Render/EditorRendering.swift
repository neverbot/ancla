import AnclaCore
import Foundation

/// A note's text to render, with what its links are checked against.
public struct RenderRequest: Sendable {
    /// Grows with every change of the text; only the newest announced version is rendered.
    public let version: Int
    public let text: String
    /// The note's path in the folder, as the index spells it.
    public let notePath: String
    /// Links are checked against it; nil while the folder has no index.
    public let index: RepositoryIndex?
    public let hidesHeadingMarkers: Bool
    /// The rendering lists the ranges the source view shows muted.
    public let listsSourceMarks: Bool

    public init(
        version: Int, text: String, notePath: String, index: RepositoryIndex?, hidesHeadingMarkers: Bool,
        listsSourceMarks: Bool = false
    ) {
        self.version = version
        self.text = text
        self.notePath = notePath
        self.index = index
        self.hidesHeadingMarkers = hidesHeadingMarkers
        self.listsSourceMarks = listsSourceMarks
    }
}

/// The styling of one version of a note's text, handed to the main thread.
public struct EditorRendering: Sendable {
    public let version: Int
    public let utf16Length: Int
    public let plan: StylePlan
    /// Parallel to `plan.links`; nil while no index is available.
    public let linkChecks: [RepositoryIndex.LinkCheck?]
    /// Parallel to `plan.images`: the path to read for each image that may be drawn (`ImageSource.loadablePath`),
    /// nil for the others and while no index is available.
    public let imagePaths: [String?]
    /// `SourceMarkers.ranges` of the plan, when the request asked for them.
    public let sourceMarks: [UTF16Range]?
    public let duration: Duration

    public init(
        version: Int, utf16Length: Int, plan: StylePlan, linkChecks: [RepositoryIndex.LinkCheck?],
        imagePaths: [String?] = [], sourceMarks: [UTF16Range]? = nil, duration: Duration
    ) {
        self.sourceMarks = sourceMarks
        self.version = version
        self.utf16Length = utf16Length
        self.plan = plan
        self.linkChecks = linkChecks
        self.imagePaths = imagePaths
        self.duration = duration
    }
}
