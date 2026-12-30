---
title: Open a notes folder
section: Start
order: 2
---

Ancla works on one folder of notes at a time. The first launch shows a page with an **Open** button; afterwards, **File › Open Folder…** (⌘O) picks another folder. The app opens the same folder again at the next launch.

![The first launch: a plain page that says to open a folder of notes, with an Open Folder button](shots/open-a-folder-welcome.png)

A folder also opens from outside the app:

- **From Terminal**, with `ancla <folder>`, or `ancla` for the current folder. See [The terminal command](install.md#the-terminal-command).
- **From the Finder**, by dropping a folder on Ancla's icon in the Dock or in Applications.

Opening another folder saves and closes the notes of the one open before. A folder that is already open comes to the front.

## What counts as a note

Every `.md` and `.markdown` file in the folder is a note, in any subfolder. Files and folders whose names start with a dot are left out, and so are symbolic links. Other files, such as images, stay where they are and show when a note links to them. The note list lists only notes, the folders that hold them and empty folders, unless **Show all files** is on in [Settings](settings.md#general).

![The note list pinned at the left of a note: two open folders with their notes, then the notes at the top of the folder](shots/open-a-folder-list.png)

## The first note

The window shows the note you had open last. In a folder opened for the first time, it shows the `readme.md` at the top of the folder, or else the first note in path order.

## The folder and git

The app works with any folder, and adds more when the folder is a git repository:

| The folder is | Saving |
|---|---|
| A plain folder | Writes the notes as files. |
| A git repository without a remote | Writes the notes and records the changes as commits. |
| A git repository with an HTTPS remote | Writes, commits and sends the changes to the remote, and brings in the remote's changes. |

The indicator at the bottom right of the page offers the next step:

- **Start a History…** makes a plain folder a git repository. The files stay as they are. A new history starts on `master`, or on the branch set in **Settings › Git**.
- **Connect a Remote…** adds a remote to a repository. Paste the HTTPS address of a repository that already exists, for example an empty one created on GitHub.

![The indicator's popover in a plain folder: the folder is not a git repository, and a Start a History button](shots/open-a-folder-start-history.png)

To work on a repository that already lives on GitHub, clone it with your usual git tools and open the clone.

## Access to the folder

Ancla runs in the App Sandbox. It reads and writes only the folder you open, and connects only to that folder's git remote and, for signing in, to GitHub.
