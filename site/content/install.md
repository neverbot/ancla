---
title: Install
section: Start
order: 1
---

Ancla runs on macOS 14 or later, on a Mac with Apple silicon.

## Download

1. Open the [releases page](https://github.com/neverbot/ancla/releases) and download `Ancla-<version>.dmg` from the latest release.
2. Open the `.dmg` and drag **Ancla** to **Applications**.
3. Eject the disk image.

Each release also carries `SHA256SUMS`, the checksums of its files. To check a download, put both files in one folder and run:

```sh
shasum -a 256 -c SHA256SUMS --ignore-missing
```

## The first launch

Ancla is signed ad hoc, so macOS blocks the first launch of a downloaded copy. To allow it:

1. Open Ancla from Applications. macOS says it cannot verify the app; choose **Done**.
2. Open **System Settings › Privacy & Security**, scroll to **Security** and choose **Open Anyway** next to the message about Ancla.
3. Confirm with your password or Touch ID. Ancla opens, and later launches open it directly.

The same result from Terminal:

```sh
xattr -dr com.apple.quarantine /Applications/Ancla.app
```

## The terminal command

Ancla carries a small command, `ancla`, that opens a folder from Terminal. Link it once:

```sh
sudo mkdir -p /usr/local/bin && sudo ln -sf "/Applications/Ancla.app/Contents/SharedSupport/bin/ancla" /usr/local/bin/ancla
```

**Settings › General** shows the same line for where your copy of Ancla is, with a **Copy** button. Settings shows the line once Ancla is moved with the Finder to the folder where you keep it, for example Applications, and opened again. Terminal asks for your password. A new Terminal window picks up the command.

![Settings, General pane: the terminal command for a copy of Ancla in Applications, and a Copy button under it](shots/settings-general.png)

| Command | Effect |
|---|---|
| `ancla` | Opens the current folder in Ancla. |
| `ancla <folder>` | Opens that folder. |
| `ancla --version` | Prints the version of the app that holds the command. |
| `ancla --help` | Prints the usage. |

Ancla starts when it is not running. A folder that is already open comes to the front. Exit codes: 0 ok, 1 failed (the folder is missing, is a file, or the app cannot be found), 2 usage. The link follows the app through updates in place; after moving Ancla, link it again.

## After an update

Install a new version the same way: drag it to Applications and replace the old one. macOS asks again before the first launch.

Ancla keeps your sign-in in this Mac's Keychain. Each new version has a new ad hoc signature, so the first time it syncs, macOS asks whether Ancla may read the saved sign-in. Choose **Always Allow**; macOS asks again only after the next update.
