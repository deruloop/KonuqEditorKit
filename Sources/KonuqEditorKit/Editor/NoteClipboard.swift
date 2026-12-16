import UIKit
import UniformTypeIdentifiers

/// What the text on the pasteboard looks like to other apps.
public enum EditorCopyFormat {
	/// Bold is bold and headings are headings where rich text is read, and the plain text
	/// has no marks.
	case formatted
	/// The markdown itself as plain text.
	case markdown
}

/// Copied notes in the forms other apps read. The note's own markdown always goes along, so
/// nothing is lost between two notes.
enum NoteClipboard {
	static let markdownType = "com.konuq.editor.markdown"

	static func write(markdown: String, text: NSAttributedString, format: EditorCopyFormat) {
		UIPasteboard.general.setItems([item(markdown: markdown, text: text, format: format)])
	}

	static func item(markdown: String, text: NSAttributedString, format: EditorCopyFormat) -> [String: Any] {
		var item: [String: Any] = [markdownType: Data(markdown.utf8)]
		if format == .markdown {
			item[UTType.utf8PlainText.identifier] = markdown
		} else {
			let parts = paragraphs(text)
			item[UTType.utf8PlainText.identifier] = plain(parts)
			item[UTType.html.identifier] = html(parts)
			let rich = rich(parts)
			if let rtf = try? rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
				item[UTType.rtf.identifier] = rtf
			}
		}
		return item
	}

	static var markdown: String? {
		UIPasteboard.general.data(forPasteboardType: markdownType).map { String(decoding: $0, as: UTF8.self) }
	}

	// MARK: - Reading the note

	private struct Run {
		let text: String
		var bold = false, italic = false, strike = false, code = false
		var link: URL?
	}

	private struct Part {
		let paragraph: NoteParagraph
		let number: Int
		let runs: [Run]
		var table: NoteTable?
		var text: String { runs.map(\.text).joined() }
	}

	private static func paragraphs(_ text: NSAttributedString) -> [Part] {
		let ns = text.string as NSString
		var out: [Part] = []
		var location = 0
		while location < ns.length {
			let range = ns.paragraphRange(for: NSRange(location: location, length: 0))
			location = NSMaxRange(range)
			let last = NSMaxRange(range) - 1
			let paragraph = text.attribute(.noteParagraph, at: last, effectiveRange: nil) as? NoteParagraph ?? .text
			var table: NoteTable?
			var runs: [Run] = []
			text.enumerateAttributes(in: NSRange(location: range.location, length: range.length - (ns.character(at: last) == 10 ? 1 : 0))) { attributes, range, _ in
				table = (attributes[.attachment] as? TableAttachment)?.table ?? table
				let words = attributes[.appInlineLocationLabel] as? String ?? ns.substring(with: range).replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: noteLineSeparator, with: "\n")
				guard !words.isEmpty else { return }
				// Links between notes lead nowhere in another app.
				let url = (attributes[.noteLink] as? String).flatMap(URL.init(string:)).flatMap { ["http", "https", "mailto"].contains($0.scheme?.lowercased()) ? $0 : nil }
				runs.append(Run(text: words, bold: attributes[.noteBold] != nil, italic: attributes[.noteItalic] != nil, strike: attributes[.noteStrike] != nil, code: attributes[.noteCode] != nil, link: url))
			}
			if paragraph.kind == .photo { continue }
			out.append(Part(paragraph: paragraph, number: text.attribute(.noteNumber, at: last, effectiveRange: nil) as? Int ?? 1, runs: runs, table: table))
		}
		return out
	}

	private static func mark(_ part: Part) -> String {
		let indent = String(repeating: "    ", count: part.paragraph.level)
		switch part.paragraph.kind {
		case .bullet: return indent + "• "
		case .numbered: return indent + "\(part.number). "
		case .checkbox(let on): return indent + (on ? "☑ " : "☐ ")
		default: return ""
		}
	}

	private static func plain(_ parts: [Part]) -> String {
		parts.map { part in
			if let table = part.table { return table.rows.map { $0.map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: "\t") }.joined(separator: "\n") }
			return part.paragraph.kind == .divider ? "---" : mark(part) + part.text
		}.joined(separator: "\n")
	}

	// MARK: HTML

	private static func safe(_ s: String) -> String {
		s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
	}

	private static func html(_ run: Run) -> String {
		var out = safe(run.text).replacingOccurrences(of: "\n", with: "<br>")
		for (isOn, tag) in [(run.code, "code"), (run.bold, "strong"), (run.italic, "em"), (run.strike, "s")] where isOn { out = "<\(tag)>\(out)</\(tag)>" }
		return run.link.map { "<a href=\"\(safe($0.absoluteString))\">\(out)</a>" } ?? out
	}

	private static func html(_ parts: [Part]) -> String {
		var out = ""
		var lists: [String] = []
		for part in parts {
			let body = part.runs.map(html).joined()
			if part.paragraph.isList {
				let tag = part.paragraph.kind == .numbered ? "ol" : "ul"
				while lists.count > part.paragraph.level + 1 || (lists.count == part.paragraph.level + 1 && lists.last != tag) { out += "</\(lists.removeLast())>" }
				while lists.count < part.paragraph.level + 1 { out += "<\(tag)>"; lists.append(tag) }
				var box = ""
				if case .checkbox(let on) = part.paragraph.kind { box = on ? "☑ " : "☐ " }
				out += "<li>\(box)\(body)</li>"
				continue
			}
			while let tag = lists.popLast() { out += "</\(tag)>" }
			switch part.paragraph.kind {
			case .heading(let n): out += "<h\(n)>\(body)</h\(n)>"
			case .quote: out += "<blockquote><p>\(body)</p></blockquote>"
			case .code: out += "<pre><code>\(safe(part.text))</code></pre>"
			case .divider: out += "<hr>"
			case .table:
				let rows = (part.table?.rows ?? []).enumerated().map { index, row in
					let tag = index == 0 ? "th" : "td"
					return "<tr>" + row.map { "<\(tag)>\(safe($0).replacingOccurrences(of: "\n", with: "<br>"))</\(tag)>" }.joined() + "</tr>"
				}
				out += "<table>\(rows.joined())</table>"
			default: out += body.isEmpty ? "<br>" : "<p>\(body)</p>"
			}
		}
		while let tag = lists.popLast() { out += "</\(tag)>" }
		return "<!DOCTYPE html><html><head><meta charset=\"utf-8\"></head><body>\(out)</body></html>"
	}

	// MARK: Rich text

	/// In system fonts: rich text names its fonts, and other apps do not have the note's.
	private static func rich(_ parts: [Part]) -> NSAttributedString {
		let out = NSMutableAttributedString()
		for part in parts {
			let base: UIFont
			switch part.paragraph.kind {
			case .heading(let n): base = .systemFont(ofSize: [26, 22, 19, 17, 15, 14][min(n, 6) - 1], weight: n < 3 ? .bold : .semibold)
			case .code: base = .monospacedSystemFont(ofSize: 13, weight: .regular)
			default: base = .systemFont(ofSize: 14)
			}
			let style = NSMutableParagraphStyle()
			style.paragraphSpacing = part.paragraph.isList ? 2 : 6
			if part.paragraph.isList { style.headIndent = CGFloat(part.paragraph.level + 1) * 18 }
			if part.paragraph.kind == .quote { style.headIndent = 18; style.firstLineHeadIndent = 18 }
			let plainLook: [NSAttributedString.Key: Any] = [.font: base, .foregroundColor: UIColor.black, .paragraphStyle: style]
			if part.table != nil || part.paragraph.kind == .divider {
				out.append(NSAttributedString(string: plain([part]) + "\n", attributes: plainLook))
				continue
			}
			out.append(NSAttributedString(string: mark(part), attributes: plainLook))
			for run in part.runs {
				var look = plainLook
				var traits = base.fontDescriptor.symbolicTraits
				if run.bold { traits.insert(.traitBold) }
				if run.italic { traits.insert(.traitItalic) }
				if run.code { look[.font] = UIFont.monospacedSystemFont(ofSize: max(base.pointSize - 1, 11), weight: .regular) }
				else if let descriptor = base.fontDescriptor.withSymbolicTraits(traits) { look[.font] = UIFont(descriptor: descriptor, size: base.pointSize) }
				if run.strike { look[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
				if let link = run.link { look[.link] = link; look[.foregroundColor] = UIColor.systemBlue }
				out.append(NSAttributedString(string: run.text, attributes: look))
			}
			out.append(NSAttributedString(string: "\n", attributes: plainLook))
		}
		return out
	}
}
