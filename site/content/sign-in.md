---
title: Sign in to GitHub
section: Start
order: 3
---

A folder synced with a remote on GitHub, or on any other host, needs an account the remote accepts. Ancla asks for one the first time a sync needs it: the indicator shows the problem, and a click on it offers **Sign In with GitHub…**, or **Use a Token…** for other hosts. The same buttons are in **Settings › Git**, under Account.

![The indicator's popover: Sign in to sync, github.com needs to know who you are, a wide Sign In with GitHub button and a Use a token instead link under it](shots/sign-in-popover.png)

## A personal access token

A token works with GitHub and with any other host that serves git over HTTPS.

1. Create a token on the host. On GitHub, a fine-grained token with read and write access to the repository's **Contents** is enough.
2. Choose **Use a Token…**, or **Use a token instead** under the GitHub button, enter your user name on the host and paste the token.
3. Ancla tries the token against the remote and keeps it once the remote accepts it.

![The token sheet for git.example.com: a user name, a token shown as dots, and Cancel and Save buttons](shots/sign-in-token.png)

## Sign in with GitHub

When the app offers **Sign In with GitHub…**, it signs in without a token to copy:

1. Ancla shows a short code. **Copy Code and Open GitHub** copies it and opens GitHub in the browser.
2. Paste the code on GitHub and allow access to the repositories you choose.
3. The app finishes on its own once GitHub confirms.

![The GitHub sign-in sheet: a short code in large letters, a Copy Code and Open GitHub button, and Waiting for GitHub under it](shots/sign-in-code.png)

The access covers the contents of the repositories you allow, and the app renews it by itself. If GitHub stops showing a repository to your account, the indicator offers **Allow Access on GitHub…**.

## Where the sign-in is kept

- Tokens and sign-ins live in this Mac's Keychain, on this device only. One account per host.
- They never go into the repository, its settings or the remote address.
- **Sign Out** or **Remove Token** in **Settings › Git** deletes them.

After each update of Ancla, macOS asks once before the app reads the saved sign-in. Choose **Always Allow**.

## Remotes that sync

Ancla syncs over HTTPS. With a remote that uses SSH, the git protocol or plain HTTP, saving still records commits, and the indicator explains why the folder does not sync. For an SSH remote on GitHub, **Use the HTTPS Address** changes the folder's remote address after asking.
