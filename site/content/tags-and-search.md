---
title: Tags and search
section: Guide
order: 8
---

## Quick open

**File › Quick Open…** (⌘P) finds a note by a few letters of its name or path. Return opens the note, ⌘Return opens it in a new window, Esc closes the finder.

## Search in notes

**Edit › Find › Search in Notes…** (⇧⌘F) turns the note list into a search of every note's text.

- Matches ignore case and accents: `cancion` finds `canción` and `CANCIÓN`.
- The text is found as typed. Words separated by spaces match across any run of spaces or tabs.
- Results come grouped by note, in path order, each line with the match marked.
- ↑ and ↓ choose a match. Return or a click opens the note with the match selected; ⌘-click opens it in a new window.
- A note with unsaved edits is searched as it stands in its window.
- Escape, or the button in the field, brings back the note list.
- A search shows at most 2,000 matches.

**Edit › Find › Find…** (⌘F) searches the open note.

## Tags

A note's tags come from the `tags` (or `tag`) key of its front matter, in any of these forms:

```yaml
---
tags: [garden, seeds]
---
```

```yaml
---
tags:
  - garden
  - seeds
---
```

```yaml
---
tags: garden, seeds
---
```

Tags that differ only in letter case are one tag.

**View › Tags** (⌘3), or the # button in the note list's header, lists every tag with its number of notes.

- A click on a tag lists its notes. A click on a note opens it; ⌘-click opens it in a new window.
- Escape, or a click on the tag's name, goes back to the tags.
- ⌘1 brings back the note list.
