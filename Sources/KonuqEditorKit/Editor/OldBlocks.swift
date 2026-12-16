import UIKit

/// Notes as the editor stored them before version 2, when a note was a list of blocks.
/// Nothing here is used for writing: it is what a host reads its old notes into, to turn
/// them into markdown once.
public enum EditorBlockKind: Equatable, Codable {
	case text(text: String, style: TextStyle)
	/// Image blocks that follow each other are one carousel, each with its own caption.
	case image(reference: String, displayStyle: MediaBlockDisplayStyle, caption: String = "")
	case video(reference: String, displayStyle: MediaBlockDisplayStyle)

	private enum CodingKeys: String, CodingKey { case text, image, video }
	private enum TextKeys: String, CodingKey { case text, style }
	private enum MediaKeys: String, CodingKey { case reference, displayStyle, caption }

	/// Blocks stored before captions existed have no caption key: it is an empty one.
	public init(from decoder: Decoder) throws {
		let container = try decoder.container(keyedBy: CodingKeys.self)
		if container.contains(.text) {
			let nested = try container.nestedContainer(keyedBy: TextKeys.self, forKey: .text)
			self = .text(text: try nested.decode(String.self, forKey: .text), style: try nested.decode(TextStyle.self, forKey: .style))
			return
		}
		let isImage = container.contains(.image)
		let nested = try container.nestedContainer(keyedBy: MediaKeys.self, forKey: isImage ? .image : .video)
		let reference = try nested.decode(String.self, forKey: .reference)
		let style = try nested.decode(MediaBlockDisplayStyle.self, forKey: .displayStyle)
		self = isImage
			? .image(reference: reference, displayStyle: style, caption: try nested.decodeIfPresent(String.self, forKey: .caption) ?? "")
			: .video(reference: reference, displayStyle: style)
	}

	public func encode(to encoder: Encoder) throws {
		var container = encoder.container(keyedBy: CodingKeys.self)
		switch self {
		case let .text(text, style):
			var nested = container.nestedContainer(keyedBy: TextKeys.self, forKey: .text)
			try nested.encode(text, forKey: .text)
			try nested.encode(style, forKey: .style)
		case let .image(reference, displayStyle, caption):
			var nested = container.nestedContainer(keyedBy: MediaKeys.self, forKey: .image)
			try nested.encode(reference, forKey: .reference)
			try nested.encode(displayStyle, forKey: .displayStyle)
			try nested.encode(caption, forKey: .caption)
		case let .video(reference, displayStyle):
			var nested = container.nestedContainer(keyedBy: MediaKeys.self, forKey: .video)
			try nested.encode(reference, forKey: .reference)
			try nested.encode(displayStyle, forKey: .displayStyle)
		}
	}
}

public struct EditorBlockSnapshot: Equatable, Codable {
	public let id: String
	public let kind: EditorBlockKind
	public let parentId: String?
	public let position: Int

	public init(id: String, kind: EditorBlockKind, parentId: String?, position: Int) {
		self.id = id
		self.kind = kind
		self.parentId = parentId
		self.position = position
	}
}

public enum TextStyle: String, Equatable, Codable {
	case text, title, description, heading3, heading4, heading5, heading6, code, toggle, toggleHeader, listBullet, checkbox
}

public enum MediaBlockDisplayStyle: String, Equatable, Codable {
	case small, medium, large
}

public extension Array where Element == EditorBlockSnapshot {
	/// The note these blocks were, as the markdown the editor reads now. What was bold is
	/// bold and what was only text stays text, marks typed by hand included.
	var markdown: String {
		let blocks = sorted { $0.position != $1.position ? $0.position < $1.position : $0.id < $1.id }
		let numbers = OldBlocks.numbered(blocks)
		let out = NSMutableAttributedString()
		var photos: [PhotoAttachment.Item] = []
		var size = MediaBlockDisplayStyle.medium
		func flush() {
			guard !photos.isEmpty else { return }
			NoteMarkdown.append(NoteMarkdown.object(PhotoAttachment(items: photos, fraction: size == .small ? 0.5 : 1)), .init(kind: .photo), to: out)
			photos = []
		}
		for (index, block) in blocks.enumerated() {
			switch block.kind {
			case let .text(text, style):
				flush()
				let (paragraph, content) = OldBlocks.paragraph(NoteMarkdown.plainBreaks(text), style, isNumbered: numbers.contains(index))
				NoteMarkdown.append(content, paragraph, to: out)
			case let .image(reference, displayStyle, caption):
				if photos.isEmpty { size = displayStyle }
				photos.append(.init(reference: reference, caption: OldBlocks.caption(caption)))
			case let .video(reference, displayStyle):
				// A video was a block of its own.
				flush()
				size = displayStyle
				photos.append(.init(reference: MediaReferenceResolver.videoReference(reference)))
				flush()
			}
		}
		flush()
		NoteMarkdown.number(out)
		return NoteMarkdown.markdown(from: out)
	}
}

private enum OldBlocks {
	private static let number = try! NSRegularExpression(pattern: #"^(\d{1,3})[.)] +(?=\S)"#)

	private static func written(_ block: EditorBlockSnapshot) -> Int? {
		guard case let .text(text, .text) = block.kind, let match = number.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else { return nil }
		return Int((text as NSString).substring(with: match.range(at: 1)))
	}

	/// Lines numbered by hand, 1 2 3 in a row, are now a numbered list. A number on its
	/// own stays text, or it would be counted again from one.
	static func numbered(_ blocks: [EditorBlockSnapshot]) -> Set<Int> {
		var out: Set<Int> = []
		var i = 0
		while i < blocks.count {
			guard written(blocks[i]) == 1 else { i += 1; continue }
			var end = i + 1
			while end < blocks.count, written(blocks[end]) == end - i + 1 { end += 1 }
			if end - i > 1 { out.formUnion(i..<end) }
			i = end
		}
		return out
	}

	/// Captions are plain text now: the words stay, and so does where a link went.
	static func caption(_ markdown: String) -> String {
		var out = ""
		let text = NoteMarkdown.inline(markdown, isRaw: true)
		text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
			let words = attributes[.appInlineLocationLabel] as? String ?? (text.string as NSString).substring(with: range)
			out += words
			if attributes[.attachment] == nil, let link = attributes[.noteLink] as? String, link != words { out += " (\(link))" }
		}
		return out
	}

	static func paragraph(_ text: String, _ style: TextStyle, isNumbered: Bool) -> (NoteParagraph, NSAttributedString) {
		func inline(_ text: String) -> NSAttributedString { NoteMarkdown.inline(text.replacingOccurrences(of: "\n", with: noteLineSeparator), isRaw: true) }
		switch style {
		case .title: return (.init(kind: .heading(1)), inline(text))
		case .description: return (.init(kind: .heading(2)), inline(text))
		case .heading3: return (.init(kind: .heading(3)), inline(text))
		case .heading4: return (.init(kind: .heading(4)), inline(text))
		case .heading5: return (.init(kind: .heading(5)), inline(text))
		case .heading6: return (.init(kind: .heading(6)), inline(text))
		case .code: return (.init(kind: .code), NSAttributedString(string: text.replacingOccurrences(of: "\n", with: noteLineSeparator)))
		case .toggle, .toggleHeader: return (.init(kind: .quote), inline(text))
		case .listBullet: return (.init(kind: .bullet), inline(text))
		case .checkbox:
			let mark = text.prefix(3).lowercased(), rest = text.dropFirst(3)
			// A link can be called x too.
			guard ["[ ]", "[x]"].contains(mark), rest.first.map(\.isWhitespace) ?? true else { return (.init(kind: .checkbox(false)), inline(text)) }
			return (.init(kind: .checkbox(mark == "[x]")), inline(String(rest.first == " " ? rest.dropFirst() : rest)))
		case .text:
			if ["---", "----"].contains(text.trimmingCharacters(in: .whitespaces)) { return (.init(kind: .divider), NSAttributedString()) }
			guard isNumbered, let match = number.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) else { return (.text, inline(text)) }
			return (.init(kind: .numbered), inline((text as NSString).substring(from: match.range.length)))
		}
	}
}
