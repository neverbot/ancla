---
title: Settings
section: Reference
order: 2
---

**Ancla › Settings…** (⌘,) has five panes. Every change reaches the open notes at once.

## General

**Terminal command** shows the line that links the `ancla` command into Terminal, written for where this copy of Ancla is, and a **Copy** button. See [Install](install.md#the-terminal-command).

## Appearance

| Setting | Choices |
|---|---|
| Theme | Typewriter (the default), Paper, Book, Sans. Each theme has its own fonts and colours. |
| Appearance | System (the default) follows the system appearance; Day and Night set it by hand. |
| Text size | 80 % to 200 %, in steps of 10 %. ⌘+, ⌘− and ⌘0 change it too. |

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

## Saving

| Setting | Effect |
|---|---|
| Save automatically | On by default. Writes notes as you stop typing. In a git repository, records the changes and sends them to the remote after the pause below, when you leave a note, and at least every 30 minutes. |
| Record history after | 5, 10 (the default), 20 or 30 minutes without typing. |

See [Saving and syncing](saving.md).

## Git

| Setting | Effect |
|---|---|
| Account | For a folder with an HTTPS remote: the account it syncs with, and **Sign In with GitHub…**, **Use a Token…**, **Sign Out** or **Remove Token**. See [Sign in to GitHub](sign-in.md). |
| Name, Email | The name and email address saved changes carry, for repositories without their own. A repository's own settings win. |
| Initial branch | The branch a new history starts on, `master` unless set. |
