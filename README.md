<p align="center">
  <img src="docs/assets/app-icon.png" width="128" height="128" alt="Clipboard Plus icon">
</p>

<h1 align="center">Clipboard Plus</h1>

<p align="center">A native clipboard manager for macOS that keeps what you copy, finds it again and pastes it anywhere.</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-15%2B-1f1f24" alt="macOS 15 or later">
  <img src="https://img.shields.io/badge/Swift-6-f05138" alt="Written in Swift">
  <a href="https://buymeacoffee.com/waikiki.com"><img src="https://img.shields.io/badge/Support-Buy%20Me%20a%20Coffee-ffdd00" alt="Support this project on Buy Me a Coffee"></a>
</p>

<p align="center">
  <a href="https://selena-chease.github.io/Clipboard-Plus/">Website</a> ·
  <a href="#installation">Installation</a> ·
  <a href="docs/PLAN.md">Architecture</a>
</p>

## Overview

Clipboard Plus remembers everything you copy and shows it on a shelf at the bottom of the screen. Search it, sort it onto boards, line up several clips to paste in order, and keep your Macs in sync through a folder only you can read.

## Features

- **History:** text, links, images, colors and files, with their original formatting
- **Search:** finds clips by content, including text inside images, and ignores accents
- **Boards:** keep the clips you need for good, sort them by project and lock private ones
- **Paste queue:** collect several clips and paste them one after another
- **Edit and preview:** change a clip before you paste it, or look at it in full
- **Encrypted sync:** share history between your Macs, and boards with other people, through iCloud Drive or any synced folder
- **Automation:** Shortcuts actions, and an optional MCP server that is off by default

## Screenshots

The screenshots show the app itself, with sample clips.

### History

![Clipboard history shelf with text, image, link and color clips](docs/assets/history.png)

### Search

![Search results on the shelf](docs/assets/search.png)

### Boards

![A board with saved clips](docs/assets/board.png)

### Dark mode

![The shelf in dark mode](docs/assets/dark.png)

### Editor

![Editing a clip](docs/assets/editor.png)

### Paste queue

![Clips lined up in the paste queue](docs/assets/queue.png)

## Requirements

- macOS 15 or later
- Xcode to build the app; the Command Line Tools alone are not enough

## Installation

There is no packaged release yet. Build the app from source:

```sh
git clone https://github.com/selena-chease/Clipboard-Plus.git
cd Clipboard-Plus
./build.sh
open "Clipboard Plus.app"
```

Then move Clipboard Plus to your Applications folder. For direct paste, allow it under **System Settings → Privacy & Security → Accessibility**. Without that permission clips are copied, and you press `⌘V` yourself. The 3-finger click needs it too.

## Sync and shared boards

- **Your Macs:** Settings, Sync, Turn On Sync. Pick a place in iCloud Drive (any synced folder works).
  On the other Macs pick the same place and enter the code from the first one.
- **Sharing a board:** right-click it and choose Share. Share the folder it makes in Finder, then send the
  code separately. The other person chooses Join Shared Board in the ••• menu. Whether they can change the
  board follows from the folder's permission. Your own other Macs join a shared board the same way.
- Everything in the folders is encrypted with the code. If every Mac loses the code, the folder is unreadable.
- Deleting clips, erasing history and the time to keep history apply to all your Macs.
- Copied files sync as their location only. Clips over the size limit stay on their Mac.
- While sync is on, copies that arrive through Universal Clipboard are not saved, because your other Macs send them
  through the folder. This also leaves out copies from an iPhone or iPad.

## Keyboard shortcuts

| Keys | Action |
| --- | --- |
| ⇧⌘V | Open or close the shelf |
| 3-finger click, 3-finger or 4-finger pull down | Open or close the shelf; off until you pick one in Settings → Shortcuts |
| ⇧⌘C | Start or close the queue; with the shelf open, queue the selected clips |
| ⌃⌥⌘V | Paste the whole queue |
| ← → (with ⇧ to extend) | Select clips |
| ⌘↑ ⌘↓ | First, last clip |
| ⌘← ⌘→ | Previous, next list |
| ↩, ⇧↩ | Paste, paste as plain text |
| ⌘1 to ⌘9 (with ⇧ for plain text) | Quick paste; hold ⌘ to see the numbers |
| Space | Preview |
| Type, or ⌘F | Search; ⌘F again shows filters |
| ⌘G | Show a search result in its own list |
| ⌘E ⌘R ⌘O ⌘N | Edit, rename, open, new text clip |
| ⌘C ⌘A ⌘Z ⌫ | Copy, select all, undo, delete |
| ⇧⌘N, ⇧⌘L | New board, lock boards now |
| ⌘T | Pause or resume saving copies |

## Privacy and security

- Clips are stored in `~/Library/Application Support/Clipboard Plus`, unencrypted. Locking a board hides it in the app but does not encrypt the file.
- Everything in the sync folders is encrypted.
- Link previews are off by default. When on, the app contacts each copied website once.
- The MCP server is off until you turn it on in Settings, and it can’t see locked boards.
- Recent macOS versions let some screen recorders capture windows that ask to be hidden.

## Development

`build.sh` compiles `Core/` and `App/`, registers the Shortcuts actions, generates the icon, adds `Resources/Info.plist`, signs the app and copies `Clipboard Plus.app` into the project folder. The version is set in `Resources/Info.plist`.

The app is signed ad-hoc by default. macOS ties permissions to the signature, so you must allow direct paste again after each rebuild, and macOS may ask before the app reads its sync code. To avoid both, sign with your own certificate:

```sh
SIGN_IDENTITY="Apple Development: …" ./build.sh
```

Run the core tests with:

```sh
./Scripts/test_core.sh
```

Every push to `main` builds the app on GitHub and keeps it as a zip for 14 days, and every tag runs the tests.

## Documentation

- [Architecture and scope](docs/PLAN.md): how the app is built and what is out of scope
- [Changelog](CHANGELOG.md): what changed

## Pricing and support

Clipboard Plus costs **$5**, one time. The **Plus bundle** has all five apps for **$15**.

**[Buy or support on Buy Me a Coffee](https://buymeacoffee.com/waikiki.com)**

Found a problem or have an idea? [Open an issue](https://github.com/selena-chease/Clipboard-Plus/issues).

## More Plus apps

| App | Description |
| --- | --- |
| [Launchpad Plus](https://selena-chease.github.io/Launchpad-Plus/) | A customizable replacement for Launchpad |
| [Finder Plus](https://selena-chease.github.io/Finder-Plus/) | A file manager with tabs, panes and disk cleanup |
| [AirPlay Plus](https://selena-chease.github.io/AirPlay-Plus/) | Streams almost any video to your Apple TV |
| [Finance Plus](https://selena-chease.github.io/Finance-Plus/) | Investments, savings and spending in one place |

## License

Development and testing are free; personal and commercial use needs a purchased license. See [LICENSE.md](LICENSE.md).

---

Clipboard Plus is an independent project, not affiliated with or endorsed by Apple.
