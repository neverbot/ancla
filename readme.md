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

Ancla is a macOS app for writing notes as plain markdown files in a folder. A note opens on a plain page, and its markdown takes its look as you type. When the folder is a git repository with a remote, saving records the changes and sends them to the remote.

## Install

Download `Ancla-<version>.dmg` from the [releases page](https://github.com/neverbot/ancla/releases), open it and drag Ancla to Applications. `SHA256SUMS` in the same release holds the checksums of its files; `shasum -a 256 -c SHA256SUMS --ignore-missing` checks a download in the same folder.

Ancla is signed ad hoc, so macOS quarantines it and blocks the first launch with a message about not being able to verify the developer. Clear the quarantine:

```sh
xattr -dr com.apple.quarantine /Applications/Ancla.app
```

Or open **System Settings ▸ Privacy & Security** and press **Open Anyway**.

A build you make yourself is never quarantined.

### The terminal command

The app carries a command, `ancla`, that opens a folder in Ancla from Terminal. Link it into the `PATH` once:

```sh
sudo mkdir -p /usr/local/bin && sudo ln -sf "/Applications/Ancla.app/Contents/SharedSupport/bin/ancla" /usr/local/bin/ancla
```

Settings ▸ General shows the same line for where the app is, with a Copy button. A new Terminal window picks up the command. Then `ancla <folder>` opens that folder, and `ancla` alone opens the current one. Ancla starts when it is not running, and a folder already open comes to the front. `ancla --version` prints the app's version. Exit codes: 0 ok, 1 failed, 2 usage.

## The app

- **A folder of notes.** File ▸ Open Folder… picks the folder, and the app opens it again at the next launch. A folder dropped on the app's icon, or given to the `ancla` command in Terminal, opens too. Notes are the `.md` and `.markdown` files inside it, in any subfolder.
- **Markdown styled as you type.** Headings, emphasis, links, quotes, lists, tasks, code blocks, tables, rules and math take their look on the page. The page shows the styled text without its markup; the markup appears, dimmed, on the lines being edited. A note opens fully styled, with the caret at the start of its body, after any front matter. A table, code block, formula block, diagram or image being edited shows as markdown inside a dashed frame. Clicking a task box ticks it. Local images show inline.
- **Math.** `$…$` draws a formula inside the line, and `$$…$$` on lines of its own or a `math` code block draws it centred on the page. A formula wider than the page is drawn smaller to fit. TeX the app cannot typeset shows as written.
- **Diagrams.** A `mermaid` code block draws its diagram centred on the page, in the theme's colours and code font. A diagram wider than the page is drawn smaller to fit; a block the app cannot draw shows as written, with the reason under it.
- **Local links are navigation.** A link to another note, to a folder (its `readme.md`) or to a heading (`note.md#heading`, `#heading`) opens it in the app, with back and forward. Hovering a link explains where it goes, and why when it is broken. Resting the pointer on a link to a note shows the start of that note, or of the linked heading's section, in a small preview; a click on the preview follows the link. ⌘-click opens the note in a new window. Web links open in the browser.
- **Note list and backlinks.** The note list shows the folder's notes as a tree. Backlinks shows the notes that link to the open one, with the lines around each link. Each panel floats over the page or stays pinned beside it, and a pinned panel takes the width its edge is dragged to. Hovering a name cut short in the list, or a backlink's note, shows its full path.
- **Working with files from the note list.** A secondary click on a note opens a menu with Open in New Window, Show in Finder, Rename…, Move to…, Duplicate, New Note, New Folder, Copy Markdown Link, Copy Path and Move to Trash. A folder's menu has New Note, New Folder, Rename…, Move to…, Show in Finder, Copy Path and Move to Trash.
  - Names are edited in place in the list: Return keeps the new name and Escape cancels. A note keeps its extension. A new note opens with its name ready to edit, and a new folder shows in the list even while it is empty.
  - Renaming a note or a folder that other notes link to asks whether to update their links. Only the link destinations change, each in its own style (`./`, `../`, percent-encoding, `#heading`); wiki links and HTML stay as written. A window showing the renamed note follows it. A note and the folder named after it beside it (`posts/hello.md` and `posts/hello/`) get their new names together, whichever of them is renamed, and the links between them always follow; when either new name is taken, nothing is renamed. ⌘Z gives back every name and link a rename changed. New Note and New Folder pick a name that no note or folder beside them shares, so a new item never pairs with another.
  - A note or folder dragged onto a folder in the list moves into it; dragged onto the list below the rows, it moves to the top of the folder. The folder it would land in is outlined, and a closed folder opens when the drag rests on it. Move to… lists the folders it can go to, with a field that filters them by name.
  - Moving a note or folder that other notes link to asks whether to update their links. The relative links inside what moves are always written from its new place, so they keep reaching the same notes and images. A note and the folder named after it beside it (`posts/hello.md` and `posts/hello/`) always move together, whichever of them is moved and whatever the folder holds; when the destination already has an item with either name, nothing moves. A window showing a moved note follows it, and ⌘Z puts everything back.
  - Duplicate names the copy `name copy.md`, then `name copy 2.md`, in the system language.
  - Copy Markdown Link copies `[First heading](relative/path.md)`, relative to the note in the window.
  - Move to Trash asks first and says how many notes link to the item. A window showing a note that goes to the Trash shows the next note in the list.
  - Each change is an ordinary change to the folder: the indicator shows it as unsaved, and saving records it.
- **Adding images.** An image dropped on the page, from the Finder or a browser, or pasted with ⌘V, is copied into the folder and a link to it, `![name](path)`, takes its place on a line of its own. Several images get one line each. One ⌘Z removes the links and the copied files.
  - Settings ▸ Editor sets where images go: in a folder named after the note (the default: `posts/hello.md` puts them in `posts/hello/`), next to the note, in a subfolder next to the note (`assets` unless set), or in one folder for the whole repository (`images` unless set).
  - A dropped file keeps its name; a pasted image is named `image-YYYYMMDD-HHMMSS.png`. A name in use gets ` 2`, ` 3`. Existing files are never replaced. The bytes are copied as they are; only bitmap data on the pasteboard is saved as PNG.
  - A file already inside the folder is linked where it is.
  - A link to an image on the web adds nothing: the app never downloads. A notice asks for the image itself.
  - The new files are ordinary changes to the folder: the indicator shows them as unsaved, and saving records them.
- **Quick open.** Finds a note by typing a few letters of its name or path.
- **Search in notes.** ⇧⌘F turns the note list into a search of every note's text. Matches ignore case and accents: `cancion` finds `canción` and `CANCIÓN`. The text is found as typed, and words separated by spaces match across any run of spaces or tabs. Results come grouped by note, in path order, each line with the match marked. ↑ and ↓ choose a match, Return or a click opens the note with the match selected, ⌘-click opens it in a new window. A note with unsaved edits is searched as it stands in its window. Escape, or the button in the field, brings back the note list. A search shows at most 2,000 matches.
- **Tags.** A note's tags come from the `tags` (or `tag`) key of its front matter: a list such as `tags: [garden, seeds]`, one `- garden` line per tag, or `tags: garden, seeds`. Tags that differ only in letter case are one tag. ⌘3, or the # button in the note list's header, lists every tag with its number of notes. A click on a tag lists its notes, a click on a note opens it, ⌘-click opens it in a new window. Escape, or a click on the tag's name, goes back to the tags, and ⌘1 brings back the note list.
- **Themes.** Typewriter, Paper, Book and Sans, each with a day and a night look, following the system appearance or set by hand. Text size goes from 80 % to 200 %.
- **Saved as typed.** ⌘S writes the note; closing a window or quitting saves it too. In a git repository, saving also records the changes and sends them to the remote (see [Saving and syncing](#saving-and-syncing)). A note opened and saved without edits keeps every byte: line endings, trailing newline, front matter. A typed or pasted newline uses the note's own line ending.
- **Changes from outside.** A note changed on disk by another program reloads by itself. When the window has edits of its own, a notice offers to keep them or to use the file on disk. A note that is not in UTF-8 opens read-only, with a button to convert it to UTF-8.
- **English and Spanish**, following the system language.
- **Sandboxed.** The app runs in the App Sandbox and reads and writes only the folder it is given. Its network connections go to the folder's git remote and, for signing in, to GitHub.

### Keyboard

| Keys | Action |
|---|---|
| ⌘N | New note in the folder of the note shown |
| ⌘O | Open a folder |
| ⌘P | Quick open |
| ⇧⌘F | Search in notes |
| ⌘S | Save: write the notes, record the changes, send them to the remote |
| ⌃⌘S | Sync now |
| ⌘W | Close the note (it is saved) |
| ⌘1 | Note list |
| ⌘2 | Backlinks |
| ⌘3 | Tags |
| ⌘[ / ⌘] | Back / forward |
| ⌘-click on a link | Open the linked note in a new window |
| ⌘+ / ⌘− / ⌘0 | Bigger, smaller, actual size |
| ⌘F, ⌘G, ⇧⌘G, ⌘E | Find, find next, find previous, use selection for find |
| ⌘, | Settings |
| ⌃⌘F | Full screen |

The Format menu writes markdown around the selection, or around the word at the caret, and on every selected line. Inline styles, links, lists and quotes come off when given again. One ⌘Z undoes each command.

| Keys | Format |
|---|---|
| ⌘B | Bold, `**text**` |
| ⌘I | Italic, `*text*` |
| ⇧⌘X | Strikethrough, `~~text~~` |
| ⇧⌘C | Inline code, `` `text` `` |
| ⌘K | Link, `[text]()`, with the caret in the parentheses; inside a link, keeps only its text |
| ⌥⌘1 to ⌥⌘6 | Heading 1 to 6 |
| ⌥⌘0 | Paragraph |
| ⇧⌘7 | Numbered list |
| ⇧⌘8 | Bulleted list |
| ⌘↩ | Task: makes the line a task, or checks and unchecks it |
| ⇧⌘9 | Quote |
| ⌥⌘C | Code block |
| Tab / ⇧Tab in a list | Indent / outdent the item |
| ⌥⌘↑ / ⌥⌘↓ | Move the line up / down |

Every command is in a menu, so its shortcut can be changed in System Settings › Keyboard › Keyboard Shortcuts › App Shortcuts.

## Saving and syncing

A folder that is a git repository with an HTTPS remote stays in step with that remote. Saving writes the notes, records every change in the folder as a commit and sends it to the remote. A folder without a remote records commits only. A folder that is not a repository keeps plain files. The indicator offers **Start a History…** for a folder that is not a repository and **Connect a Remote…** for a repository without a remote. A new history starts on `master`, or on the branch set in Settings ▸ Git.

### The indicator

The indicator sits at the bottom right of the page.

| Shows | Meaning |
|---|---|
| Hollow dot | Everything is saved and synced. |
| Filled dot | Something is not saved yet: edits in this note or a change anywhere in the folder. |
| `↑2` | Two saved changes have not reached the remote. |
| `↓3` | The remote has three changes this folder does not have yet. |
| Dot fading in and out | Syncing. |
| `Not synced` | The last sync failed. |
| Amber dot, `Conflict` | Both sides changed the same lines. |

A click on the indicator names the state in a short title, explains it where needed, lists the changes and offers the actions that apply on one row, the main one in blue: Save, Sync Now, Sign In with GitHub…, Use a Token…, Undo the Merge and others.

### Saving

- **⌘S** writes every edited note, commits every change in the folder and pushes. A commit holds every new, changed, renamed or removed file, except ignored files and `.DS_Store`.
- **File ▸ Sync Now (⌃⌘S)** brings in the remote's changes and sends the saved ones, with no new commit.
- **Commit messages** name the change: `Update alpha.md`, `Add beta.md`, `Rename alpha.md to gamma.md`, `Update 3 notes`.
- **Name and email** come from the repository's own git settings, otherwise from Settings ▸ Git. The first save asks for them when neither has one.
- **Automatic saving** is on by default. It writes the notes as typing stops. In a git repository it also commits and pushes after a pause in typing (5, 10, 20 or 30 minutes, set in Settings ▸ Saving; 10 by default), when another note opens, when a window closes, on quit, and at least every 30 minutes while typing goes on. On quit, the app commits and waits up to 5 seconds for the push; changes that did not reach the remote show as `↑` at the next launch.

### Bringing in changes

The app pulls when a folder opens, every 5 minutes while it is active, when it becomes active after a minute away, and before every push. A pull waits while a note has edits that are not written yet. Changes that touch different lines merge on their own, and open notes reload with the result.

### Conflicts

When both sides change the same lines, the indicator shows `Conflict` and each affected note holds both versions between conflict markers: `<<<<<<< mine`, then `>>>>>>>` followed by the remote's name.

- A notice bar on the note offers **Keep Mine** and **Keep Theirs**. Editing the note by hand and saving it works too.
- A saved note with no markers left counts as resolved. Once every conflict is resolved, the app commits the merge and pushes it.
- Other files in conflict are resolved from the indicator's list with Keep Mine or Keep Theirs.
- **Undo the Merge** returns the folder to its state before the pull, local commits included, while nothing was edited since.
- Saving a note that still has conflict markers asks first: **Save Anyway** commits it as it is. Automatic saving leaves notes with conflict markers uncommitted.

### Remotes and sign-in

- **HTTPS remotes** sync. With a remote that uses SSH, the git protocol or plain HTTP, saving commits locally and the indicator explains why the folder does not sync. For an SSH remote on GitHub, **Use the HTTPS Address** changes the folder's remote address after asking.
- **A personal access token**, from Use a Token… in the indicator or in Settings ▸ Git, works with GitHub and any other host. It needs read and write access to the repository's contents.
- **Sign In with GitHub…** appears in builds set up with a GitHub App. The app shows a code to enter on GitHub; the access covers the contents of the repositories the user allows, and the app renews it on its own.
- **Credentials live in this Mac's Keychain**, kept on this device only. The app is signed ad hoc, so after each update macOS asks once before the app reads them; Always Allow answers it.
- Repositories open with their hooks turned off.

## Requirements

- macOS 14 or later, on Apple silicon.
- To build: Apple Command Line Tools with Swift 6 (`xcode-select --install`).

## Build

libgit2, the tree-sitter runtime and SwiftMath are git submodules, so a clone needs `--recursive`; SwiftPM fetches the other dependencies on the first build.

```sh
git clone --recursive https://github.com/neverbot/ancla.git   # or `git submodule update --init` in a clone
scripts/make-app.sh                               # dist/Ancla.app, signed ad hoc
scripts/run.sh                                    # debug build of the app, bundled and launched
scripts/run.sh --release                          # the release app, launched
scripts/build.sh                                  # debug build
scripts/test.sh                                   # tests
scripts/build.sh -c release --product ancla-cli   # the command, in .build/out/Products/Release
```

`scripts/make-app.sh --output <directory>` writes the app elsewhere. Drag `Ancla.app` to `/Applications` to install it.

### Documentation site and releases

```sh
scripts/make-shots.sh                             # the documentation screenshots, from the app in snapshot mode
scripts/make-site.sh                              # the documentation site, from site/ into docs/
scripts/make-site.sh --clean                      # removes the generated files from docs/
scripts/make-release.sh 0.1.0 --dry-run           # a release build in dist/, nothing committed
scripts/make-release.sh 0.1.0                     # the release, and a commit of the site in docs/
git push origin master
scripts/make-release.sh 0.1.0 --draft             # the draft release on GitHub, from the files in dist/
```

The site is built by `ancla-docs` from the markdown pages in `site/content`, with `site/template.html` and `site/static`. Pages show screenshots with `![alt](shots/<name>.png)`; a `<name>-night.png` beside it is shown in dark mode. `make-site.sh` runs `make-shots.sh` when the screenshots are missing, and `make-release.sh` always makes them again. Each page's front matter gives its `title`, its `section` (Start, Guide or Reference) and its `order` in the section. The site's version comes from `packaging/Info.plist`. GitHub Pages serves `docs/` on `master`. The generator lists the files it writes in `docs/.site-files`, removes only those on the next build, and stops when `docs/` holds any other file that git does not ignore.

`scripts/make-release.sh <version>` takes the version in `packaging/Info.plist` and a clean tree on `master`. It runs the tests, builds `dist/Ancla.app`, packages `dist/Ancla-<version>.dmg` with `dist/SHA256SUMS` and `dist/release-notes.md`, and commits the site. Once `master` is pushed, `--draft` builds nothing: it checks `dist/SHA256SUMS` and files the draft release with `gh` from the files in `dist/`. Delete `dist/` afterwards.

## The `ancla-cli` command

`ancla-cli` reads a folder of markdown notes. It is meant for scripts and automation: `--json` prints one JSON document on stdout, errors included.

| Command | Output |
|---|---|
| `ancla-cli scan <folder>` | Notes, links and broken links of the folder, and files that could not be read |
| `ancla-cli parse <file>` | Headings with their anchors, links, tasks and code blocks of one note |
| `ancla-cli parse <file> --tree` | The note's syntax tree |

Exit codes: 0 ok, 1 failed, 2 usage.

A link is broken when its target is missing, sits outside the folder, matches a file only by ignoring case, names several notes, or points at a heading the target does not have. Heading anchors follow GitHub's rules. Files and folders whose names start with `.`, symbolic links and files larger than 8 MiB are skipped.

## Licence

[MIT](license.md). Third-party components: [third-party-licenses.md](third-party-licenses.md). The app carries the licence texts in `Ancla.app/Contents/Resources/licenses`.
