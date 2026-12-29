---
title: Saving and syncing
section: Guide
order: 3
---

A folder that is a git repository with an HTTPS remote stays in step with that remote. Saving writes the notes, records every change in the folder as a commit and sends it to the remote. A folder without a remote records commits only. A plain folder keeps plain files.

## The indicator

The indicator sits at the bottom right of the page.

| Shows | Meaning |
|---|---|
| Hollow dot | Everything is saved and synced. |
| Filled dot | Something is not saved yet: edits in this note or a change anywhere in the folder. |
| `↑2` | Two saved changes have not reached the remote. |
| `↓3` | The remote has three changes this folder does not have yet. |
| Dot fading in and out | Syncing. |
| `Not synced` | The last sync failed. |
| Amber dot, `Conflict` | Both sides changed the same lines. See [Conflicts](conflicts.md). |

A click on the indicator names the state in a short title, explains it where needed, lists the changes and offers the actions that apply on one row, the main one in blue: Save, Sync Now, Sign In with GitHub…, Use a Token…, Undo the Merge and others.

![The indicator's popover: 3 changes not saved, each named, when the folder last synced, and Sync Now and Save buttons](shots/saving-popover.png)

## Saving

- **⌘S** writes every edited note, commits every change in the folder and pushes. A commit holds every new, changed, renamed or removed file, except ignored files and `.DS_Store`.
- **File › Sync Now** (⌃⌘S) brings in the remote's changes and sends the saved ones, with no new commit.
- **Commit messages** name the change: `Update alpha.md`, `Add beta.md`, `Rename alpha.md to gamma.md`, `Update 3 notes`.
- **Name and email** come from the repository's own git settings, otherwise from **Settings › Git**. The first save asks for them when neither has one.

## Automatic saving

Automatic saving is on by default, in **Settings › Saving**. It writes the notes as typing stops. In a git repository it also commits and pushes:

- after a pause in typing: 5, 10, 20 or 30 minutes, 10 by default;
- when another note opens and when a window closes;
- on quit;
- at least every 30 minutes while typing goes on.

On quit, the app commits and waits up to 5 seconds for the push. Changes that did not reach the remote show as `↑` at the next launch.

## Bringing in changes

The app pulls when a folder opens, every 5 minutes while it is active, when it becomes active after a minute away, and before every push. A pull waits while a note has edits that are not written yet. Changes that touch different lines merge on their own, and open notes reload with the result.

## What the app leaves to you

Some remote changes stop the sync with a notice, and the folder stays as it is until you act:

- symbolic links in the remote's changes;
- files or folders renamed by letter case only;
- a file on one side where the other has a folder of the same name;
- changes to a submodule;
- an operation started with other git tools and not finished.

Repositories open with their hooks turned off.
