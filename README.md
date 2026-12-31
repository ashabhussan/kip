# Perch

A Mac menu bar app that watches your work: pull requests waiting on you, your Plane tickets, and the dev servers running on your Mac.

## Run it

    ./scripts/build.sh
    open dist/Perch.app

Look for the bird in the menu bar. It needs macOS 14 or later, Apple's command line tools, and the GitHub CLI signed in (`gh auth login`). Docker is optional.

## What it shows

- **Pull requests:** reviews requested from you, plus your own that have failing checks, requested changes, or approval to merge. Your own drop off after 30 quiet days. Drafts are hidden.
- **Plane tickets:** open tickets assigned to you in every project, in-progress ones first. Move one to another state from its Move menu.
- **Dev servers:** Node, Bun, Python, Ruby and similar processes running from a folder in your home folder, databases, and running Docker containers. Containers stuck in a restart loop are shown in red. Programs Perch cannot recognise, such as compiled Go or Rust servers, and projects in hidden folders appear once you add them as a saved server.

Click a row to open it. Point at it for its actions.

**Ignore** (the crossed-out eye) hides a pull request, ticket or server for good. Undo is in the footer, and Settings, then Ignored, brings any of them back. Stop all stops only the servers you can see: not ignored ones, and not ones your search hides.

Approve and Stop all ask for a second click. Approve covers only the commit named on the button. If the author pushes after you open a pull request from Perch, the row says so and you have to open it again first.

To start Perch with your Mac, turn on Settings, then Open at login. It opens this copy of the app, so turn it off before you move or delete the folder.

## Connecting Plane

Press Connect in the panel, then enter your workspace and a personal access token (in Plane: Profile settings, Personal Access Tokens). Perch checks the token before saving it in your Mac's keychain. After every rebuild, macOS asks for your Mac password before the new build may read the token: choose Always Allow. This is on purpose. macOS ties the token to one exact build unless the app is signed through a paid Apple developer account, and the ways around that would let other programs read the token too. To change or remove it, use Settings, then Plane. Only Plane Cloud is supported.

## Choosing a browser

Settings, then Links, sets which browser opens GitHub links and which opens Plane links. In Brave, Chrome, Edge and Vivaldi you can also pick the profile. If a chosen profile or browser is later removed, the link still opens and Perch tells you.

## Starting servers

Press Save on a running server, or Add server. Perch then lists it when it is off and can start it. A running program counts as that server only if both its port and its folder match. A container also counts if its Compose file is in a folder above, or if Perch saw your command start it. Commands run in your login shell. Point at a saved server to edit it or open its log.

## Development

    ./scripts/test.sh                                          # run the tests
    dist/Perch.app/Contents/MacOS/Perch --status               # print live data
    dist/Perch.app/Contents/MacOS/Perch --snapshot out.png     # draw the panel with sample data (add --dark)
    dist/Perch.app/Contents/MacOS/Perch --demo                 # run with sample data

`Sources/PerchCore` reads and changes things. `Sources/Perch` is the interface.
