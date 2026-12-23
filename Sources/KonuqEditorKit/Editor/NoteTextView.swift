import UIKit
import UIKit.UIGestureRecognizerSubclass
import UniformTypeIdentifiers

/// The whole note in one text view. Selection, dictation, autocorrection and moving the
/// caret are the system's own, across paragraphs too.
final class NoteTextView: UITextView, UITextViewDelegate, NSTextStorageDelegate, NSTextLayoutManagerDelegate, UIGestureRecognizerDelegate {
	var onEdit: (() -> Void)?
	var onSelection: (() -> Void)?
	var onOpenURL: ((URL) -> Void)?
	/// Asks the host for photos or a place, in place of the editor's own sheets.
	var onRequestPhotos: ((@escaping ([String]) -> Void) -> Void)?
	var onRequestPlace: ((@escaping (EditorLocationLink.Place) -> Void) -> Void)?
	/// Without these the menus do not offer what they do.
	var onLinkToNote: (() -> Void)? { didSet { bar.refresh() } }
	var onSendBlocks: ((String) -> Void)?
	var onCopyBlocks: ((EditorCopyFormat) -> Void)?
	var noteDate: Date?
	/// False until the person puts the caret somewhere, so a host's text goes to the end.
	private var hasCaret = false
	private var wantsFocus = false

	// The bar over the keyboard and the tags: see NoteKeyboardBar.swift and NoteTags.swift
	private(set) lazy var bar = NoteKeyboardBar(self)
	/// The width the bar was laid out for: it is as wide as the note.
	private var barWidth: CGFloat = 0
	var knownTags: [String] = []
	var tagSuggestions: [String] = []
	var tagHighlight = 0
	/// Where the tag is whose suggestions were closed. They stay closed while it is typed.
	var closedTag: Int?
	var tagList: TagSuggestionPopover?

	// Dictation: see NoteDictation.swift
	var dictation: Dictation?
	var isDictating = false
	var onDictationInterrupted: (() -> Void)?

	// Blocks: see NoteBlocks.swift
	var blocks: NSRange?
	var blockAnchor = 0
	var blockHead = 0
	var usesPointer = isMacRuntimeHost() { didSet { if usesPointer != oldValue { setNeedsLayout() } } }
	var hovered: Int?
	var menu: NoteMenuView?
	weak var menuObject: NoteObjectView?
	weak var menuLabel: UIView?
	private var codeLabels: [CodeLabel] = []
	/// Where the menu was asked for in the text, and whether a slash was typed there.
	var slash: (start: Int, typed: Bool)?
	var drag: Drag?
	var liftStart = CGPoint.zero
	var lastBreak: CFTimeInterval = 0
	var formatBar: NoteFormatBar?
	var formatTimer: Timer?
	let gutter = NoteGutterView()
	let highlight = UIView()
	let dropLine = UIView()
	let placeholder = UILabel()
	var hidesCaret = false { didSet { if hidesCaret != oldValue { tintColor = hidesCaret ? .clear : KonuqEditor.theme.accent } } }
	private var pendingSlash: Int?
	private var burst: (id: ObjectIdentifier, key: String, time: CFTimeInterval)?
	private lazy var objectHistory = NoteObjectUndoManager { [weak self] in self?.undoManager }

	var objectViews: [ObjectIdentifier: (attachment: NoteObjectAttachment, view: NoteObjectView)] = [:]
	private let gripPan = UIPanGestureRecognizer()
	private let objectTap = UITapGestureRecognizer()
	private let anyTouch = PassiveTouch()
	private let taps = NoteTaps()
	var caretBeforeTap: NSRange?
	private var resizing: (photo: PhotoAttachment, start: CGFloat, rate: CGFloat, view: PhotoView)?
	var isLoading = false
	private var lastCaret = 0
	private var visibleHeight: CGFloat = 0
	/// Where a scroll under way ends.
	private var scrollTarget: (y: CGFloat, until: CFTimeInterval)?
	/// Bold and the like chosen for the next character, until the caret moves elsewhere.
	private var chosen: (location: Int, flags: [NSAttributedString.Key: Any])?

	init() {
		super.init(frame: .zero, textContainer: nil)
		KonuqEditorFonts.registerIfNeeded()
		delegate = self
		textStorage.delegate = self
		textLayoutManager?.delegate = self
		backgroundColor = KonuqEditor.theme.background
		tintColor = KonuqEditor.theme.accent
		textContainer.lineFragmentPadding = 0
		alwaysBounceVertical = true
		keyboardDismissMode = .interactive
		accessibilityIdentifier = "note.text"
		gripPan.addTarget(self, action: #selector(handleGrip))
		gripPan.delegate = self
		addGestureRecognizer(gripPan)
		objectTap.addTarget(self, action: #selector(handleTap))
		objectTap.delegate = self
		addGestureRecognizer(objectTap)
		anyTouch.cancelsTouchesInView = false
		anyTouch.delaysTouchesEnded = false
		anyTouch.addTarget(self, action: #selector(handleAnyTouch))
		anyTouch.delegate = self
		addGestureRecognizer(anyTouch)
		taps.accepts = { [weak self] point in self.map { $0.target(at: point) == nil && !$0.isOnSomething(point) } ?? false }
		taps.onStep = { [weak self] in self?.take($0) }
		addGestureRecognizer(taps)
		addInteraction(UIDropInteraction(delegate: self))
		registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (note: NoteTextView, _) in note.restyle() }
		for name in [UITextView.textDidBeginEditingNotification, UITextView.textDidEndEditingNotification] {
			NotificationCenter.default.addObserver(self, selector: #selector(focusMoved), name: name, object: nil)
		}
		load("")
	}

	/// On the Mac there is no keyboard on screen for it to stand on.
	override var inputAccessoryView: UIView? {
		get { isMacRuntimeHost() ? nil : bar }
		set {}
	}

	/// The caret went into a cell or a caption, or came back from one.
	@objc private func focusMoved() {
		bar.refresh()
		onSelection?()
	}

	var isOnObject: Bool { focusedObject != nil || paragraph(at: selectedRange.location).isObject }
	var hasObjects: Bool {
		var found = false
		textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: textStorage.length)) { value, _, stop in if value != nil { found = true; stop.pointee = true } }
		return found
	}

	/// The size of text changed in Settings.
	private func restyle() {
		let all = NSRange(location: 0, length: textStorage.length)
		textStorage.beginEditing()
		textStorage.enumerateAttribute(.attachment, in: all) { value, _, _ in (value as? LocationChipAttachment)?.font = NoteStyler.bodyFont }
		NoteStyler.style(textStorage, in: all)
		textStorage.endEditing()
		objectViews.values.forEach { $0.view.removeFromSuperview() }
		objectViews = [:]
		refreshTypingAttributes()
		setNeedsLayout()
	}

	func focus(atEnd: Bool) {
		let first = paragraphRange(at: 0)
		let end = atEnd || paragraph(at: 0).isObject ? endForWriting() : NSMaxRange(first) - 1
		selectedRange = NSRange(location: end, length: 0)
		wantsFocus = window == nil
		if window != nil { _ = becomeFirstResponder() }
	}

	override func didMoveToWindow() {
		super.didMoveToWindow()
		guard window != nil, wantsFocus else { return }
		wantsFocus = false
		DispatchQueue.main.async { [self] in _ = becomeFirstResponder() }
	}

	/// The end of the note, on a line that can be written on.
	func endForWriting() -> Int {
		if paragraph(at: string.length - 1).isObject {
			replace(NSRange(location: string.length, length: 0), with: attributed("\n", .text), caret: NSRange(location: string.length, length: 0))
		}
		return string.length - 1
	}

	func closeKeyboard() {
		// Another note may have it by now.
		guard isFirstResponder || focusedObject != nil else { return }
		window?.endEditing(true)
		// A cell or a caption that gives the keyboard up hands it to the view it is in.
		if isFirstResponder { resignFirstResponder() }
	}

	func insertAtCaret(_ markdown: String) {
		closeMenu()
		leaveBlocks()
		if !hasCaret { selectedRange = NSRange(location: endForWriting(), length: 0) }
		insertMarkdown(markdown, in: editable(selectedRange))
		_ = becomeFirstResponder()
	}

	func startNewLine() {
		dictation = nil
		if !hasCaret { selectedRange = NSRange(location: endForWriting(), length: 0) }
		if textView(self, shouldChangeTextIn: selectedRange, replacementText: "\n") { insertText("\n") }
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	/// False when something asked for the old layout manager and the view fell back to it.
	var usesTextKit2: Bool { textLayoutManager != nil }

	func isOwn(_ recognizer: UIGestureRecognizer) -> Bool { recognizer === gripPan || recognizer === objectTap || recognizer === anyTouch }

	// MARK: - Document

	func load(_ markdown: String) {
		closeMenu()
		leaveBlocks()
		hovered = nil
		burst = nil
		dictation = nil
		hasCaret = false
		let text = NoteMarkdown.attributed(from: markdown)
		NoteStyler.style(text, in: NSRange(location: 0, length: text.length))
		objectViews.values.forEach { $0.view.removeFromSuperview() }
		objectViews = [:]
		isLoading = true
		textStorage.setAttributedString(text)
		isLoading = false
		laidOutWidth = 0
		selectedRange = NSRange(location: 0, length: 0)
		undoManager?.removeAllActions()
		refreshTypingAttributes()
		setNeedsLayout()
	}

	var markdown: String { NoteMarkdown.markdown(from: textStorage) }

	var string: NSString { textStorage.string as NSString }

	func paragraphRange(at location: Int) -> NSRange {
		string.paragraphRange(for: NSRange(location: min(max(location, 0), max(string.length - 1, 0)), length: 0))
	}

	func paragraph(at location: Int) -> NoteParagraph {
		guard textStorage.length > 0 else { return .text }
		let range = paragraphRange(at: location)
		return textStorage.attribute(.noteParagraph, at: NSMaxRange(range) - 1, effectiveRange: nil) as? NoteParagraph ?? .text
	}

	func paragraphRanges(in range: NSRange) -> [NSRange] {
		var out: [NSRange] = []
		var position = paragraphRange(at: range.location).location
		repeat {
			let paragraph = paragraphRange(at: position)
			out.append(paragraph)
			position = NSMaxRange(paragraph)
		} while position < NSMaxRange(range) && position < string.length
		return out
	}

	// MARK: - Changing the text

	/// Every change the editor makes itself goes through here, so undo takes it back in
	/// the same order as typing.
	/// Without `registersUndo` the one who asks has a step of undo of its own. (The undo
	/// manager's own switch is no help: the system turns it on again when it clears the history.)
	func replace(_ range: NSRange, with text: NSAttributedString, caret: NSRange, registersUndo: Bool = true) {
		var range = range, text = text, caret = caret
		// Words that would land on a photo's or a table's line get one of their own.
		let head = NSRange(location: paragraphStart(range.location), length: range.location - paragraphStart(range.location))
		let end = NSMaxRange(range) < string.length ? NSMaxRange(paragraphRange(at: NSMaxRange(range))) : string.length
		let tail = NSRange(location: NSMaxRange(range), length: end - NSMaxRange(range))
		let hasObject = attachment(in: head) != nil || attachment(in: tail) != nil || NoteMarkdown.hasObject(text)
		if hasObject {
			let lines = NSMutableAttributedString(attributedString: textStorage.attributedSubstring(from: head))
			lines.append(text)
			lines.append(textStorage.attributedSubstring(from: tail))
			if let (separated, breaks) = NoteMarkdown.separatingObjects(in: lines) {
				range = NSUnionRange(head, NSUnionRange(range, tail))
				text = separated
				caret.location += breaks.filter { $0 < caret.location - head.location }.count
			}
		}
		let old = textStorage.attributedSubstring(from: range)
		let oldSelection = selectedRange
		if registersUndo { undoManager?.registerUndo(withTarget: self) { $0.replace(NSRange(location: range.location, length: text.length), with: old, caret: oldSelection) } }
		inputDelegate?.textWillChange(self)
		textStorage.replaceCharacters(in: range, with: text)
		inputDelegate?.textDidChange(self)
		selectedRange = NSRange(location: min(caret.location, textStorage.length), length: caret.length)
		// A block moved away or put back may leave another list behind it.
		NoteStyler.renumber(textStorage, around: min(range.location + text.length, textStorage.length - 1))
		didEdit(around: range.location)
	}

	private func paragraphStart(_ location: Int) -> Int { location < string.length ? paragraphRange(at: location).location : string.length }

	/// The system's own typing can also join words to a photo or a table.
	private func separateObjects() {
		guard markedTextRange == nil, textStorage.length > 0 else { return }
		let here = paragraphRange(at: selectedRange.location)
		guard here.length > 2, attachment(in: here) != nil, NoteMarkdown.separatingObjects(in: textStorage.attributedSubstring(from: here)) != nil else { return }
		replace(here, with: textStorage.attributedSubstring(from: here), caret: selectedRange)
	}

	/// An object is about to change: what it holds now is the step undo goes back to.
	func objectWillChange(_ attachment: NoteObjectAttachment, key: String?) {
		let now = CACurrentMediaTime()
		if let key, let burst, burst.id == ObjectIdentifier(attachment), burst.key == key, now - burst.time < 1.2 {
			self.burst?.time = now
			return
		}
		burst = key.map { (ObjectIdentifier(attachment), $0, now) }
		registerRestore(attachment, attachment.snapshot)
	}

	private func registerRestore(_ attachment: NoteObjectAttachment, _ snapshot: Any) {
		undoManager?.registerUndo(withTarget: self) { note in
			note.registerRestore(attachment, attachment.snapshot)
			note.burst = nil
			attachment.snapshot = snapshot
			note.view(for: attachment).reload()
			note.relayout(attachment)
			note.onEdit?()
			note.onSelection?()
		}
	}

	/// Changes what paragraphs are without touching their characters.
	func setParagraphs(_ values: [(NSRange, NoteParagraph)]) {
		let old = values.map { ($0.0, paragraph(at: $0.0.location)) }
		undoManager?.registerUndo(withTarget: self) { $0.setParagraphs(old) }
		textStorage.beginEditing()
		for (range, paragraph) in values {
			textStorage.addAttribute(.noteParagraph, value: paragraph, range: range)
			NoteStyler.style(textStorage, in: range)
		}
		textStorage.endEditing()
		if let first = values.first { didEdit(around: first.0.location) }
	}

	private func didEdit(around location: Int) {
		heightChanges = min(heightChanges, 1)
		NoteStyler.renumber(textStorage, around: location)
		burst = nil
		hovered = nil
		refreshTypingAttributes()
		if let start = pendingSlash {
			pendingSlash = nil
			if start < string.length, string.character(at: start) == 47, selectedRange.location == start + 1 {
				slash = (start, true)
				openMenu(insertCommands)
			}
		}
		followSlash()
		interruptDictation()
		updateTags()
		bar.refresh()
		setNeedsLayout()
		onEdit?()
		onSelection?()
	}

	func attributed(_ string: String, _ paragraph: NoteParagraph) -> NSAttributedString {
		let text = NSMutableAttributedString(string: string, attributes: [.noteParagraph: paragraph])
		NoteStyler.style(text, in: NSRange(location: 0, length: text.length))
		return text
	}

	func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorage.EditActions, range editedRange: NSRange, changeInLength delta: Int) {
		guard !isLoading, editedMask.contains(.editedCharacters) else { return }
		NoteStyler.style(textStorage, in: editedRange)
	}

	/// What the next character looks like. The system copies the character before the
	/// caret, which at the start of a paragraph is the end of another one.
	private func refreshTypingAttributes() {
		guard markedTextRange == nil, textStorage.length > 0 else { return }
		let caret = selectedRange
		let range = paragraphRange(at: caret.location)
		let paragraph = paragraph(at: caret.location)
		var flags: [NSAttributedString.Key: Any] = [:]
		if caret.length == 0, let chosen, chosen.location == caret.location {
			typingAttributes = look(paragraph, chosen.flags)
			return
		}
		chosen = nil
		if caret.location > range.location || caret.length > 0 {
			let source = textStorage.attributes(at: caret.length > 0 ? caret.location : caret.location - 1, effectiveRange: nil)
			for key in NSAttributedString.Key.noteInline where key != .noteLink && source[.attachment] == nil { flags[key] = source[key] }
			// Typing after a link is not part of it; typing inside it is.
			if let link = source[.noteLink] as? String, source[.attachment] == nil, caret.location < NSMaxRange(range) - 1,
			   textStorage.attribute(.noteLink, at: caret.location, effectiveRange: nil) as? String == link { flags[.noteLink] = link }
		}
		typingAttributes = look(paragraph, flags)
	}

	/// A touch that moves the caret makes the system forget the look of the next character,
	/// right after it says that the caret moved.
	private func restoreTypingAttributes() {
		if typingAttributes[.noteParagraph] == nil { refreshTypingAttributes() }
	}

	override func insertText(_ text: String) {
		restoreTypingAttributes()
		super.insertText(text)
	}

	private func look(_ paragraph: NoteParagraph, _ flags: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
		var attributes = flags
		attributes[.noteParagraph] = paragraph
		attributes[.paragraphStyle] = NoteStyler.paragraphStyle(paragraph)
		attributes[.font] = NoteStyler.font(paragraph.kind, bold: flags[.noteBold] != nil, italic: flags[.noteItalic] != nil, code: flags[.noteCode] != nil)
		attributes[.foregroundColor] = KonuqEditor.theme.primaryText
		return attributes
	}

	// MARK: - Typing

	func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
		guard undoManager?.isUndoing != true, undoManager?.isRedoing != true else { return true }
		pendingSlash = nil
		if usesPointer, !tagSuggestions.isEmpty, text == "\n" || text == "\t" { completeHighlightedTag(); return false }
		if menu != nil, slash != nil, text == "\n" || text == "\t" { menu?.pickHighlighted(); return false }
		if blocks != nil || (menu != nil && slash == nil) {
			if text.isEmpty { deleteOnBlocks() } else { typeOnBlocks(text) }
			return false
		}
		// The note's last newline stays: it holds the kind of the last paragraph.
		let range = editable(range)
		let paragraphRange = paragraphRange(at: range.location)
		let paragraph = paragraph(at: range.location)

		if range.length > 0, string.substring(with: range).contains("\n") {
			mergeReplacing(range, with: text)
			return false
		}
		if paragraph.kind == .code, markedTextRange == nil, text != "\n" {
			// Code is kept as written: pasted lines stay in the block, and the quotes and
			// dashes the keyboard makes nicer for prose go back to what was typed.
			let nicer: [String: String] = ["“": "\"", "”": "\"", "„": "\"", "‘": "'", "’": "'", "–": "--", "—": "--", "…": "..."]
			let plain = nicer[text] ?? Self.codeLines(text)
			if plain != text {
				replace(range, with: attributed(plain, paragraph), caret: NSRange(location: range.location + (plain as NSString).length, length: 0))
				return false
			}
		}
		if paragraph.isObject, !text.isEmpty, range.length == 0 {
			let above = text == "\n" && range.location == paragraphRange.location
			let inserted = text == "\n" ? "\n" : text + "\n"
			let at = above ? paragraphRange.location : NSMaxRange(paragraphRange)
			replace(NSRange(location: at, length: 0), with: attributed(inserted, .text), caret: NSRange(location: at + (inserted as NSString).length - 1, length: 0))
			return false
		}
		if text == "\n" { return handleReturn(range, paragraphRange, paragraph) }
		if text == "\t", paragraph.isList { indent(by: 1); return false }
		if text == " ", range.length == 0, paragraph.kind != .code, startMarkdown(range.location, paragraphRange, paragraph) { return false }
		if text.contains("\n") { insertMarkdown(text, in: range); return false }
		if text == "/", paragraph.kind != .code, range.length == 0,
		   range.location == paragraphRange.location || string.substring(with: NSRange(location: range.location - 1, length: 1)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			pendingSlash = range.location
		}
		return true
	}

	private static func codeLines(_ text: String) -> String {
		text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: noteLineSeparator)
	}

	/// In a table cell Return goes down a row, so a cell can be broken too. A caption is one line.
	var canBreakLine: Bool {
		if let focusedObject { return focusedObject.view.focusedField is TableCellView }
		return !paragraph(at: selectedRange.location).isObject
	}

	func breakLineAtCaret() {
		if let cell = focusedObject?.view.focusedField as? TableCellView { cell.breakLine() } else { breakLine() }
	}

	/// ⇧Return: a new line in the same block.
	func breakLine() {
		let range = editable(selectedRange)
		guard blocks == nil, menu == nil, !paragraph(at: range.location).isObject, !string.substring(with: range).contains("\n") else { return }
		replace(range, with: attributed(noteLineSeparator, paragraph(at: range.location)), caret: NSRange(location: range.location + 1, length: 0))
	}

	/// The range without the note's last newline.
	func editable(_ range: NSRange) -> NSRange {
		let end = max(string.length - 1, 0)
		let start = min(range.location, end)
		return NSRange(location: start, length: min(NSMaxRange(range), end) - start)
	}

	/// Deleting or typing over several paragraphs: what is left is the first one.
	private func mergeReplacing(_ range: NSRange, with text: String) {
		if text.contains("\n"), text != "\n" { insertMarkdown(text, in: range); return }
		var kept = paragraph(at: range.location)
		let last = paragraphRange(at: NSMaxRange(range))
		let start = paragraphRange(at: range.location).location
		// Nothing left of the first paragraph: the last one keeps what it is.
		if range.location == start, NSMaxRange(range) == last.location, text.isEmpty { kept = paragraph(at: last.location) }
		// The whole note was deleted: what is written next starts plain.
		if text.isEmpty, range.location == 0, NSMaxRange(range) >= string.length - 1 { kept = .text }
		let tail = NSRange(location: NSMaxRange(range), length: NSMaxRange(last) - NSMaxRange(range))
		let merged = NSMutableAttributedString(attributedString: attributed(text, kept))
		merged.append(textStorage.attributedSubstring(from: tail))
		if text != "\n" { merged.addAttribute(.noteParagraph, value: kept, range: NSRange(location: 0, length: merged.length)) }
		replace(NSRange(location: range.location, length: range.length + tail.length), with: merged, caret: NSRange(location: range.location + (text as NSString).length, length: 0))
	}

	private func handleReturn(_ range: NSRange, _ paragraphRange: NSRange, _ paragraph: NoteParagraph) -> Bool {
		let content = NSRange(location: paragraphRange.location, length: paragraphRange.length - 1)
		let isEmpty = content.length == 0
		switch paragraph.kind {
		case .code:
			// Return on a second empty line at the end leaves the block: one empty line is
			// part of most code.
			let code = string.substring(with: NSRange(location: content.location, length: range.location - content.location))
			let lines = code.components(separatedBy: noteLineSeparator)
			let isBlank = lines.suffix(2).allSatisfy { $0.allSatisfy { $0 == " " || $0 == "\t" } }
			if range.length == 0, range.location == NSMaxRange(content), lines.count > 2, isBlank {
				let blank = lines.suffix(2).reduce(2) { $0 + ($1 as NSString).length }
				let text = NSMutableAttributedString(attributedString: attributed("\n", paragraph))
				text.append(attributed("\n", .text))
				replace(NSRange(location: range.location - blank, length: blank + 1), with: text, caret: NSRange(location: range.location - blank + 1, length: 0))
			} else {
				// The new line starts as far in as this one.
				let indent = noteLineSeparator + String((lines.last ?? "").prefix { $0 == " " || $0 == "\t" })
				replace(range, with: attributed(indent, paragraph), caret: NSRange(location: range.location + (indent as NSString).length, length: 0))
			}
			return false
		case .bullet, .numbered, .checkbox, .quote:
			if isEmpty {
				setParagraphs([(paragraphRange, paragraph.level > 0 ? NoteParagraph(kind: paragraph.kind, level: paragraph.level - 1) : .text)])
				return false
			}
			// A new row is one still to do, above as well as below.
			let new = paragraph.kind == .checkbox(true) ? NoteParagraph(kind: .checkbox(false), level: paragraph.level) : paragraph
			if range.length == 0, range.location == paragraphRange.location {
				replace(range, with: attributed("\n", new), caret: NSRange(location: range.location + 1, length: 0))
				return false
			}
			return split(range, paragraphRange, next: new)
		case .heading:
			if range.location == paragraphRange.location, !isEmpty {
				replace(range, with: attributed("\n", .text), caret: NSRange(location: range.location + 1, length: 0))
				return false
			}
			return split(range, paragraphRange, next: NSMaxRange(range) == NSMaxRange(content) ? .text : paragraph)
		default:
			// ```swift and Return: a code block in that language.
			let line = string.substring(with: content)
			guard range.length == 0, range.location == NSMaxRange(content), let language = Self.fence(line) else { return split(range, paragraphRange, next: paragraph) }
			replace(paragraphRange, with: attributed("\n", NoteParagraph(kind: .code, language: language)), caret: NSRange(location: paragraphRange.location, length: 0))
			return false
		}
	}

	/// The language after three backticks, when that is all there is on the line.
	private static func fence(_ line: String) -> String? {
		guard line.hasPrefix("```"), line.count <= 24 else { return nil }
		let language = line.dropFirst(3)
		return language.allSatisfy { $0.isLetter || $0.isNumber || "+#-".contains($0) } ? String(language) : nil
	}

	/// Return: two paragraphs out of one. The system is never left to do it. It gives the new
	/// line break the look of the next character, which it forgets when a touch moves the caret,
	/// and the line break is what says whether its line is a checkbox.
	private func split(_ range: NSRange, _ paragraphRange: NSRange, next: NoteParagraph) -> Bool {
		let tail = NSMutableAttributedString(attributedString: textStorage.attributedSubstring(from: NSRange(location: NSMaxRange(range), length: NSMaxRange(paragraphRange) - NSMaxRange(range))))
		tail.addAttribute(.noteParagraph, value: next, range: NSRange(location: 0, length: tail.length))
		let text = NSMutableAttributedString(attributedString: attributed("\n", paragraph(at: range.location)))
		text.append(tail)
		replace(NSRange(location: range.location, length: NSMaxRange(paragraphRange) - range.location), with: text, caret: NSRange(location: range.location + 1, length: 0))
		return false
	}

	/// `# `, `- `, `1. `, `[] `, `> ` and the like at the start of a paragraph.
	private func startMarkdown(_ location: Int, _ paragraphRange: NSRange, _ current: NoteParagraph) -> Bool {
		let prefix = string.substring(with: NSRange(location: paragraphRange.location, length: location - paragraphRange.location))
		let language = Self.fence(prefix)
		guard !prefix.isEmpty, prefix.count <= 6 || language != nil else { return false }
		let kind: NoteParagraph.Kind
		switch prefix {
		case "#", "##", "###", "####", "#####", "######": kind = .heading(prefix.count)
		case "-", "*", "+": kind = .bullet
		case "[]", "[ ]", "- []", "- [ ]": kind = .checkbox(false)
		case "[x]", "- [x]": kind = .checkbox(true)
		case ">": kind = .quote
		case "```": kind = .code
		case "1.", "1)": kind = .numbered
		case "---": kind = .divider
		case "|": kind = .table
		default:
			guard language != nil else { return false }
			kind = .code
		}
		if kind == .table || kind == .divider {
			insertObject(kind, replacing: NSRange(location: paragraphRange.location, length: location - paragraphRange.location))
			return true
		}
		let rest = NSMutableAttributedString(attributedString: textStorage.attributedSubstring(from: NSRange(location: location, length: NSMaxRange(paragraphRange) - location)))
		rest.addAttribute(.noteParagraph, value: NoteParagraph(kind: kind, level: current.isList ? current.level : 0, language: language ?? ""), range: NSRange(location: 0, length: rest.length))
		NoteStyler.style(rest, in: NSRange(location: 0, length: rest.length))
		replace(paragraphRange, with: rest, caret: NSRange(location: paragraphRange.location, length: 0))
		return true
	}

	override func deleteBackward() {
		if blocks != nil || (menu != nil && slash == nil) { deleteOnBlocks(); return }
		let caret = textStorage.length > 0 ? editable(selectedRange) : selectedRange
		if caret.length > 0, string.substring(with: caret).contains("\n") { mergeReplacing(caret, with: ""); return }
		guard caret.length == 0, markedTextRange == nil, textStorage.length > 0 else { super.deleteBackward(); return }
		let range = paragraphRange(at: caret.location)
		let paragraph = paragraph(at: caret.location)
		if caret.location > range.location {
			if textStorage.attribute(.attachment, at: caret.location - 1, effectiveRange: nil) is NoteObjectAttachment {
				selectedRange = NSRange(location: caret.location - 1, length: 1)
				return
			}
			super.deleteBackward()
			return
		}
		if paragraph.kind != .text, !paragraph.isObject {
			setParagraphs([(range, paragraph.level > 0 ? NoteParagraph(kind: paragraph.kind, level: paragraph.level - 1) : .text)])
			return
		}
		guard range.location > 0 else { return }
		let previous = paragraphRange(at: range.location - 1)
		switch self.paragraph(at: previous.location).kind {
		case .photo, .table:
			// The first press selects the object, the second deletes it.
			if range.length == 1 { replace(range, with: NSAttributedString(), caret: NSRange(location: previous.location, length: 1)) }
			selectedRange = NSRange(location: NSMaxRange(previous) - 2, length: 1)
		case .divider:
			replace(previous, with: NSAttributedString(), caret: NSRange(location: previous.location, length: 0))
		default:
			mergeReplacing(NSRange(location: range.location - 1, length: 1), with: "")
		}
	}

	func textViewDidChange(_ textView: UITextView) {
		if textStorage.length == 0 || string.character(at: string.length - 1) != 10 {
			let caret = selectedRange
			textStorage.append(attributed("\n", paragraph(at: textStorage.length)))
			selectedRange = caret
		}
		if markedTextRange == nil, undoManager?.isUndoing != true, undoManager?.isRedoing != true { separateObjects(); closeInlineMarkdown() }
		didEdit(around: selectedRange.location)
	}

	private static let inlineRules: [(NSRegularExpression, NSAttributedString.Key)] = {
		let patterns: [(String, NSAttributedString.Key)] = [
			(#"\*\*([^*\s](?:[^*]*[^*\s])?)\*\*$"#, .noteBold),
			(#"(?<![*\\])\*([^*\s](?:[^*]*[^*\s])?)\*$"#, .noteItalic),
			(#"~~([^~\s](?:[^~]*[^~\s])?)~~$"#, .noteStrike),
			(#"`([^`]+)`$"#, .noteCode)
		]
		return patterns.map { (try! NSRegularExpression(pattern: $0.0), $0.1) }
	}()

	/// The mark just typed closes `**bold**`, `*italic*`, `~~strike~~`, `` `code` `` or a link.
	private func closeInlineMarkdown() {
		let caret = selectedRange
		guard caret.length == 0, caret.location > 0 else { return }
		let range = paragraphRange(at: caret.location - 1)
		guard caret.location > range.location, "*~`)".contains(string.substring(with: NSRange(location: caret.location - 1, length: 1))),
			  paragraph(at: range.location).kind != .code else { return }
		let before = NSRange(location: range.location, length: caret.location - range.location)
		let line = string.substring(with: before)
		let full = NSRange(location: 0, length: before.length)
		for (regex, key) in Self.inlineRules {
			guard let match = regex.firstMatch(in: line, range: full) else { continue }
			let inner = match.range(at: 1)
			let text = NSMutableAttributedString(attributedString: textStorage.attributedSubstring(from: NSRange(location: range.location + inner.location, length: inner.length)))
			text.addAttribute(key, value: true, range: NSRange(location: 0, length: text.length))
			let end = range.location + match.range.location + text.length
			var after = typingAttributes.filter { NSAttributedString.Key.noteInline.contains($0.key) }
			after[key] = nil
			chosen = (end, after)
			replace(NSRange(location: range.location + match.range.location, length: match.range.length), with: text, caret: NSRange(location: end, length: 0))
			return
		}
		guard line.hasSuffix(")"), let open = line.range(of: "[", options: .backwards) else { return }
		let source = String(line[open.lowerBound...])
		let parsed = NoteMarkdown.inline(source)
		guard parsed.length > 0, parsed.attribute(.noteLink, at: 0, effectiveRange: nil) != nil, parsed.string != source else { return }
		let start = caret.location - (source as NSString).length
		replace(NSRange(location: start, length: caret.location - start), with: parsed, caret: NSRange(location: start + parsed.length, length: 0))
	}

	// MARK: - Caret

	func textViewDidChangeSelection(_ textView: UITextView) {
		if let blocks {
			// Still where selecting the blocks put it.
			guard selectedRange != NSRange(location: blocks.location, length: 0) else { return }
			leaveBlocks()
		}
		guard !isLoading, textStorage.length > 0 else { return }
		// No caret after the last newline. A selection may cover it (⌘A does, and moving it
		// from here would cancel it); what replaces the selection leaves the newline alone.
		if selectedRange.location >= textStorage.length {
			selectedRange = NSRange(location: textStorage.length - 1, length: 0)
			return
		}
		refreshTypingAttributes()
		DispatchQueue.main.async { [weak self] in
			guard let self, typingAttributes[.noteParagraph] == nil else { return }
			refreshTypingAttributes()
			bar.refresh()
		}
		updateObjectSelection()
		// The caret walked into a table: carry on inside it.
		if selectedRange.length == 0, isFirstResponder, paragraph(at: selectedRange.location).kind == .table, let table = object(in: paragraphRange(at: selectedRange.location))?.view as? TableView {
			let fromAbove = lastCaret <= selectedRange.location
			DispatchQueue.main.async { table.focus(row: fromAbove ? 0 : -1, column: 0) }
		}
		lastCaret = selectedRange.location
		if slash != nil, pendingSlash == nil { followSlash() }
		interruptDictation()
		updateTags()
		bar.refresh()
		scheduleFormatBar()
		updateChrome()
		onSelection?()
	}

	override func becomeFirstResponder() -> Bool {
		let became = super.becomeFirstResponder()
		if became { hasCaret = true }
		bar.refresh()
		updateChrome()
		if became { onSelection?() }
		return became
	}

	override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
		if presses.count == 1, let key = presses.first?.key, handlesPress(key) { return }
		super.pressesBegan(presses, with: event)
	}

	override func resignFirstResponder() -> Bool {
		let resigned = super.resignFirstResponder()
		if resigned { formatBar?.isHidden = true; updateTags() }
		updateChrome()
		// The caret stays where it was, so nothing else says that typing ended.
		if resigned { onSelection?() }
		return resigned
	}

	/// First the block, then the whole note.
	override func selectAll(_ sender: Any?) {
		let range = paragraphRange(at: selectedRange.location)
		let content = NSRange(location: range.location, length: max(range.length - 1, 0))
		let isInside = selectedRange.location >= content.location && NSMaxRange(selectedRange) <= NSMaxRange(content)
		if blocks == nil, isInside, content.length > selectedRange.length, !paragraph(at: range.location).isObject { selectedRange = content; return }
		leaveBlocks()
		selectedRange = NSRange(location: 0, length: string.length)
	}

	func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
		guard range.length > 0, blocks == nil else { return UIMenu(children: suggestedActions) }
		let styles: [(String, String, NSAttributedString.Key)] = [("Bold", "bold", .noteBold), ("Italic", "italic", .noteItalic), ("Strikethrough", "strikethrough", .noteStrike), ("Code", "chevron.left.forwardslash.chevron.right", .noteCode)]
		let style = UIMenu(title: L.t("Style"), image: UIImage(systemName: "bold.italic.underline"), children: styles.map { title, image, key in
			UIAction(title: L.t(title), image: UIImage(systemName: image), state: isOn(key, in: range) ? .on : .off) { [weak self] _ in self?.toggle(key) }
		} + [UIAction(title: L.t("Link"), image: UIImage(systemName: "link")) { [weak self] _ in self?.askForLink() }])
		let turn = UIMenu(title: L.t("Turn into"), image: UIImage(systemName: "arrow.2.squarepath"), children: NoteCommand.kinds().map { command in
			UIAction(title: command.label, image: UIImage(systemName: command.image)) { [weak self] _ in self.map(command.run) }
		})
		var own: [UIMenuElement] = [style, turn]
		if onSendBlocks != nil {
			own.append(UIAction(title: L.t("Send to another note"), image: UIImage(systemName: "arrowshape.turn.up.right")) { [weak self] _ in self.map { $0.onSendBlocks?($0.copied(range)) } })
		}
		return UIMenu(children: own + suggestedActions)
	}

	override func caretRect(for position: UITextPosition) -> CGRect {
		var rect = super.caretRect(for: position)
		let line = NoteStyler.bodyFont.lineHeight
		// Beside a photo the caret keeps the size it has in text.
		if rect.height > line * 3 { rect.origin.y = rect.maxY - line; rect.size.height = line }
		// After a line break with nothing behind it the system goes down a line but stays
		// as far right as the line above ended.
		let location = offset(from: beginningOfDocument, to: position)
		if location > 0, location < string.length, string.character(at: location - 1) == 0x2028, string.character(at: location) == 10 || string.character(at: location) == 0x2028 {
			rect.origin.x = textContainerInset.left + NoteStyler.paragraphStyle(paragraph(at: location)).headIndent
		}
		return rect
	}

	// MARK: - Commands

	func setKind(_ kind: NoteParagraph.Kind) {
		let ranges = paragraphRanges(in: target).filter { !paragraph(at: $0.location).isObject }
		guard !ranges.isEmpty else { return }
		// The same command again takes it off.
		let allAre = ranges.allSatisfy { paragraph(at: $0.location).kind == kind }
		setParagraphs(ranges.map { range in
			let old = paragraph(at: range.location)
			let new = NoteParagraph(kind: allAre ? .text : kind)
			return (range, new.isList && old.isList ? NoteParagraph(kind: new.kind, level: old.level) : new)
		})
	}

	func indent(by step: Int) {
		let ranges = paragraphRanges(in: target).filter { paragraph(at: $0.location).isList }
		guard !ranges.isEmpty else { return }
		setParagraphs(ranges.map { range in
			var paragraph = paragraph(at: range.location)
			paragraph.level = min(max(paragraph.level + step, 0), 5)
			return (range, paragraph)
		})
	}

	func toggle(_ key: NSAttributedString.Key) {
		let selected = blocks
		let range = editable(target)
		guard range.length > 0 else {
			var flags = typingAttributes.filter { NSAttributedString.Key.noteInline.contains($0.key) }
			flags[key] = flags[key] == nil ? true : nil
			chosen = (range.location, flags)
			refreshTypingAttributes()
			onSelection?()
			return
		}
		let isOn = isOn(key, in: range)
		let text = NSMutableAttributedString(attributedString: textStorage.attributedSubstring(from: range))
		let full = NSRange(location: 0, length: text.length)
		if isOn { text.removeAttribute(key, range: full) } else { text.addAttribute(key, value: true, range: full) }
		replace(range, with: text, caret: range)
		if let selected { selectBlocks(selected) }
	}

	func isOn(_ key: NSAttributedString.Key, in range: NSRange) -> Bool {
		var isOn = true
		textStorage.enumerateAttribute(key, in: range) { value, run, _ in
			if value == nil, !string.substring(with: run).trimmingCharacters(in: .newlines).isEmpty { isOn = false }
		}
		return isOn
	}

	func isActive(_ key: NSAttributedString.Key) -> Bool { typingAttributes[key] != nil }

	/// Puts an object on a line of its own, with a line to keep writing on after it.
	private func insertObject(_ kind: NoteParagraph.Kind, _ attachment: NSTextAttachment? = nil, replacing typed: NSRange? = nil) {
		let range = typed ?? selectedRange
		let paragraphRange = paragraphRange(at: range.location)
		let leaves = paragraphRange.length - 1 - range.length
		let object = NSMutableAttributedString()
		if kind == .photo, let attachment { object.append(NoteMarkdown.object(attachment)) }
		if kind == .table { object.append(NoteMarkdown.object(TableAttachment(table: .empty()))) }
		object.append(NSAttributedString(string: "\n"))
		object.addAttribute(.noteParagraph, value: NoteParagraph(kind: kind), range: NSRange(location: 0, length: object.length))
		NoteStyler.style(object, in: NSRange(location: 0, length: object.length))

		let isLast = NSMaxRange(paragraphRange) == string.length
		if leaves == 0 {
			if isLast || kind == .divider { object.append(attributed("\n", .text)) }
			replace(paragraphRange, with: object, caret: NSRange(location: paragraphRange.location + (kind == .divider ? 1 : 0), length: 0))
		} else {
			if isLast { object.append(attributed("\n", .text)) }
			replace(NSRange(location: NSMaxRange(paragraphRange), length: 0), with: object, caret: NSRange(location: NSMaxRange(paragraphRange), length: 0))
		}
		layoutIfNeeded()
	}

	func insertTable() { insertObject(.table); becomeFirstResponder(); focusTable() }
	func insertDivider() { insertObject(.divider) }
	/// Photos picked together are one carousel.
	func insertPhotos(_ references: [String]) {
		guard !references.isEmpty else { return }
		insertObject(.photo, PhotoAttachment(items: references.map { .init(reference: $0) }))
	}

	private func focusTable() {
		layoutIfNeeded()
		(object(in: paragraphRange(at: selectedRange.location))?.view as? TableView)?.focus(row: 0, column: 0)
	}

	func insertLocation(_ place: EditorLocationLink.Place) {
		let markdown = EditorLocationLink.markdown(for: place)
		let chip = NSMutableAttributedString(attributedString: NoteMarkdown.inline(markdown + " "))
		let range = editable(selectedRange)
		replace(range, with: chip, caret: NSRange(location: range.location + chip.length, length: 0))
	}

	// MARK: - Clipboard

	/// Pasted text is read as markdown. A single line joins the paragraph it lands in.
	func insertMarkdown(_ source: String, in range: NSRange) {
		let text = NoteMarkdown.attributed(from: source)
		NoteStyler.style(text, in: NSRange(location: 0, length: text.length))
		let first = paragraph(at: range.location)
		let isSingle = (text.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0)).length == text.length
		if isSingle, (text.attribute(.noteParagraph, at: 0, effectiveRange: nil) as? NoteParagraph)?.kind == .text {
			text.deleteCharacters(in: NSRange(location: text.length - 1, length: 1))
			replace(range, with: text, caret: NSRange(location: range.location + text.length, length: 0))
			return
		}
		let start = paragraphRange(at: range.location)
		let end = paragraphRange(at: NSMaxRange(range))
		let head = NSMutableAttributedString(attributedString: textStorage.attributedSubstring(from: NSRange(location: start.location, length: range.location - start.location)))
		if head.length > 0 { head.append(attributed("\n", first)) }
		let tail = textStorage.attributedSubstring(from: NSRange(location: NSMaxRange(range), length: NSMaxRange(end) - NSMaxRange(range)))
		let out = NSMutableAttributedString(attributedString: head)
		out.append(text)
		let caret = start.location + out.length - 1
		// Below a photo or a table there is always a line to write on.
		let endsInObject = (text.attribute(.noteParagraph, at: text.length - 1, effectiveRange: nil) as? NoteParagraph)?.isObject == true
		if tail.length > 1 || (endsInObject && NSMaxRange(end) == string.length) { out.append(tail) }
		replace(NSRange(location: start.location, length: NSMaxRange(end) - start.location), with: out, caret: NSRange(location: caret, length: 0))
	}

	override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
		if blocks != nil, [#selector(copy(_:)), #selector(cut(_:))].contains(action) { return true }
		if action == #selector(paste(_:)), UIPasteboard.general.hasImages || UIPasteboard.general.contains(pasteboardTypes: NoteClipboard.movieTypes) { return true }
		return super.canPerformAction(action, withSender: sender)
	}

	/// Whole paragraphs are copied as markdown, words without the mark of the paragraph
	/// they stood in, and part of a code block as the code alone.
	func copied(_ range: NSRange) -> String {
		let text = textStorage.attributedSubstring(from: range), kind = paragraph(at: range.location).kind
		if blocks != nil || text.string.contains("\n") || paragraph(at: range.location).isObject { return NoteMarkdown.markdown(from: text) }
		return kind == .code ? text.string.replacingOccurrences(of: noteLineSeparator, with: "\n") : NoteMarkdown.inlineMarkdown(text)
	}

	override func copy(_ sender: Any?) { copy(as: .formatted) }

	func copy(as format: EditorCopyFormat) {
		let range = target
		guard range.length > 0 || blocks != nil else { return }
		let text = NSMutableAttributedString(attributedString: textStorage.attributedSubstring(from: range))
		// Words out of a list are only words.
		if blocks == nil, !text.string.contains("\n"), paragraph(at: range.location).isList || paragraph(at: range.location).kind == .quote {
			text.addAttribute(.noteParagraph, value: NoteParagraph.text, range: NSRange(location: 0, length: text.length))
		}
		NoteClipboard.write(markdown: copied(range), text: text, format: format)
		if blocks != nil { onCopyBlocks?(format) }
	}

	override func cut(_ sender: Any?) {
		if blocks != nil { copy(sender); deleteBlocks(); return }
		guard selectedRange.length > 0 else { return }
		copy(sender)
		mergeReplacing(editable(selectedRange), with: "")
	}

	override func paste(_ sender: Any?) {
		let pictures = UIPasteboard.general.itemProviders.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) || $0.hasItemConformingToTypeIdentifier(UTType.movie.identifier) }
		guard let text = NoteClipboard.markdown ?? NoteClipboard.words(UIPasteboard.general.string, besidePictures: !pictures.isEmpty) else {
			if pictures.isEmpty { super.paste(sender) } else { insertPhotos(from: pictures) }
			return
		}
		if let range = blocks {
			leaveBlocks()
			selectedRange = NSRange(location: NSMaxRange(range) - 1, length: 0)
			insertMarkdown("\n" + text, in: selectedRange)
			return
		}
		// An address pasted over words links them.
		let range = editable(selectedRange)
		if paragraph(at: range.location).kind == .code, !string.substring(with: range).contains("\n") {
			let code = Self.codeLines(text)
			replace(range, with: attributed(code, paragraph(at: range.location)), caret: NSRange(location: range.location + (code as NSString).length, length: 0))
			return
		}
		if range.length > 0, !string.substring(with: range).contains("\n"), let url = LinkDetector.url(pasted: text) { setLink(url.absoluteString, on: range); return }
		insertMarkdown(text, in: range)
	}

	// MARK: - Keys

	override var keyCommands: [UIKeyCommand]? {
		func command(_ input: String, _ flags: UIKeyModifierFlags, _ action: Selector) -> UIKeyCommand {
			let command = UIKeyCommand(input: input, modifierFlags: flags, action: action)
			command.wantsPriorityOverSystemBehavior = true
			return command
		}
		var commands = [
			command("b", .command, #selector(bold_)), command("i", .command, #selector(italic_)),
			command("b", [.command, .shift], #selector(body_)), command("t", [.command, .shift], #selector(title_)),
			command("h", [.command, .shift], #selector(header_)), command("j", [.command, .shift], #selector(subheader_)),
			command("l", [.command, .shift], #selector(checklist_)), command("k", .command, #selector(link_)), command("c", [.command, .shift], #selector(copyMarkdown_))
		]
		if usesPointer, !tagSuggestions.isEmpty {
			return commands + [
				command(UIKeyCommand.inputUpArrow, [], #selector(previousTag_)), command(UIKeyCommand.inputDownArrow, [], #selector(nextTag_)),
				command("\t", [], #selector(acceptTag_)), command(UIKeyCommand.inputEscape, [], #selector(closeTags_))
			]
		}
		if paragraph(at: selectedRange.location).isList {
			commands += [command("\t", [], #selector(indent_)), command("\t", .shift, #selector(outdent_))]
		}
		return commands + blockKeyCommands
	}

	@objc private func bold_() { toggle(.noteBold) }
	@objc private func italic_() { toggle(.noteItalic) }
	@objc private func body_() { setKind(.text) }
	@objc private func title_() { setKind(.heading(1)) }
	@objc private func header_() { setKind(.heading(2)) }
	@objc private func subheader_() { setKind(.heading(3)) }
	@objc private func checklist_() { setKind(.checkbox(false)) }
	@objc private func link_() { askForLink() }
	@objc private func copyMarkdown_() { copy(as: .markdown) }
	@objc private func previousTag_() { moveTag(by: -1) }
	@objc private func nextTag_() { moveTag(by: 1) }
	@objc private func acceptTag_() { completeHighlightedTag() }
	@objc private func closeTags_() { closeTags() }
	@objc private func indent_() { indent(by: 1) }
	@objc private func outdent_() { indent(by: -1) }

	// MARK: - Layout

	func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: NSTextLocation, in textElement: NSTextElement) -> NSTextLayoutFragment {
		NoteLayoutFragment(textElement: textElement, range: textElement.elementRange)
	}

	override func layoutSubviews() {
		// Room for the grip, and for the plus too where there is a pointer.
		let side = max(usesPointer ? NoteGutterView.pointerWidth + 8 : NoteGutterView.touchWidth, (bounds.width - 720) / 2)
		// The text system leaves out the space above a note's first paragraph, which for a
		// code block is the top of the block.
		let startsWithCode = textStorage.length > 0 && paragraph(at: 0).kind == .code
		let inset = UIEdgeInsets(top: startsWithCode ? 16 + NoteStyler.codeTop : 16, left: side, bottom: 120, right: side)
		if textContainerInset != inset { textContainerInset = inset }
		if bounds.width != barWidth { barWidth = bounds.width; bar.setNeedsLayout() }
		super.layoutSubviews()
		layOutObjectsAhead()
		// A note given before the first layout keeps the height of an empty one, and cannot be
		// scrolled.
		let height = (textLayoutManager?.usageBoundsForTextContainer.height ?? 0) + inset.top + inset.bottom
		if contentSize.height < height - 1 { contentSize.height = height }
		// With its end on screen the note's height is no longer a guess. A guess that was too
		// large would leave an empty screen after the last line.
		if contentSize.height > height + 1, height > bounds.height, let manager = textLayoutManager,
		   let end = manager.textViewportLayoutController.viewportRange?.endLocation, end.compare(manager.documentRange.endLocation) == .orderedSame {
			contentSize.height = height
		}
		placeObjects()
		updateChrome()
		if menu != nil { placeMenu() }
		let visible = bounds.height - adjustedContentInset.top - adjustedContentInset.bottom
		if abs(visible - visibleHeight) > 1 { scrollTarget = nil }
		if visible < visibleHeight - 1 { keepCaretInView() }
		visibleHeight = visible
	}

	/// The width the whole note was last laid out at, for a note with photos or tables.
	private var laidOutWidth: CGFloat = 0

	/// The text system lays out only what is near the screen and guesses the rest a line at a
	/// time, while a carousel is hundreds of points tall. Scrolling back up, each guess turned
	/// into a carousel above the screen and pushed the note down under the finger. A note with
	/// objects is laid out whole instead: a few milliseconds, once per width.
	private func layOutObjectsAhead() {
		let width = textContainer.size.width
		guard width > 0, width != laidOutWidth, let manager = textLayoutManager else { return }
		laidOutWidth = width
		var hasObjects = false
		textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: textStorage.length)) { value, _, stop in
			if value is NoteObjectAttachment { hasObjects = true; stop.pointee = true }
		}
		if hasObjects { manager.ensureLayout(for: manager.documentRange) }
	}

	/// How often the height changed since the last edit or turn of the run loop.
	private var heightChanges = 0
	private var isLayoutStuck: Bool { heightChanges > 40 }

	/// The text system guesses the height of what it has not laid out. At the end of a note a
	/// guess can move the scroll position, which changes the guess, which moves it again: back
	/// and forth, or further down every time, and the app never leaves that layout. When it
	/// goes on for too long the guesses are replaced by real heights.
	override var contentSize: CGSize {
		get { super.contentSize }
		set {
			guard newValue != super.contentSize else { return }
			if heightChanges == 0 { DispatchQueue.main.async { [weak self] in self?.settleHeight() } }
			heightChanges += 1
			if heightChanges == 20 { layOutEverything() }
			if !isLayoutStuck { super.contentSize = newValue }
		}
	}

	override var contentOffset: CGPoint {
		get { super.contentOffset }
		set {
			if !isLayoutStuck { super.contentOffset = newValue }
		}
	}

	private func layOutEverything() {
		guard let manager = textLayoutManager else { return }
		manager.invalidateLayout(for: manager.documentRange)
		manager.ensureLayout(for: manager.documentRange)
	}

	private func settleHeight() {
		let wasStuck = isLayoutStuck
		heightChanges = 0
		guard wasStuck, let manager = textLayoutManager else { return }
		layOutEverything()
		super.contentSize.height = manager.usageBoundsForTextContainer.height + textContainerInset.top + textContainerInset.bottom
		let end = max(contentSize.height + adjustedContentInset.bottom - bounds.height, -adjustedContentInset.top)
		if contentOffset.y > end, !isDragging { contentOffset.y = end }
		setNeedsLayout()
		if isFirstResponder, let caret = selectedTextRange?.end { reveal(caretRect(for: caret), animated: false) }
	}

	/// The keyboard came up, or grew a bar: the line being written must not end under it.
	private func keepCaretInView() {
		DispatchQueue.main.async { [self] in
			var target: CGRect?
			if isFirstResponder, let caret = selectedTextRange?.end { target = caretRect(for: caret) }
			if let field = focusedObject?.view.focusedField { target = field.convert(field.caretRect(for: field.selectedTextRange?.end ?? field.endOfDocument), to: self) }
			if let target { reveal(target, animated: true) }
		}
	}

	/// The system asks for areas around the caret that can be taller than the screen, a photo
	/// above it included. What has to show is the caret.
	override func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
		if isFirstResponder, let end = selectedTextRange?.end {
			let caret = caretRect(for: end)
			if caret.minY.isFinite, caret.midY >= rect.minY, caret.midY <= rect.maxY { return reveal(caret, animated: animated) }
		}
		reveal(rect, animated: animated)
	}

	/// Every request to show the caret or a block ends here and counts from where the text is
	/// already scrolling to. Otherwise two requests with different ideas of the place send the
	/// text one way and back.
	func reveal(_ rect: CGRect, animated: Bool) {
		guard rect.minY.isFinite, rect.height.isFinite, !isDragging else { return }
		let now = CACurrentMediaTime()
		let start = scrollTarget.flatMap { $0.until > now ? $0.y : nil } ?? contentOffset.y
		let top = start + adjustedContentInset.top, bottom = start + bounds.height - adjustedContentInset.bottom
		let margin: CGFloat = 16
		var y = start
		if rect.maxY + margin > bottom { y = start + min(rect.maxY + margin - bottom, max(rect.minY - top - margin, 0)) }
		if rect.minY < top { y = start - (top - rect.minY) - margin }
		y = min(max(y, -adjustedContentInset.top), max(contentSize.height + adjustedContentInset.bottom - bounds.height, -adjustedContentInset.top))
		guard abs(y - start) > 0.5 else { return }
		setContentOffset(CGPoint(x: contentOffset.x, y: y), animated: animated)
		// After the call, which reports the scroll it replaces as ended. The end is not always
		// reported, so the target also expires.
		scrollTarget = animated ? (y, now + 0.5) : nil
	}

	/// Scrolls to where the next paragraph begins, below the top of the view, or back to where
	/// the one at the top or the one before it begins. Empty lines are passed over, and a
	/// paragraph taller than the view is crossed a screen at a time. With `headings`, only
	/// titles count, and it goes straight to the next one, or to the end or the start where
	/// there is none. Only the paragraphs it passes are laid out, and nothing is read until it
	/// is called. Gives where it scrolls to, or nil when it stays.
	@discardableResult
	func scrollToParagraph(forward: Bool, headings: Bool = false) -> CGFloat? {
		guard let manager = textLayoutManager, !isDragging else { return nil }
		let page = bounds.height - adjustedContentInset.top - adjustedContentInset.bottom
		guard page > 0 else { return nil }
		let now = CACurrentMediaTime()
		let start = scrollTarget.flatMap { $0.until > now ? $0.y : nil } ?? contentOffset.y
		let margin: CGFloat = 12
		// The line a paragraph lands on, in the text container's space.
		let top = start + adjustedContentInset.top - textContainerInset.top + margin
		func isWritten(_ fragment: NSTextLayoutFragment) -> Bool {
			guard let text = (fragment.textElement as? NSTextParagraph)?.attributedString else { return !headings }
			if headings {
				guard text.length > 0, let paragraph = text.attribute(.noteParagraph, at: 0, effectiveRange: nil) as? NoteParagraph, case .heading = paragraph.kind else { return false }
			}
			return !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		}
		var landing: CGFloat?
		if let here = manager.textLayoutFragment(for: CGPoint(x: 0, y: max(top, 0))) {
			if !forward, here.layoutFragmentFrame.minY < top - margin, isWritten(here) {
				landing = here.layoutFragmentFrame.minY
			} else {
				let options: NSTextLayoutFragment.EnumerationOptions = forward ? [.ensuresLayout] : [.reverse, .ensuresLayout]
				manager.enumerateTextLayoutFragments(from: here.rangeInElement.location, options: options) { fragment in
					let minY = fragment.layoutFragmentFrame.minY
					// One that already sits about where it would land counts as the one at the top.
					if forward ? minY <= top + margin : minY >= top - margin { return true }
					guard isWritten(fragment) else { return true }
					landing = minY
					return false
				}
			}
		}
		let step = page - 48
		var y = landing.map { $0 + textContainerInset.top - adjustedContentInset.top - margin } ?? (forward ? .infinity : -.infinity)
		if !headings { y = forward ? min(y, start + step) : max(y, start - step) }
		y = min(max(y, -adjustedContentInset.top), max(contentSize.height + adjustedContentInset.bottom - bounds.height, -adjustedContentInset.top))
		guard abs(y - start) > 0.5 else { return nil }
		setContentOffset(CGPoint(x: contentOffset.x, y: y), animated: true)
		scrollTarget = (y, now + 0.5)
		return y
	}

	func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { scrollTarget = nil }
	func scrollViewDidScroll(_ scrollView: UIScrollView) { followTags() }
	func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { scrollTarget = nil }

	private var waitsForViewport = false

	/// Puts every visible object's view over the space its character reserves.
	private func placeObjects() {
		guard let manager = textLayoutManager, let viewport = manager.textViewportLayoutController.viewportRange else {
			// A note that has just opened is laid out before the text system knows what is on
			// screen, and nothing lays it out again until it scrolls: the photos at the top
			// stayed empty until then. Placed again on the next turn.
			if !waitsForViewport {
				waitsForViewport = true
				DispatchQueue.main.async { [weak self] in
					self?.waitsForViewport = false
					self?.setNeedsLayout()
				}
			}
			return
		}
		var visible: Set<ObjectIdentifier> = []
		var labels = 0
		manager.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
			if fragment.rangeInElement.location.compare(viewport.endLocation) != .orderedAscending { return false }
			guard let text = (fragment.textElement as? NSTextParagraph)?.attributedString, text.length > 0, let start = fragment.textElement?.elementRange?.location,
				  let paragraph = text.attribute(.noteParagraph, at: 0, effectiveRange: nil) as? NoteParagraph else { return true }
			if paragraph.kind == .code, let line = fragment.textLineFragments.first {
				let label = self.codeLabel(labels)
				labels += 1
				label.location = manager.offset(from: manager.documentRange.location, to: start)
				label.show(CodeLanguage.title(paragraph.language), at: CGPoint(
					x: self.textContainerInset.left + 4,
					y: self.textContainerInset.top + fragment.layoutFragmentFrame.minY + line.typographicBounds.minY - NoteStyler.codeTop + 5
				))
			}
			guard paragraph.isObject else { return true }
			text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
				guard let attachment = value as? NoteObjectAttachment, let location = manager.location(start, offsetBy: range.location) else { return }
				let frame = fragment.frameForTextAttachment(at: location)
				guard frame.width > 0 else { return }
				visible.insert(ObjectIdentifier(attachment))
				let view = self.view(for: attachment)
				let target = frame.offsetBy(dx: fragment.layoutFragmentFrame.minX + self.textContainerInset.left, dy: fragment.layoutFragmentFrame.minY + self.textContainerInset.top)
				if view.frame != target { view.frame = target; view.setNeedsLayout() }
				if let photos = view as? PhotoView {
					// Where the page is wider than its text, the photos end with the text.
					let margin = self.bounds.width - target.maxX
					photos.margin = margin < 60 ? margin : 0
				}
				view.isHidden = false
			}
			return true
		}
		for (id, entry) in objectViews where !visible.contains(id) { entry.view.isHidden = true }
		dropDistantViews()
		for label in codeLabels.dropFirst(labels) { label.isHidden = true }
	}

	/// A note can hold hundreds of photos and tables. The views of the ones scrolled far away
	/// are made again when they come back.
	private func dropDistantViews() {
		guard objectViews.count > 60, drag == nil else { return }
		let middle = bounds.midY
		let hidden = objectViews.filter { $0.value.view.isHidden && !$0.value.view.isInSelection && $0.value.view.focusedField == nil }
		for (id, entry) in hidden.sorted(by: { abs($0.value.view.frame.midY - middle) > abs($1.value.view.frame.midY - middle) }).prefix(objectViews.count - 30) {
			entry.view.removeFromSuperview()
			objectViews[id] = nil
		}
	}

	/// One name per code block on screen, used again for the next ones that scroll in.
	private func codeLabel(_ index: Int) -> CodeLabel {
		if index < codeLabels.count { return codeLabels[index] }
		let label = CodeLabel()
		label.addAction(UIAction { [weak self, weak label] _ in label.map { self?.openLanguageMenu(at: $0.location, from: $0) } }, for: .touchUpInside)
		codeLabels.append(label)
		if highlight.superview === self { insertSubview(label, belowSubview: highlight) } else { addSubview(label) }
		return label
	}

	func view(for attachment: NoteObjectAttachment) -> NoteObjectView {
		if let known = objectViews[ObjectIdentifier(attachment)] { return known.view }
		let view = attachment.makeView()
		objectViews[ObjectIdentifier(attachment)] = (attachment, view)
		view.onSizeChange = { [weak self, weak attachment] in attachment.map { self?.relayout($0) } }
		view.history = objectHistory
		view.accessory = inputAccessoryView
		view.onWillEdit = { [weak self, weak attachment] key in attachment.map { self?.objectWillChange($0, key: key) } }
		view.onEdit = { [weak self] in self?.onEdit?(); self?.onSelection?() }
		view.onSelect = { [weak self] in self?.selectCurrentBlock() }
		view.onMenu = { [weak self, weak view] commands in self?.openMenu(commands, for: view) }
		view.onCloseMenu = { [weak self] in self?.closeMenu() }
		view.onLeave = { [weak self, weak attachment] direction in attachment.map { self?.leave($0, direction) } }
		if let photos = view as? PhotoView, let attachment = attachment as? PhotoAttachment {
			photos.onAdd = { [weak self, weak photos] in self?.askForPhotos(joining: photos?.attachment) { photos?.add($0) } }
			photos.onOpen = { [weak self, weak attachment] index in attachment.map { self?.showFullScreen($0, at: index) } }
			photos.onEmpty = { [weak self, weak attachment] in
				guard let self, let attachment, let location = self.location(of: attachment) else { return }
				self.selectBlocks(self.paragraphRange(at: location))
				self.deleteBlocks()
			}
			photos.onContextMenu = { [weak self, weak photos] index in photos.flatMap { self?.contextMenu(for: $0, at: index) } }
			let lift = LiftPress(target: self, action: #selector(liftObject))
			lift.minimumPressDuration = 0.5
			lift.noteIsMoving = { [weak self] in self.map { $0.isDragging || $0.isDecelerating } ?? false }
			lift.delegate = self
			photos.addGestureRecognizer(lift)
		}
		if highlight.superview === self { insertSubview(view, belowSubview: highlight) } else { addSubview(view) }
		return view
	}

	private func showFullScreen(_ photos: PhotoAttachment, at index: Int) {
		if MediaReferenceResolver.isVideo(photos.items[index].reference) { play(photos.items[index]); return }
		let isPhoto = photos.items.map { !MediaReferenceResolver.isVideo($0.reference) }
		let items = zip(photos.items, isPhoto).filter(\.1).map { FullScreenGalleryItem(reference: $0.0.reference, caption: $0.0.caption) }
		let viewer = FullScreenGalleryViewController(items: items, startIndex: isPhoto[..<index].filter { $0 }.count) { NotePicture.load($0, maxPixels: 3000, $1) }
		viewer.modalPresentationStyle = .overFullScreen
		viewer.modalTransitionStyle = .crossDissolve
		presenter?.present(viewer, animated: true)
	}

	func attachment(in range: NSRange) -> NoteObjectAttachment? {
		var found: NoteObjectAttachment?
		textStorage.enumerateAttribute(.attachment, in: range) { value, _, stop in
			if let value = value as? NoteObjectAttachment { found = value; stop.pointee = true }
		}
		return found
	}

	func object(in range: NSRange) -> (attachment: NoteObjectAttachment, view: NoteObjectView)? { attachment(in: range).map { ($0, view(for: $0)) } }

	func location(of attachment: NoteObjectAttachment) -> Int? {
		var found: Int?
		textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: textStorage.length)) { value, range, stop in
			if (value as? NoteObjectAttachment) === attachment { found = range.location; stop.pointee = true }
		}
		return found
	}

	func relayout(_ attachment: NoteObjectAttachment) {
		guard let location = location(of: attachment) else { return }
		textStorage.edited(.editedAttributes, range: NSRange(location: location, length: 1), changeInLength: 0)
		// What comes after the object moved with it. Laid out again only where it changed, the
		// blocks below kept their old place: the next photo stood on this one and the text
		// between them was lost.
		if let manager = textLayoutManager, let start = manager.location(manager.documentRange.location, offsetBy: location),
		   let rest = NSTextRange(location: start, end: manager.documentRange.endLocation) {
			manager.invalidateLayout(for: rest)
			manager.ensureLayout(for: rest)
		}
		heightChanges = min(heightChanges, 1)
		setNeedsLayout()
		layoutIfNeeded()
	}

	private func leave(_ attachment: NoteObjectAttachment, _ direction: Int) {
		guard let location = location(of: attachment) else { return }
		let range = paragraphRange(at: location)
		becomeFirstResponder()
		if direction > 0 {
			if NSMaxRange(range) >= string.length {
				replace(NSRange(location: NSMaxRange(range), length: 0), with: attributed("\n", .text), caret: NSRange(location: NSMaxRange(range), length: 0))
			}
			selectedRange = NSRange(location: NSMaxRange(range), length: 0)
		} else if range.location > 0 {
			selectedRange = NSRange(location: range.location - 1, length: 0)
		} else {
			replace(NSRange(location: 0, length: 0), with: attributed("\n", .text), caret: NSRange(location: 0, length: 0))
		}
	}

	private func updateObjectSelection() {
		let selection = selectedRange
		for entry in objectViews.values where !entry.view.isHidden || entry.view.isInSelection {
			entry.view.isInSelection = selection.length > 0 && location(of: entry.attachment).map { NSLocationInRange($0, selection) } == true
		}
	}

	// MARK: - Touches on objects, checkboxes, chips and links

	/// Photos and tables answer touches themselves, and a chip opens through the host: the
	/// system's "Copy Image" menu and preview are for none of them.
	func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
		if case .textAttachment = textItem.content { return nil }
		return .init(menu: defaultMenu)
	}

	func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
		if case .textAttachment = textItem.content { return nil }
		return defaultAction
	}

	private func photo(at point: CGPoint) -> PhotoView? {
		objectViews.values.lazy.compactMap { $0.view as? PhotoView }
			.first { !$0.isHidden && $0.frame.insetBy(dx: -8, dy: -8).contains(point) && $0.isGrip($0.convert(point, from: self)) }
	}

	private enum Target { case checkbox(NSRange), link(URL) }

	private func target(at point: CGPoint) -> Target? {
		guard let position = closestPosition(to: point) else { return nil }
		let location = offset(from: beginningOfDocument, to: position)
		guard location < textStorage.length else { return nil }
		let range = paragraphRange(at: location)
		let paragraph = paragraph(at: location)
		if case .checkbox = paragraph.kind, let start = self.position(from: beginningOfDocument, offset: range.location) {
			let line = super.caretRect(for: start)
			if point.x < line.minX, point.x > line.minX - 44, abs(point.y - line.midY) < 24 { return .checkbox(range) }
		}
		for candidate in [location, location - 1] where candidate >= range.location && candidate < NSMaxRange(range) - 1 {
			guard let link = textStorage.attribute(.noteLink, at: candidate, effectiveRange: nil) as? String ?? textStorage.attribute(.noteAddress, at: candidate, effectiveRange: nil) as? String, let url = URL(string: link),
				  let start = self.position(from: beginningOfDocument, offset: candidate), let end = self.position(from: start, offset: 1),
				  let character = textRange(from: start, to: end), firstRect(for: character).insetBy(dx: -2, dy: -4).contains(point) else { continue }
			return .link(url)
		}
		return nil
	}

	func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
		// Holding lifts the photo, not its caption or its buttons.
		guard let lift = recognizer as? UILongPressGestureRecognizer, lift !== anyTouch, let photos = lift.view as? PhotoView else { return true }
		return !(touch.view is UITextView) && !(touch.view is UIControl) && !photos.isGrip(touch.location(in: photos))
	}

	func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
		recognizer === anyTouch || other === anyTouch
	}

	/// A touch in the text ends a menu or a block selection, wherever the caret then goes.
	@objc private func handleAnyTouch() {
		guard anyTouch.state == .began else { return }
		closeMenu()
		leaveBlocks()
	}

	/// A photo, a table or the language of a code block.
	private func isOnSomething(_ point: CGPoint) -> Bool {
		codeLabels.contains { !$0.isHidden && $0.frame.contains(point) } || objectViews.values.contains { !$0.view.isHidden && $0.view.point(inside: convert(point, to: $0.view), with: nil) }
	}

	override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
		// A photo is not lifted while the note moves.
		if recognizer is LiftPress, isDragging || isDecelerating { return false }
		// The text view is also the delegate of the hold on a photo, which it would refuse.
		if recognizer === anyTouch || recognizer === taps || recognizer.view !== self { return true }
		let point = recognizer.location(in: self)
		// The text's own taps and presses stay out of photos and tables; scrolling does not.
		if !(recognizer is UIPanGestureRecognizer), recognizer !== objectTap, codeLabels.contains(where: { !$0.isHidden && $0.frame.contains(point) }) { return false }
		if !isOwn(recognizer), !(recognizer is UIPanGestureRecognizer), objectViews.values.contains(where: { !$0.view.isHidden && $0.view.point(inside: convert(point, to: $0.view), with: nil) }) { return false }
		if recognizer === gripPan {
			// A photo is resized sideways. A drag up or down that starts on its corner, or a
			// finger that lands there while the note moves, scrolls the note.
			if isDragging || isDecelerating { return false }
			var moved = gripPan.translation(in: self)
			if moved == .zero { moved = gripPan.velocity(in: self) }
			if abs(moved.x) < abs(moved.y) { return false }
			return photo(at: CGPoint(x: point.x - moved.x, y: point.y - moved.y)) != nil
		}
		if recognizer === objectTap { return target(at: point) != nil }
		return super.gestureRecognizerShouldBegin(recognizer)
	}

	func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
		let point = recognizer.location(in: self)
		if recognizer === gripPan { return !isDragging && !isDecelerating && photo(at: point) != nil }
		return recognizer === objectTap && other is UITapGestureRecognizer && target(at: point) != nil
	}

	@objc private func handleTap() {
		switch target(at: objectTap.location(in: self)) {
		case .checkbox(let range):
			var paragraph = paragraph(at: range.location)
			guard case .checkbox(let on) = paragraph.kind else { return }
			paragraph.kind = .checkbox(!on)
			setParagraphs([(range, paragraph)])
			UIImpactFeedbackGenerator(style: .light).impactOccurred()
		case .link(let url): onOpenURL?(url)
		case nil: break
		}
	}

	@objc private func handleGrip() {
		switch gripPan.state {
		case .began:
			let point = gripPan.location(in: self), moved = gripPan.translation(in: self)
			guard let view = photo(at: CGPoint(x: point.x - moved.x, y: point.y - moved.y)) else { return }
			let width = bounds.width - textContainerInset.left - textContainerInset.right
			resizing = (view.attachment, view.attachment.fraction, view.attachment.items.count > 1 ? view.beginResizing() : 1 / width, view)
		case .changed:
			guard let resizing else { return }
			var fraction = min(max(resizing.start + gripPan.translation(in: self).x * resizing.rate, PhotoAttachment.minimumFraction), 1)
			if let snap = PhotoAttachment.snaps.min(by: { abs($0 - fraction) < abs($1 - fraction) }), abs(snap - fraction) < 0.03 { fraction = snap }
			guard fraction != resizing.photo.fraction else { return }
			if PhotoAttachment.snaps.contains(fraction) { UISelectionFeedbackGenerator().selectionChanged() }
			resizing.photo.fraction = fraction
			relayout(resizing.photo)
		case .ended, .cancelled, .failed:
			guard let resizing else { return }
			self.resizing = nil
			resize(resizing.photo, to: resizing.photo.fraction, from: resizing.start)
			resizing.view.endResizing()
		default: break
		}
	}

	private func resize(_ photo: PhotoAttachment, to fraction: CGFloat, from old: CGFloat) {
		undoManager?.registerUndo(withTarget: self) { $0.resize(photo, to: old, from: fraction) }
		photo.fraction = fraction
		relayout(photo)
		onEdit?()
		onSelection?()
	}
}

/// Notices a touch and never gets in the way of another gesture.
private final class PassiveTouch: UILongPressGestureRecognizer {
	override init(target: Any?, action: Selector?) {
		super.init(target: target, action: action)
		minimumPressDuration = 0
	}

	override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
	override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}

/// Holding a photo: the text's own presses wait for it, not the other way round.
private final class LiftPress: UILongPressGestureRecognizer {
	/// Where the finger came down, on the screen. Scrolling carries the photo along under the
	/// finger, so in the photo itself the finger seems to hold still, and the hold lifted the
	/// photo in the middle of a scroll.
	private var start: CGPoint?

	/// Whether the note is scrolling or gliding. A finger that lands on a photo to stop or carry
	/// on a scroll is scrolling, even if it then rests a moment.
	var noteIsMoving: (() -> Bool)?

	override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
		super.touchesBegan(touches, with: event)
		start = touches.first?.location(in: nil)
		if noteIsMoving?() == true { state = .failed }
	}

	override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
		super.touchesMoved(touches, with: event)
		guard state == .possible, let start, let point = touches.first?.location(in: nil) else { return }
		if hypot(point.x - start.x, point.y - start.y) > allowableMovement { state = .failed }
	}

	override func reset() {
		super.reset()
		start = nil
	}

	override func shouldRequireFailure(of other: UIGestureRecognizer) -> Bool { return false }
	override func canBePrevented(by other: UIGestureRecognizer) -> Bool { return false }
	override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { return other.view is NoteTextView && !(other is UIPanGestureRecognizer) && !(other is PassiveTouch) }
}
