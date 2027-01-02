# Changelog

## Unreleased

### Settings

- The Settings window has a sidebar and the same look as the other Plus apps, and a Support page.
- Choose an accent color under Appearance. It follows the system color unless you pick another.
- Choose from eight app icons.

### Pasting and the queue

- Direct paste works on keyboard layouts where V is on another key, such as Dvorak. It used to press the wrong shortcut.
- After a question or a password prompt, a paste goes to the app you came from instead of nowhere.
- Deleting a clip that waits in the queue no longer blocks the clips behind it.
- Clicking the queue doesn't take the keyboard away from the app you paste into.
- The queue and the shelf's ⌘ shortcuts work with layouts such as Russian and Greek.
- ⌘↩ pastes plain text if ⌘ is your key for plain text.

### Shelf, preview and editor

- Closing the editor or quitting asks before it discards changes.
- Text edited in dark mode keeps its color. It could be saved as white. Black text is readable in the dark editor and preview.
- Saving an image without changing it keeps its original format, so a GIF stays animated.
- Photos that carry a rotation mark turn the right way and show the right size.
- Closing the preview stops its video or sound, and new copies no longer reload the page in it.
- Previews of `http` links load.
- Clicking elsewhere ends renaming and keeps the new name. Before, the keyboard stayed stuck in the name field.
- The shelf closes when you switch apps with ⌘Tab, and stays open when you click in the Touch ID or password prompt.
- Cards show new formatting right after an edit.
- Search shows "300+" when there are more results than it has loaded.
- Return, Space and Esc work for input methods such as Japanese while you compose a word in the search field.
- "Deleted" and "Added" only appear if it worked.

### History and boards

- Words such as "decade" and "facade" are saved as text, not as colors. Without a #, a color now needs both letters and numbers.
- Erase History also clears undo, the queue and exported image files, and removes the erased clips from the database file.
- Copying a link again keeps its preview picture.
- Text with null characters is saved whole.
- Saving text to a board through Shortcuts or an AI tool no longer takes it off the board it was already on, and an AI tool's title is kept.
- The Shortcuts action no longer adds clips to a board you can only view.

### Sync

- Changing the order of your boards no longer causes sync errors on shared boards you can only view.
- Moving a clip on a board sends only the clips whose place changed, not the whole board.

### Menu bar and Settings

- The menu bar icon is dimmed while saving copies is paused.
- While Settings records a shortcut, the current one doesn't open the shelf. Using the same keys twice is pointed out.
- The welcome window doesn't come back after you close it with the red button.
- Settings shows the app's version.

### Performance

- Large images are compressed in the background. A 5K image used to freeze the app for almost a second.
- The lists of apps and Macs for the search filters load about nine times faster in a long history (20,000 clips: 21 ms before, 2.4 ms now).
- Cards with very long texts draw faster, and image thumbnails use a limited amount of memory.
- The record of past pastes is cleaned up after 90 days, also when history is kept forever.
