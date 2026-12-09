import AnclaEditor
import Testing

@Suite struct TextScaleTests {
    @Test func stepsAndLimits() {
        let up = TextScale.bigger(1.0)
        let top = TextScale.bigger(2.0)
        let bottom = TextScale.smaller(0.8)
        let odd = TextScale.clamped(1.234)
        #expect(up == 1.1)
        #expect(top == 2.0)
        #expect(bottom == 0.8)
        #expect(odd == 1.2)
    }

    @Test func clampsOutOfRange() {
        let high = TextScale.clamped(5)
        let low = TextScale.clamped(0.1)
        let fromNaN = TextScale.clamped(.nan)
        #expect(high == 2.0)
        #expect(low == 0.8)
        #expect(fromNaN == 1.0)
    }

    @Test func stepsLandOnTenths() {
        var scale = 0.8
        for _ in 0..<5 { scale = TextScale.bigger(scale) }
        #expect(scale == 1.3)
        let down = TextScale.smaller(1.3)
        #expect(down == 1.2)
    }
}
