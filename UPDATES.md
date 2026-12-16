# Updates

What changed in the editor, month by month, as people see it in Konuq (and in Packd's Trip Journal). Feeds the Konuq section of the Updates page on deruloop.github.io. How to write entries: `~/Desktop/AI Guide/app-updates.md`.

## 2026-12

- **Undo and redo.** Typing, pasting, formatting, moving blocks, photos and captions share one history, so ⌘Z and ⇧⌘Z go back and forth in the order things happened. A pause in typing or a new place in the text starts a new step, and the keyboard stays as it is. Before, text just typed was not in the history. Apps can show their own buttons with `undo()`, `redo()`, `canUndo` and `canRedo` on `BlocksEditorShellModel`.
- **Content from the first frame.** Blocks given to the editor before it appears are drawn in its first frame, so a note can open with its text already there.
- **Tag suggestions.** Typing a `#tag` offers the tags that match it, in the same order as the app's tag bar, plus the tags already in the note. On iPhone and iPad they replace the buttons above the keyboard while the tag is being typed; on the Mac they appear in a small list under the cursor, where ↑ ↓ move, Tab or Return complete and Esc closes it. Picking one completes the tag and adds a space, and undo takes it back like typing.
- **Tag colors from the app.** `KonuqEditorTheme` has a `tagStyle` closure that returns the background and text color of a tag, for apps that let people pick a color per tag. Tags in the text and in the suggestions use it; without it, the `tagColors` palette works as before.
- **Long titles stay in view.** Opening a note with the keyboard up keeps a title of two lines fully visible. Before, its first line ended up cut under the navigation bar.
- **Moving blocks on the Mac.** On the Mac a grip appears in the margin beside the block under the pointer, clear of the text and of the selection; dragging it moves the block, with a line showing where it will land, and the list scrolls when the pointer nears its top or bottom edge. The grip hides while typing and when the pointer rests. It replaces the system drag there, which could lag and leave a copy of the block stuck on screen until the app was quit. Undo puts the block back. Photos and videos still drag out to Finder and other apps, and iPhone and iPad keep holding and dragging a block as before.
- **Photos from this day.** The photo button opens on the photos taken on the day the note is talking about, with "All photos" one tap away for the usual picker. The day comes from the photos already in the carousel, then the line being written, then the nearest heading, bold line or date line above it, then the note's own date. A date without a year takes the year written above it, and "yesterday" or "Saturday" count from the note's date. Arrows and a calendar move to another day, and an empty day offers the nearest days that have photos. The first time, the app asks for access to the photo library; without it, the usual picker opens as before. Added photos keep their capture date, and nothing else, so the sheet can open on their day later.

## 2026-11

- **Steady scrolling.** Adding, deleting or resizing a row next to a photo carousel no longer moves the scroll position. Carousel photos are kept in a 1200px cache, so scrolling back to them doesn't read the full-size files again.
- **Keyboard and photos.** The keyboard stays closed when the photo gallery closes. Captions close it on Return or with a Done button, and swiping to another photo closes it too.
- **Tags.** A tag typed at the start of a sentence is no longer capitalized, so "#test" stays "#test". Shift still works when a tag really wants a capital.
