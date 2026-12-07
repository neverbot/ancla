import AnclaCore
import AnclaEditor
import Foundation
import Testing

@Suite struct LinkActionTests {
    @Test func notesFilesFoldersAndUrls() {
        let note = LinkAction.for(RepositoryIndex.LinkCheck(resolution: .note(path: "b.md", fragment: "x"), problem: nil))
        let file = LinkAction.for(RepositoryIndex.LinkCheck(resolution: .file(path: "doc.pdf"), problem: nil))
        let folder = LinkAction.for(RepositoryIndex.LinkCheck(resolution: .directory(path: "img"), problem: nil))
        let web = LinkAction.for(RepositoryIndex.LinkCheck(resolution: .external("https://example.org/a"), problem: nil))
        let mail = LinkAction.for(RepositoryIndex.LinkCheck(resolution: .external("mailto:a@example.org"), problem: nil))
        #expect(note == .openNote(path: "b.md", fragment: "x"))
        #expect(file == .openFile(path: "doc.pdf"))
        #expect(folder == .revealFolder(path: "img"))
        #expect(web == .openURL(URL(string: "https://example.org/a")!))
        #expect(mail == .openURL(URL(string: "mailto:a@example.org")!))
    }

    @Test func schemesAreCaseInsensitive() {
        let upper = LinkAction.for(RepositoryIndex.LinkCheck(resolution: .external("HTTP://example.org"), problem: nil))
        #expect(upper == .openURL(URL(string: "HTTP://example.org")!))
    }

    @Test func otherSchemesAndBrokenLinksDoNothing() {
        let script = LinkAction.for(RepositoryIndex.LinkCheck(resolution: .external("javascript:alert(1)"), problem: nil))
        let fileURL = LinkAction.for(RepositoryIndex.LinkCheck(resolution: .external("file:///etc/hosts"), problem: nil))
        let noScheme = LinkAction.for(RepositoryIndex.LinkCheck(resolution: .external("not a url"), problem: nil))
        let broken = LinkAction.for(RepositoryIndex.LinkCheck(resolution: .missing(path: "x.md"), problem: .missing))
        let anchor = LinkAction.for(
            RepositoryIndex.LinkCheck(resolution: .note(path: "b.md", fragment: "nope"), problem: .missingAnchor))
        let outside = LinkAction.for(RepositoryIndex.LinkCheck(resolution: .outsideRepository, problem: nil))
        #expect(script == .refuse(.unsupportedScheme))
        #expect(fileURL == .refuse(.unsupportedScheme))
        #expect(noScheme == .refuse(.unsupportedScheme))
        #expect(broken == .refuse(.broken(.missing)))
        #expect(anchor == .refuse(.broken(.missingAnchor)))
        #expect(outside == .refuse(.broken(.outsideRepository)))
    }

    @Test func aFolderMatchingOnlyIgnoringCaseOpensItsReadme() {
        let folder = LinkAction.for(RepositoryIndex.LinkCheck(
            resolution: .caseMismatch(written: "GUIDES/", actual: "guides/README.md"), problem: .caseMismatch))
        let wiki = LinkAction.for(RepositoryIndex.LinkCheck(
            resolution: .caseMismatch(written: "Guides", actual: "guides/readme.md"), problem: .caseMismatch))
        let file = LinkAction.for(RepositoryIndex.LinkCheck(
            resolution: .caseMismatch(written: "Notes/Ideas.md", actual: "notes/ideas.md"), problem: .caseMismatch))
        let bare = LinkAction.for(RepositoryIndex.LinkCheck(
            resolution: .caseMismatch(written: "BARE", actual: "bare"), problem: .caseMismatch))
        let readmeFile = LinkAction.for(RepositoryIndex.LinkCheck(
            resolution: .caseMismatch(written: "Guides/README.MD", actual: "guides/README.md"), problem: .caseMismatch))
        #expect(folder == .openNote(path: "guides/README.md", fragment: nil))
        #expect(wiki == .openNote(path: "guides/readme.md", fragment: nil))
        #expect(file == .refuse(.broken(.caseMismatch)))
        #expect(bare == .refuse(.broken(.caseMismatch)))
        #expect(readmeFile == .refuse(.broken(.caseMismatch)))
    }
}
