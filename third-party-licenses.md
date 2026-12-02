# Third-party licenses

| Component | Version | Licence | Text |
|---|---|---|---|
| [tree-sitter](https://github.com/tree-sitter/tree-sitter) runtime | v0.27.2 (`3fb7be49145acfb07e33b61ed5689e2b6771b2e9`) | MIT | [`packaging/licenses/tree-sitter.txt`](packaging/licenses/tree-sitter.txt) |
| ICU Unicode tables, part of the tree-sitter runtime | as shipped with tree-sitter v0.27.2 | Unicode / ICU | [`packaging/licenses/icu.txt`](packaging/licenses/icu.txt) |
| [tree-sitter-markdown](https://github.com/tree-sitter-grammars/tree-sitter-markdown) | v0.5.4 (`41ff24a6c775492c543b09228aeb98d1cd2b3a0f`) | MIT | [`packaging/licenses/tree-sitter-markdown.txt`](packaging/licenses/tree-sitter-markdown.txt) |
| [github-slugger](https://github.com/Flet/github-slugger) | v2.0.0 (`3461c4350868329c8530904d170358bca1d31448`) | ISC | [`packaging/licenses/github-slugger.txt`](packaging/licenses/github-slugger.txt) |

The sources live unmodified in `Sources/CTreeSitter`, `Sources/CTreeSitterMarkdown` and `Sources/CTreeSitterMarkdownInline`. `scripts/vendor-tree-sitter.sh` replaces them from release tags.

The heading anchor table in `Sources/AnclaCore/Document/SlugRemovedScalars.swift` is derived from the `regex.js` of github-slugger; `scripts/generate-slug-table.mjs` regenerates it.
