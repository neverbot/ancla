import Testing
@testable import AnclaSite

@Suite struct HTMLRendererTests {
    func render(_ markdown: String, renderer: HTMLRenderer = HTMLRenderer()) throws -> String {
        try renderer.render(markdown)
    }

    @Test func headingsCarryGitHubAnchors() throws {
        let html = try render("## Saving and syncing\n\n## Saving and syncing\n\n### Why? `code` ##\n")
        let expected = """
            <h2 id="saving-and-syncing">Saving and syncing</h2>
            <h2 id="saving-and-syncing-1">Saving and syncing</h2>
            <h3 id="why-code">Why? <code>code</code></h3>

            """
        #expect(html == expected)
    }

    @Test func setextHeadings() throws {
        let html = try render("Title\n=====\n\nPart\n----\n")
        #expect(html == "<h1 id=\"title\">Title</h1>\n<h2 id=\"part\">Part</h2>\n")
    }

    @Test func inlineStyles() throws {
        let html = try render("A **bold**, *italic*, ~~gone~~ and `a < b` with \\*stars\\*.\n")
        let expected = "<p>A <strong>bold</strong>, <em>italic</em>, <del>gone</del> and <code>a &lt; b</code> with *stars*.</p>\n"
        #expect(html == expected)
    }

    @Test func codeSpanStripsOneSpaceEachSide() throws {
        let html = try render("`` `x` ``\n")
        #expect(html == "<p><code>`x`</code></p>\n")
    }

    @Test func rawHTMLShowsAsText() throws {
        let inline = try render("Press <kbd>⌘S</kbd> & go.\n")
        #expect(inline == "<p>Press &lt;kbd&gt;⌘S&lt;/kbd&gt; &amp; go.</p>\n")
        let block = try render("<div class=\"x\">\nhi\n</div>\n")
        #expect(block == "<pre><code>&lt;div class=&quot;x&quot;&gt;\nhi\n&lt;/div&gt;</code></pre>\n")
    }

    @Test func entitiesAreDecodedThenEscaped() throws {
        let html = try render("a &amp; b &copy; &#x41; &unknown;\n")
        #expect(html == "<p>a &amp; b © A &amp;unknown;</p>\n")
    }

    @Test func linksGoThroughTheRewriter() throws {
        let renderer = HTMLRenderer(rewriteLink: { SitePaths.rewrite($0, from: "page.md").href })
        let html = try render(
            "[Other](other.md#a-b), [web](https://example.com \"Title\"), <https://example.com/x>, [top](#top)\n",
            renderer: renderer)
        let expected = "<p><a href=\"other.html#a-b\">Other</a>, "
            + "<a href=\"https://example.com\" title=\"Title\">web</a>, "
            + "<a href=\"https://example.com/x\">https://example.com/x</a>, <a href=\"#top\">top</a></p>\n"
        #expect(html == expected)
    }

    @Test func referenceLinksUseTheirDefinition() throws {
        let html = try render("See [the guide][g] and [nothing].\n\n[g]: guide.md\n")
        #expect(html == "<p>See <a href=\"guide.md\">the guide</a> and [nothing].</p>\n")
    }

    @Test func undefinedReferencesKeepTheirInlineStyles() throws {
        let html = try render("**One** (x[) and **Two** (y]) [*a*][b] ![c *d*]\n")
        let expected = "<p><strong>One</strong> (x[) and <strong>Two</strong> (y]) [<em>a</em>][b] ![c <em>d</em>]</p>\n"
        #expect(html == expected)
    }

    @Test func images() throws {
        let html = try render("![A *small* \"cat\"](img/cat.png \"Cat\")\n")
        #expect(html == "<p><img src=\"img/cat.png\" alt=\"A small &quot;cat&quot;\" title=\"Cat\"></p>\n")
    }

    @Test func listsAndTasks() throws {
        let html = try render("- one\n- [ ] open\n- [x] done\n  - inner\n\n3. three\n4. four\n")
        let expected = """
            <ul>
            <li>one</li>
            <li class="task"><input type="checkbox" disabled> open</li>
            <li class="task"><input type="checkbox" disabled checked> done
            <ul>
            <li>inner</li>
            </ul>
            </li>
            </ul>
            <ol start="3">
            <li>three</li>
            <li>four</li>
            </ol>

            """
        #expect(html == expected)
    }

    @Test func tablesKeepTheirAlignment() throws {
        let html = try render("| Key | Action | n |\n|:--|:-:|--:|\n| `⌘S` | Save \\| write | 1 |\n| x |\n")
        let expected = """
            <table>
            <thead>
            <tr><th class="left">Key</th><th class="center">Action</th><th class="right">n</th></tr>
            </thead>
            <tbody>
            <tr><td class="left"><code>⌘S</code></td><td class="center">Save | write</td><td class="right">1</td></tr>
            <tr><td class="left">x</td><td class="center"></td><td class="right"></td></tr>
            </tbody>
            </table>

            """
        #expect(html == expected)
    }

    @Test func escapedPipesInTableCode() throws {
        let html = try render("| a |\n|---|\n| `x \\| y` |\n\n`p \\| q`\n")
        #expect(html.contains("<td><code>x | y</code></td>"))
        #expect(html.contains("<p><code>p \\| q</code></p>"))
    }

    @Test func fencedCodeIsEscaped() throws {
        let html = try render("```swift\nlet a = b < c && d\n```\n")
        #expect(html == "<pre><code class=\"language-swift\">let a = b &lt; c &amp;&amp; d</code></pre>\n")
    }

    @Test func markdownBlocksMuteTheirFences() throws {
        let html = try render("````markdown\n```mermaid\nflowchart LR\n```\n````\n")
        let expected = "<pre><code class=\"language-markdown\"><span class=\"m\">```mermaid</span>\nflowchart LR\n"
            + "<span class=\"m\">```</span></code></pre>\n"
        #expect(html == expected)
    }

    @Test func mermaidBlocksGoToTheDiagramDrawer() throws {
        let renderer = HTMLRenderer(drawDiagram: { "<figure>\($0)</figure>\n" })
        let html = try render("```mermaid\nflowchart LR\n  A --> B\n```\n", renderer: renderer)
        #expect(html == "<figure>flowchart LR\n  A --> B</figure>\n")
    }

    @Test func indentedCode() throws {
        let html = try render("Text\n\n    let x = 1\n      indented\n")
        #expect(html == "<p>Text</p>\n<pre><code>let x = 1\n  indented</code></pre>\n")
    }

    @Test func quotesDropTheirMarkers() throws {
        let html = try render("> One\n> two *three*\n> four\n\n---\n")
        #expect(html == "<blockquote>\n<p>One\ntwo <em>three</em>\nfour</p>\n</blockquote>\n<hr>\n")
    }

    @Test func frontMatterWritesNothing() throws {
        let html = try render("---\ntitle: X\nsection: Guide\norder: 1\n---\nBody\n")
        #expect(html == "<p>Body</p>\n")
    }

    @Test func hardLineBreaks() throws {
        let html = try render("one  \ntwo\\\nthree\n")
        #expect(html == "<p>one<br>\ntwo<br>\nthree</p>\n")
    }
}
