---
title: Links between notes
section: Guide
order: 2
---

Links between notes are standard markdown links with a relative path, so they also work on GitHub and in any other markdown viewer.

```markdown
[Garden plan](garden/plan.md)
[Back to the index](../readme.md)
[Seeds](garden/)
[Sowing dates](garden/plan.md#sowing-dates)
[Further down](#harvest)
```

## Following a link

- A click on a link to a note opens it in the same window. **Go › Back** (⌘[) and **Go › Forward** (⌘]) move through the notes you opened.
- ⌘-click opens the note in a new window.
- A link to a folder opens its `readme.md`.
- `#heading` scrolls to the heading. Heading anchors follow GitHub's rules: lowercase, spaces as hyphens, punctuation removed.
- Web links open in the browser.
- Percent-encoded paths, such as `my%20note.md`, are decoded as GitHub decodes them.

## Hover and preview

Hovering a link explains where it goes. Resting the pointer on a link to a note shows the start of that note, or of the linked heading's section, in a small preview. A click on the preview follows the link.

![A preview under a link: the linked note's name and folder, then the start of that note](shots/links-preview.png)

## Broken links

A link that leads nowhere has a dotted underline.

![A link with a dotted underline and, under it, the label No note at this path](shots/links-broken.png)

Hovering it says why:

| Problem | What it means |
|---|---|
| No note at this path. | The target does not exist. |
| The name differs only in letter case. | The link works on this Mac and breaks on other systems. |
| This link points outside the notes folder. | The target is outside the folder. |
| Several notes have this name. | A wiki link names more than one note. |
| The note has no heading with this anchor. | The `#heading` matches no heading of the target. |
| The path has a space. | Markdown reads it as text. Put the path inside `< >`. |

Web links are never checked.

## Backlinks

**View › Backlinks** (⌘2) lists the notes that link to the open one, with the lines around each link. A click opens the note.

![The backlinks panel: three notes, each with the line around its link to the open note](shots/links-backlinks.png)

## Wiki links

`[[Name]]` links already in a note open the note with that name, and `[[Name|text]]` shows its text. The app writes standard markdown links.

## Links and moves

Renaming or moving a note asks whether to update the links that point to it. See [Moving and renaming notes](moving-notes.md).
