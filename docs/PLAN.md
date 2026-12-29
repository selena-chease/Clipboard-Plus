# Clipboard Plus: plan

A native macOS clipboard manager. It covers the feature set of apps like Paste, with its own
name, icon, layout, colors, vocabulary and wording.

## Design direction

- **Shape:** a floating shelf at the bottom of the active display. Lists sit in a vertical rail
  on the left; clips run horizontally on the right.
- **Clip = paper slip:** content first, a quiet footer (app, age, quick number) and a folded
  corner whose color tells the kind. The app icon is the same slip with a plus.
- **Color:** pine and sage surfaces, persimmon accent. Light and dark.
- **Words:** History, Suggested, Boards, Queue.

## Architecture

| Part | Where | Notes |
|---|---|---|
| Core library | `Core/` (Swift package, unit tested) | models, SQLite store, search, classifier, pasteboard read/write, queue, MCP server |
| App | `App/`, built by `build.sh`; `ClipboardPlus.xcodeproj` for debugging | AppKit panels hosting SwiftUI, no third-party code |

- One SQLite file. Every pasteboard representation is stored, so formatting survives.
- A clip has at most one board and an `inHistory` flag. Retention clears the flag or deletes the
  row, so board clips are never lost to retention.
- Search uses a case- and accent-folded column, so "arvizturo" finds "Árvíztűrő".
- The shelf is a non-activating panel: the target app keeps focus and receives the paste.

## Sync

- A folder that iCloud Drive or a similar service copies between Macs. CloudKit would need a paid
  developer team; this works without one.
- Files never change after they are written. A record's file name carries its version: the newest wins,
  older files are removed. A missing file never means a deletion; deletions are records too, kept 90 days.
- AES-GCM with keys derived from the code; the file name is authenticated. The code is in the keychain.
- SQLite triggers track what to send, so changes by the MCP process sync too.
- Each shared board has its own folder and code. Clips are copied into and out of it, without the device
  name. Records in a shared folder can't touch private clips, and AI tools can't write to shared boards.

## Scope

| Area | v1 |
|---|---|
| Capture: text, rich text, links, images, files, colors | yes |
| Ignored apps, confidential and transient content, timed pause | yes |
| Shelf: keyboard, multi-select, drag and drop, resize, compact | yes |
| Search with filters (kind, app, board, date), text inside images | yes |
| Boards: color, reorder, lock with Touch ID, export and import | yes |
| Queue (sequential paste): reorder, reverse, undo, paste all | yes |
| Preview, edit, rename, rotate, color adjust, extract text | yes |
| Quick paste 1-9, plain-text paste, configurable shortcuts | yes |
| Suggested list | yes, a local heuristic; does not read the screen |
| Shortcuts actions, local MCP server | yes |
| Sync between Macs, shared boards, device filter | yes, through an encrypted iCloud Drive folder |
| iPhone and iPad apps, team billing | no |
