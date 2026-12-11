<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/banner-dark.jpg">
  <img src="docs/images/banner-light.jpg" alt="Slab: run two copies of a Mac app, side by side">
</picture>

# Slab

Run two copies of a Mac app side by side, each signed in to a different account.

Slab makes a shortcut app that opens another copy of an app with its own data: its own accounts, settings, history and caches. It's built for **Claude Desktop**: keep a personal and a work account open at the same time, each with its own chats and its own Claude Code settings. Other apps built on Electron or Chromium (Slack, Discord, VS Code, Cursor, Chrome...) get the same treatment, and Firefox and most native apps are supported too.

- One click: “Make a Second Claude” sets everything up.
- Each shortcut gets the original icon with a colored label, so you can tell the copies apart in the Finder, Launchpad and Spotlight.
- Nothing of the original app is copied or modified. A shortcut holds a small launcher and its icon, and always runs the app you have installed, updates included.
- A command line interface for scripts.
- Free and open source, under the MIT license.

Requires macOS 13 or later.

## Why “Slab”?

Slab is named after [Slab the Killer](https://bang-cardgame.fandom.com/wiki/Slab_The_Killer_(character)), my favourite character from **BANG!**: dodging one of his BANG! shots takes two Missed! cards.

The icon shows two fanned cards. Slab is not affiliated with BANG!, its author or its publisher.

## Install

Build it from source with Xcode 15 or later (or the Swift 5.9+ command line tools):

```bash
git clone https://github.com/Pedrozena/slab.git
cd slab
scripts/build-app.sh
```

Then move `build/Slab.app` to your Applications folder and open it. The build is signed ad hoc for your own Mac. To share a build with others, sign it with a Developer ID and notarize it (see the top of `scripts/build-app.sh`).

## Use

1. Open Slab and click **Make a Second Claude**, or pick any other app (you can also drop an app on the window).
2. Change the name and the label if you like, then click **Create Shortcut**. The shortcut goes to `/Applications`, or to `~/Applications` when `/Applications` isn't writable.
3. Open the shortcut and sign in to the other account there.

Each shortcut keeps its data in `~/Library/Application Support/Slab/Data/<name>` (you can pick another folder). Deleting a shortcut from Slab can move its data folder to the Trash too.

### Claude Desktop

- **Sign in once in each copy.** Each copy keeps its own account, chats and settings.
- **Sign in while the original Claude and the other copies are closed.** The browser hands the sign-in link to whichever Claude macOS picks.
- **Open the original Claude first.** macOS treats a running copy as Claude itself, so while a copy is open, clicking Claude in the Dock brings the copy forward. To start the original anyway, run `open -n -a Claude` in Terminal.
- **Claude Code has separate settings per copy.** Claude Code inside a copy keeps its settings and history in the copy's data folder instead of `~/.claude`. You can turn this off per shortcut.
- **Claude in Chrome stays paired with the original Claude only.**
- **Updates:** every copy runs the installed Claude, so an update applies to all of them. Quit and reopen each copy after updating.
- All copies write their logs to the same `~/Library/Logs/Claude` folder.

## How it works

A shortcut is a small app bundle. Its executable is a launcher (`SlabLauncher`) that reads the shortcut's settings, prepares the data folder and then replaces itself with the original app's program (`execve`), so the app runs as usual in the same process.

### Keeping data apart

| Mode | For | What the launcher does |
| --- | --- | --- |
| Separate data folder | Electron apps (Claude, Slack, VS Code...) and Chromium browsers | Passes `--user-data-dir=<data>/UserData` |
| Separate Firefox profile | Firefox and other Gecko apps | Passes `--profile <data>/Profile --no-remote` |
| Separate home folder | Most other apps | Points `HOME` and `CFFIXED_USER_HOME` at a private home in `<data>/Home` |
| None | | Same data as the original app |

For Claude Desktop, the launcher also sets `CLAUDE_CONFIG_DIR` to `<data>/ClaudeCode`, so Claude Code inside the copy has its own settings and history.

The private home links every item of your real home back in, so your files, SSH keys, Docker, Kubernetes, npm and shell settings, the keychain and iCloud Drive keep working. Only the app's own files are kept apart: its hidden folders in your home, and its entries in `Library/Application Support`, `Caches`, `Preferences` and similar folders. Add names to **Keep private** (for example `.ssh, .aws`) to give the copy empty versions of them instead. The links are refreshed at every launch.

### Launch modes

- **Own Dock icon** (default for native apps): the shortcut contains links to the original app's files and runs its program from inside the shortcut, so macOS sees a separate app with its own name, icon and bundle identifier. The original app can open and quit on its own.
- **Run as the original app** (default for Electron, Chromium and Firefox apps): the launcher runs the original program from its real location. The Dock shows the copy with the original icon.
- **New instance through macOS**: asks macOS for one more instance of the app (`open -n`) and quits.

Electron and Chromium apps can't use **Own Dock icon**: their helper processes (GPU, network, renderers) live inside the original app, Chromium's sandbox only lets them read the bundle the app was started from, and from inside a shortcut they crash at launch. Slab refuses that combination. Firefox-based apps haven't been tested in that mode.

## Command line

Slab's executable also works as a command line tool:

```bash
alias slab=/Applications/Slab.app/Contents/MacOS/Slab
slab create --app /Applications/Claude.app --name "Claude Work" --badge Work --badge-color "#0090FF"
slab list
slab remove "Claude Work" --delete-data
```

Run `slab help` for every option: launch and data modes, the data folder, extra arguments and environment variables, private home items, and where to save the shortcut.

## Limitations

- Apps that run in the App Sandbox (most Mac App Store apps) keep their data in a container macOS chooses, so it can't be separated.
- In **Run as the original app** mode, macOS treats the copy as the original app: same Dock icon, and links meant for the app open in whichever copy macOS picks.
- macOS may ignore a separate home folder in **New instance through macOS** mode.
- Slab isn't notarized. Builds you make yourself open without warnings.

## Files

| Path | What |
| --- | --- |
| `/Applications/<name>.app` | The shortcut |
| `~/Library/Application Support/Slab/Data/<name>` | The copy's data |
| `~/Library/Application Support/Slab/shortcuts.json` | Where Slab remembers shortcuts saved outside the Applications folders |
| `~/Library/Logs/Slab/launcher.log` | What the launcher did at each launch (names of variables only, never their values) |

## Development

```bash
swift build
swift test
swift run Slab              # the app, without a bundle
scripts/build-app.sh        # build/Slab.app, universal
ARCHS=arm64 scripts/build-app.sh
ZIP=1 scripts/build-app.sh  # also build/Slab-<version>.zip
```

- `Sources/SlabKit`: shortcut format, launch planning, home mirroring. Foundation only, shared by the app and the launcher.
- `Sources/SlabLauncher`: the executable inside every shortcut.
- `Sources/SlabApp`: the SwiftUI app and the command line interface.
- `Tests/SlabKitTests`: unit tests.

## License

[MIT](LICENSE). Slab is an independent project, not affiliated with or endorsed by Anthropic or the makers of the apps it opens. Claude is a trademark of Anthropic.
