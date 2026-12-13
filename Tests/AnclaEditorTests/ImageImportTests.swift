import AnclaEditor
import Foundation
import Testing

@Suite struct ImagePlacementTests {
    @Test(arguments: [
        ("posts/hello.md", ImageFolderChoice.namedAfterNote, "posts/hello"),
        ("hello.md", .namedAfterNote, "hello"),
        ("a/b/readme.md", .namedAfterNote, "a/b/readme"),
        ("posts/hello.md", .besideNote, "posts"),
        ("hello.md", .besideNote, ""),
        ("posts/hello.md", .subfolder, "posts/assets"),
        ("hello.md", .subfolder, "assets"),
        ("posts/hello.md", .repositoryFolder, "images"),
        ("hello.md", .repositoryFolder, "images"),
    ])
    func foldersForEachChoice(note: String, choice: ImageFolderChoice, folder: String) {
        let found = ImagePlacement(choice: choice).folder(forNote: note)
        #expect(found == folder)
    }

    @Test func typedFoldersAreUsed() {
        let sub = ImagePlacement(choice: .subfolder, subfolder: " media/pics/ ").folder(forNote: "x/n.md")
        #expect(sub == "x/media/pics")
        let shared = ImagePlacement(choice: .repositoryFolder, repositoryFolder: "static/img").folder(forNote: "x/n.md")
        #expect(shared == "static/img")
    }

    @Test(arguments: [
        ("", ImagePlacement.FolderProblem.empty),
        ("   ", .empty),
        ("/abs", .absolute),
        ("../out", .dotComponent),
        ("a/../../b", .dotComponent),
        ("a//b", .dotComponent),
        (".hidden", .dotComponent),
        ("a/.cache", .dotComponent),
        (".git", .gitMetadata),
        ("a/.GIT/b", .gitMetadata),
        ("a:b", .forbiddenCharacter),
    ])
    func refusedFolders(typed: String, problem: ImagePlacement.FolderProblem) {
        let found = ImagePlacement.problem(typed)
        #expect(found == problem)
    }

    @Test func invalidFoldersFallBackToTheDefaults() {
        let placement = ImagePlacement(choice: .subfolder, subfolder: "../x", repositoryFolder: ".git")
        #expect(placement.effectiveSubfolder == "assets")
        #expect(placement.effectiveRepositoryFolder == "images")
        let accepted = ImagePlacement.problem("my images/2026")
        #expect(accepted == nil)
    }
}

@Suite struct ImageNamingTests {
    @Test func sanitizesNames() {
        #expect(ImageNaming.sanitized("a/b:c.png") == "a-b-c.png")
        #expect(ImageNaming.sanitized("..hidden.png") == "hidden.png")
        #expect(ImageNaming.sanitized("Café con leche.jpg") == "Café con leche.jpg")
        #expect(ImageNaming.sanitized("  .png") == "image.png")
        #expect(ImageNaming.sanitized("50% off.gif") == "50% off.gif")
    }

    @Test func cutsLongNamesKeepingTheExtension() {
        let name = ImageNaming.sanitized(String(repeating: "é", count: 300) + ".png")
        let bytes = name.utf8.count
        #expect(bytes <= 251)
        #expect(name.hasSuffix(".png"))
    }

    @Test func namesPastedImagesByLocalTime() throws {
        let zone = try #require(TimeZone(identifier: "Europe/Madrid"))
        let date = Date(timeIntervalSince1970: 1_781_000_000)
        let name = ImageNaming.pasted(at: date, fileExtension: "png", timeZone: zone)
        #expect(name == "image-20260609-121320.png")
    }

    @Test func recognisesImages() {
        for name in ["a.png", "b.JPG", "c.jpeg", "d.gif", "e.webp", "f.svg", "g.heic", "h.tiff", "i.bmp"] {
            let isImage = ImageNaming.isImage(name)
            #expect(isImage, "\(name)")
        }
        for name in ["a.md", "b.pdf", "c", "d.txt"] {
            let isImage = ImageNaming.isImage(name)
            #expect(!isImage, "\(name)")
        }
    }
}

@Suite struct ImageImportTests {
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
    static let jpeg = Data([0xFF, 0xD8, 0xFF, 4, 5])

    private func repository(_ files: [String: String] = ["posts/hello.md": "# Hello\n", "top.md": "top\n"]) throws
        -> (TemporaryFolder, RepositoryFiles)
    {
        let folder = try TemporaryFolder(files: files)
        return (folder, RepositoryFiles(root: folder.url))
    }

    /// A file outside the repository, in its own temporary folder.
    private func outside(_ name: String, _ data: Data) throws -> (TemporaryFolder, URL) {
        let folder = try TemporaryFolder(files: [:])
        let url = folder.url.appendingPathComponent(name)
        try data.write(to: url)
        return (folder, url)
    }

    private func exists(_ folder: TemporaryFolder, _ path: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.url.appendingPathComponent(path).path)
    }

    @Test(arguments: [
        (ImageFolderChoice.namedAfterNote, "posts/hello.md", "posts/hello/photo.png", "![photo](hello/photo.png)"),
        (.besideNote, "posts/hello.md", "posts/photo.png", "![photo](photo.png)"),
        (.subfolder, "posts/hello.md", "posts/assets/photo.png", "![photo](assets/photo.png)"),
        (.repositoryFolder, "posts/hello.md", "images/photo.png", "![photo](../images/photo.png)"),
        (.namedAfterNote, "top.md", "top/photo.png", "![photo](top/photo.png)"),
        (.besideNote, "top.md", "photo.png", "![photo](photo.png)"),
        (.subfolder, "top.md", "assets/photo.png", "![photo](assets/photo.png)"),
        (.repositoryFolder, "top.md", "images/photo.png", "![photo](images/photo.png)"),
    ])
    func copiesADroppedFile(choice: ImageFolderChoice, note: String, path: String, link: String) throws {
        let (temporary, files) = try repository()
        defer { temporary.remove() }
        let (source, url) = try outside("photo.png", Self.png)
        defer { source.remove() }
        let result = try ImageImport.run(
            [.file(url)], notePath: note, placement: ImagePlacement(choice: choice), files: files)
        #expect(result.paths == [path])
        #expect(result.markdown() == link)
        let written = try files.read(path)
        #expect(written == Self.png)
    }

    @Test func readmeNotesGetAFolderOfTheirName() throws {
        let (temporary, files) = try repository(["guide/readme.md": "x"])
        defer { temporary.remove() }
        let result = try ImageImport.run(
            [.data(Self.png, fileExtension: "png")], notePath: "guide/readme.md", placement: ImagePlacement(),
            files: files, now: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!)
        #expect(result.paths == ["guide/readme/image-19700101-000000.png"])
        #expect(result.createdFolders == ["guide/readme"])
        #expect(result.markdown() == "![image-19700101-000000](readme/image-19700101-000000.png)")
    }

    @Test func encodesSpacesAndPercentSignsInTheLink() throws {
        let (temporary, files) = try repository(["my posts/día uno.md": "x"])
        defer { temporary.remove() }
        let (source, url) = try outside("50% [off].png", Self.png)
        defer { source.remove() }
        let result = try ImageImport.run(
            [.file(url)], notePath: "my posts/día uno.md", placement: ImagePlacement(), files: files)
        #expect(result.paths == ["my posts/día uno/50% [off].png"])
        #expect(result.markdown() == "![50% \\[off\\]](día%20uno/50%25%20%5Boff%5D.png)")
    }

    @Test func numbersClashingNames() throws {
        let (temporary, files) = try repository(["n.md": "x", "photo.png": "old", "Photo 2.png": "old"])
        defer { temporary.remove() }
        let (source, url) = try outside("photo.png", Self.png)
        defer { source.remove() }
        let result = try ImageImport.run(
            [.file(url), .file(url)], notePath: "n.md", placement: ImagePlacement(choice: .besideNote), files: files)
        #expect(result.paths == ["photo 3.png", "photo 4.png"])
        #expect(result.markdown() == "![photo 3](photo%203.png)\n![photo 4](photo%204.png)")
        let kept = try files.read("photo.png")
        #expect(kept == Data("old".utf8))
    }

    @Test func usesAnExistingFolder() throws {
        let (temporary, files) = try repository(["n.md": "x", "n/other.png": "o"])
        defer { temporary.remove() }
        let result = try ImageImport.run(
            [.data(Self.jpeg, fileExtension: "jpg")], notePath: "n.md", placement: ImagePlacement(), files: files,
            now: Date(timeIntervalSince1970: 0), timeZone: TimeZone(identifier: "UTC")!)
        #expect(result.createdFolders.isEmpty)
        #expect(result.paths == ["n/image-19700101-000000.jpg"])
    }

    @Test func refusesAFileWhereTheFolderGoes() throws {
        let (temporary, files) = try repository(["n.md": "x", "media": "a file"])
        defer { temporary.remove() }
        let placement = ImagePlacement(choice: .repositoryFolder, repositoryFolder: "media/pics")
        #expect(throws: ImageImportError.fileInPlaceOfFolder("media")) {
            try ImageImport.run([.data(Self.png, fileExtension: "png")], notePath: "n.md", placement: placement,
                                files: files)
        }
    }

    @Test func leavesNothingBehindOnAnError() throws {
        let (temporary, files) = try repository(["n.md": "x"])
        defer { temporary.remove() }
        let missing = temporary.url.appendingPathComponent("../no-such-\(UUID().uuidString).png")
        let placement = ImagePlacement(choice: .repositoryFolder, repositoryFolder: "a/b")
        #expect(throws: ImageImportError.unreadable) {
            try ImageImport.run([.data(Self.png, fileExtension: "png"), .file(missing)], notePath: "n.md",
                                placement: placement, files: files)
        }
        let madeFolder = exists(temporary, "a")
        #expect(!madeFolder)
    }

    @Test func linksFilesAlreadyInTheRepository() throws {
        let (temporary, files) = try repository(["posts/hello.md": "x", "shared/logo.png": "png", "posts/near.gif": "g"])
        defer { temporary.remove() }
        let result = try ImageImport.run(
            [.file(temporary.url.appendingPathComponent("shared/logo.png")),
             .file(temporary.url.appendingPathComponent("posts/near.gif"))],
            notePath: "posts/hello.md", placement: ImagePlacement(), files: files)
        #expect(result.paths == ["shared/logo.png", "posts/near.gif"])
        #expect(result.createdFiles.isEmpty)
        #expect(result.createdFolders.isEmpty)
        #expect(result.markdown() == "![logo](../shared/logo.png)\n![near](near.gif)")
        let madeFolder = exists(temporary, "posts/hello")
        #expect(!madeFolder)
    }

    @Test func refusesSymbolicLinks() throws {
        let (temporary, files) = try repository(["n.md": "x", "real/a.png": "a"])
        defer { temporary.remove() }
        let manager = FileManager.default
        try manager.createSymbolicLink(
            at: temporary.url.appendingPathComponent("linked"), withDestinationURL: temporary.url.appendingPathComponent("real"))
        try manager.createSymbolicLink(
            at: temporary.url.appendingPathComponent("alias.png"),
            withDestinationURL: temporary.url.appendingPathComponent("real/a.png"))
        // A symbolic link on the way to the folder images go to.
        let placement = ImagePlacement(choice: .repositoryFolder, repositoryFolder: "linked/pics")
        #expect(throws: ImageImportError.fileInPlaceOfFolder("linked")) {
            try ImageImport.run([.data(Self.png, fileExtension: "png")], notePath: "n.md", placement: placement,
                                files: files)
        }
        let leaked = exists(temporary, "real/pics")
        #expect(!leaked)
        // A dropped file inside the repository that is itself a symbolic link.
        #expect(throws: RepositoryFileError.notARegularFile) {
            try ImageImport.run([.file(temporary.url.appendingPathComponent("alias.png"))], notePath: "n.md",
                                placement: ImagePlacement(), files: files)
        }
    }

    @Test func undoRemovesWhatWasCreatedAndRedoPutsItBack() throws {
        let (temporary, files) = try repository(["posts/hello.md": "x", "shared/logo.png": "png"])
        defer { temporary.remove() }
        let placement = ImagePlacement(choice: .repositoryFolder, repositoryFolder: "media/pics")
        let result = try ImageImport.run(
            [.data(Self.png, fileExtension: "png"), .file(temporary.url.appendingPathComponent("shared/logo.png"))],
            notePath: "posts/hello.md", placement: placement, files: files, now: Date(timeIntervalSince1970: 0),
            timeZone: TimeZone(identifier: "UTC")!)
        #expect(result.createdFolders == ["media", "media/pics"])
        let removed = result.undo(files: files, isReferenced: { _ in false })
        #expect(removed == result)
        let folderLeft = exists(temporary, "media")
        #expect(!folderLeft)
        let linkedKept = exists(temporary, "shared/logo.png")
        #expect(linkedKept)
        try removed.restore(files: files)
        let back = try files.read("media/pics/image-19700101-000000.png")
        #expect(back == Self.png)
    }

    @Test func undoKeepsChangedAndReferencedFiles() throws {
        let (temporary, files) = try repository(["n.md": "x"])
        defer { temporary.remove() }
        let result = try ImageImport.run(
            [.data(Self.png, fileExtension: "png"), .data(Self.jpeg, fileExtension: "jpg")], notePath: "n.md",
            placement: ImagePlacement(), files: files, now: Date(timeIntervalSince1970: 0),
            timeZone: TimeZone(identifier: "UTC")!)
        try files.write(Data("edited".utf8), to: result.paths[0])
        let removed = result.undo(files: files, isReferenced: { _ in false })
        #expect(removed.createdFiles.map(\.path) == [result.paths[1]])
        #expect(removed.createdFolders.isEmpty)
        let kept = exists(temporary, result.paths[0])
        #expect(kept)

        let second = try ImageImport.run(
            [.data(Self.png, fileExtension: "png")], notePath: "n.md", placement: ImagePlacement(), files: files)
        let path = second.paths[0]
        let none = second.undo(files: files, isReferenced: { $0 == path })
        #expect(none.createdFiles.isEmpty)
        let stays = exists(temporary, path)
        #expect(stays)
    }

    @Test func restoreLeavesAnIdenticalFileAndRefusesAnother() throws {
        let (temporary, files) = try repository(["n.md": "x"])
        defer { temporary.remove() }
        let result = try ImageImport.run(
            [.data(Self.png, fileExtension: "png")], notePath: "n.md", placement: ImagePlacement(choice: .besideNote),
            files: files)
        let removed = result.undo(files: files, isReferenced: { _ in false })
        try files.create(Self.png, at: result.paths[0])
        try removed.restore(files: files)
        try files.removeFile(result.paths[0])
        try files.create(Data("other".utf8), at: result.paths[0])
        #expect(throws: RepositoryFileError.alreadyExists) { try removed.restore(files: files) }
    }

    @Test func linksStandAloneOnTheirLines() {
        let link = "![a](a.png)"
        #expect(ImageImport.standingAlone(link, after: nil, before: nil) == link)
        #expect(ImageImport.standingAlone(link, after: "\n", before: "\n") == link)
        #expect(ImageImport.standingAlone(link, after: ".", before: nil) == "\n" + link)
        #expect(ImageImport.standingAlone(link, after: "\n", before: "T") == link + "\n")
        #expect(ImageImport.standingAlone(link, after: "x", before: "y", lineEnding: "\r\n") == "\r\n" + link + "\r\n")
        #expect(ImageImport.standingAlone(link, after: "\r\n", before: "y", lineEnding: "\r\n") == link + "\r\n")
    }
}
