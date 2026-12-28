---
title: Writing
section: Guide
order: 1
---

A note opens on a plain page, fully styled, with the caret at the start of its body, after any front matter. The page shows the styled text without its markup; the markup appears, dimmed, on the lines being edited.

## Styled as you type

- Headings, emphasis, strikethrough, inline code, links, lists, quotes, code blocks, tables and rules take their look on the page.
- Tasks show a box. A click on the box ticks it, writing `[x]` or `[ ]` in the file.
- A table, code block, formula block, diagram or image being edited shows as markdown inside a dashed frame. Move the caret out and it is drawn again.
- Local images show inline. See [Images](images.md).
- Formulas and diagrams are drawn on the page. See [Math](math.md) and [Diagrams](diagrams.md).

## The Format menu

The Format menu writes markdown around the selection, or around the word at the caret, and on every selected line. Inline styles, links, lists and quotes come off when given again. One ⌘Z undoes each command. The full list is in [Keyboard shortcuts](keyboard-shortcuts.md#format).

Inside a list, Tab indents the item and ⇧Tab outdents it. ⌥⌘↑ and ⌥⌘↓ move the line up and down.

## Source mode

**View › Source Mode** (⌘') shows the note as plain markdown, in the theme's code font, with line numbers and the markup in the muted colour. ⌘' again goes back to the styled page. Opening any note shows the styled page.

## Saved as typed

- ⌘S writes the note. Closing a window or quitting saves it too, and automatic saving writes the notes as typing stops.
- A note opened and saved without edits keeps every byte: line endings, trailing newline, front matter.
- A typed or pasted newline uses the note's own line ending.

## Changes from outside

A note changed on disk by another program reloads by itself. When the window has edits of its own, a notice offers **Keep My Text** or **Use the File on Disk**.

A note that is not in UTF-8 opens read-only, with **Convert to UTF-8**. The conversion is an ordinary change to the file, saved like any other.

## Windows and panels

Each note opens in its own window. ⌘N makes a new note in the folder of the note shown and starts its rename in the note list.

- **Note list** (⌘1) shows the folder's notes as a tree.
- **Backlinks** (⌘2) shows the notes that link to the open one, with the lines around each link.
- **Tags** (⌘3) lists the tags of the notes. See [Tags and search](tags-and-search.md).

Each panel floats over the page or stays pinned beside it. A pinned panel takes the width its edge is dragged to.

**View › Bigger** (⌘+), **Smaller** (⌘−) and **Actual Size** (⌘0) change the text size, from 80 % to 200 %.
