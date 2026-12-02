# ancla

Notes in markdown, kept in a git repository.

## Requirements

- macOS 14 or later, on Apple silicon.
- To build: Apple Command Line Tools with Swift 6 (`xcode-select --install`).

## Build

```sh
scripts/build.sh                                  # debug build
scripts/test.sh                                   # tests
scripts/build.sh -c release --product ancla-cli   # the command, in .build/release
```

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

[MIT](license.md). Third-party components: [third-party-licenses.md](third-party-licenses.md).
