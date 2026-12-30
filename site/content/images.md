---
title: Images
section: Guide
order: 5
---

Images live in the notes folder, next to the notes, and a note shows them with a standard markdown image link:

```markdown
![A row of seedlings](garden/seedlings.png)
```

An image link alone on its line shows the image on the page. Put the caret on the line to edit the link.

![A note with a picture between two paragraphs, as wide as the text](shots/images-page.png)

## Adding images

Drop an image on the page, from the Finder or a browser, or paste it with ⌘V. The app copies it into the folder and writes a link to it, `![name](path)`, on a line of its own. Several images get one line each. One ⌘Z removes the links and the copied files.

- A dropped file keeps its name. A pasted image is named `image-YYYYMMDD-HHMMSS.png`.
- A name in use gets ` 2`, ` 3`. Existing files are never replaced.
- The bytes are copied as they are; only bitmap data on the pasteboard is saved as PNG.
- A file already inside the folder is linked where it is.
- The new files are ordinary changes to the folder: the indicator shows them as unsaved, and saving records them.

## Images no longer used

Removing an image link leaves the image in the folder. After a save, the indicator's popover lists the images in the image folders of the saved notes that no note links to, with **Keep** and **Delete**. Delete removes those files and any image folder left empty; the next save records the removal. Keep leaves them, and the app does not list them again for that folder. The app never deletes an image on its own: with automatic saving, the list waits for the next click on the indicator.

## Where images go

**Settings › Editor › Images** sets the folder:

| Choice | For `posts/hello.md` |
|---|---|
| In a folder named after the note (the default) | `posts/hello/image.png` |
| Next to the note | `posts/image.png` |
| In a subfolder next to the note | `posts/assets/image.png`, or the folder you name |
| In one folder for the whole repository | `images/image.png`, or the folder you name |

![Settings, Editor pane: the Images choice, with an example path under it](shots/settings-editor.png)

## Images on the web

The app shows images from the notes folder only. It never downloads an image. When a drag or a paste carries only the address of an image, the app adds nothing and asks for the image itself: use **Copy Image** in the browser and paste it.
