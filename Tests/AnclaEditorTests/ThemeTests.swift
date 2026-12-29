import AnclaEditor
import Testing

@Suite struct ThemeTests {
    @Test(arguments: ThemeName.allCases, [Variant.day, .night])
    func contrastTargets(theme: ThemeName, variant: Variant) {
        let palette = Theme.builtIn(theme).palette(variant, increasedContrast: false)
        let ink = RGB.contrast(palette.ink, palette.paper)
        let muted = RGB.contrast(palette.muted, palette.paper)
        let amber = RGB.contrast(palette.amber, palette.paper)
        #expect(ink >= 12)
        #expect(muted >= 4.5)
        #expect(amber >= 4.5)
    }

    @Test(arguments: ThemeName.allCases, [Variant.day, .night])
    func mutedOnCodeIsReadable(theme: ThemeName, variant: Variant) {
        for increasedContrast in [false, true] {
            let palette = Theme.builtIn(theme).palette(variant, increasedContrast: increasedContrast)
            let contrast = RGB.contrast(palette.mutedOnCode, palette.code)
            #expect(contrast >= 4.5)
        }
    }

    @Test func mutedOnCodeKeepsMutedWhenItIsEnough() {
        let palette = Theme.builtIn(.typewriter).palette(.night, increasedContrast: false)
        let enough = RGB.contrast(palette.muted, palette.code) >= 4.5
        #expect(enough)
        #expect(palette.mutedOnCode == palette.muted)
    }

    @Test(arguments: ThemeName.allCases, [Variant.day, .night])
    func increasedContrastDarkensMuted(theme: ThemeName, variant: Variant) {
        let palette = Theme.builtIn(theme).palette(variant, increasedContrast: true)
        let muted = RGB.contrast(palette.muted, palette.paper)
        let amber = RGB.contrast(palette.amber, palette.paper)
        #expect(muted >= 7)
        #expect(amber >= 7)
    }

    @Test(arguments: ThemeName.allCases, [Variant.day, .night])
    func increasedContrastKeepsTheRest(theme: ThemeName, variant: Variant) {
        let plain = Theme.builtIn(theme).palette(variant, increasedContrast: false)
        let strong = Theme.builtIn(theme).palette(variant, increasedContrast: true)
        #expect(strong.paper == plain.paper)
        #expect(strong.ink == plain.ink)
        #expect(strong.code == plain.code)
        #expect(strong.rule == plain.rule)
    }

    @Test(arguments: ThemeName.allCases, [Variant.day, .night])
    func noWhiteNoBlack(theme: ThemeName, variant: Variant) {
        let palette = Theme.builtIn(theme).palette(variant, increasedContrast: false)
        let extremes: Set<RGB> = [RGB(hex: 0xffffff), RGB(hex: 0x000000)]
        #expect(!extremes.contains(palette.paper))
        #expect(!extremes.contains(palette.ink))
    }

    @Test func paperDayValues() {
        let palette = Theme.builtIn(.paper).palette(.day, increasedContrast: false)
        #expect(palette.paper == RGB(hex: 0xf6f1e6))
        #expect(palette.ink == RGB(hex: 0x2a2520))
        #expect(palette.muted == RGB(hex: 0x74695b))
        #expect(palette.code == RGB(hex: 0xebe3d3))
        #expect(palette.rule == RGB(hex: 0xd9cfbc))
        #expect(palette.amber == RGB(hex: 0x9c5d17))
        #expect(palette.shadow == RGB(hex: 0x2a2520))
        #expect(palette.shadowOpacity == 0.08)
    }

    @Test func nightShadowIsBlack() {
        let palette = Theme.builtIn(.sans).palette(.night, increasedContrast: false)
        #expect(palette.shadow == RGB(hex: 0x000000))
        #expect(palette.shadowOpacity == 0.4)
    }

    @Test func sideMixesPaperTowardCode() {
        let palette = Theme.builtIn(.typewriter).palette(.day, increasedContrast: false)
        let side = palette.side
        let expected = palette.paper.mixed(toward: palette.code, fraction: 0.55)
        #expect(side == expected)
        #expect(side != palette.paper)
    }

    @Test func typewriterIsOneSizeCentred() {
        let type = Theme.builtIn(.typewriter).typography
        #expect(type.body == .mono)
        #expect(type.bodySize == 16)
        #expect(type.headingScales == [1, 1, 1, 1, 1, 1])
        #expect(type.centersHeadings)
    }

    @Test func panelsUseTheBodyFamilyButInTypewriter() {
        let typewriter = Theme.builtIn(.typewriter).typography
        #expect(typewriter.panel == .sans)
        for name in ThemeName.allCases where name != .typewriter {
            let type = Theme.builtIn(name).typography
            #expect(type.panel == type.body)
        }
    }

    @Test func otherThemesScaleHeadings() {
        let paper = Theme.builtIn(.paper).typography
        let book = Theme.builtIn(.book).typography
        let sans = Theme.builtIn(.sans).typography
        #expect(paper.body == .duo)
        #expect(paper.headingWeight == .bold)
        #expect(paper.headingScales == [1.73, 1.44, 1.2, 1, 1, 1])
        #expect(book.body == .serif)
        #expect(book.bodySize == 18.7)
        #expect(book.codeScale == 0.85)
        #expect(sans.body == .sans)
        #expect(sans.headingWeight == .semibold)
        #expect(!sans.centersHeadings)
    }

    @Test func knownContrast() {
        let ratio = RGB.contrast(RGB(hex: 0x000000), RGB(hex: 0xffffff))
        let swapped = RGB.contrast(RGB(hex: 0xffffff), RGB(hex: 0x000000))
        let error = abs(ratio - 21)
        #expect(error < 0.01)
        #expect(ratio == swapped)
    }

    @Test func mixingEnds() {
        let a = RGB(hex: 0x102030)
        let b = RGB(hex: 0xf0e0d0)
        #expect(a.mixed(toward: b, fraction: 0) == a)
        #expect(a.mixed(toward: b, fraction: 1) == b)
        #expect(a.mixed(toward: b, fraction: 0.5) == RGB(hex: 0x808080))
    }

    @Test func hexChannels() {
        let colour = RGB(hex: 0x12ab3c)
        #expect(colour.red == 0x12)
        #expect(colour.green == 0xab)
        #expect(colour.blue == 0x3c)
    }
}
