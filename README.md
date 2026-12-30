# KonuqEditorKit

The note editor behind [Konuq](https://apps.apple.com/app/konuq/id6766824990), a notes app for iOS. A note is one continuous text made of blocks, and it is saved as plain markdown. It is a `UITextView` on TextKit 2 with a SwiftUI view for embedding, and has no dependencies.

<p align="center">
  <img src="Docs/editor.png" alt="A note in the editor with a title, text, a location chip, tags, checkboxes and a photo carousel" width="300">
  &nbsp;&nbsp;
  <img src="Docs/viewer.png" alt="A photo full screen on black, with its caption and page dots" width="300">
</p>

## Features

- Text, titles, headings, bullet, numbered and checkbox lists that nest, quotes, code, tables, photo carousels, videos and dividers, all in one text that selects and copies across blocks
- A menu on `/` with every block, a handle beside each block to move it or open its menu, and block selection with Esc, as in Notion. Shift Return starts a new line in the same block; on the iPhone, where apps are not told about Shift, the ⏎ button in the bar over the keyboard does
- Markdown while typing: `# `, `- `, `1. `, `[] `, `> `, ```` ``` ````, `---`, `**bold**`, `*italic*`, `~~strike~~`, `` `code` ``
- A bar over the keyboard on iPhone and iPad, and shortcuts for a hardware keyboard
- Tables with handles to add, move, duplicate and remove rows and columns
- Code blocks that color 17 languages
- Photo carousels with captions, resized by dragging a corner; a smaller one shows the next photos beside the first, with a full-screen viewer
- Photos from this day: the photo button opens on the photos taken on the day the text around it names, with the system picker one tap away
- Tag suggestions while a `#tag` is typed: chips above the keyboard on iPhone and iPad, a list under the cursor on the Mac
- Location chips: a `[📍 name](Apple Maps URL)` link drawn as a tinted pill, with a search sheet and a color picker to create one
- Links from the bar, from ⌘K, or by pasting a URL over a selection. Addresses written in the text open without being changed
- Copy as rich text (RTF and HTML) or as markdown with ⌘⇧C
- Dictation: a transcript that is rewritten while it grows is one step of undo
- One undo history for everything
- Theming for fonts, accent, text and tag colors. DM Sans and Space Grotesk are bundled.
- Localized in 13 languages

## Requirements

- iOS 17 or later
- Swift 5.10 (Xcode 15.3 or later)

## Installation

In Xcode, File → Add Package Dependencies, or in `Package.swift`:

```swift
.package(url: "https://github.com/deruloop/KonuqEditorKit.git", from: "2.0.0")
```

## Usage

`NoteEditor` is the editor. `NoteEditorModel` holds the note: it loads markdown, gives it back, and counts the changes in `revision`.

```swift
import SwiftUI
import KonuqEditorKit

struct NoteScreen: View {
	@StateObject private var editor = NoteEditorModel()
	@Binding var note: String

	var body: some View {
		NoteEditor(editor)
			.onAppear {
				editor.onOpenURL = { UIApplication.shared.open($0) }
				editor.load(note)
			}
			.onChange(of: editor.revision) { note = editor.markdown }
	}
}
```

Buttons drawn over the bottom of the note go with `NoteEditor(editor, bottomInset:)`: text runs under them, and the line being written stays above.

Reading `markdown` writes the whole note out. An app that saves to disk can wait for a pause in typing first.

[`Examples/EditorPrototype`](Examples/EditorPrototype) is a small app with the editor in it, and the UI tests.

### What a note looks like

Each line is a block. Lists nest by four spaces, and a backslash at the end of a line continues the same block on the next one.

```markdown
# Two weeks in Japan
Start early and walk up **before eight**.\
Same block, new line.
- [x] Book the ryokan
    - Ask for a room on the garden
![The path at dawn](media:a.jpg "60%") ![](media:b.jpg)
| Item | Nights |
| --- | --- |
| Ryokan | 4 |
```

Photos on one line are a carousel. The percentage is the width of one photo, left out when it is full; the next photos fill the rest of the line. Text that only looks like a mark, such as a line starting with "1986.", is saved with a backslash before it.

### What the host can do

| | |
| --- | --- |
| `insert(_:)` | Writes markdown at the caret, such as a link |
| `focus(atEnd:)`, `endEditing()`, `isEditing` | The keyboard |
| `undo()`, `redo()`, `canUndo`, `canRedo` | For buttons of your own. ⌘Z and the system gestures work without them |
| `dictate(_:)`, `endDictation()`, `startNewLine()` | A transcript that grows. `onDictationInterrupted` runs when the person types meanwhile |
| `scrollToNextParagraph()`, `scrollToPreviousParagraph()` | For buttons that move through a long note. Empty lines are passed over, and a paragraph taller than the note moves a screen at a time |
| `scrollToNextHeading()`, `scrollToPreviousHeading()` | The same between titles of any level only, straight to the next one, or to the end or the start where there is none. |
| `showsScrollIndicator` | Hides the bar that shows how far the note is scrolled |
| `onLinkToNote` | Adds "Link to note" to the menus: show a picker, then call `insert` with the link |
| `onSendBlocks` | Adds "Send to another note" to the menus, and gives the markdown to send |
| `onCopyBlocks` | Runs when whole blocks are copied, for an app that shows a notice |
| `onRequestPhotos`, `onRequestPlace` | Replace the editor's own photo and place sheets |

### Reading a note without the editor

`NotePart.parts(of:)` gives the blocks of a note, for a preview, an export or a notification. Each has its kind, its nesting and its words in runs that say what is bold or a link. `plainText` on the array is the note without marks.

```swift
let parts = NotePart.parts(of: note)
let title = parts.first { !$0.text.isEmpty }?.text
```

### Media

Picked photos and videos are copied into a `NoteMedia` folder and referenced as `media:<filename>`. The folder lives in the app group named by the `AppGroupIdentifier` key of the host's Info.plist, which lets extensions read the same files. Without that key it lives in Application Support. `phasset:<identifier>` references to the photo library and paths are read too.

`KonuqEditorMedia.loadJPEGData(for:)` turns a reference into JPEG data for export or upload.

### Coming from version 1

Version 1 stored a note as an array of `EditorBlockSnapshot`. That type is still here to read old notes, and `markdown` on the array turns them into a note of version 2:

```swift
let blocks = try JSONDecoder().decode([EditorBlockSnapshot].self, from: data)
editor.load(blocks.markdown)
```

Toggles become quotes, small photos take half the width, and everything else keeps its look. Version 1 stays on the branch `old_block_style`.

### Saving photos and videos

The button in full screen, and "Save photo" in the menu of a photo, save the original to the photo library on iPhone and iPad. The host's Info.plist needs `NSPhotoLibraryAddUsageDescription`; without the key, or when access is refused, the file is saved to Files instead. On the Mac a save panel opens. "Copy photo" puts the original on the clipboard and needs no permission.

### Photos from this day

The photo button first shows the photos taken on the day the note is about, with "All photos" opening the system picker. The day comes from the photos already in the carousel, then the line being written, then the nearest heading, bold line or date line above it, then `noteDate`. Arrows and a calendar move to another day.

```swift
editor.noteDate = note.createdAt                  // fallback day; "yesterday" counts from it
KonuqEditor.suggestsPhotosByDay = false           // always open the system picker instead
```

It reads the photo library, so the host's Info.plist needs `NSPhotoLibraryUsageDescription`, and access is asked the first time the button is tapped. Without the key, or when access is refused, the system picker opens as before. Saved photos keep their capture date, and no other metadata.

### Tag suggestions

While a `#tag` is typed, the tags that match it are offered: chips in place of the keyboard bar's buttons on iPhone and iPad, a list under the cursor on the Mac (↑ ↓ to move, Tab or Return to complete, Esc to close). Picking one completes the tag and adds a space, and undo takes it back like typing.

```swift
editor.knownTags = ["idea", "travel", "recipes"]  // in the order to offer them
```

Tags already written in the note are offered too, after `knownTags`.

### Locations

`EditorLocationLink.markdown(name:latitude:longitude:area:tintHex:)` builds the markdown for a location, and the editor draws it as a chip. `EditorLocationLink.place(from:)` parses a tapped URL back into a place, so the host decides which map app opens. `EditorLocationSearchSheet` is a ready-made search and pick screen.

### Appearance and language

```swift
KonuqEditor.theme = .app(accent: .systemIndigo)   // system fonts, custom accent
KonuqEditor.preferredLanguageCode = "it"          // nil follows the system
```

`KonuqEditorTheme.konuq` is the default look. Set `background` to match the page around the editor, and `tagStyle` when the app keeps its own color per tag. Both values are set on the main thread before the editor appears.

## Status

The kit is built for Konuq and [Packd](https://apps.apple.com/app/packd/id6593688485) first, and its API follows what those two apps need. Releases use semantic versioning, and the notes for each one are on the [Releases](https://github.com/deruloop/KonuqEditorKit/releases) page.

## License

MIT. See [LICENSE](LICENSE).

The bundled DM Sans and Space Grotesk fonts are licensed under the SIL Open Font License 1.1. See [FONT_LICENSES.md](FONT_LICENSES.md).
