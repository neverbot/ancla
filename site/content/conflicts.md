---
title: Conflicts
section: Guide
order: 4
---

When this Mac and the remote both change the same lines of a note, the pull cannot merge them on its own. The indicator shows an amber dot and `Conflict`, and nothing is lost: each affected note holds both versions.

![A note in conflict: a notice with Keep Mine and Keep Theirs at the top, the amber Conflict indicator at the bottom right](shots/conflicts-note.png)

## What a conflict looks like

The note holds both versions between conflict markers:

```markdown
<<<<<<< mine
The seeds go in on Monday.
=======
The seeds go in on Tuesday.
>>>>>>> origin
```

The first part is yours. The second, after `=======`, is the remote's, marked with the remote's name.

## Resolving it

- A notice bar on the note offers **Keep Mine** and **Keep Theirs**.
- Editing the note by hand works too: keep the text you want, delete the markers and save.
- A saved note with no markers left counts as resolved. Once every conflict is resolved, the app commits the merge and pushes it.
- Other files in conflict, such as images, are resolved from the indicator's list with Keep Mine or Keep Theirs.
- A note renamed on one side and changed on the other shows twice, under its old and new names. Keep the one you want and remove the other.

## Undo the Merge

**Undo the Merge**, in the indicator, returns the folder to its state before the pull, local commits included, while nothing has been edited since.

![The indicator's popover during a conflict: the note in conflict, and Save and Undo the Merge buttons](shots/conflicts-popover.png)

## Saving with markers left

Saving a note that still has conflict markers asks first: **Save Anyway** commits it as it is. Automatic saving leaves notes with conflict markers uncommitted.
