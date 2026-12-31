---
title: Settings
section: Reference
order: 2
---

**Ancla › Settings…** (⌘,) has five panes. Every change reaches the open notes at once.

## General

**Note list** › **Show all files**, off by default, lists every folder and file in the note list. Files that are not notes show dimmed, as folders do, with their whole names. A click on such a file selects it, and ↑ and ↓ move the selection through the list. A double click or Return opens the file in its default app; a file that could run code shows in Finder instead. Escape gives the keyboard back to the note.

**Terminal command** shows the line that links the `ancla` command into Terminal, written for where this copy of Ancla is, and a **Copy** button. See [Install](install.md#the-terminal-command).

![Settings, General pane: the Show all files checkbox, then the terminal command for a copy of Ancla in Applications, and a Copy button under it](shots/settings-general.png)

## Appearance

| Setting | Choices |
|---|---|
| Theme | Typewriter (the default), Paper, Book, Sans. Each theme has its own fonts and colours. |
| Appearance | System (the default) follows the system appearance; Day and Night set it by hand. |
| Text size | 80 % to 200 %, in steps of 10 %. ⌘+, ⌘− and ⌘0 change it too. |

![Settings, Appearance pane: a sample of each theme, the appearance choice and the text size slider](shots/settings-appearance.png)

The themes:

- **Typewriter**: IBM Plex Mono, centred headings, on a near-white page.
- **Paper**: a duospaced face and larger headings on an ivory page.
- **Book**: Source Serif 4 on a warm page.
- **Sans**: IBM Plex Sans on a cool page.

## Editor

**Images** sets where dropped and pasted images go:

- In a folder named after the note (the default): `posts/hello.md` puts them in `posts/hello/`.
- Next to the note.
- In a subfolder next to the note, `assets` unless you name another.
- In one folder for the whole repository, `images` unless you name another.

The line under the choice shows where an image of `posts/hello.md` would go.

![Settings, Editor pane: the Images choice, with an example path under it](shots/settings-editor.png)

## Saving

| Setting | Effect |
|---|---|
| Save automatically | On by default. Writes notes as you stop typing. In a git repository, records the changes and sends them to the remote after the pause below, when you leave a note, and at least every 30 minutes. |
| Record history after | 5, 10 (the default), 20 or 30 minutes without typing. |

![Settings, Saving pane: Save automatically turned on, and the pause before the history is recorded](shots/settings-saving.png)

See [Saving and syncing](saving.md).

## Git

| Setting | Effect |
|---|---|
| Account | For a folder with an HTTPS remote: the account it syncs with, and **Sign In with GitHub…**, **Use a Token…**, **Sign Out** or **Remove Token**. See [Sign in to GitHub](sign-in.md). |
| Name, Email | The name and email address saved changes carry, for repositories without their own. A repository's own settings win. |
| Initial branch | The branch a new history starts on, `master` unless set. |

![Settings, Git pane: signed in to GitHub with a Sign Out button, the name and email of saved changes, and the initial branch](shots/settings-git.png)
