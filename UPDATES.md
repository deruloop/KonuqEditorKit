# Updates

What changed in the editor, month by month, as people see it in Konuq (and in Packd's Trip Journal). Feeds the Konuq section of the Updates page on deruloop.github.io. How to write entries: `~/Desktop/AI Guide/app-updates.md`.

## 2026-12

- **A new editor.** A note is now one continuous text. Selecting, copying and deleting run across titles, lists, photos and tables, the caret moves through all of it, and the page holds still while typing.
- **Blocks from a slash.** Typing / opens a menu with every kind of block, filtered by what comes after it. A handle beside each block moves it, or opens a menu to turn it into something else, duplicate it, copy it, send it to another note or delete it. Esc selects the whole block, and the arrow keys move between blocks.
- **Shift Return.** It starts a new line inside the same block, in text, lists and quotes. On the iPhone and iPad keyboard, the ⇧⏎ button above Return does the same, also in table cells.
- **Return keeps the kind of line.** Return in a list, a checklist or a quote starts another line of the same kind, above the line when the cursor is at its start and below it otherwise, also when a click or a tap put the cursor there.
- **Clicks go where they land.** Two quick clicks on two lines move the cursor twice. Before, the second counted as a double click and selected a word on the first line. A tap near the cursor moves it too, where iOS puts it back.
- **Tables.** Cells grow with their text, Tab moves between them, and handles on the edges add, move, duplicate and remove rows and columns.
- **Nested and numbered lists.** Bullets, numbers and checkboxes nest with Tab or the indent buttons, and numbers count themselves.
- **Code with colors.** A code block colors its text in 17 languages, picked from a menu in its corner.
- **Photo carousels.** Dragging the corner resizes the whole carousel, and the next photos fill the space a smaller one leaves. Photos are added with the plus, removed with the cross, and moved by holding and dragging the carousel. Videos sit in the same place and play full screen.
- **Long notes with many photos.** A note opens and scrolls at the same pace however many photos it holds, because photos load as they come into view and at the size they are shown. Full screen shows a photo in more detail than the note does.
- **Photos and tables on their own line.** Text deleted or written next to a photo or a table never ends up on its line, where saving lost the photo. Two tables in a row stay two when the note is opened again.
- **Photos for other apps.** `KonuqEditorMedia.loadJPEGData` works off the main thread and keeps to the size it is given. Before, on an iPhone, a photo came out three times larger than asked.
- **Notes as markdown.** A note is saved as plain markdown, with standard tables and lists. Notes from the earlier editor are converted: collapsible toggles become quotes, the rest keeps its look.
- **Reading a note without the editor.** `NotePart` gives the blocks and words of a saved note, for an app that lists, searches or exports notes. `NoteEditor` takes a `bottomInset`, so the line being written stays above buttons the app draws over the note.
- **Moving through a long note.** `scrollToNextParagraph` and `scrollToPreviousParagraph` scroll to where the next or previous paragraph begins, passing over empty lines and crossing a long paragraph a screen at a time. `showsScrollIndicator` hides the scroll bar.
- **Notes full of photos scroll back up.** A note with many photos or tables is laid out whole when it opens, so the top photo shows at once and scrolling back up no longer stalls while the photos above take their real size. Photos still on their way from the cloud are no longer looked for again at every step of the scroll.
- **Scrolling over photos.** A scroll that starts on a photo, or a finger that lands on a photo to stop or carry on a glide, scrolls the note: a photo lifts only after a half-second hold on a still note. A carousel takes a swipe only when it goes clearly sideways.
- **Resizing photos.** A photo is resized by dragging its corner sideways. A drag up or down that starts on the corner, or a finger that lands there while the note moves, scrolls the note instead. After a resize, the text and photos below move with the photo, instead of staying where they were under it.
- **Quick scrolls one after another.** A scroll that comes soon after the last one moves the note. Before, the note could stay still for as long as the scrolls kept coming, until the finger rested for a moment.
- **The first photo of a note.** A photo at the top of a note shows as soon as the note opens. Before, its space stayed empty until the first scroll.
- **Moving lines with the keyboard.** ⌥⌘↑ and ⌥⌘↓ move the lines the selection touches up or down, as dragging them would, and the selection goes with them. ⇧⌘↑ and ⇧⌘↓ still do the same.
- **Saving photos and videos.** Full screen has a button that saves the photo or video being shown: to Photos on iPhone and iPad, to a folder of choice on the Mac. The same command is in the menu of a held photo, and on the Mac in the menu of a right click. The file is the original, named after its caption or the day it was taken.
- **Copying photos and videos.** Copy photo and Copy video, next to the save command in the same menus, put the original on the clipboard as a file and as what is in it, so it pastes in the Finder as well as in a message.
- **Pasting picture files on the Mac.** A photo or video copied as a file pastes into a note as the photo or video. Before, the note got the address of the file.
- **The bar over the keyboard.** Its buttons sit on a rounded bar as wide as the note, in the color of the page. Before, next to another column they ran across the whole screen, with that column showing through. `endEditing` closes the keyboard only when the note has it.
- **Undo and redo.** Typing, pasting, formatting, moving blocks, photos and captions share one history, so ⌘Z and ⇧⌘Z go back and forth in the order things happened. A pause in typing or a new place in the text starts a new step, and the keyboard stays as it is. Before, text just typed was not in the history.
- **Content from the first frame.** A note opens with its text already there.
- **Tag suggestions.** Typing a `#tag` offers the tags that match it, in the same order as the app's tag bar, plus the tags already in the note. On iPhone and iPad they replace the buttons above the keyboard while the tag is being typed; on the Mac they appear in a small list under the cursor, where ↑ ↓ move, Tab or Return complete and Esc closes it. Picking one completes the tag and adds a space, and undo takes it back like typing.
- **Tag colors from the app.** `KonuqEditorTheme` has a `tagStyle` closure that returns the background and text color of a tag, for apps that let people pick a color per tag. Tags in the text and in the suggestions use it; without it, the `tagColors` palette works as before.
- **Long titles stay in view.** Opening a note with the keyboard up keeps a title of two lines fully visible. Before, its first line ended up cut under the navigation bar.
- **Photos from this day.** The photo button opens on the photos taken on the day the note is talking about, with "All photos" one tap away for the usual picker. The day comes from the photos already in the carousel, then the line being written, then the nearest heading, bold line or date line above it, then the note's own date. A date without a year takes the year written above it, and "yesterday" or "Saturday" count from the note's date. Arrows and a calendar move to another day, and an empty day offers the nearest days that have photos. The first time, the app asks for access to the photo library; without it, the usual picker opens as before. Added photos keep their capture date, and nothing else, so the sheet can open on their day later.

## 2026-11

- **Steady scrolling.** Adding, deleting or resizing a row next to a photo carousel no longer moves the scroll position. Carousel photos are kept in a 1200px cache, so scrolling back to them doesn't read the full-size files again.
- **Keyboard and photos.** The keyboard stays closed when the photo gallery closes. Captions close it on Return or with a Done button, and swiping to another photo closes it too.
- **Tags.** A tag typed at the start of a sentence is no longer capitalized, so "#test" stays "#test". Shift still works when a tag really wants a capital.
