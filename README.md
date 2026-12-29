# Clipboard Plus

A clipboard manager for macOS 15 and later. It keeps what you copy, finds it again and pastes it.

## Build and run

Open `ClipboardPlus.xcodeproj` in Xcode and run, or build a release copy:

```bash
xcodebuild -project ClipboardPlus.xcodeproj -scheme "Clipboard Plus" -configuration Release -derivedDataPath build build
```

The app lands in `build/Build/Products/Release/`. Run the core tests with `swift test --package-path Core`.

The project signs for local use only. macOS ties the direct paste permission to the signature, so with
this setting you must grant it again after each rebuild. To avoid that, choose your own team under
Signing & Capabilities. Giving the app to other people needs a Developer ID signature and notarization.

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

## Good to know

- Clips are stored in `~/Library/Application Support/Clipboard Plus`, unencrypted. Locking a board hides
  it in the app and from AI tools; it does not encrypt the file.
- Direct paste, and moving the queue along when you press ⌘V, need permission under Privacy & Security.
- Link previews contact the copied website once. Turn this off in Settings, Privacy.
- AI access (MCP) is off until you turn it on in Settings, AI Access.
- Recent macOS versions let some screen recorders capture windows that ask to be hidden.

See [docs/PLAN.md](docs/PLAN.md) for the architecture and what is out of scope.
