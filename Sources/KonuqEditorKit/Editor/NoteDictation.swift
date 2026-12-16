import UIKit

/// Speech coming in as a transcript that is written again and again while it grows.
extension NoteTextView {
	/// Where the words being dictated are. Everything dictated in one go is one step of undo.
	final class Dictation {
		var range: NSRange
		init(_ range: NSRange) { self.range = range }
	}

	func dictate(_ text: String) {
		guard !text.isEmpty else { return }
		closeMenu()
		leaveBlocks()
		let session: Dictation
		if let dictation { session = dictation } else {
			session = Dictation(startOfDictation())
			dictation = session
			undoManager?.registerUndo(withTarget: self) { $0.undo(session) }
		}
		var words = NoteMarkdown.plainBreaks(text).replacingOccurrences(of: "\n", with: noteLineSeparator)
		let start = session.range.location
		if start > paragraphRange(at: start).location, !string.substring(with: NSRange(location: start - 1, length: 1)).allSatisfy(\.isWhitespace), words.first?.isWhitespace == false { words = " " + words }
		write(attributed(words, paragraph(at: start)), session)
	}

	/// The caret, or the end of the note when nothing is being written.
	private func startOfDictation() -> NSRange {
		if isFirstResponder, !isOnObject {
			let range = editable(selectedRange)
			if !string.substring(with: range).contains("\n") {
				if range.length > 0 { replace(range, with: NSAttributedString(), caret: NSRange(location: range.location, length: 0)) }
				return NSRange(location: range.location, length: 0)
			}
		}
		return NSRange(location: endForWriting(), length: 0)
	}

	private func write(_ text: NSAttributedString, _ session: Dictation) {
		isDictating = true
		undoManager?.disableUndoRegistration()
		replace(session.range, with: text, caret: NSRange(location: session.range.location + text.length, length: 0))
		undoManager?.enableUndoRegistration()
		session.range.length = text.length
		isDictating = false
		if let end = selectedTextRange?.end { reveal(caretRect(for: end), animated: true) }
	}

	private func undo(_ session: Dictation) {
		if dictation != nil { dictation = nil; onDictationInterrupted?() }
		let range = NSIntersectionRange(session.range, NSRange(location: 0, length: max(string.length - 1, 0)))
		replace(range, with: NSAttributedString(), caret: NSRange(location: range.location, length: 0))
	}

	/// Typing or moving the caret while words come in: what is said next starts there.
	func interruptDictation() {
		guard dictation != nil, !isDictating else { return }
		dictation = nil
		onDictationInterrupted?()
	}
}
