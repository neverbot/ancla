@testable import AnclaGit
import Foundation
import Testing

@Suite struct ConflictResolutionTests {
    private func marked(_ text: String) -> Bool {
        GitRepository.conflictMarkers(in: Data(text.utf8))
    }

    @Test func standardBlockIsAConflict() {
        let found = marked("Lorem.\n<<<<<<< mine\nA\n=======\nB\n>>>>>>> origin\nIpsum.\n")
        #expect(found)
    }

    @Test func blockWithWindowsLineEndingsIsAConflict() {
        let found = marked("<<<<<<< mine\r\nA\r\n=======\r\nB\r\n>>>>>>> origin\r\n")
        #expect(found)
    }

    @Test func blockAtTheEndWithoutNewlineIsAConflict() {
        let found = marked("<<<<<<< mine\nA\n=======\nB\n>>>>>>> origin")
        #expect(found)
    }

    @Test(arguments: [
        "<<<<<<< mine\nA\n=======\nB\n",
        "<<<<<<< mine\nA\nB\n>>>>>>> origin\n",
        "A\nB\n>>>>>>> origin\n",
        "<<<<<<< mine\nA and B\n",
        "=======\n<<<<<<< mine\nA\n>>>>>>> origin\n",
    ])
    func anyLeftOverMarkerIsAConflict(text: String) {
        let found = marked(text)
        #expect(found)
    }

    @Test(arguments: [
        "<<<<<<<mine\nA\n=======\nB\n>>>>>>>origin\n",
        "Lorem <<<<<<< mine\nA\n=======\nB\nIpsum >>>>>>> origin\n",
        "Heading\n=======\n",
        "Plain lorem notes.\n",
        "",
    ])
    func textWithoutMarkerLinesIsNotAConflict(text: String) {
        let found = marked(text)
        #expect(!found)
    }

    /// Markers are matched as text: a complete block quoted inside a code fence reads as a conflict too.
    @Test func quotedBlockInACodeFenceReadsAsAConflict() {
        let found = marked("```\n<<<<<<< mine\nA\n=======\nB\n>>>>>>> origin\n```\n")
        #expect(found)
    }
}
