import UIKit

/// What a paragraph of the continuous editor is. The kind is an attribute on the
/// paragraph's characters, not a view or a row: the note stays one text.
struct NoteParagraph: Hashable {
	enum Kind: Hashable {
		case text
		case heading(Int)
		case bullet
		case numbered
		case checkbox(Bool)
		case quote
		case code
		case divider
		case photo
		case table
	}

	var kind: Kind
	/// Nesting of a list item, 0 for the outermost.
	var level = 0
	/// What a code block says after its three backticks, "" for plain text.
	var language = ""

	static let text = NoteParagraph(kind: .text)

	var isList: Bool {
		switch kind {
		case .bullet, .numbered, .checkbox: return true
		default: return false
		}
	}

	/// Photos, tables and dividers are objects: text is never typed into their paragraph.
	var isObject: Bool {
		switch kind {
		case .photo, .table, .divider: return true
		default: return false
		}
	}
}

extension NSAttributedString.Key {
	static let noteParagraph = NSAttributedString.Key("note.paragraph")
	static let noteNumber = NSAttributedString.Key("note.number")
	static let noteBold = NSAttributedString.Key("note.bold")
	static let noteItalic = NSAttributedString.Key("note.italic")
	static let noteStrike = NSAttributedString.Key("note.strike")
	static let noteCode = NSAttributedString.Key("note.code")
	static let noteLink = NSAttributedString.Key("note.link")
	/// An address in the text that opens without being written as a link. Only how it looks:
	/// it is found again every time and never saved.
	static let noteAddress = NSAttributedString.Key("note.address")

	static let noteInline: [NSAttributedString.Key] = [.noteBold, .noteItalic, .noteStrike, .noteCode, .noteLink]
}

/// A line break that stays in its paragraph: ⇧Return, and every line of a code block.
let noteLineSeparator = "\u{2028}"
