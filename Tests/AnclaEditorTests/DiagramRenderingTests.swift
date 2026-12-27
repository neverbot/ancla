import AnclaCore
import AnclaDiagrams
import AnclaEditor
import Foundation
import Testing

/// Diagrams of `Fixtures/diagram-examples.md`, a note written for these tests: which blocks are planned, which lay
/// out and which show as written and why, and how diagrams are scaled and styled.
struct DiagramRenderingTests {
    static let examples = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/diagram-examples.md")

    static let style = DiagramStyle(
        palette: Theme.builtIn(.typewriter).palette(.day, increasedContrast: false), variant: .day,
        fontFamily: nil, textSize: 12)

    func plan(_ markdown: String) -> [(diagram: PlannedDiagram, source: String)] {
        let text = SourceText(markdown)
        let tree = MarkdownParser().parse(text)
        let plan = StylePlanner().plan(MarkdownDocument(text: text, tree: tree), tree: tree)
        let string = markdown as NSString
        return plan.diagrams.map { ($0, string.substring(with: $0.source.nsRange)) }
    }

    func examples() throws -> [String] {
        try plan(String(contentsOf: Self.examples, encoding: .utf8)).map(\.source)
    }

    func failure(_ source: String) -> DiagramFailure? {
        if case .failure(let failure) = Diagrams.render(source, style: Self.style) { return failure }
        return nil
    }

    // MARK: Planning

    @Test func everyMermaidBlockIsPlanned() throws {
        let sources = try examples()
        let firstLines = sources.map { $0.split(separator: "\n").first.map(String.init) ?? "" }
        #expect(sources.count == 16)
        #expect(firstLines.first == "flowchart TD")
        // The block inside a quote is planned with its quote markers; the page shows it as written.
        let quoted = sources.last ?? ""
        #expect(quoted.contains("> "))
    }

    @Test func sourcesLeaveOutTheFences() {
        let planned = plan("Text.\n\n```mermaid\npie\n    \"A\" : 1\n```\n\nMore.\n")
        let sources = planned.map(\.source)
        let start = planned.first?.diagram.range.location
        #expect(sources == ["pie\n    \"A\" : 1\n"])
        #expect(start == 7)
    }

    @Test func otherLanguagesAreNotDiagrams() {
        let planned = plan("```math\nx\n```\n\n```swift\nlet x = 1\n```\n\n```\nflowchart LR\n```\n\n    flowchart LR\n")
        #expect(planned.isEmpty)
    }

    @Test func emptyBlockPlansAnEmptySource() {
        let planned = plan("```mermaid\n```\n")
        let sources = planned.map(\.source)
        #expect(sources == [""])
    }

    // MARK: Layout

    @Test func eachKindOfDiagramIsLaidOut() throws {
        let drawn = try examples().prefix(12)
        #expect(drawn.count == 12)
        for source in drawn {
            let result = Diagrams.render(source, style: Self.style)
            guard case .success(let diagram) = result else {
                Issue.record("not laid out: \(source.prefix(40)) \(result)")
                continue
            }
            let width = diagram.size.width
            let height = diagram.size.height
            #expect(width > 0)
            #expect(height > 0)
            #expect(width < 4000)
            #expect(height < 4000)
        }
    }

    @Test func examplesShownAsWrittenSayWhy() throws {
        let failures = try examples().dropFirst(12).prefix(3).map(failure)
        #expect(failures.count == 3)
        let unreadable = failures.first ?? nil
        let unknown = failures.dropFirst().first ?? nil
        let large = failures.last ?? nil
        #expect(unreadable == .unreadable(type: "flowchart"))
        #expect(unknown == .unknownType("flowchar", suggestion: "flowchart"))
        #expect(large == .tooLarge)
    }

    @Test func blankSourcesHaveNothingToDraw() {
        let blank = failure("  \n\n")
        let comments = failure("%% only a comment\n")
        #expect(blank == .nothingToDraw)
        #expect(comments == .nothingToDraw)
    }

    @Test func longSourcesAreNeverLaidOut() {
        let lines = (0..<1500).map { "    N\($0) --> N\($0 + 1)" }
        let source = "flowchart LR\n" + lines.joined(separator: "\n")
        let length = source.utf16.count
        #expect(length > Diagrams.maxSourceLength)
        #expect(failure(source) == .tooLong)
    }

    @Test func tooManyConnectionsAreRefused() {
        let lines = (0..<501).map { "A\($0)-->A\($0 + 1)" }
        let source = "graph LR\n" + lines.joined(separator: "\n")
        let length = source.utf16.count
        #expect(length < Diagrams.maxSourceLength)
        #expect(failure(source) == .tooManyConnections)
    }

    @Test func unknownTypeWithoutSuggestion() {
        let result = failure("zzzzzzzzzzzz\n  a\n")
        #expect(result == .unknownType("zzzzzzzzzzzz", suggestion: nil))
    }

    // MARK: Scaling

    @Test func widerDiagramsScaleDownToFit() {
        let half = Diagrams.scale(width: 800, toFit: 400)
        let exact = Diagrams.scale(width: 400, toFit: 400)
        let narrow = Diagrams.scale(width: 300, toFit: 400)
        let empty = Diagrams.scale(width: 0, toFit: 400)
        let noRoom = Diagrams.scale(width: 300, toFit: -10)
        #expect(half == 0.5)
        #expect(exact == 1)
        #expect(narrow == 1)
        #expect(empty == 1)
        #expect(noRoom == 0)
    }

    @Test func laidOutDiagramScalesToTheColumn() throws {
        let source = try #require(try examples().first)
        guard case .success(let diagram) = Diagrams.render(source, style: Self.style) else {
            Issue.record("the first example is not laid out")
            return
        }
        let half = diagram.size.width / 2
        let scale = diagram.scale(toFit: half)
        let wide = diagram.scale(toFit: diagram.size.width * 3)
        #expect(abs(scale - 0.5) < 0.0001)
        #expect(wide == 1)
    }

    @Test func largerTextLaysOutLarger() throws {
        let source = try #require(try examples().first)
        let large = DiagramStyle(
            palette: Theme.builtIn(.typewriter).palette(.day, increasedContrast: false), variant: .day,
            fontFamily: nil, textSize: 24)
        guard case .success(let small) = Diagrams.render(source, style: Self.style),
              case .success(let big) = Diagrams.render(source, style: large)
        else {
            Issue.record("the first example is not laid out")
            return
        }
        let smallWidth = small.size.width
        let bigWidth = big.size.width
        #expect(bigWidth > smallWidth)
    }

    // MARK: Style

    @Test func styleFollowsThePalette() {
        let palette = Theme.builtIn(.paper).palette(.day, increasedContrast: false)
        let style = DiagramStyle(palette: palette, variant: .day, fontFamily: "IBM Plex Mono", textSize: 15)
        let first = style.series.first
        #expect(style.ink == palette.ink)
        #expect(style.canvas == palette.paper)
        #expect(style.hairline == palette.rule)
        #expect(style.tertiaryText == palette.muted)
        #expect(style.accent == palette.ink)
        #expect(first == palette.ink)
        #expect(style.series.count == 6)
        #expect(style.textScale == 1.25)
        #expect(!style.isDark)
    }

    @Test func nightAccentCarriesWhiteText() {
        for name in ThemeName.allCases {
            let palette = Theme.builtIn(name).palette(.night, increasedContrast: false)
            let style = DiagramStyle(palette: palette, variant: .night, fontFamily: nil, textSize: 12)
            let contrast = RGB.contrast(style.accent, RGB(hex: 0xffffff))
            #expect(contrast >= 4.5, "\(name)")
            #expect(style.isDark)
        }
    }

    @Test func badTextSizeKeepsTheRendererSize() {
        let palette = Theme.builtIn(.sans).palette(.day, increasedContrast: false)
        let zero = DiagramStyle(palette: palette, variant: .day, fontFamily: nil, textSize: 0).textScale
        let infinite = DiagramStyle(palette: palette, variant: .day, fontFamily: nil, textSize: .infinity).textScale
        #expect(zero == 1)
        #expect(infinite == 1)
    }
}
