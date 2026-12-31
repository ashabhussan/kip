# Contributing

Bug reports and pull requests are welcome. For a bigger change, please open an issue first.

Found a security problem? Use **Report a vulnerability** on the Security tab, not a public issue.

## Build and test

You need Swift 6, from Xcode or `xcode-select --install`.

```sh
./scripts/build.sh    # build dist/Kip.app
./scripts/test.sh     # run the tests
open dist/Kip.app
```

Try it with sample data, without touching your settings:

```sh
dist/Kip.app/Contents/MacOS/Kip --demo
```

| Folder | What is in it |
|---|---|
| `Sources/KipCore` | Reads and changes things: GitHub, Plane, servers |
| `Sources/Kip` | The interface |

Keep each commit to one change, and add a test where you can.

## Release

1. Add the new version to `CHANGELOG.md` and merge it to `main`.
2. Tag that commit and push the tag:

```sh
git tag v0.2.0
git push origin v0.2.0
```

GitHub then tests, builds, signs a build record and publishes it. A tag such as `v0.2.0-beta.1` makes a pre-release.
