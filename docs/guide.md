# Kip guide

Click a row to open it. Point at it to see its buttons.

- [Pull requests](#pull-requests)
- [Plane tickets](#plane-tickets)
- [Dev servers](#dev-servers)
- [When Kip checks](#when-kip-checks)
- [Hiding things](#hiding-things)
- [Choosing a browser](#choosing-a-browser)
- [Updating and uninstalling](#updating-and-uninstalling)
- [Checking your download](#checking-your-download)
- [Problems](#problems)

## Pull requests

Kip lists reviews requested from you, and your own pull requests that:

- have failing checks
- have requested changes
- are approved but have conflicts
- are ready to merge

Drafts are hidden. Your own drop off after 30 quiet days.

**Approve** asks for a second click and shows the commit you are approving. If the author pushes after you open the pull request from Kip, open it again before you approve.

## Plane tickets

1. In Plane, go to **Profile settings > Personal Access Tokens** and create a token.
2. In Kip, press **Connect** and enter your workspace and the token.

Only Plane Cloud is supported.

## Dev servers

Kip finds Node, Bun, Python, Ruby and similar servers in your home folder, plus databases and Docker containers. A container that keeps restarting is shown in red.

**Save** a server to start it again later. You can also add one yourself with the **+** button. Commands run in your login shell.

**Stop all** stops only the servers you can see, and asks for a second click.

**A server is missing?** Compiled programs, such as Go or Rust servers, and projects in hidden folders show up only after you add them.

**A saved server shows as stopped?** Its port and folder must match what is running. A container also matches if its Compose file is in a folder above, or if Kip started it.

## When Kip checks

- **When you open it,** unless it checked within the last minute. While it stays open, it checks every 3 minutes.
- **When you press the sync button** or ⌘R.
- **In the background,** every 3 minutes, to keep the number in the menu bar fresh. Change the time in **Settings > Check every**. If GitHub does not answer, Kip tries again after a minute.

Turn off **Settings > Show number in the menu bar** and Kip checks nothing while its panel is closed.

## Hiding things

Press the crossed-out eye to ignore a row. To bring it back, use **Settings > Ignored**.

## Choosing a browser

**Settings > Links** sets the browser for GitHub and for Plane. Brave, Chrome, Edge and Vivaldi also let you pick a profile.

## Updating and uninstalling

**To update,** quit Kip, delete the old `.dmg` from Downloads, and [install it again](../README.md#install). Choose **Replace** when you drag it to Applications. Kip does not check for updates by itself.

**To uninstall,** first turn off **Settings > Open at login** and disconnect Plane. Then quit Kip and delete it.

## Checking your download

GitHub builds every release from the public code and signs a record of it. To check that your file is the one it built:

```sh
gh attestation verify ~/Downloads/Kip-0.1.0.dmg --repo ashabhussan/kip
```

If the file was changed, this fails.

## Problems

**macOS says Kip was not opened.** Click **Done**, not Move to Trash. Then go to **System Settings > Privacy & Security** and press **Open Anyway**.

**`gh attestation` is an unknown command.** Your GitHub CLI is too old. Update it, for example with `brew upgrade gh`.

**I cannot see Kip.** If your menu bar is full, macOS may hide it behind the notch. Quit another menu bar app to make room.

**macOS asks for my password after an update.** It is checking that the new version may read your Plane token. Choose **Always Allow**. Without a paid Apple developer account, macOS ties the token to one exact version.
