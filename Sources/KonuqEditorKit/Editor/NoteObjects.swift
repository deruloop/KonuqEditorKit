import UIKit

/// An object in the text: one character that reserves space, and one view the editor keeps
/// over that space. The view is made once and only moved, so a table cell keeps the
/// keyboard and a resize keeps the finger while the text around them is laid out again.
class NoteObjectAttachment: NSTextAttachment {
	init() {
		super.init(data: nil, ofType: nil)
		// Nothing is drawn by the text system; without this it draws a file icon.
		image = UIImage()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	func makeView() -> NoteObjectView { fatalError("Subclasses make their view") }
	func size(forWidth width: CGFloat) -> CGSize { .zero }
	/// Everything the object holds, taken before a change and put back by undo.
	var snapshot: Any { get { () } set {} }

	override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect, glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
		CGRect(origin: .zero, size: size(forWidth: textContainer.map { $0.size.width - 2 * $0.lineFragmentPadding } ?? lineFrag.width))
	}

	override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: NSTextLocation, textContainer: NSTextContainer?, proposedLineFragment: CGRect, position: CGPoint) -> CGRect {
		CGRect(origin: .zero, size: size(forWidth: textContainer.map { $0.size.width - 2 * $0.lineFragmentPadding } ?? proposedLineFragment.width))
	}
}

class NoteObjectView: UIView {
	/// The object's size changed from the inside (a cell grew): lay the text out again.
	var onSizeChange: (() -> Void)?
	/// The object's content is about to change. Changes with the same key in a row are one
	/// step of undo; nil is always a step of its own.
	var onWillEdit: ((String?) -> Void)?
	/// The object's content changed.
	var onEdit: (() -> Void)?
	/// Escape in one of its fields: the object itself becomes what is selected.
	var onSelect: (() -> Void)?
	/// The note's bar over the keyboard, for the fields inside the object.
	var accessory: UIView?
	/// The note's undo history, for the fields inside the object.
	var history: UndoManager?
	/// The caret leaves the object: -1 to the text above, 1 to the text below.
	var onLeave: ((Int) -> Void)?

	/// Opens the note's menu with what can be done to a part of the object.
	var onMenu: (([NoteCommand]) -> Void)?
	var onCloseMenu: (() -> Void)?
	/// The menu opened by `onMenu`, while it is open.
	weak var openedMenu: NoteMenuView?
	/// What that menu belongs to, in the object's own coordinates.
	var menuAnchor: CGRect { bounds }
	func menuDidClose() {}

	/// Shows the attachment again after undo changed it.
	func reload() {}
	/// The field being written in, if any.
	var focusedField: UITextView? { nil }

	private let tintView = UIView()

	var isInSelection = false {
		didSet {
			guard isInSelection != oldValue else { return }
			tintView.backgroundColor = KonuqEditor.theme.accent.withAlphaComponent(0.28)
			tintView.isUserInteractionEnabled = false
			tintView.frame = bounds
			tintView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
			isInSelection ? addSubview(tintView) : tintView.removeFromSuperview()
		}
	}
}

/// Stands in for the undo manager of a field inside an object. The field's own typing is
/// not recorded: the note records the object's change, and ⌘Z in the field undoes the note.
final class NoteObjectUndoManager: UndoManager {
	private let note: () -> UndoManager?

	init(note: @escaping () -> UndoManager?) {
		self.note = note
		super.init()
		disableUndoRegistration()
	}

	override var canUndo: Bool { note()?.canUndo ?? false }
	override var canRedo: Bool { note()?.canRedo ?? false }
	override func undo() { note()?.undo() }
	override func redo() { note()?.redo() }
}
