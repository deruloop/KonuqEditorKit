import UIKit

/// Turns what the text means (paragraph kind, bold, link) into how it looks. It only adds
/// the attributes it owns, so whatever the keyboard puts on text being composed stays.
enum NoteStyler {
	static let indentStep: CGFloat = 26
	static let quoteIndent: CGFloat = 16
	static let codePadding: CGFloat = 12
	/// From the top of a code block to its first line, with the language's name between.
	static let codeTop: CGFloat = 36

	static var bodyFont: UIFont { font(.text, bold: false, italic: false, code: false) }

	private struct FontKey: Hashable { let kind: NoteParagraph.Kind; let bold, italic, code: Bool; let category: UIContentSizeCategory }
	private static var fonts: [FontKey: UIFont] = [:]

	static func font(_ kind: NoteParagraph.Kind, bold: Bool, italic: Bool, code: Bool) -> UIFont {
		let key = FontKey(kind: kind, bold: bold, italic: italic, code: code, category: UIApplication.shared.preferredContentSizeCategory)
		if let cached = fonts[key] { return cached }
		func scaled(_ font: UIFont, _ style: UIFont.TextStyle) -> UIFont { UIFontMetrics(forTextStyle: style).scaledFont(for: font) }
		var font: UIFont
		switch kind {
		case .heading(1): font = scaled(.appSpaceGrotesk(size: 32, weight: .bold), .largeTitle)
		case .heading(2): font = scaled(.appSpaceGrotesk(size: 26, weight: .bold), .title2)
		case .heading(3): font = scaled(.appSpaceGrotesk(size: 22, weight: .semibold), .title3)
		case .heading(4): font = scaled(.appSpaceGrotesk(size: 19, weight: .semibold), .headline)
		case .heading(5): font = scaled(.appSpaceGrotesk(size: 17, weight: .medium), .subheadline)
		case .heading: font = scaled(.appSpaceGrotesk(size: 15, weight: .medium), .callout)
		case .code: font = scaled(.monospacedSystemFont(ofSize: 15, weight: .regular), .body)
		default:
			font = code
				? scaled(.monospacedSystemFont(ofSize: 15, weight: bold ? .bold : .regular), .body)
				: scaled(.appDMSans(size: 17, weight: bold ? .bold : .regular), .body)
		}
		if italic, let descriptor = font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic)) {
			font = UIFont(descriptor: descriptor, size: font.pointSize)
		}
		fonts[key] = font
		return font
	}

	static func paragraphStyle(_ paragraph: NoteParagraph) -> NSParagraphStyle {
		let style = NSMutableParagraphStyle()
		style.lineSpacing = 3
		style.paragraphSpacing = 8
		switch paragraph.kind {
		case .heading(let n):
			style.paragraphSpacingBefore = n == 1 ? 4 : 10
			style.lineSpacing = 0
		case .bullet, .numbered, .checkbox:
			let indent = CGFloat(paragraph.level + 1) * indentStep
			style.firstLineHeadIndent = indent
			style.headIndent = indent
			style.paragraphSpacing = 5
		case .quote:
			style.firstLineHeadIndent = quoteIndent
			style.headIndent = quoteIndent
		case .code:
			style.firstLineHeadIndent = codePadding
			style.headIndent = codePadding
			style.tailIndent = -codePadding
			style.paragraphSpacingBefore = codeTop
			style.paragraphSpacing = codePadding + 8
		case .photo, .table:
			style.lineSpacing = 0
			style.paragraphSpacingBefore = 4
			style.paragraphSpacing = 12
		default: break
		}
		return style
	}

	/// Styles the paragraphs touching `range`. The newline decides the kind: characters
	/// typed or pasted into a paragraph take it, whatever they came with.
	static func style(_ text: NSMutableAttributedString, in range: NSRange) {
		let ns = text.string as NSString
		guard ns.length > 0 else { return }
		var location = ns.paragraphRange(for: NSRange(location: min(range.location, ns.length - 1), length: 0)).location
		let end = max(min(NSMaxRange(range), ns.length), location + 1)
		while location < end {
			let paragraph = ns.paragraphRange(for: NSRange(location: location, length: 0))
			styleParagraph(text, ns, paragraph)
			location = NSMaxRange(paragraph)
		}
	}

	private static func styleParagraph(_ text: NSMutableAttributedString, _ ns: NSString, _ range: NSRange) {
		let last = NSMaxRange(range) - 1
		var paragraph = text.attribute(.noteParagraph, at: last, effectiveRange: nil) as? NoteParagraph ?? .text
		if paragraph.kind == .photo || paragraph.kind == .table {
			var hasObject = false
			text.enumerateAttribute(.attachment, in: range) { value, _, stop in
				if value is NoteObjectAttachment { hasObject = true; stop.pointee = true }
			}
			if !hasObject { paragraph = .text }
		} else if range.length <= 2, ns.character(at: range.location) == 0xFFFC, let object = text.attribute(.attachment, at: range.location, effectiveRange: nil) as? NoteObjectAttachment {
			paragraph = NoteParagraph(kind: object is TableAttachment ? .table : .photo)
		}
		if paragraph.kind == .divider, range.length > 1 { paragraph = .text }

		text.addAttribute(.noteParagraph, value: paragraph, range: range)
		text.addAttribute(.paragraphStyle, value: paragraphStyle(paragraph), range: range)
		if paragraph.kind != .numbered { text.removeAttribute(.noteNumber, range: range) }
		// The line break belongs to no bold word or link, or the next paragraph would
		// start typing inside them.
		for key in NSAttributedString.Key.noteInline { text.removeAttribute(key, range: NSRange(location: last, length: 1)) }

		let theme = KonuqEditor.theme
		let isDone = paragraph.kind == .checkbox(true)
		let color = isDone || paragraph.kind == .quote ? theme.secondaryText : theme.primaryText
		text.removeAttribute(.backgroundColor, range: range)
		text.removeAttribute(.underlineStyle, range: range)
		text.removeAttribute(.noteAddress, range: range)
		text.enumerateAttributes(in: range) { attributes, run, _ in
			let code = attributes[.noteCode] != nil
			let link = attributes[.noteLink] != nil && attributes[.attachment] == nil
			let italic = attributes[.noteItalic] != nil
			let font = font(paragraph.kind, bold: attributes[.noteBold] != nil, italic: italic, code: code)
			text.addAttribute(.font, value: font, range: run)
			text.addAttribute(.foregroundColor, value: link ? theme.accent : color, range: run)
			if italic, !font.fontDescriptor.symbolicTraits.contains(.traitItalic) {
				text.addAttribute(.obliqueness, value: 0.2, range: run)
			} else {
				text.removeAttribute(.obliqueness, range: run)
			}
			if isDone || attributes[.noteStrike] != nil {
				text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: run)
			} else {
				text.removeAttribute(.strikethroughStyle, range: run)
			}
			if link { text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: run) }
			if code { text.addAttribute(.backgroundColor, value: theme.secondaryText.withAlphaComponent(0.14), range: run) }
		}

		if paragraph.kind == .code, let language = CodeLanguage.named(paragraph.language) {
			for (found, token) in language.tokens(in: ns as String, range: NSRange(location: range.location, length: range.length - 1)) {
				text.addAttribute(.foregroundColor, value: CodeLanguage.color(token), range: found)
			}
		}

		if paragraph.kind != .code, ns.range(of: ".", options: [], range: range).location != NSNotFound {
			for (found, url) in LinkDetector.matches(in: ns.substring(with: range)) {
				let found = NSRange(location: range.location + found.location, length: found.length)
				var isPlain = true
				text.enumerateAttributes(in: found) { attributes, _, stop in
					if attributes[.noteLink] != nil || attributes[.noteCode] != nil { isPlain = false; stop.pointee = true }
				}
				if isPlain { text.addAttributes([.noteAddress: url.absoluteString, .foregroundColor: theme.accent, .underlineStyle: NSUnderlineStyle.single.rawValue], range: found) }
			}
		}

		guard paragraph.kind != .code, ns.range(of: "#", options: [], range: range).location != NSNotFound else { return }
		for match in TagSuggester.tagRegex.matches(in: ns as String, range: range) {
			guard [.noteLink, .noteAddress, .noteCode].allSatisfy({ text.attribute($0, at: match.range.location, effectiveRange: nil) == nil }) else { continue }
			let style = TagStyle.style(for: ns.substring(with: match.range(at: 1)))
			text.addAttributes([.backgroundColor: style.background.withAlphaComponent(0.8), .foregroundColor: style.text], range: match.range)
		}
	}

	/// Numbers the lists around `location`, each nesting level on its own count.
	static func renumber(_ text: NSMutableAttributedString, around location: Int) {
		let ns = text.string as NSString
		guard ns.length > 0 else { return }
		func kind(_ range: NSRange) -> NoteParagraph { text.attribute(.noteParagraph, at: range.location, effectiveRange: nil) as? NoteParagraph ?? .text }
		var start = ns.paragraphRange(for: NSRange(location: min(location, ns.length - 1), length: 0))
		while start.location > 0 {
			let previous = ns.paragraphRange(for: NSRange(location: start.location - 1, length: 0))
			guard kind(previous).isList else { break }
			start = previous
		}
		var counts: [Int: Int] = [:]
		var position = start.location
		while position < ns.length {
			let range = ns.paragraphRange(for: NSRange(location: position, length: 0))
			let paragraph = kind(range)
			if !paragraph.isList, position > location { break }
			if !paragraph.isList { counts = [:] }
			for deeper in counts.keys where deeper > paragraph.level { counts[deeper] = nil }
			if paragraph.kind == .numbered {
				let number = (counts[paragraph.level] ?? 0) + 1
				counts[paragraph.level] = number
				var same = NSRange()
				let current = text.attribute(.noteNumber, at: range.location, longestEffectiveRange: &same, in: range) as? Int
				if current != number || same != range {
					text.addAttribute(.noteNumber, value: number, range: range)
				}
			} else if paragraph.isList {
				counts[paragraph.level] = nil
			}
			position = NSMaxRange(range)
		}
	}
}
