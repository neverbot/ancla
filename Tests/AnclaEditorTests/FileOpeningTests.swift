import AnclaEditor
import Testing

@Suite struct FileOpeningTests {
    @Test(arguments: ["shapes.png", "photo.JPG", "plan.pdf", "seeds.txt", "song.mp3", "walk.mov"])
    func documentsOpenInTheirApp(_ name: String) {
        let decision = FileOpening.decide(fileName: name, isExecutable: false)
        #expect(decision == .openInDefaultApp)
    }

    @Test(arguments: [
        "run.command", "shell.terminal", "flow.workflow", "Tool.app", "setup.pkg", "site.webloc", "tool.jar",
        "build.sh", "script.py", "tool.applescript", "page.html", "drawing.svg", "notes.rtf", "archive.zip",
        "install", "Makefile",
    ])
    func everythingElseIsShownInFinder(_ name: String) {
        let decision = FileOpening.decide(fileName: name, isExecutable: false)
        #expect(decision == .revealInFinder)
    }

    @Test(arguments: ["install", "shapes.png", "seeds.txt", "plan.pdf"])
    func executableFilesAreShownInFinder(_ name: String) {
        let decision = FileOpening.decide(fileName: name, isExecutable: true)
        #expect(decision == .revealInFinder)
    }
}
