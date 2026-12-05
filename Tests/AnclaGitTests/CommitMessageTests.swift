import AnclaGit
import Testing

@Suite struct CommitMessageTests {
    @Test func oneChange() {
        #expect(CommitMessage.describe([GitChange(path: "a/alpha.md", kind: .modified)]) == "Update a/alpha.md")
        #expect(CommitMessage.describe([GitChange(path: "alpha.md", kind: .added)]) == "Add alpha.md")
        #expect(CommitMessage.describe([GitChange(path: "alpha.md", kind: .deleted)]) == "Remove alpha.md")
        #expect(CommitMessage.describe([GitChange(path: "alpha.md", kind: .typeChanged)]) == "Update alpha.md")
        #expect(CommitMessage.describe([GitChange(path: "beta.md", kind: .renamed(from: "alpha.md"))]) == "Rename alpha.md to beta.md")
    }

    @Test func severalChanges() {
        let notes = [GitChange(path: "a.md", kind: .modified), GitChange(path: "b.MD", kind: .added)]
        #expect(CommitMessage.describe(notes) == "Update 2 notes")
        let mixed = notes + [GitChange(path: "image/x.png", kind: .added)]
        #expect(CommitMessage.describe(mixed) == "Update 2 notes and 1 file")
        let files = [GitChange(path: "x.png", kind: .added), GitChange(path: "y.png", kind: .deleted)]
        #expect(CommitMessage.describe(files) == "Update 2 files")
        let one = [GitChange(path: "a.markdown", kind: .deleted), GitChange(path: "x.png", kind: .added), GitChange(path: "y.png", kind: .added)]
        #expect(CommitMessage.describe(one) == "Update 1 note and 2 files")
    }

    @Test func pathsAreWrittenAsTheyAre() {
        #expect(CommitMessage.describe([GitChange(path: "lorem ipsum/café.md", kind: .modified)]) == "Update lorem ipsum/café.md")
        let rename = GitChange(path: "naïve note.md", kind: .renamed(from: "señal 1.md"))
        #expect(CommitMessage.describe([rename]) == "Rename señal 1.md to naïve note.md")
        let several = [GitChange(path: "dolor sit.MarkDown", kind: .added), GitChange(path: "ñandú.md", kind: .deleted)]
        #expect(CommitMessage.describe(several) == "Update 2 notes")
    }

    @Test func merge() {
        #expect(CommitMessage.merge == "Merge changes from origin")
        #expect(CommitMessage.merge(remote: "backup") == "Merge changes from backup")
    }
}
