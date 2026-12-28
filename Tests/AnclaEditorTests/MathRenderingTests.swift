import AnclaCore
import AnclaEditor
import AnclaMath
import AppKit
import Foundation
import Testing

/// Formulas of `Fixtures/math-examples.md`, a note written for these tests: which are planned, which typeset and
/// which show as written, and the typesetter's sizes, results kept, limits and labels.
@MainActor
@Suite(.serialized) struct MathRenderingTests {
    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let examples = repository.appendingPathComponent("Tests/AnclaEditorTests/Fixtures/math-examples.md")

    /// The formulas of the example note that show as written.
    static let invalid: Set<String> = [
        "\\notacommand{x}", "\\frac{a}{b", " ", "{{{{{{{{{{{{{{{{{{{{x}}}}}}}}}}}}}}}}}}}}",
    ]

    static let fonts = repository
        .appendingPathComponent("Sources/SwiftMath/SwiftMath/Sources/SwiftMath/mathFonts.bundle")

    init() {
        MathRenderer.fontsFolder = Self.fonts
    }

    struct Planned {
        let math: PlannedMath
        let source: String
    }

    func plan(_ markdown: String) -> [Planned] {
        let text = SourceText(markdown)
        let tree = MarkdownParser().parse(text)
        let plan = StylePlanner().plan(MarkdownDocument(text: text, tree: tree), tree: tree)
        let string = markdown as NSString
        return plan.math.map { Planned(math: $0, source: string.substring(with: $0.source.nsRange)) }
    }

    func examples() throws -> [Planned] {
        try plan(String(contentsOf: Self.examples, encoding: .utf8))
    }

    func render(_ planned: Planned, family: MathFamily = .latinModern, renderer: MathRenderer) -> RenderedMath? {
        renderer.render(planned.source, family: family, size: 16, color: .black, display: planned.math.isBlock)
    }

    // MARK: Planning

    @Test func examplesPlanEachKindOfFormula() throws {
        let planned = try examples()
        let fenced = planned.filter { $0.math.kind == .fenced }.map(\.source)
        let display = planned.filter { $0.math.kind == .display }.count
        let inline = planned.filter { $0.math.kind == .inline }.count
        #expect(fenced == ["\\sqrt[3]{x^3 + y^3}\n"])
        #expect(display == 11)
        #expect(inline == 48)
    }

    @Test func dollarsThatAreNotMathPlanNothing() throws {
        let sources = try examples().map(\.source)
        // Prices, an escaped dollar, a dollar followed by a blank, dollars around a link and inside code.
        let prices = sources.filter { $0.contains("5 and") }
        let blank = sources.filter { $0.hasPrefix(" x") }
        let link = sources.filter { $0.contains("](") }
        let x = sources.filter { $0 == "x" }
        let y = sources.filter { $0 == "y" }
        #expect(prices.isEmpty)
        #expect(blank.isEmpty)
        #expect(link.isEmpty)
        #expect(x.isEmpty)
        #expect(y.count == 1)
    }

    @Test func sourcesLeaveOutTheDelimiters() {
        let planned = plan("Some $a+b$ here.\n\n$$\nc\n$$\n\n```math\nd\n```\n")
        let sources = planned.map(\.source)
        let kinds = planned.map(\.math.kind)
        #expect(sources == ["a+b", "\nc\n", "d\n"])
        #expect(kinds == [.inline, .display, .fenced])
    }

    @Test func doubleDollarsAmongTextAreInline() {
        let planned = plan("Text $$x$$ more.\n\n  $$y$$  \n")
        let kinds = planned.map(\.math.kind)
        #expect(kinds == [.inline, .display])
    }

    // MARK: Typesetting

    @Test func examplesTypesetOrShowAsWritten() throws {
        let renderer = MathRenderer()
        for family in MathFamily.allCases {
            for planned in try examples() {
                let rendered = render(planned, family: family, renderer: renderer)
                let expected = !Self.invalid.contains(planned.source)
                let typeset = rendered != nil
                #expect(typeset == expected, "\(family) \(planned.source)")
                guard let rendered else { continue }
                let width = rendered.width
                let height = rendered.height
                #expect(width > 0, "\(planned.source)")
                #expect(height > 0, "\(planned.source)")
            }
        }
    }

    @Test func everyFamilyIsBundled() {
        for family in MathFamily.allCases {
            let available = MathRenderer.isAvailable(family)
            #expect(available, "\(family)")
        }
    }

    @Test func nothingTypesetsWithoutFonts() {
        MathRenderer.fontsFolder = Self.repository.appendingPathComponent("packaging")
        defer { MathRenderer.fontsFolder = Self.fonts }
        let rendered = MathRenderer().render("x^2", family: .latinModern, size: 16, color: .black, display: false)
        #expect(rendered == nil)
    }

    @Test func displayFormulasFitTheColumn() throws {
        let renderer = MathRenderer()
        let column: CGFloat = 300
        var scaled = 0
        for planned in try examples() where planned.math.isBlock {
            guard let rendered = render(planned, renderer: renderer) else { continue }
            let scale = rendered.scale(toFit: column)
            let drawn = rendered.width * scale
            #expect(drawn <= column + 0.001, "\(planned.source)")
            #expect(scale <= 1)
            if scale < 1 { scaled += 1 }
        }
        // Only the long polynomial is wider than the column.
        #expect(scaled == 1)
    }

    @Test func inlineFormulasMatchTheTextsXHeight() {
        let renderer = MathRenderer()
        let text = NSFont.systemFont(ofSize: 16)
        for family in MathFamily.allCases {
            let size = renderer.size(matching: text, family: family)
            #expect(size >= 16 * 0.9, "\(family)")
            #expect(size <= 16 * 1.25, "\(family)")
        }
    }

    @Test func inlineBigOperatorsKeepTheTextSize() throws {
        let renderer = MathRenderer()
        for family in MathFamily.allCases {
            for op in ["\\sum", "\\prod", "\\int", "\\bigcup"] {
                let inline = try #require(renderer.render(op, family: family, size: 16, color: .black, display: false))
                let display = try #require(renderer.render(op, family: family, size: 16, color: .black, display: true))
                let parenthesis = try #require(renderer.render("(", family: family, size: 16, color: .black, display: false))
                let inlineHeight = inline.height
                let displayHeight = display.height
                let textHeight = parenthesis.height * 1.25
                #expect(inlineHeight <= textHeight, "\(family) \(op)")
                #expect(inlineHeight <= displayHeight, "\(family) \(op)")
            }
        }
    }

    @Test func inlineLimitsGoBesideTheOperator() throws {
        let renderer = MathRenderer()
        let bare = try #require(renderer.render("\\sum", family: .latinModern, size: 16, color: .black, display: false))
        let limited = try #require(
            renderer.render("\\sum_{k=1}^{n}", family: .latinModern, size: 16, color: .black, display: false))
        let wider = limited.width > bare.width + 4
        #expect(wider)
        let height = limited.height
        let tallest = bare.height * 1.8
        #expect(height < tallest)
    }

    // MARK: Results kept

    @Test func resultsAreKeptBySourceFontSizeAndColour() {
        let renderer = MathRenderer()
        let first = renderer.render("x^2", family: .latinModern, size: 16, color: .black, display: false)
        let again = renderer.render("x^2", family: .latinModern, size: 16, color: .black, display: false)
        let afterTwo = renderer.typesetCount
        #expect(first != nil)
        #expect(first === again)
        #expect(afterTwo == 1)
        _ = renderer.render("x^2", family: .latinModern, size: 20, color: .black, display: false)
        _ = renderer.render("x^2", family: .latinModern, size: 16, color: .red, display: false)
        _ = renderer.render("x^2", family: .fira, size: 16, color: .black, display: false)
        _ = renderer.render("x^2", family: .latinModern, size: 16, color: .black, display: true)
        let afterVariants = renderer.typesetCount
        #expect(afterVariants == 5)
    }

    @Test func failuresAreKeptToo() {
        let renderer = MathRenderer()
        let first = renderer.render("\\frac{a", family: .latinModern, size: 16, color: .black, display: false)
        let again = renderer.render("\\frac{a", family: .latinModern, size: 16, color: .black, display: false)
        let count = renderer.typesetCount
        #expect(first == nil)
        #expect(again == nil)
        #expect(count == 1)
    }

    // MARK: Limits

    @Test func pathologicalSourcesShowAsWritten() {
        let renderer = MathRenderer()
        let deep = String(repeating: "{", count: 40) + "x" + String(repeating: "}", count: 40)
        let chain = String(repeating: "\\sqrt", count: 300) + " x"
        let fractions = String(repeating: "\\frac1", count: 150) + "2"
        let lefts = String(repeating: "\\left(", count: 30) + "x" + String(repeating: "\\right)", count: 30)
        let long = String(repeating: "a+", count: 1500) + "b"
        let many = String(repeating: "\\alpha ", count: 500)
        for source in [deep, chain, fractions, lefts, long, many] {
            let within = MathRenderer.isWithinLimits(source)
            let rendered = renderer.render(source, family: .latinModern, size: 16, color: .black, display: true)
            #expect(!within, "\(source.prefix(20))")
            #expect(rendered == nil, "\(source.prefix(20))")
        }
        // Nothing was typeset: the limits refuse them first.
        let count = renderer.typesetCount
        #expect(count == 0)
    }

    @Test func ordinaryNestingStaysWithinTheLimits() {
        let nested = "\\left( \\frac{\\sqrt{\\frac{a}{b}}}{\\left[ x^{y^{z}} \\right]} \\right)"
        let symbols = String(repeating: "\\alpha \\beta ", count: 100)
        let escaped = "\\{ a \\} \\\\ b"
        for source in [nested, symbols, escaped] {
            let within = MathRenderer.isWithinLimits(source)
            #expect(within, "\(source.prefix(20))")
        }
    }

    // MARK: Accessibility and the text

    @Test func labelsCarryTheSource() throws {
        let renderer = MathRenderer()
        for planned in try examples() {
            guard let rendered = render(planned, renderer: renderer) else { continue }
            let label = rendered.accessibilityLabel
            let trimmed = planned.source.trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(label == trimmed)
        }
    }

    @Test func typesettingLeavesTheNoteAsItIs() throws {
        let bytes = try Data(contentsOf: Self.examples)
        let markdown = String(decoding: bytes, as: UTF8.self)
        let renderer = MathRenderer()
        for planned in plan(markdown) { _ = render(planned, renderer: renderer) }
        let after = Data(markdown.utf8)
        #expect(after == bytes)
    }
}
