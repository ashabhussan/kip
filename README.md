<div align="center">

<img src="docs/icon.png" width="112" alt="">

# Kip

**Everything waiting on you, in the Mac menu bar.**

[Download](https://github.com/ashabhussan/kip/releases/latest) · [Guide](docs/guide.md) · [Contributing](CONTRIBUTING.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
  <img src="docs/panel-light.png" width="380" alt="The Kip panel with pull requests, tickets and dev servers">
</picture>

</div>

## What you get

- **Pull requests:** reviews you owe, and your own that failed, conflict or are ready to merge
- **Plane tickets:** your open tickets, with a menu to move them
- **Dev servers:** what is running on your Mac, including Docker, with on and off switches

Plane and Docker are optional.

## Install

You need macOS 14 or later and the [GitHub CLI](https://cli.github.com). If you have not used it before, run `gh auth login` first.

Paste this in Terminal, then drag Kip to Applications:

```sh
cd ~/Downloads
gh release download -R ashabhussan/kip -p '*.dmg' &&
gh attestation verify Kip-*.dmg -R ashabhussan/kip &&
open Kip-*.dmg
```

The second command checks that GitHub built the file from this code. If it fails, do not open the file.

<details>
<summary><b>Or download it in your browser</b></summary>

<br>

macOS blocks the browser download once, because Kip is not signed with a paid Apple developer account.

1. [Download Kip](https://github.com/ashabhussan/kip/releases/latest) and drag it to Applications.
2. Open it. When macOS blocks it, click **Done**, not Move to Trash.
3. Go to **System Settings > Privacy & Security** and press **Open Anyway**.

Only do this for a copy from this page. You can also [check your download](docs/guide.md#checking-your-download).

</details>

## Privacy

No account, no analytics, no server. Kip talks only to GitHub and Plane, and keeps your Plane token in the Mac keychain.

## License

[MIT](LICENSE)
