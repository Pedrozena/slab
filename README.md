<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/banner-dark.jpg">
  <img src="docs/images/banner-light.jpg" alt="Slab: run two copies of a Mac app, side by side">
</picture>

# Slab

Run two copies of a Mac app side by side, each signed in to a different account.

Slab makes a shortcut app that opens another copy of an app with its own data: its own accounts, settings, history and caches. It's built for **Claude Desktop**: keep a personal and a work account open at the same time, each with its own chats and its own Claude Code settings. Other apps built on Electron or Chromium (Slack, Discord, VS Code, Cursor, Chrome...) get the same treatment, and Firefox and most native apps are supported too.

- One click: “Make a Second Claude” sets everything up.
- Each shortcut gets its own icon: the original one with a colored label, recolored if you like, or any picture you choose. You can tell the copies apart in the Finder, Launchpad, Spotlight and the Dock.
- The original app is never modified. A shortcut holds a small launcher and its icon, and always runs the version of the app you have installed, updates included.
- Links for the app, such as the sign-in link your browser sends back, go to the copy you used last, not always to the original app.
- A command line interface for scripts.
- Free and open source, under the MIT license.

![Slab making a second Claude named “Claude Personal”: its icon carries a red “Personal” label, with options for the label color, the icon picture, recoloring and a separate data folder](docs/images/screenshot.png)

Requires macOS 13 or later.

## Why “Slab”?

Slab is named after [Slab the Killer](https://bang-cardgame.fandom.com/wiki/Slab_The_Killer_(character)), my favourite character from **BANG!**: dodging one of his BANG! shots takes two Missed! cards.

Slab is not affiliated with BANG!, its author or its publisher.

## Install

Build it from source with Xcode 15 or later (or the Swift 5.9+ command line tools):

```bash
git clone https://github.com/Pedrozena/slab.git
cd slab
scripts/build-app.sh
```

Then move `build/Slab.app` to your Applications folder and open it, or run `scripts/install.sh`, which builds Slab for your Mac and installs it in `/Applications` (`~/Applications` when `/Applications` isn't writable). The build is signed ad hoc for your own Mac. To share a build with others, sign it with a Developer ID and notarize it (see the top of `scripts/build-app.sh`).

### Update

Choose **Slab › Check for Updates…**, or run `scripts/update.sh` in your checkout. Slab compares the commit it was built from with `main` on GitHub and lists the changes it doesn't have yet. **Update** pulls `main`, builds and installs it in place of the installed Slab, and rebuilds your shortcuts with the new launcher (quit open copies first, or update them later with `slab update`).

- The checkout must be on `main` with no uncommitted changes, so an update never touches your own work.
- Slab remembers the checkout it was built from: if you move it, update from the new place with `scripts/update.sh`.
- `scripts/update.sh --check` only lists the changes.

## Use

1. Open Slab and click **Make a Second Claude**, or pick any other app (you can also drop an app on the window).
2. Change the name, the label and the icon if you like, then click **Create Shortcut**. The shortcut goes to `/Applications`, or to `~/Applications` when `/Applications` isn't writable.
3. Open the shortcut and sign in to the other account there.

Each shortcut keeps its data in `~/Library/Application Support/Slab/Data/<name>` (you can pick another folder). Deleting a shortcut from Slab can move its data folder to the Trash too.

A shortcut carries its own copy of Slab's launcher. Updating Slab with Check for Updates or the scripts rebuilds the shortcuts that aren't open; for the others, select each one and click **Save** (Slab says when a shortcut was made by another version), or run `slab update`.

### Microphone, camera and screen sharing

Open the shortcut and start the call, dictation or screen share from the copy. If macOS asks for access, choose whether to allow it. In a browser, the site may also ask for access in each profile.

In **System Settings › Privacy & Security**, check **Microphone**, **Camera** or **Screen & System Audio Recording**. For Electron, Chromium and Firefox apps with the default settings, look for the original app. One permission can apply to several copies, each with a separate profile. Native apps in **Own Dock icon** mode can appear under the shortcut's name.

If an older shortcut reports a permission error, quit the copy, select its shortcut in the updated Slab, click **Save**, then reopen the shortcut. This keeps the data folder you selected.

### The icon

- **Icon label**: a short text on a colored pill across the bottom of the icon.
- **Icon picture**: an image file, or another app's icon, instead of the original app's icon.
- **Recolor the icon**: gives the picture the hue of a color you pick and keeps its light and dark areas, so a second Claude can be green or blue.

### Claude Desktop

- Sign in once in each copy: each keeps its own account, chats and settings.
- Sign in from the copy itself, whether the other Claude is open or not. A sign-in started in a copy ends in that copy, and while a copy is open, Claude's links (`claude://…`) go to the Claude you used last (see [Links](#links)).
- Each copy has its own Dock icon, with the shortcut's icon and name, and the original Claude opens and quits on its own.
- To keep a copy in the Dock, drag the shortcut there from the Finder. Keep in Dock on the running icon pins the copy of Claude inside the shortcut, which opens with the original Claude's data.
- Claude Code inside a copy keeps its settings and history in the copy's data folder instead of `~/.claude`. You can turn this off per shortcut.
- Claude in Chrome stays paired with the original Claude only.
- To update Claude, update the original app. Each copy picks up the new version the next time it opens.
- All copies write their logs to the same `~/Library/Logs/Claude` folder.

### ChatGPT

OpenAI's desktop app, which is called ChatGPT or Codex depending on its version.

- Sign in once in each copy: each keeps its own account, chats and settings. A sign-in started in a copy ends in that copy: the result comes back to the app that asked over a local connection, not as a link.
- ChatGPT keeps its account, its chats and its Codex settings in `~/.codex`. A copy keeps them in `Codex` inside its data folder, and downloads its tools there again the first time it opens. What you set up in `~/.codex`, `config.toml` for instance, isn't carried over: copy what a copy should have.
- To update ChatGPT, update the original app. Each copy picks up the new version the next time it opens. Slab turns ChatGPT's own updater off inside a copy, because an update installed there would reopen the copy without Slab, with the original app's account and data.
- To keep a copy in the Dock, drag the shortcut there from the Finder, as with Claude.
- All copies write their logs to the same `~/Library/Logs/com.openai.codex` folder.
- ChatGPT shortcuts made with an earlier Slab never opened, because that Slab took ChatGPT for a native app. To fix one, select it in Slab and click **Save**, or run `slab update`: Slab switches it to the launch mode that works.

## Accounts and terms

Slab is for accounts that are yours to use, such as a personal and a work account.

- A copy runs the original app's own program, unchanged, with its own data folder. Slab makes no requests to the app's service itself: it goes online only to fetch its own updates from GitHub.
- Slab doesn't keep your sign-in details. Each copy keeps its own in its data folder, as the original app does. The one thing Slab handles is the sign-in link your browser sends back: it passes the link to the copy you used last and logs only its scheme, such as `claude`, never the link.
- Every account stays under the terms of its service, such as Anthropic's [Usage Policy](https://www.anthropic.com/legal/aup) for Claude. Slab changes nothing about what those terms allow: whether you may hold a second account, and what you may do with it, is for the service to say.
- Slab isn't meant for sharing an account with other people, for getting around usage limits or for coming back after a ban.

## How it works

A shortcut is a small app bundle. Its launcher (`SlabLauncher`) reads the settings and prepares the data folder. In **Own Dock icon** mode it runs the program inside the shortcut. In the other modes it asks macOS to open a new instance of the selected app bundle so macOS can identify the app that requests access.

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
- **Own Dock icon, from a copy of the app** (default for Electron and Chromium apps): the shortcut keeps an untouched copy of the original app in `Contents/Clone` and runs it. See below.
- **Run as the original app** (default for Firefox apps) opens a new instance of the installed app with the shortcut's data settings. The Dock shows the original icon.
- **New instance through macOS** does the same and keeps the launcher out of the Dock during startup.

### Electron and Chromium apps

These apps can't use the links of **Own Dock icon**. Chromium starts its helper processes (GPU, network, renderers) from the bundle its executable really is in, which is the original app, while its sandbox only lets them read the bundle macOS says the app was started from, which is the shortcut. The helpers can't read their own files and crash at launch. Slab refuses that combination.

Changing a copy of the app doesn't work either: with another name or bundle identifier in its `Info.plist`, the code signature no longer matches and macOS refuses to start it.

So the copy is left exactly as it is:

- On APFS it is a clone: it shares its disk blocks with the original app and takes no space of its own. (When the shortcut and the app are on different disks, it is a full copy.)
- Its signature stays valid, so the copy keeps access to the original app's keychain items.
- It sits at another path, which is enough for macOS to treat it as another app, with its own Dock icon.
- Its icon is a Finder custom icon (the kind you paste into a Get Info window), which is not part of the signature, and its file name is the shortcut's name. The Dock shows both.
- The launcher makes a new copy when the original app has been updated, and removes the old one.

The copy keeps the original app's bundle identifier, so the menu bar shows the original name.

Slab tells these apps by what is inside them, not by the names of the pieces: Electron's or Chromium's framework, the helper app of the renderer processes, Chromium's resources, an `app.asar`, or the application class in `Info.plist`. ChatGPT, for one, is an Electron app whose framework and helpers are named after Codex.

If a copy closes right after it opens, Slab says so instead of leaving you with an Open button that seems to do nothing.

### Links

macOS picks the app for a link such as `claude://…` by bundle identifier. Every copy has the original app's identifier, and macOS hands such links to the original app, starting it when it isn't open. A sign-in that a copy sent to your browser would come back to the wrong app.

So while a copy is open, a small background app stands in as the handler of the app's own link schemes. It is named after the app, **Claude via Slab** for instance, and kept in `~/Library/Application Support/Slab/Links`. Your browser shows that name when it asks whether to open a link.

- It passes each link to the copy, or the original app, that you used last: the one you last brought to the front.
- Apps claim their links again every time they start, so it checks once a second and takes them back.
- When the last copy quits, it gives the links back to the original app and quits too. If it is ever stopped before that, the next link starts it again.
- It only handles the app's own schemes, never `https`, `mailto` or other shared ones, and it leaves a scheme alone when you have chosen another app for it.

While it stands in, the original app isn't the registered handler of its own links either, and some apps act on that. Claude, for one, then signs in without a link: it opens a macOS sign-in session, a window from your browser that hands the result straight back to the Claude that asked.

Claude's log, `~/Library/Logs/Claude/main.log`, says which way a sign-in went: `[Auth] Not the claude:// handler; keeping ASWebAuth` for the sign-in session, `[Auth] Using system browser` when the result comes back as a link.

To turn this off for a shortcut, clear **Send the app's links to the copy used last** under Advanced, or create it with `--no-link-handler`. Its links then always open in the original app.

## Command line

Slab's executable also works as a command line tool:

```bash
alias slab=/Applications/Slab.app/Contents/MacOS/Slab
slab create --app /Applications/Claude.app --name "Claude Work" --badge Work --badge-color "#0090FF" --icon-tint "#30A46C"
slab list
slab update                 # after updating Slab: rebuild every shortcut with the new launcher
slab remove "Claude Work" --delete-data
```

Run `slab help` for every option: the icon's picture and color, launch and data modes, the data folder, extra arguments and environment variables, private home items, and where to save the shortcut.

## Limitations

- Apps that run in the App Sandbox (most Mac App Store apps) keep their data in a container macOS chooses, so it can't be separated.
- In **Run as the original app** mode, macOS treats the copy as the original app: same Dock icon, and links meant for the app open in whichever copy macOS picks.
- In **Own Dock icon, from a copy of the app** mode, the copy inside the shortcut is a whole app. Opened on its own (for example after Keep in Dock on its running icon) it uses the original app's data, not the shortcut's.
- In that mode, a link goes to the copy you used last, which is a guess. If you switch to another copy before the link arrives, it lands there: go back to the right copy and open the link again.
- Some apps ignore a separate home folder or store sign-in details in the shared keychain. Check the account in a new copy before you use it.
- Slab isn't notarized. Builds you make yourself open without warnings.

## What Slab changes on your Mac

Slab never modifies the apps it opens. Everything it creates is in the places below, and nothing else on your Mac is changed.

| Path | What |
| --- | --- |
| `/Applications/<name>.app` | The shortcut |
| `~/Library/Application Support/Slab/Data/<name>` | The copy's data |
| `~/Library/Application Support/Slab/shortcuts.json` | Where Slab remembers shortcuts saved outside the Applications folders |
| `~/Library/Application Support/Slab/Links/<app's bundle identifier>` | The link handler of each app that has a copy, such as **Claude via Slab**. Slab removes it with the app's last shortcut |
| `~/Library/Logs/Slab/launcher.log` | What the launcher did at each launch (names of variables only, never their values) |
| `~/Library/Logs/Slab/links.log` | Which copy each link was passed to (the link's scheme only, never the link) |

### Uninstall

1. Quit every copy, then delete each shortcut from Slab (tick the option to move its data to the Trash if you don't need it), or run `slab remove "<name>" --delete-data`. This also removes the link handlers.
2. Move `Slab.app` to the Trash.
3. To remove everything else, move `~/Library/Application Support/Slab` and `~/Library/Logs/Slab` to the Trash. The first one holds the copies' data, including their sign-ins.

## Development

```bash
swift build
swift test
swift run Slab              # the app, without a bundle
scripts/build-app.sh        # build/Slab.app, universal
ARCHS=arm64 scripts/build-app.sh
ZIP=1 scripts/build-app.sh  # also build/Slab-<version>.zip
scripts/install.sh          # build for this Mac and install it
scripts/update.sh --check   # what main on GitHub has that the installed Slab doesn't
```

- `Sources/SlabKit`: shortcut format, launch planning, home mirroring. Foundation only, shared by the app and the launcher.
- `Sources/SlabLauncher`: the executable inside every shortcut.
- `Sources/SlabLinks`: the link handler's program, carried by the shortcuts that run a copy of their app.
- `Sources/SlabApp`: the SwiftUI app and the command line interface.
- `Tests/SlabKitTests`: unit tests.

## License

[MIT](LICENSE). Slab is an independent project, not affiliated with or endorsed by Anthropic or the makers of the apps it opens. Claude is a trademark of Anthropic.
