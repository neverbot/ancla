import AnclaEditor
import Testing

@Suite struct PanelFitTests {
    @Test func requiredWidth() {
        let none = PanelFit.requiredWidth(pinned: 0)
        let two = PanelFit.requiredWidth(pinned: 2)
        #expect(none == 360)
        #expect(two == 920)
    }

    @Test func newestPinsFloatFirstWhenShort() {
        let all = PanelFit.fitting(["left", "right"], available: 1000)
        let one = PanelFit.fitting(["left", "right"], available: 700)
        let reversed = PanelFit.fitting(["right", "left"], available: 700)
        let none = PanelFit.fitting(["left", "right"], available: 500)
        #expect(all == ["left", "right"])
        #expect(one == ["left"])
        #expect(reversed == ["right"])
        #expect(none.isEmpty)
    }

    @Test func exactFit() {
        let fits = PanelFit.fitting(["left"], available: 640)
        #expect(fits == ["left"])
    }

    @Test func widthsAreClamped() {
        let narrow = PanelFit.clampedWidth(120)
        let wide = PanelFit.clampedWidth(900)
        let inside = PanelFit.clampedWidth(333)
        let broken = PanelFit.clampedWidth(.nan)
        #expect(narrow == 200)
        #expect(wide == 480)
        #expect(inside == 333)
        #expect(broken == 280)
    }

    @Test func requiredWidthAddsEachPanel() {
        let mixed = PanelFit.requiredWidth(panels: [200, 400])
        let clamped = PanelFit.requiredWidth(panels: [100])
        #expect(mixed == 960)
        #expect(clamped == 560)
    }

    @Test func fittingUsesEachPanelsWidth() {
        let widths = ["left": 440.0, "right": 220.0]
        let both = PanelFit.fitting(["left", "right"], available: 1020) { widths[$0] ?? 0 }
        let oldest = PanelFit.fitting(["left", "right"], available: 900) { widths[$0] ?? 0 }
        let narrowFirst = PanelFit.fitting(["right", "left"], available: 900) { widths[$0] ?? 0 }
        #expect(both == ["left", "right"])
        #expect(oldest == ["left"])
        #expect(narrowFirst == ["right"])
    }
}
