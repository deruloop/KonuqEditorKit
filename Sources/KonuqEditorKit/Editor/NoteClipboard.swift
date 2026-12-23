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
			let parts = NotePart.parts(of: text)
			item[UTType.utf8PlainText.identifier] = parts.plainText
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

	static let movieTypes = [UTType.movie, .quickTimeMovie, .mpeg4Movie].map(\.identifier)

	/// The words to paste. On a Mac a photo copied as a file also comes with its address as
	/// text, and then the photo is what was copied.
	static func words(_ text: String?, besidePictures: Bool) -> String? {
		text.flatMap { besidePictures && $0.hasPrefix("file://") ? nil : $0 }
	}

	/// Links between notes lead nowhere in another app.
	private static func address(_ run: NotePart.Run) -> URL? {
		run.link.flatMap(URL.init(string:)).flatMap { ["http", "https", "mailto"].contains($0.scheme?.lowercased()) ? $0 : nil }
	}

	// MARK: HTML

	private static func safe(_ s: String) -> String {
		s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
	}

	private static func html(_ run: NotePart.Run) -> String {
		var out = safe(run.text).replacingOccurrences(of: "\n", with: "<br>")
		for (isOn, tag) in [(run.isCode, "code"), (run.isBold, "strong"), (run.isItalic, "em"), (run.isStruck, "s")] where isOn { out = "<\(tag)>\(out)</\(tag)>" }
		return address(run).map { "<a href=\"\(safe($0.absoluteString))\">\(out)</a>" } ?? out
	}

	private static func html(_ parts: [NotePart]) -> String {
		var out = ""
		var lists: [String] = []
		for part in parts {
			let body = part.runs.map(html).joined()
			if part.isList {
				var tag = "ul", box = ""
				if case .numbered = part.kind { tag = "ol" }
				if case .checkbox(let on) = part.kind { box = on ? "☑ " : "☐ " }
				while lists.count > part.level + 1 || (lists.count == part.level + 1 && lists.last != tag) { out += "</\(lists.removeLast())>" }
				while lists.count < part.level + 1 { out += "<\(tag)>"; lists.append(tag) }
				out += "<li>\(box)\(body)</li>"
				continue
			}
			while let tag = lists.popLast() { out += "</\(tag)>" }
			switch part.kind {
			case .heading(let n): out += "<h\(n)>\(body)</h\(n)>"
			case .quote: out += "<blockquote><p>\(body)</p></blockquote>"
			case .code: out += "<pre><code>\(safe(part.text))</code></pre>"
			case .divider: out += "<hr>"
			case .photos: break
			case .table(let cells):
				let rows = cells.enumerated().map { index, row in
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
	private static func rich(_ parts: [NotePart]) -> NSAttributedString {
		let out = NSMutableAttributedString()
		for part in parts {
			let base: UIFont
			switch part.kind {
			case .heading(let n): base = .systemFont(ofSize: [26, 22, 19, 17, 15, 14][min(n, 6) - 1], weight: n < 3 ? .bold : .semibold)
			case .code: base = .monospacedSystemFont(ofSize: 13, weight: .regular)
			default: base = .systemFont(ofSize: 14)
			}
			let style = NSMutableParagraphStyle()
			style.paragraphSpacing = part.isList ? 2 : 6
			if part.isList { style.headIndent = CGFloat(part.level + 1) * 18 }
			if part.kind == .quote { style.headIndent = 18; style.firstLineHeadIndent = 18 }
			let plainLook: [NSAttributedString.Key: Any] = [.font: base, .foregroundColor: UIColor.black, .paragraphStyle: style]
			switch part.kind {
			case .photos: continue
			case .table, .divider:
				out.append(NSAttributedString(string: (part.plainText ?? "") + "\n", attributes: plainLook))
				continue
			default: out.append(NSAttributedString(string: part.mark, attributes: plainLook))
			}
			for run in part.runs {
				var look = plainLook
				var traits = base.fontDescriptor.symbolicTraits
				if run.isBold { traits.insert(.traitBold) }
				if run.isItalic { traits.insert(.traitItalic) }
				if run.isCode { look[.font] = UIFont.monospacedSystemFont(ofSize: max(base.pointSize - 1, 11), weight: .regular) }
				else if let descriptor = base.fontDescriptor.withSymbolicTraits(traits) { look[.font] = UIFont(descriptor: descriptor, size: base.pointSize) }
				if run.isStruck { look[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
				if let link = address(run) { look[.link] = link; look[.foregroundColor] = UIColor.systemBlue }
				out.append(NSAttributedString(string: run.text, attributes: look))
			}
			out.append(NSAttributedString(string: "\n", attributes: plainLook))
		}
		return out
	}
}
