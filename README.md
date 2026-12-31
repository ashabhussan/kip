<p align="center"><img src="docs/icon.png" width="128" alt="Kip icon"></p>
<h1 align="center">Kip</h1>
<p align="center">Your pull requests, Plane tickets and dev servers in the Mac menu bar.</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
    <img src="docs/panel-light.png" width="380" alt="The Kip panel with pull requests, tickets and dev servers">
  </picture>
</p>

Kip shows how many pull requests are waiting on you. Click it to see them, along with your open tickets and what is running on your Mac.

- **Pull requests:** reviews requested from you, plus your own that have failing checks, requested changes, conflicts, or are ready to merge. Approve without leaving the menu bar.
- **Plane tickets:** open tickets assigned to you in every project. Move one to another state from its Move menu.
- **Dev servers:** Node, Bun, Python, Ruby and similar servers, databases, and Docker containers. Stop them, or save one to start it again later.

Plane and Docker are optional.

## Install

You need macOS 14 or later, and the [GitHub CLI](https://cli.github.com) for pull requests.

1. Download the `.dmg` file from the [latest release](https://github.com/ashabhussan/kip/releases/latest), open it, and drag Kip to Applications.
2. Open Kip. macOS blocks it the first time, because Kip is not signed through a paid Apple developer account. Go to System Settings, then Privacy & Security, scroll down, and press **Open Anyway**. Only do this for a copy you downloaded from this page.
3. If you have not used the GitHub CLI before, run `gh auth login` in Terminal.

Look for "kip" in the menu bar. If your menu bar is full, macOS may hide it behind the notch.

**To update,** quit Kip, download the new version, and replace the one in Applications. Kip does not check for updates by itself: Settings, then Version, opens the releases page. You may need to press Open Anyway again, and if you use Plane, macOS asks for your Mac password once.

**To uninstall,** turn off Settings, then Open at login, and disconnect Plane in Settings. Then quit Kip and delete it.

## Using it

Click a row to open it. Point at it for its actions.

**Ignore** (the crossed-out eye) hides a pull request, ticket or server for good. Undo is in the footer, and Settings, then Ignored, brings any of them back.

**Approve** and **Stop all** ask for a second click. Approve covers only the commit named on the button. If the author pushes after you open a pull request from Kip, the row says so and you have to open it again first. Stop all stops only the servers you can see: not ignored ones, and not ones your search hides.

Your own pull requests drop off after 30 quiet days, and drafts are hidden.

### Plane

Press Connect, then enter your workspace and a personal access token (in Plane: Profile settings, Personal Access Tokens). Kip checks the token before saving it. Only Plane Cloud is supported.

After an update, macOS asks for your Mac password before the new version may read the token: choose Always Allow. macOS ties the token to one exact build unless the app is signed through a paid Apple developer account, and the ways around that would let other programs read the token too.

### Browsers

Settings, then Links, sets which browser opens GitHub links and which opens Plane links. In Brave, Chrome, Edge and Vivaldi you can also pick the profile. If a chosen profile or browser is later removed, the link still opens and Kip tells you.

### Servers

Press Save on a running server, or Add server. Kip then lists it when it is off and can start it. Commands run in your login shell. Point at a saved server to edit it or open its log.

A running program counts as that server only if both its port and its folder match. A container also counts if its Compose file is in a folder above, or if Kip saw your command start it. Containers stuck in a restart loop are shown in red.

Kip lists servers that run from a folder in your home folder. Programs it cannot recognise, such as compiled Go or Rust servers, and projects in hidden folders appear once you add them as a saved server.

## Privacy

Kip has no accounts, analytics or server of its own. It talks to GitHub through the GitHub CLI you signed in to, and to Plane if you connect it. Your Plane token is kept in the Mac keychain. Everything else stays in Kip's settings on your Mac.

## Build it yourself

You need Swift 6, from Xcode or Apple's command line tools (`xcode-select --install`).

    ./scripts/build.sh     # build dist/Kip.app
    ./scripts/test.sh      # run the tests
    open dist/Kip.app

The tests start and stop a small local server, and use a temporary keychain item. These help while you work:

    dist/Kip.app/Contents/MacOS/Kip --demo                 # run with sample data
    dist/Kip.app/Contents/MacOS/Kip --status               # print live data
    dist/Kip.app/Contents/MacOS/Kip --snapshot out.png     # draw the panel (add --dark)

`Sources/KipCore` reads and changes things. `Sources/Kip` is the interface.

## Contributing

Bug reports and pull requests are welcome. For a bigger change, please open an issue first. Keep each commit to one change, and add a test where you can. To report a security problem, use Report a vulnerability on the Security tab instead of a public issue.

### Making a release

1. Add a section for the new version to `CHANGELOG.md` and merge it to `main`.
2. Tag that commit and push the tag:

       git tag v0.2.0 && git push origin v0.2.0

GitHub then runs the tests, builds the app for Apple silicon and Intel, and publishes it with those notes. A tag such as `v0.2.0-beta.1` makes a pre-release.

## License

[MIT](LICENSE). Kip is an independent project, not connected to GitHub, Plane or Docker.
