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

## After an update

Install a new version the same way: drag it to Applications and replace the old one. macOS asks again before the first launch.

Ancla keeps your sign-in in this Mac's Keychain. Each new version has a new ad hoc signature, so the first time it syncs, macOS asks whether Ancla may read the saved sign-in. Choose **Always Allow**; macOS asks again only after the next update.
