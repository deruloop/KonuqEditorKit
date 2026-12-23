import SwiftUI

/// One note: its text as markdown, and what a host can do to it.
@MainActor
public final class NoteEditorModel: ObservableObject {
	let textView = NoteTextView()

	/// Goes up with every change the person makes, undo included. Read `markdown` after it to
	/// save the note; loading a note does not change it.
	@Published public private(set) var revision = 0
	@Published public private(set) var canUndo = false
	@Published public private(set) var canRedo = false
	/// Whether the note, a table cell or a caption has the keyboard.
	@Published public private(set) var isEditing = false

	/// When the note was written. The photo sheet opens on this day when the text names none,
	/// and "yesterday" counts from it.
	public var noteDate: Date? { didSet { textView.noteDate = noteDate } }
	/// Tags offered while one is typed, in this order. The note's own come after them.
	public var knownTags: [String] = [] { didSet { textView.knownTags = knownTags } }

	/// A link, an address or a place was tapped.
	public var onOpenURL: ((URL) -> Void)?
	/// Lets the person link another note: show them, then call `insert` with the link.
	public var onLinkToNote: (() -> Void)? { didSet { textView.onLinkToNote = onLinkToNote } }
	/// Offers to send blocks to another note, as markdown.
	public var onSendBlocks: ((String) -> Void)? { didSet { textView.onSendBlocks = onSendBlocks } }
	/// Whole blocks were copied, for a host that says so.
	public var onCopyBlocks: ((EditorCopyFormat) -> Void)? { didSet { textView.onCopyBlocks = onCopyBlocks } }
	/// The person typed or moved the caret while words were dictated: start a new transcript.
	public var onDictationInterrupted: (() -> Void)? { didSet { textView.onDictationInterrupted = onDictationInterrupted } }

	/// Replaces the editor's own photo picker. Hand back media references.
	public var onRequestPhotos: ((@escaping ([String]) -> Void) -> Void)? { didSet { textView.onRequestPhotos = onRequestPhotos } }
	/// Replaces the editor's own place search.
	public var onRequestPlace: ((@escaping (EditorLocationLink.Place) -> Void) -> Void)? { didSet { textView.onRequestPlace = onRequestPlace } }

	private var loaded: (markdown: String, revision: Int)?

	public init(markdown: String = "") {
		textView.onEdit = { [weak self] in self?.revision += 1 }
		textView.onSelection = { [weak self] in self?.refresh() }
		textView.onOpenURL = { [weak self] in self?.onOpenURL?($0) }
		load(markdown)
	}

	/// Shows a note. The one it already shows, not changed since, keeps its caret and its
	/// steps of undo.
	public func load(_ markdown: String) {
		if let loaded, loaded == (markdown, revision) { return }
		textView.load(markdown)
		loaded = (markdown, revision)
		refresh()
	}

	public var markdown: String { textView.markdown }

	/// Nothing written and nothing added.
	public var isEmpty: Bool { textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !textView.hasObjects }

	private func refresh() {
		// Asked from inside a layout or a SwiftUI update at times: publish after it.
		DispatchQueue.main.async { [self] in
			func set(_ path: ReferenceWritableKeyPath<NoteEditorModel, Bool>, _ value: Bool) {
				if self[keyPath: path] != value { self[keyPath: path] = value }
			}
			set(\.canUndo, textView.undoManager?.canUndo ?? false)
			set(\.canRedo, textView.undoManager?.canRedo ?? false)
			set(\.isEditing, textView.isFirstResponder || textView.focusedObject != nil)
		}
	}

	public func undo() { textView.undoManager?.undo(); refresh() }
	public func redo() { textView.undoManager?.redo(); refresh() }

	/// Puts the caret at the end of the first line, where a title goes, or of the note.
	public func focus(atEnd: Bool = false) { textView.focus(atEnd: atEnd) }
	/// Closes the keyboard, if this note has it.
	public func endEditing() { textView.closeKeyboard() }

	/// Writes markdown at the caret, or at the end of a note that was never touched.
	public func insert(_ markdown: String) { textView.insertAtCaret(markdown) }

	/// The transcript so far. Each call replaces the words of the one before, until
	/// `endDictation`.
	public func dictate(_ text: String) { textView.dictate(text) }
	public func endDictation() { textView.dictation = nil }
	/// A new line, as Return makes one.
	public func startNewLine() { textView.startNewLine() }

	/// Scrolls to where the next paragraph begins, below the top of the note. Empty lines are
	/// passed over, and a paragraph taller than the note moves a screen at a time.
	public func scrollToNextParagraph() { textView.scrollToParagraph(forward: true) }
	/// Scrolls back to where the paragraph at the top of the note begins, or the one before it.
	public func scrollToPreviousParagraph() { textView.scrollToParagraph(forward: false) }
	/// Scrolls to the next title below the top of the note, of any level, or to the end where
	/// there is none.
	public func scrollToNextHeading() { textView.scrollToParagraph(forward: true, headings: true) }
	/// Scrolls back to the title of the part at the top of the note, or the one before it, or to
	/// the start where there is none.
	public func scrollToPreviousHeading() { textView.scrollToParagraph(forward: false, headings: true) }

	/// Whether the bar that shows how far the note is scrolled, and that can be dragged, appears.
	/// True by default.
	public var showsScrollIndicator: Bool {
		get { textView.showsVerticalScrollIndicator }
		set { if textView.showsVerticalScrollIndicator != newValue { textView.showsVerticalScrollIndicator = newValue } }
	}
}

public struct NoteEditor: View {
	private let model: NoteEditorModel
	private let focusesOnAppear: Bool
	private let bottomInset: CGFloat

	/// - Parameter bottomInset: The height of what the host draws over the bottom of the note.
	///   Text runs under it, and the line being written stays above it.
	public init(_ model: NoteEditorModel, focusesOnAppear: Bool = false, bottomInset: CGFloat = 0) {
		self.model = model
		self.focusesOnAppear = focusesOnAppear
		self.bottomInset = bottomInset
	}

	public var body: some View { Representable(model: model, focusesOnAppear: focusesOnAppear, bottomInset: bottomInset) }

	private struct Representable: UIViewRepresentable {
		let model: NoteEditorModel
		let focusesOnAppear: Bool
		let bottomInset: CGFloat

		func makeUIView(context: Context) -> NoteEditorView {
			if focusesOnAppear { model.focus() }
			return NoteEditorView(model.textView)
		}

		func updateUIView(_ view: NoteEditorView, context: Context) {
			if view.text.contentInset.bottom != bottomInset { view.text.contentInset.bottom = bottomInset }
		}
	}
}
