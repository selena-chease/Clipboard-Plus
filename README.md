# Clipboard Plus

A clipboard manager for macOS 15 and later. It keeps what you copy, finds it again and pastes it.

## Build and run

You need Xcode; the Command Line Tools alone are not enough.

```sh
./build.sh
open "Clipboard Plus.app"
```

`build.sh` compiles `Core/` and `App/` with `swiftc -O`, registers the Shortcuts actions, makes `AppIcon.icns`
from the asset catalog, adds `Resources/Info.plist`, signs the app ad-hoc in a clean staging directory and
copies `Clipboard Plus.app` into the project root. The version number is in `Resources/Info.plist`.

To debug, open `ClipboardPlus.xcodeproj` and run it from there. Run the core tests with `./Scripts/test_core.sh`.

On GitHub, every push to `main` builds the app and keeps it as a zip for 14 days, and every tag runs the tests.

The app is signed for local use only. macOS ties the direct paste permission to the signature, so you must
grant it again after each rebuild. macOS may also ask before the app reads its sync code. To avoid both, build
in Xcode with your own team under Signing & Capabilities. Giving the app to other people needs a Developer ID
signature and notarization.

## Shortcuts

| Keys | Action |
|---|---|
| ⇧⌘V | Open or close the shelf |
| ⇧⌘C | Start or close the queue; with the shelf open, queue the selected clips |
| ⌃⌥⌘V | Paste the whole queue |
| ← → (with ⇧ to extend) | Select clips |
| ⌘↑ ⌘↓ | First, last clip |
| ⌘← ⌘→ | Previous, next list |
| ↩, ⇧↩ | Paste, paste as plain text |
| ⌘1 to ⌘9 (with ⇧ for plain text) | Quick paste |
| Space | Preview |
| Type, or ⌘F | Search; ⌘F again shows filters |
| ⌘G | Show a search result in its own list |
| ⌘E ⌘R ⌘O ⌘N | Edit, rename, open, new text clip |
| ⌘C ⌘A ⌘Z ⌫ | Copy, select all, undo, delete |
| ⇧⌘N, ⇧⌘L | New board, lock boards now |
| ⌘T | Pause or resume saving copies |

## Sync and shared boards

- **Your Macs:** Settings, Sync, Turn On Sync. Pick a place in iCloud Drive (any synced folder works).
  On the other Macs pick the same place and enter the code from the first one.
- **Sharing a board:** right-click it and choose Share. Share the folder it makes in Finder, then send the
  code separately. The other person chooses Join Shared Board in the ••• menu. Whether they can change the
  board follows from the folder's permission. Your own other Macs join a shared board the same way.
- Everything in the folders is encrypted with the code. If every Mac loses the code, the folder is unreadable.
- Deleting clips, erasing history and the time to keep history apply to all your Macs.
- Copied files sync as their location only. Clips over the size limit stay on their Mac.

## Good to know

- Clips are stored in `~/Library/Application Support/Clipboard Plus`, unencrypted. Locking a board hides
  it in the app and from AI tools; it does not encrypt the file.
- Direct paste, and moving the queue along when you press ⌘V, need permission under Privacy & Security.
- Link previews are off by default. When on (Settings, Privacy), the app contacts each copied website once.
- AI access (MCP) is off until you turn it on in Settings, AI Access.
- Recent macOS versions let some screen recorders capture windows that ask to be hidden.

See [docs/PLAN.md](docs/PLAN.md) for the architecture and what is out of scope.
