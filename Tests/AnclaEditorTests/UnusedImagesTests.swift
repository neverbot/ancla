import AnclaCore
import AnclaEditor
import Foundation
import Testing

@Suite struct UnusedImagesTests {
    private static let pixel = "not really a picture"

    /// The candidates after saving `notes`, with the index built from the folder and `openTexts` as unsaved text.
    private func candidates(
        in folder: TemporaryFolder, notes: [String], placement: ImagePlacement = ImagePlacement(),
        openTexts: [String: String] = [:]
    ) throws -> [String] {
        let index = try RepositoryIndex.build(root: folder.url)
        let files = RepositoryFiles(root: folder.url)
        let linked = try #require(UnusedImages.linkedPaths(index: index, openTexts: openTexts) { try files.read($0) })
        return UnusedImages.candidates(notes: notes, placement: placement, linked: linked, files: files)
    }

    @Test func unlinkedImagesInTheNotesFolderAreOffered() throws {
        let folder = try TemporaryFolder(files: [
            "garden/beans.md": "# Beans\n\n![kept](beans/kept.png)\n",
            "garden/beans/kept.png": Self.pixel,
            "garden/beans/gone.png": Self.pixel,
            "garden/beans/old.JPG": Self.pixel,
        ])
        defer { folder.remove() }
        let found = try candidates(in: folder, notes: ["garden/beans.md"])
        #expect(found == ["garden/beans/gone.png", "garden/beans/old.JPG"])
    }

    @Test func percentEncodedAndDotSlashLinksCount() throws {
        let folder = try TemporaryFolder(files: [
            "beans.md": "![a](./beans/pod%20one.png)\n\n![b](<beans/pod two.png>)\n\n![c][c]\n\n[c]: ./beans/three.png\n",
            "beans/pod one.png": Self.pixel,
            "beans/pod two.png": Self.pixel,
            "beans/three.png": Self.pixel,
            "beans/four.png": Self.pixel,
        ])
        defer { folder.remove() }
        let found = try candidates(in: folder, notes: ["beans.md"])
        #expect(found == ["beans/four.png"])
    }

    @Test func aDestinationWithAnUnescapedSpaceCounts() throws {
        let folder = try TemporaryFolder(files: [
            "beans.md": "![a](beans/pod one.png)\n",
            "beans/pod one.png": Self.pixel,
        ])
        defer { folder.remove() }
        let saved = try candidates(in: folder, notes: ["beans.md"])
        #expect(saved.isEmpty)
        let unsaved = try candidates(
            in: folder, notes: ["beans.md"], openTexts: ["peas.md": "![b](beans/pod one.png)\n"])
        #expect(unsaved.isEmpty)
    }

    @Test func anImageLinkedFromAnotherNoteIsNotOffered() throws {
        let folder = try TemporaryFolder(files: [
            "beans.md": "No pictures here.\n",
            "beans/pod.png": Self.pixel,
            "peas/notes.md": "![pod](../beans/pod.png)\n",
        ])
        defer { folder.remove() }
        let found = try candidates(in: folder, notes: ["beans.md"])
        #expect(found.isEmpty)
    }

    @Test func anImageLinkedOnlyByUnsavedTextIsNotOffered() throws {
        let folder = try TemporaryFolder(files: [
            "beans.md": "No pictures here.\n",
            "beans/pod.png": Self.pixel,
            "beans/leaf.png": Self.pixel,
        ])
        defer { folder.remove() }
        let found = try candidates(
            in: folder, notes: ["beans.md"], openTexts: ["peas.md": "![pod](beans/pod.png)\n"])
        #expect(found == ["beans/leaf.png"])
    }

    @Test func otherFilesAndHiddenFilesAreIgnored() throws {
        let folder = try TemporaryFolder(files: [
            "beans.md": "Nothing.\n",
            "beans/table.csv": "a,b\n",
            "beans/sketch.svg": "<svg/>",
            "beans/.hidden.png": Self.pixel,
            "beans/inner/deep.png": Self.pixel,
            "beans/pod.png": Self.pixel,
        ])
        defer { folder.remove() }
        let found = try candidates(in: folder, notes: ["beans.md"])
        #expect(found == ["beans/pod.png"])
    }

    @Test func symbolicLinksAreIgnored() throws {
        let folder = try TemporaryFolder(files: [
            "beans.md": "Nothing.\n",
            "beans/pod.png": Self.pixel,
            "elsewhere/leaf.png": Self.pixel,
        ])
        defer { folder.remove() }
        try FileManager.default.createSymbolicLink(
            atPath: folder.url.appendingPathComponent("beans/leaf.png").path,
            withDestinationPath: folder.url.appendingPathComponent("elsewhere/leaf.png").path)
        let found = try candidates(in: folder, notes: ["beans.md"])
        #expect(found == ["beans/pod.png"])
    }

    @Test func aFolderThatIsASymbolicLinkOffersNothing() throws {
        let folder = try TemporaryFolder(files: [
            "beans.md": "Nothing.\n",
            "elsewhere/leaf.png": Self.pixel,
        ])
        defer { folder.remove() }
        try FileManager.default.createSymbolicLink(
            atPath: folder.url.appendingPathComponent("beans").path,
            withDestinationPath: folder.url.appendingPathComponent("elsewhere").path)
        let found = try candidates(in: folder, notes: ["beans.md"])
        #expect(found.isEmpty)
    }

    @Test func onlyTheFoldersOfTheSavedNotesAreLookedAt() throws {
        let folder = try TemporaryFolder(files: [
            "beans.md": "Nothing.\n",
            "beans/pod.png": Self.pixel,
            "peas.md": "Nothing.\n",
            "peas/pod.png": Self.pixel,
            "images/loose.png": Self.pixel,
        ])
        defer { folder.remove() }
        let found = try candidates(in: folder, notes: ["peas.md", "notes.txt"])
        #expect(found == ["peas/pod.png"])
    }

    @Test func thePlacementSettingAddsItsFolder() throws {
        let folder = try TemporaryFolder(files: [
            "garden/beans.md": "![a](assets/used.png)\n",
            "garden/assets/used.png": Self.pixel,
            "garden/assets/spare.png": Self.pixel,
            "garden/beans/old.png": Self.pixel,
        ])
        defer { folder.remove() }
        let found = try candidates(
            in: folder, notes: ["garden/beans.md"], placement: ImagePlacement(choice: .subfolder))
        #expect(found == ["garden/assets/spare.png", "garden/beans/old.png"])
    }

    @Test func linksWrittenInAnotherLetterCaseCount() throws {
        let folder = try TemporaryFolder(files: [
            "beans.md": "![a](beans/POD.png)\n",
            "beans/pod.png": Self.pixel,
        ])
        defer { folder.remove() }
        let found = try candidates(in: folder, notes: ["beans.md"])
        #expect(found.isEmpty)
    }

    @Test func wikiEmbedsCount() throws {
        let folder = try TemporaryFolder(files: [
            "beans.md": "![[pod.png]]\n",
            "beans/pod.png": Self.pixel,
        ])
        defer { folder.remove() }
        let found = try candidates(in: folder, notes: ["beans.md"])
        #expect(found.isEmpty)
    }

    @Test func aNameMentionedInANoteTheIndexCouldNotReadCounts() throws {
        let folder = try TemporaryFolder(files: [
            "beans.md": "Nothing.\n",
            "beans/Pod One.png": Self.pixel,
            "beans/leaf.png": Self.pixel,
            "beans/root.png": Self.pixel,
        ])
        defer { folder.remove() }
        // "Café" in Latin 1, which is not UTF-8.
        let latin = Data("Caf".utf8) + Data([0xE9]) + Data(": ![a](beans/pod%20one.PNG) ![b](beans/leaf.png)\n".utf8)
        try latin.write(to: folder.url.appendingPathComponent("latin.md"))
        let found = try candidates(in: folder, notes: ["beans.md"])
        #expect(found == ["beans/root.png"])
    }

    @Test func aNoteThatCannotBeReadStopsTheOffer() throws {
        let folder = try TemporaryFolder(files: ["beans.md": "Nothing.\n", "beans/pod.png": Self.pixel])
        defer { folder.remove() }
        try Data([0x66, 0xFF, 0xFE, 0x0A]).write(to: folder.url.appendingPathComponent("latin.md"))
        let index = try RepositoryIndex.build(root: folder.url)
        struct Unreadable: Error {}
        let linked = UnusedImages.linkedPaths(index: index, openTexts: [:]) { _ in throw Unreadable() }
        #expect(linked == nil)
    }

    @Test func findReadsNotesChangedOnDiskSinceTheIndex() throws {
        let folder = try TemporaryFolder(files: [
            "beans.md": "![pod](beans/pod.png)\n",
            "beans/pod.png": Self.pixel,
            "beans/leaf.png": Self.pixel,
            "beans/root.png": Self.pixel,
        ])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        let base = try #require(RepositoryIndex.build(
            snapshot: try RepositorySnapshot.scan(folder.url), options: IndexBuildOptions(), reusing: [:],
            stamp: { NoteStamp.of($0, root: folder.url) }, read: { try files.read($0) }))
        // Written after the index: a new note links the leaf, and the saved note now links the root only.
        try Data("![leaf](beans/leaf.png)\n".utf8).write(to: folder.url.appendingPathComponent("peas.md"))
        try Data("![root](beans/root.png) and more text\n".utf8).write(to: folder.url.appendingPathComponent("beans.md"))
        let request = UnusedImages.Request(
            notes: ["beans.md"], earlier: [], placement: ImagePlacement(), kept: [], openTexts: [:])
        let found = UnusedImages.find(request, base: base, files: files)
        #expect(found == ["beans/pod.png"])
    }

    @Test func findLooksAgainAtEarlierOffersAndSkipsKeptImages() throws {
        let folder = try TemporaryFolder(files: [
            "beans.md": "Nothing.\n",
            "beans/pod.png": Self.pixel,
            "beans/leaf.png": Self.pixel,
            "peas/old.png": Self.pixel,
            "peas/linked.png": Self.pixel,
            "peas.md": "![l](peas/linked.png)\n",
        ])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        let base = try RepositoryIndex.build(root: folder.url)
        let request = UnusedImages.Request(
            notes: ["beans.md"], earlier: ["peas/old.png", "peas/linked.png", "peas/gone.png"],
            placement: ImagePlacement(), kept: ["beans/leaf.png"], openTexts: [:])
        let found = UnusedImages.find(request, base: base, files: files)
        #expect(found == ["beans/pod.png", "peas/old.png"])
    }

    @Test func existingKeepsImagesStillOnDisk() throws {
        let folder = try TemporaryFolder(files: ["beans/pod.png": Self.pixel, "beans/notes.txt": "x"])
        defer { folder.remove() }
        let left = UnusedImages.existing(
            ["beans/pod.png", "beans/gone.png", "beans/notes.txt"], files: RepositoryFiles(root: folder.url))
        #expect(left == ["beans/pod.png"])
    }

    @Test func stillUnusedDropsWhatIsLinkedOrGone() throws {
        let folder = try TemporaryFolder(files: [
            "beans/pod.png": Self.pixel,
            "beans/leaf.png": Self.pixel,
        ])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        let left = UnusedImages.stillUnused(
            ["beans/pod.png", "beans/leaf.png", "beans/gone.png"],
            linked: UnusedImages.Linked(paths: [UnusedImages.key("beans/Leaf.png")]),
            files: files)
        #expect(left == ["beans/pod.png"])
    }

    @Test func removingDeletesFilesAndTheFolderLeftEmpty() throws {
        let folder = try TemporaryFolder(files: [
            "beans/pod.png": Self.pixel,
            "peas/pod.png": Self.pixel,
            "peas/keep.png": Self.pixel,
        ])
        defer { folder.remove() }
        let files = RepositoryFiles(root: folder.url)
        let removed = UnusedImages.remove(["beans/pod.png", "peas/pod.png"], files: files)
        #expect(removed == ["beans/pod.png", "peas/pod.png", "beans"])
        let beansLeft = FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("beans").path)
        #expect(!beansLeft)
        let keepLeft = FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("peas/keep.png").path)
        #expect(keepLeft)
    }

    @Test func removingLeavesSymbolicLinksAlone() throws {
        let folder = try TemporaryFolder(files: ["elsewhere/leaf.png": Self.pixel])
        defer { folder.remove() }
        try FileManager.default.createDirectory(
            at: folder.url.appendingPathComponent("beans"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: folder.url.appendingPathComponent("beans/leaf.png").path,
            withDestinationPath: folder.url.appendingPathComponent("elsewhere/leaf.png").path)
        let removed = UnusedImages.remove(["beans/leaf.png"], files: RepositoryFiles(root: folder.url))
        #expect(removed.isEmpty)
        let target = FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("elsewhere/leaf.png").path)
        #expect(target)
    }
}
