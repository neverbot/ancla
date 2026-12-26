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
}
