import AnclaEditor
import Testing

@Suite struct TaskToggleTests {
    @Test func toggles() {
        let checked = TaskToggle.toggled("[ ]")
        let unchecked = TaskToggle.toggled("[x]")
        let upper = TaskToggle.toggled("[X]")
        let other = TaskToggle.toggled("[-]")
        #expect(checked == "x")
        #expect(unchecked == " ")
        #expect(upper == " ")
        #expect(other == nil)
    }

    @Test func refusesWhatIsNotABox() {
        let short = TaskToggle.toggled("[]")
        let unclosed = TaskToggle.toggled("[ x")
        #expect(short == nil)
        #expect(unclosed == nil)
    }
}
