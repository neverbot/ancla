import AnclaEditor
import Testing

@Suite struct PageModeTests {
    @Test func windowsOpenStyled() {
        let mode = PageMode.initial
        #expect(mode == .styled)
    }

    @Test func toggleSwitchesBetweenTheTwo() {
        let source = PageMode.styled.toggled
        let styled = PageMode.source.toggled
        #expect(source == .source)
        #expect(styled == .styled)
    }

    @Test func onlySourceShowsLineNumbers() {
        let source = PageMode.source.showsLineNumbers
        let styled = PageMode.styled.showsLineNumbers
        #expect(source)
        #expect(!styled)
    }
}
