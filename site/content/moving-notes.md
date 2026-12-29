---
title: Moving and renaming notes
section: Guide
order: 9
---

Notes and folders are renamed, moved, duplicated and removed from the note list (⌘1). Each change is an ordinary change to the folder: the indicator shows it as unsaved, and saving records it.

## The note list menu

A secondary click on a note opens a menu with Open in New Window, Show in Finder, Rename…, Move to…, Duplicate, New Note, New Folder, Copy Markdown Link, Copy Path and Move to Trash. A folder's menu has New Note, New Folder, Rename…, Move to…, Show in Finder, Copy Path and Move to Trash.

## Renaming

Names are edited in place in the list: Return keeps the new name and Escape cancels. A note keeps its extension.

![A note's name selected for editing in the note list](shots/moving-notes-rename.png)

Renaming a note or folder that other notes link to asks whether to update their links. Only the link destinations change, each in its own style (`./`, `../`, percent-encoding, `#heading`). Wiki links and HTML stay as written.

![The question before a rename: two notes link to the note, with Update Links, Don't Update and Cancel](shots/moving-notes-update-links.png)

- A window showing the renamed note follows it.
- ⌘Z gives back every name and link a rename changed.

## Moving

- Drag a note or folder onto a folder in the list to move it there; drag it below the rows to move it to the top of the folder. The folder it would land in is outlined, and a closed folder opens when the drag rests on it.
- Moving a note or folder that other notes link to asks whether to update their links.
- The relative links inside what moves are always rewritten from its new place, so they keep reaching the same notes and images.
- A window showing a moved note follows it, and ⌘Z puts everything back.

**Move to…** lists the folders it can go to, with a field that filters them by name.

![The Move to sheet: a filter field, the folders the note can go to, and Cancel and Move buttons](shots/moving-notes-move-to.png)

## A note and its folder

A note and the folder named after it beside it, such as `posts/hello.md` and `posts/hello/`, stay together:

- They move together, whichever of them is moved and whatever the folder holds.
- They get their new names together, whichever of them is renamed, and the links between them always follow.
- When the destination already has an item with either name, nothing moves or is renamed.

New Note and New Folder pick a name that no note or folder beside them shares, so a new item never pairs with another.

## Other commands

- **Duplicate** names the copy `name copy.md`, then `name copy 2.md`, in the system language.
- **Copy Markdown Link** copies `[First heading](relative/path.md)`, relative to the note in the window.
- **Move to Trash** asks first and says how many notes link to the item. A window showing a note that goes to the Trash shows the next note in the list.
