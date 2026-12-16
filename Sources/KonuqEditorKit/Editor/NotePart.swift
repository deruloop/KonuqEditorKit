import UIKit

/// One block of a note, for a host that shows or exports notes without the editor.
public struct NotePart: Equatable {
	public enum Kind: Equatable {
		case text
		case heading(Int)
		case bullet
		case numbered(Int)
		case checkbox(Bool)
		case quote
		case code(language: String)
		case divider
		/// The photos of one carousel. The width is the part of the text's width one of them takes.
		case photos([Photo], width: Double)
		/// The cells row by row, the first row being the header.
		case table([[String]])
	}

	/// Words that look the same.
	public struct Run: Equatable {
		public var text: String
		public var isBold = false
		public var isItalic = false
		public var isStruck = false
		public var isCode = false
		/// Where a link goes. A location has the link `EditorLocationLink` reads.
		public var link: String?

		public init(_ text: String, isBold: Bool = false, isItalic: Bool = false, isStruck: Bool = false, isCode: Bool = false, link: String? = nil) {
			self.text = text
			self.isBold = isBold
			self.isItalic = isItalic
			self.isStruck = isStruck
			self.isCode = isCode
			self.link = link
		}
	}

	public struct Photo: Equatable {
		public var reference: String
		public var caption: String
		public var isVideo: Bool { MediaReferenceResolver.isVideo(reference) }

		public init(reference: String, caption: String = "") {
			self.reference = reference
			self.caption = caption
		}
	}

	public var kind: Kind
	/// Nesting of a list item, 0 for the outermost.
	public var level = 0
	/// The words, with a newline where a line breaks inside the block.
	public var runs: [Run] = []

	public init(kind: Kind, level: Int = 0, runs: [Run] = []) {
		self.kind = kind
		self.level = level
		self.runs = runs
	}

	/// The words without marks.
	public var text: String { runs.map(\.text).joined() }

	public var isList: Bool {
		switch kind {
		case .bullet, .numbered, .checkbox: return true
		default: return false
		}
	}

	/// The blocks of a note saved by the editor.
	public static func parts(of markdown: String) -> [NotePart] { parts(of: NoteMarkdown.attributed(from: markdown)) }

	/// The words of one line whose own mark is already gone, such as the title of a note.
	public static func runs(of words: String) -> [Run] {
		let text = NSMutableAttributedString(attributedString: NoteMarkdown.inline(words.replacingOccurrences(of: "\n", with: " ")))
		text.append(NSAttributedString(string: "\n"))
		return parts(of: text)[0].runs
	}

	static func parts(of text: NSAttributedString) -> [NotePart] {
		let ns = text.string as NSString
		var out: [NotePart] = []
		var location = 0
		while location < ns.length {
			let range = ns.paragraphRange(for: NSRange(location: location, length: 0))
			location = NSMaxRange(range)
			let last = NSMaxRange(range) - 1
			let paragraph = text.attribute(.noteParagraph, at: last, effectiveRange: nil) as? NoteParagraph ?? .text
			var object: NSTextAttachment?
			var runs: [Run] = []
			text.enumerateAttributes(in: NSRange(location: range.location, length: range.length - (ns.character(at: last) == 10 ? 1 : 0))) { attributes, range, _ in
				object = attributes[.attachment] as? NoteObjectAttachment ?? object
				let words = attributes[.appInlineLocationLabel] as? String ?? ns.substring(with: range).replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: noteLineSeparator, with: "\n")
				guard !words.isEmpty else { return }
				var run = Run(words, isBold: attributes[.noteBold] != nil, isItalic: attributes[.noteItalic] != nil, isStruck: attributes[.noteStrike] != nil, isCode: attributes[.noteCode] != nil, link: attributes[.noteLink] as? String)
				// Colors and fonts split the text too: only a difference in meaning starts a run.
				if let previous = runs.last {
					run.text = previous.text
					if run == previous, attributes[.attachment] == nil { runs[runs.count - 1].text += words; return }
					run.text = words
				}
				runs.append(run)
			}
			let kind: Kind
			switch paragraph.kind {
			case .text: kind = .text
			case .heading(let n): kind = .heading(n)
			case .bullet: kind = .bullet
			case .numbered: kind = .numbered(text.attribute(.noteNumber, at: last, effectiveRange: nil) as? Int ?? 1)
			case .checkbox(let on): kind = .checkbox(on)
			case .quote: kind = .quote
			case .code: kind = .code(language: paragraph.language)
			case .divider: kind = .divider
			case .photo:
				guard let photos = object as? PhotoAttachment else { continue }
				kind = .photos(photos.items.map { Photo(reference: $0.reference, caption: $0.caption) }, width: Double(photos.fraction))
			case .table:
				guard let table = (object as? TableAttachment)?.table else { continue }
				kind = .table(table.rows)
			}
			out.append(NotePart(kind: kind, level: paragraph.level, runs: runs))
		}
		return out
	}

	/// What stands before the words in plain text: "• ", "2. ", "☑ ".
	public var mark: String {
		let indent = String(repeating: "    ", count: level)
		switch kind {
		case .bullet: return indent + "• "
		case .numbered(let n): return indent + "\(n). "
		case .checkbox(let on): return indent + (on ? "☑ " : "☐ ")
		default: return ""
		}
	}

	var plainText: String? {
		switch kind {
		case .photos: return nil
		case .divider: return "---"
		case .table(let rows): return rows.map { $0.map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\t") }.joined(separator: "\n")
		default: return mark + text
		}
	}
}

public extension Array where Element == NotePart {
	/// The note as text without marks. Photos are left out, and table cells are apart by a tab.
	var plainText: String { compactMap(\.plainText).joined(separator: "\n") }
}
