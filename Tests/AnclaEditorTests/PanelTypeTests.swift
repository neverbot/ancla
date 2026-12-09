import AnclaEditor
import Testing

@Suite struct PanelTypeTests {
    @Test func panelTextIsAFractionOfTheBody() {
        let type = PanelType(bodySize: 16, scale: 1)
        #expect(type.size == 13.6)
        #expect(type.smallSize == 12.2)
        #expect(type.headerSize == 11)
        #expect(type.folderMinimumWidth == 73)
    }

    @Test func scalesWithTheText() {
        let normal = PanelType(bodySize: 20, scale: 1)
        let bigger = PanelType(bodySize: 20, scale: 1.5)
        #expect(normal.size == 17)
        #expect(bigger.size == 25.5)
        #expect(bigger.rowHeight > normal.rowHeight)
        #expect(bigger.indent > normal.indent)
        #expect(bigger.folderMinimumWidth > normal.folderMinimumWidth)
    }

    @Test func rowsHoldTheirText() {
        for body in [16.0, 17.3, 18.7] {
            for scale in [0.8, 1, 2] {
                let type = PanelType(bodySize: body, scale: scale)
                let room = type.rowHeight - type.size
                #expect(room >= 4)
                #expect(type.chevronWidth >= type.chevronSize)
            }
        }
    }

    @Test func smallerSteps() {
        let type = PanelType(bodySize: 18.7, scale: 1)
        #expect(type.smallSize < type.size)
        #expect(type.headerSize < type.smallSize)
    }
}
