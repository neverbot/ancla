---
title: Markdown support
section: Reference
order: 3
---

Ancla reads GitHub Flavored Markdown. The file always keeps the text exactly as typed; the page shows it styled.

![A note styled on the page: headings, bold and italic words, a code span, a table, a code block with its language, and a numbered list](shots/markdown-page.png)

## Blocks

| Markdown | On the page |
|---|---|
| `#` to `######` | Headings, each with GitHub's anchor; underlined headings too |
| A blank line | A new paragraph |
| `- item`, `* item`, `+ item` | Bulleted lists |
| `1. item` | Numbered lists |
| `- [ ] task`, `- [x] done` | Tasks with a box to tick |
| `> quote` | Quotes |
| ```` ``` ````, `~~~` | Code blocks, also from four-space indentation; a fence's language shows at its top right |
| `\| a \| b \|` | Tables with a grid, a header row and the alignment of `:--`, `:-:` and `--:` |
| `---`, `***`, `___` | Rules |
| `$$…$$`, ```` ```math ```` | Display math, see [Math](math.md) |
| ```` ```mermaid ```` | Diagrams, see [Diagrams](diagrams.md) |
| `---`, `+++` at the top | YAML or TOML front matter, kept as written; `tags` gives the note its tags |

## Inline

| Markdown | On the page |
|---|---|
| `*italic*`, `_italic_` | Italic |
| `**bold**`, `__bold__` | Bold |
| `~~strikethrough~~` | Strikethrough |
| `` `code` `` | Code |
| `[text](path.md)`, `[text][label]` | Links, see [Links between notes](links.md) |
| `<https://example.com>` | Links |
| `![alt](image.png)` | Images, see [Images](images.md) |
| `$…$` | Inline math |
| `[[Name]]` | Wiki links, followed by name |
| `\*` | A backslash escape |
| `&amp;`, `&#123;` | Character references |

## Shown as written

- Raw HTML shows as code.
- Images on the web show their link; the app never downloads them.
