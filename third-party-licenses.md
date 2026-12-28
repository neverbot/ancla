# Third-party licenses

| Component | Version | Licence | Text |
|---|---|---|---|
| [tree-sitter](https://github.com/tree-sitter/tree-sitter) runtime | v0.27.2 (`3fb7be49145acfb07e33b61ed5689e2b6771b2e9`) | MIT | [`packaging/licenses/tree-sitter.txt`](packaging/licenses/tree-sitter.txt) |
| ICU Unicode tables, part of the tree-sitter runtime | as shipped with tree-sitter v0.27.2 | Unicode / ICU | [`packaging/licenses/icu.txt`](packaging/licenses/icu.txt) |
| [tree-sitter-markdown](https://github.com/tree-sitter-grammars/tree-sitter-markdown) | v0.5.4 (`41ff24a6c775492c543b09228aeb98d1cd2b3a0f`) | MIT | [`packaging/licenses/tree-sitter-markdown.txt`](packaging/licenses/tree-sitter-markdown.txt) |
| [libgit2](https://github.com/libgit2/libgit2) | v1.9.7 (`49e408b3208bc3093757a1c2db938d3590f3f412`) | GPL-2.0 with linking exception | [`packaging/licenses/libgit2.txt`](packaging/licenses/libgit2.txt) |
| xdiff, part of libgit2 | as shipped with libgit2 v1.9.7 | LGPL-2.1-or-later | [`packaging/licenses/libgit2.txt`](packaging/licenses/libgit2.txt) |
| llhttp, part of libgit2 | as shipped with libgit2 v1.9.7 | MIT | [`packaging/licenses/libgit2.txt`](packaging/licenses/libgit2.txt) |
| SHA-1 collision detection, part of libgit2 | as shipped with libgit2 v1.9.7 | MIT | [`packaging/licenses/libgit2.txt`](packaging/licenses/libgit2.txt) |
| SHA-256 from RFC 6234, part of libgit2 | as shipped with libgit2 v1.9.7 | BSD-3-Clause | [`packaging/licenses/libgit2.txt`](packaging/licenses/libgit2.txt) |
| wildmatch, part of libgit2 | as shipped with libgit2 v1.9.7 | BSD | [`packaging/licenses/libgit2.txt`](packaging/licenses/libgit2.txt) |
| xoroshiro256**, part of libgit2 | as shipped with libgit2 v1.9.7 | Public domain | [`packaging/licenses/libgit2.txt`](packaging/licenses/libgit2.txt) |
| `basename_r` from the Android C library, part of libgit2 | as shipped with libgit2 v1.9.7 | BSD-2-Clause | [`packaging/licenses/libgit2.txt`](packaging/licenses/libgit2.txt) |
| khash, part of libgit2 | as shipped with libgit2 v1.9.7 | MIT | [`packaging/licenses/libgit2-notices.txt`](packaging/licenses/libgit2-notices.txt) |
| UTF-8 decoding from utf8proc, part of libgit2 | as shipped with libgit2 v1.9.7 | MIT | [`packaging/licenses/libgit2-notices.txt`](packaging/licenses/libgit2-notices.txt) |
| `bsearch` from BSD, part of libgit2 | as shipped with libgit2 v1.9.7 | BSD-3-Clause | [`packaging/licenses/libgit2-notices.txt`](packaging/licenses/libgit2-notices.txt) |
| MurmurHash3, part of libgit2 | as shipped with libgit2 v1.9.7 | Public domain | [`packaging/licenses/libgit2-notices.txt`](packaging/licenses/libgit2-notices.txt) |
| [github-slugger](https://github.com/Flet/github-slugger) | v2.0.0 (`3461c4350868329c8530904d170358bca1d31448`) | ISC | [`packaging/licenses/github-slugger.txt`](packaging/licenses/github-slugger.txt) |
| [SwiftMath](https://github.com/mgriebling/SwiftMath) | 1.8.0 (`cd11ac420d1f064cea4b76378c82a9733d830da0`) | MIT | [`packaging/licenses/swiftmath.txt`](packaging/licenses/swiftmath.txt) |
| iosMath, from which SwiftMath is translated | as shipped with SwiftMath 1.8.0 | MIT | [`packaging/licenses/iosmath.txt`](packaging/licenses/iosmath.txt) |
| [Latin Modern Math](https://www.gust.org.pl/projects/e-foundry/lm-math) | 1.959, as shipped with SwiftMath 1.8.0 | GUST Font License | [`packaging/licenses/latin-modern-math.txt`](packaging/licenses/latin-modern-math.txt) |
| [Libertinus Math](https://github.com/alerque/libertinus) | 7.051, as shipped with SwiftMath 1.8.0 | SIL Open Font License 1.1 | [`packaging/licenses/libertinus-math.txt`](packaging/licenses/libertinus-math.txt) |
| [Fira Math](https://github.com/firamath/firamath) | 0.3.4, as shipped with SwiftMath 1.8.0 | SIL Open Font License 1.1 | [`packaging/licenses/fira-math.txt`](packaging/licenses/fira-math.txt) |
| [MermaidKit](https://github.com/2389-research/MermaidKit) | v2.9.1 (`64c19fbddf5604122b01563b3ab727dbadf0ee95`) | MIT | [`packaging/licenses/mermaidkit.txt`](packaging/licenses/mermaidkit.txt) |
| [IBM Plex Mono](https://github.com/IBM/plex) | 2.5.0 | SIL Open Font License 1.1 | [`packaging/licenses/ibm-plex.txt`](packaging/licenses/ibm-plex.txt) |
| [IBM Plex Sans](https://github.com/IBM/plex) | 1.3.6 | SIL Open Font License 1.1 | [`packaging/licenses/ibm-plex.txt`](packaging/licenses/ibm-plex.txt) |
| [Source Serif 4](https://github.com/adobe-fonts/source-serif) | 4.005 | SIL Open Font License 1.1 | [`packaging/licenses/source-serif-4.txt`](packaging/licenses/source-serif-4.txt) |
| [iA Writer Duo](https://github.com/iaolo/iA-Fonts) | `c6588670c71e9ac628acc27b72cde4bf12726b7f` | SIL Open Font License 1.1 | [`packaging/licenses/writer-duo.txt`](packaging/licenses/writer-duo.txt) |

The tree-sitter runtime is the git submodule `Sources/CTreeSitter/tree-sitter`, pinned to its release tag; the app compiles the release's `lib/src/lib.c`, which includes the rest of the runtime, unmodified. `packaging/licenses/tree-sitter.txt` is the release's `LICENSE` and `packaging/licenses/icu.txt` the `lib/src/unicode/LICENSE` of the Unicode tables it holds. tree-sitter-markdown is a Swift package dependency pinned to its release in `Package.swift` and `Package.resolved`; the app links its TreeSitterMarkdown library, which holds the block and inline grammars.

libgit2 is the git submodule `Sources/CLibgit2/libgit2`, pinned to its release tag and compiled unmodified, without TLS or SSH support; `Sources/CLibgit2/features` holds the build configuration and `Sources/CLibgit2/include` the module map. `packaging/licenses/libgit2.txt` is the `COPYING` file of the release: it carries the GPL-2.0, the linking exception, the LGPL-2.1 and the licences of the parts that point to it, along with those of parts this build does not compile. `packaging/licenses/libgit2-notices.txt` collects the notices that appear only in source file headers. xdiff is linked statically under the LGPL-2.1; the complete source of the app is in this repository, so anyone can rebuild it and relink it with a modified xdiff.

SwiftMath is the git submodule `Sources/SwiftMath/SwiftMath`, pinned to its release tag; the app compiles the release's `MathBundle` and `MathRender` sources unmodified, together with our own code in `Sources/SwiftMath/Additions`, and bundles three of the release's math fonts with their math tables, from its `mathFonts.bundle`. `packaging/licenses/swiftmath.txt` is the release's `LICENSE` and `packaging/licenses/iosmath.txt` the `LICENSE` in its `mathFonts.bundle`.

MermaidKit is a Swift package dependency pinned to its release in `Package.swift` and `Package.resolved`; SwiftPM fetches it at build time. The app links its MermaidLayout and MermaidRender libraries.

The heading anchor table in `Sources/AnclaCore/Document/SlugRemovedScalars.swift` is derived from the `regex.js` of github-slugger; `scripts/generate-slug-table.mjs` regenerates it.

The fonts ship unmodified in `packaging/fonts`. `scripts/fetch-fonts.sh` replaces them from the pinned releases and checks the SHA-256 of each download.

The app bundle carries these licence texts, with the licence of ancla, in `Ancla.app/Contents/Resources/licenses`.
