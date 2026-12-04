# ancla

Notes in markdown, kept as plain files in a folder.

Ancla is a macOS app for writing notes as plain markdown files in a folder. Each note opens in its own window, on a plain page.

## The app

- **A folder of notes.** File ▸ Open Folder… picks the folder, and the app opens it again at the next launch. Notes are the `.md` and `.markdown` files inside it, in any subfolder.
- **Markdown styled as you type.** Headings, emphasis, links, quotes, lists, tasks, code blocks, tables and rules take their look on the page. The markup shows on the lines being edited and fades or hides on the others. Clicking a task box ticks it. Local images show inline.
- **Local links are navigation.** A link to another note, to a folder (its `readme.md`) or to a heading (`note.md#heading`, `#heading`) opens it in the app, with back and forward. Hovering a link explains where it goes, and why when it is broken. ⌘-click opens the note in a new window. Web links open in the browser.
- **Note list and backlinks.** The note list shows the folder's notes as a tree. Backlinks shows the notes that link to the open one, with the lines around each link. Each panel floats over the page or stays pinned beside it.
- **Quick open.** Finds a note by typing a few letters of its name or path.
- **Themes.** Typewriter, Paper, Book and Sans, each with a day and a night look, following the system appearance or set by hand. Text size goes from 80 % to 200 %.
- **Saved as typed.** ⌘S writes the note; closing a window or quitting saves it too. A note opened and saved without edits keeps every byte: line endings, trailing newline, front matter. A typed or pasted newline uses the note's own line ending.
- **Changes from outside.** A note changed on disk by another program reloads by itself. When the window has edits of its own, a notice offers to keep them or to use the file on disk. A note that is not in UTF-8 opens read-only, with a button to convert it to UTF-8.
- **English and Spanish**, following the system language.
- **Sandboxed.** The app runs in the App Sandbox, reads and writes only the folder it is given, and makes no network connections.

### Keyboard

| Keys | Action |
|---|---|
| ⌘O | Open a folder |
| ⌘P | Quick open |
| ⌘S | Save the note |
| ⌘W | Close the note (it is saved) |
| ⌘1 | Note list |
| ⌘2 | Backlinks |
| ⌘[ / ⌘] | Back / forward |
| ⌘-click on a link | Open the linked note in a new window |
| ⌘+ / ⌘− / ⌘0 | Bigger, smaller, actual size |
| ⌘F, ⌘G, ⇧⌘G, ⌘E | Find, find next, find previous, use selection for find |
| ⌘, | Settings |
| ⌃⌘F | Full screen |

## Requirements

- macOS 14 or later, on Apple silicon.
- To build: Apple Command Line Tools with Swift 6 (`xcode-select --install`).

## Build

```sh
scripts/make-app.sh                               # dist/Ancla.app, signed ad hoc
scripts/run.sh                                    # debug build of the app, launched from the terminal
scripts/run.sh --bundle                           # the bundled app, sandboxed and localised
scripts/build.sh                                  # debug build
scripts/test.sh                                   # tests
scripts/build.sh -c release --product ancla-cli   # the command, in .build/release
```

`scripts/make-app.sh --output <directory>` writes the app elsewhere. Drag `Ancla.app` to `/Applications` to install it.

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
