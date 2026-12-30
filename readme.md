<p align="center">
  <img src="docs/assets/icon.png" width="128" height="128" alt="Ancla icon: an ink anchor on a paper-coloured square">
</p>

<h1 align="center">Ancla</h1>

<p align="center">Notes in markdown, kept as plain files in a folder.</p>

<p align="center">
  <a href="https://neverbot.github.io/ancla/">Documentation</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/neverbot/ancla/releases">Download</a>
  &nbsp;·&nbsp;
  <a href="#build">Build from source</a>
</p>

<p align="center">
  <a href="https://github.com/neverbot/ancla/releases"><img src="https://img.shields.io/github/v/release/neverbot/ancla?include_prereleases&label=release&color=6f6c66" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B%20%C2%B7%20Apple%20silicon-6f6c66" alt="macOS 14 or later, Apple silicon">
  <a href="license.md"><img src="https://img.shields.io/badge/licence-MIT-6f6c66" alt="MIT licence"></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/shots/readme-window-night.png">
    <img src="docs/assets/shots/readme-window.png" width="820" alt="A note in Ancla: a centred title, a paragraph with links to other notes, and a task list on a plain page">
  </picture>
</p>

Ancla is a macOS app for writing notes as plain markdown files in a folder. When the folder is a git repository with a remote, saving records the changes and sends them to the remote. The [documentation](https://neverbot.github.io/ancla/) covers every feature.

## Features

- A folder of markdown notes, in any subfolder. [Open a folder](https://neverbot.github.io/ancla/open-a-folder.html)
- Markdown styled as you type, with markup shown on the lines being edited. [Writing](https://neverbot.github.io/ancla/writing.html)
- Local links open notes, with back, forward, backlinks and a hover preview. [Links](https://neverbot.github.io/ancla/links.html)
- Math formulas and mermaid diagrams drawn on the page. [Math](https://neverbot.github.io/ancla/math.html), [Diagrams](https://neverbot.github.io/ancla/diagrams.html)
- Quick open, full-text search and front matter tags. [Tags and search](https://neverbot.github.io/ancla/tags-and-search.html)
- Saving commits and pushes, an indicator shows the sync state, and conflicts show plainly. [Saving](https://neverbot.github.io/ancla/saving.html)
- A note opened and saved without edits keeps every byte. [Writing](https://neverbot.github.io/ancla/writing.html#saved-as-typed)
- Four themes, each with a day and a night look. [Settings](https://neverbot.github.io/ancla/settings.html)
- English and Spanish, following the system language.
- Sandboxed: the app reads and writes only the folder it is given.

## Install

Download `Ancla-<version>.dmg` from the [releases page](https://github.com/neverbot/ancla/releases), open it and drag Ancla to Applications. Ancla is signed ad hoc, so macOS blocks its first launch; clear the quarantine with:

```sh
xattr -dr com.apple.quarantine /Applications/Ancla.app
```

The `ancla` command opens a folder in Ancla from Terminal. Link it into the `PATH` once:

```sh
sudo mkdir -p /usr/local/bin && sudo ln -sf "/Applications/Ancla.app/Contents/SharedSupport/bin/ancla" /usr/local/bin/ancla
```

[Install](https://neverbot.github.io/ancla/install.html) covers checksums, Open Anyway and updates.

## Build

Requires macOS 14 or later on Apple silicon and Apple Command Line Tools with Swift 6 (`xcode-select --install`). libgit2, the tree-sitter runtime and SwiftMath are git submodules.

```sh
git clone --recursive https://github.com/neverbot/ancla.git
scripts/make-app.sh                     # dist/Ancla.app, signed ad hoc
scripts/run.sh                          # debug build, bundled and launched
scripts/test.sh                         # tests
scripts/make-shots.sh                   # documentation screenshots
scripts/make-site.sh                    # documentation site, from site/ into docs/
scripts/make-release.sh <version>       # release build in dist/, site committed
scripts/make-release.sh <version> --draft   # draft GitHub release from dist/, after pushing
```

`make-release.sh` takes the version in `packaging/Info.plist` and a clean tree on `master`; `--dry-run` builds without committing. The site is generated from the pages in `site/content` and served by GitHub Pages from `docs/` on `master`.

## `ancla-cli`

`ancla-cli` reads a folder of notes for scripts and automation; `--json` prints one JSON document on stdout.

| Command | Output |
|---|---|
| `ancla-cli scan <folder>` | Notes, links and broken links of the folder |
| `ancla-cli parse <file>` | Headings, links, tasks and code blocks of one note |
| `ancla-cli parse <file> --tree` | The note's syntax tree |

A link is broken when its target is missing, sits outside the folder, matches only by ignoring case, names several notes, or points at a missing heading.

## Licence

[MIT](license.md). Third-party components: [third-party-licenses.md](third-party-licenses.md). The app carries the licence texts in `Ancla.app/Contents/Resources/licenses`.
