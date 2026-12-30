import AnclaCore
import AnclaEditor
import Testing

@Suite struct FolderTreeTests {
    @Test func foldersFirstNotesOnlyNaturalOrder() {
        let snapshot = RepositorySnapshot(
            files: ["readme.md", "b/note 10.md", "b/note 2.md", "img/a.png", "tools/x.js", "a.markdown"],
            directories: ["b", "img", "tools"])
        let tree = FolderTree.build(snapshot)
        let top = tree.map(\.name)
        let inB = tree[0].children.map(\.name)
        let paths = tree[0].children.map(\.path)
        // Folders without notes are left out.
        #expect(top == ["b", "a", "readme"])
        #expect(inB == ["note 2", "note 10"])
        #expect(paths == ["b/note 2.md", "b/note 10.md"])
    }

    @Test func folderPathsAndKinds() {
        let snapshot = RepositorySnapshot(files: ["a/b/c.md", "a/d.md"], directories: [])
        let tree = FolderTree.build(snapshot)
        let a = tree[0]
        let b = a.children[0]
        let names = a.children.map(\.name)
        #expect(a.path == "a")
        #expect(a.isFolder)
        #expect(names == ["b", "d"])
        #expect(b.path == "a/b")
        #expect(b.isFolder)
        let c = b.children[0]
        #expect(c.path == "a/b/c.md")
        #expect(!c.isFolder)
        #expect(c.children.isEmpty)
    }

    @Test func folderHoldingNotesOnlyDeeperIsKept() {
        let snapshot = RepositorySnapshot(files: ["a/b/c.md", "a/x.png"], directories: [])
        let tree = FolderTree.build(snapshot)
        let names = tree.map(\.name)
        let inA = tree[0].children.map(\.name)
        #expect(names == ["a"])
        #expect(inA == ["b"])
    }

    @Test func caseInsensitiveOrder() {
        let snapshot = RepositorySnapshot(files: ["Zeta.md", "alpha.md", "Beta.md"], directories: [])
        let names = FolderTree.build(snapshot).map(\.name)
        #expect(names == ["alpha", "Beta", "Zeta"])
    }

    @Test func emptyFolderIsListed() {
        let tree = FolderTree.build(RepositorySnapshot(files: ["img/x.png"], directories: ["a", "img"]))
        let names = tree.map(\.name)
        // A folder holding nothing shows; one holding files that are not notes does not.
        #expect(names == ["a"])
        #expect(tree.first?.isFolder == true)
    }

    @Test func noteReplacingARemovedOne() {
        let tree = FolderTree.build(RepositorySnapshot(
            files: ["a/one.md", "a/two.md", "a/three.md", "b/x.md", "top.md"], directories: []))
        // List order: a/one, a/three, a/two, b/x, top.
        let next = FolderTree.note(replacing: "a/three.md", in: tree)
        #expect(next == "a/two.md")
        let previous = FolderTree.note(replacing: "a/two.md", in: tree)
        #expect(previous == "a/three.md")
        let afterFolder = FolderTree.note(replacing: "a", in: tree)
        #expect(afterFolder == "top.md")
        let excluded = FolderTree.note(replacing: "a/three.md", in: tree, excluded: ["a/two.md"])
        #expect(excluded == "a/one.md")
        let lastLeft = FolderTree.note(replacing: "b", in: FolderTree.build(RepositorySnapshot(
            files: ["a.md", "b/x.md"], directories: [])))
        #expect(lastLeft == "a.md")
        let none = FolderTree.note(replacing: "only.md", in: FolderTree.build(RepositorySnapshot(
            files: ["only.md"], directories: [])))
        #expect(none == nil)
    }

    @Test func noteReplacingTheLastOneOfAFolderStaysNearIt() {
        func next(_ removed: String, _ files: [String], excluded: Set<String> = []) -> String? {
            FolderTree.note(replacing: removed, in: FolderTree.build(RepositorySnapshot(files: files, directories: [])),
                            excluded: excluded)
        }
        let readme = next("x/y/only.md", ["x/y/only.md", "x/notes.md", "x/readme.md", "z/far.md"])
        #expect(readme == "x/readme.md")
        let companion = next("x/y/only.md", ["x/y/only.md", "x/y.md", "x/readme.md", "z/far.md"])
        #expect(companion == "x/y.md")
        let sibling = next("x/y/only.md", ["x/y/only.md", "x/notes.md", "z/far.md"])
        #expect(sibling == "x/notes.md")
        let top = next("x/y/only.md", ["x/y/only.md", "z/far.md", "readme.md"])
        #expect(top == "readme.md")
        let folder = next("x/y", ["x/y/one.md", "x/y/two.md", "x/z/far.md", "x/readme.md"])
        #expect(folder == "x/readme.md")
        let open = next("x/y/only.md", ["x/y/only.md", "x/readme.md", "readme.md"], excluded: ["x/readme.md"])
        #expect(open == "readme.md")
    }

    @Test func noteReplacingOneWithNotesOnlyInOtherFolders() {
        func next(_ removed: String, _ files: [String], excluded: Set<String> = []) -> String? {
            FolderTree.note(replacing: removed, in: FolderTree.build(RepositorySnapshot(files: files, directories: [])),
                            excluded: excluded)
        }
        let far = next("x/y/only.md", ["x/y/only.md", "z/far.md"])
        #expect(far == "z/far.md")
        // List order puts folders first at each level: b/c/deep comes before b/near.
        let listOrder = next("x/only.md", ["x/only.md", "b/near.md", "b/c/deep.md", "d/other.md"])
        #expect(listOrder == "b/c/deep.md")
        let folder = next("x", ["x/one.md", "x/y/two.md", "z/far.md"])
        #expect(folder == "z/far.md")
        let earlier = next("z/y/only.md", ["a/first.md", "z/y/only.md"])
        #expect(earlier == "a/first.md")
        let skipped = next("x/y/only.md", ["x/y/only.md", "a/open.md", "z/far.md"], excluded: ["a/open.md"])
        #expect(skipped == "z/far.md")
        let allOpen = next("x/only.md", ["x/only.md", "z/far.md"], excluded: ["z/far.md"])
        #expect(allOpen == nil)
        let none = next("x/y/only.md", ["x/y/only.md"])
        #expect(none == nil)
        let emptied = next("x", ["x/a.md", "x/y/b.md"])
        #expect(emptied == nil)
    }

    @Test func ancestorsOfANote() {
        let ancestors = FolderTree.ancestors(of: "a/b/c.md")
        #expect(ancestors == ["a", "a/b"])
    }

    @Test func noAncestorsAtTheRoot() {
        let ancestors = FolderTree.ancestors(of: "c.md")
        #expect(ancestors.isEmpty)
    }

    @Test func rowsShowOpenFoldersOnly() {
        let snapshot = RepositorySnapshot(files: ["a/b/c.md", "a/d.md", "e/f.md", "g.md"], directories: [])
        let tree = FolderTree.build(snapshot)
        let closed = FolderTree.rows(tree, expanded: []).map(\.node.path)
        let open = FolderTree.rows(tree, expanded: ["a", "a/b", "e/x"]).map { "\($0.depth) \($0.node.path)" }
        #expect(closed == ["a", "e", "g.md"])
        #expect(open == ["0 a", "1 a/b", "2 a/b/c.md", "1 a/d.md", "0 e", "0 g.md"])
    }

    @Test func showingANoteOpensItsFoldersAndKeepsTheOthers() {
        let open = FolderTree.expanded(["x", "a"], showing: "a/b/c/d.md")
        #expect(open == ["x", "a", "a/b", "a/b/c"])
    }

    @Test func showingATopLevelNoteChangesNothing() {
        let open = FolderTree.expanded(["x"], showing: "d.md")
        #expect(open == ["x"])
    }

    @Test func foldersInListOrderWithDepth() {
        let snapshot = RepositorySnapshot(files: ["b/x/n.md", "a/n.md", "top.md", "b/m.md"], directories: [])
        let rows = FolderTree.folders(FolderTree.build(snapshot))
        let paths = rows.map(\.node.path)
        let depths = rows.map(\.depth)
        #expect(paths == ["a", "b", "b/x"])
        #expect(depths == [0, 0, 1])
    }

    @Test func everyFileOnlyWhenAsked() {
        let snapshot = RepositorySnapshot(files: ["note.md", "note/image.png", "tools/x.js"], directories: ["empty"])
        let plain = FolderTree.build(snapshot)
        let off = FolderTree.build(snapshot, showingAllFiles: false)
        let names = plain.map(\.name)
        #expect(off == plain)
        #expect(names == ["empty", "note"])
    }

    @Test func everyFolderAndFileWithTheirKinds() {
        let snapshot = RepositorySnapshot(
            files: ["README.md", "README/image.png", "tools/x.js", "a.markdown", "b/n.md", "zeta.txt"],
            directories: ["empty"])
        let tree = FolderTree.build(snapshot, showingAllFiles: true)
        let top = tree.map(\.name)
        let kinds = tree.map(\.kind)
        let inReadme = tree[2].children.map(\.name)
        let imagePath = tree[2].children.first?.path
        let imageKind = tree[2].children.first?.kind
        #expect(top == ["b", "empty", "README", "tools", "a", "README", "zeta.txt"])
        #expect(kinds == [.folder, .folder, .folder, .folder, .note, .note, .file])
        #expect(inReadme == ["image.png"])
        #expect(imagePath == "README/image.png")
        #expect(imageKind == .file)
    }

    @Test func onlyNotesAreNotes() {
        let tree = FolderTree.build(
            RepositorySnapshot(files: ["a.md", "a/b.png"], directories: []), showingAllFiles: true)
        let folder = tree[0]
        let note = tree[1]
        let file = folder.children[0]
        #expect(folder.isFolder)
        #expect(!folder.isNote)
        #expect(note.isNote)
        #expect(!note.isFolder)
        #expect(!file.isNote)
        #expect(!file.isFolder)
    }

    @Test func notesAndFilesShareOneOrder() {
        let tree = FolderTree.build(
            RepositorySnapshot(files: ["b.md", "a.png", "B.txt", "file 10.pdf", "file 2.pdf"], directories: []),
            showingAllFiles: true)
        let names = tree.map(\.name)
        #expect(names == ["a.png", "b", "B.txt", "file 2.pdf", "file 10.pdf"])
    }

    @Test func hiddenNamesNeverShow() {
        let snapshot = RepositorySnapshot(
            files: [".hidden", ".git/config", "a.md", "x/.DS_Store", "x/.notes/y.md"], directories: [])
        let tree = FolderTree.build(snapshot, showingAllFiles: true)
        let top = tree.map(\.name)
        let inX = tree[0].children
        #expect(top == ["x", "a"])
        #expect(inX.isEmpty)
    }

    @Test func noteReplacingARemovedOneSkipsFiles() {
        let tree = FolderTree.build(
            RepositorySnapshot(files: ["a/one.md", "a/z.png", "b.md"], directories: []), showingAllFiles: true)
        let next = FolderTree.note(replacing: "a/one.md", in: tree)
        #expect(next == "b.md")
        let none = FolderTree.note(replacing: "b.md", in: FolderTree.build(
            RepositorySnapshot(files: ["b.md", "c.png"], directories: []), showingAllFiles: true))
        #expect(none == nil)
    }

    @Test func onlyWhatShowsWithEveryFileIsSecondary() {
        let snapshot = RepositorySnapshot(
            files: ["README.md", "README/image.png", "tools/x.js", "deep/one/n.md", "deep/one/i.png", "zeta.txt",
                    "chain/empty-inside/.keep"],
            directories: ["empty", "nested/empty"])
        let tree = FolderTree.build(snapshot, showingAllFiles: true)
        func node(_ path: String) -> FolderNode? {
            var stack = tree
            while let next = stack.popLast() {
                if next.path == path { return next }
                stack.append(contentsOf: next.children)
            }
            return nil
        }
        let secondary = ["README", "README/image.png", "tools", "tools/x.js", "deep/one/i.png", "zeta.txt",
                         "chain", "chain/empty-inside"]
        let primary = ["README.md", "deep", "deep/one", "deep/one/n.md", "empty", "nested", "nested/empty"]
        for path in secondary {
            let flag = node(path)?.isSecondary
            #expect(flag == true, "\(path)")
        }
        for path in primary {
            let flag = node(path)?.isSecondary
            #expect(flag == false, "\(path)")
        }
    }

    @Test func nothingIsSecondaryWithNotesOnly() {
        let snapshot = RepositorySnapshot(
            files: ["a.md", "a/b.png", "c/d.md"], directories: ["empty", "nested/empty"])
        var stack = FolderTree.build(snapshot)
        var secondary: [String] = []
        while let node = stack.popLast() {
            if node.isSecondary { secondary.append(node.path) }
            stack.append(contentsOf: node.children)
        }
        #expect(secondary.isEmpty)
    }
}
