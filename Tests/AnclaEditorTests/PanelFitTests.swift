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
}
