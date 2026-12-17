import UIKit

/// Markdown in and out of the continuous editor. One line is one paragraph; a code block
/// and a table span several lines. Every paragraph ends with a newline that carries its
/// kind, the last one included, so an empty paragraph still knows what it is.
enum NoteMarkdown {

	// MARK: - Reading

	static func attributed(from markdown: String) -> NSMutableAttributedString {
		let out = NSMutableAttributedString()
		let lines = plainBreaks(markdown).components(separatedBy: "\n")
		var i = 0
		while i < lines.count {
			var line = lines[i]
			if line.hasPrefix("```"), !line.drop(while: { $0 == "`" }).contains("`") {
				// A longer fence holds code that has three backticks of its own.
				let fence = line.prefix { $0 == "`" }
				let language = line.dropFirst(fence.count).trimmingCharacters(in: .whitespaces)
				var code: [String] = []
				i += 1
				while i < lines.count, !closes(lines[i], fence.count) { code.append(lines[i]); i += 1 }
				i += 1
				append(NSAttributedString(string: code.joined(separator: noteLineSeparator)), .init(kind: .code, language: language), to: out)
				continue
			}
			if i + 1 < lines.count, line.contains("|"), let table = NoteTable(markdownLines: Array(lines[i...])) {
				append(object(TableAttachment(table: table)), .init(kind: .table), to: out)
				i += table.rows.count + 1
				continue
			}
			// A backslash at the end of a line breaks the line without ending the paragraph.
			while breaksLine(line), i + 1 < lines.count {
				i += 1
				line = line.dropLast() + noteLineSeparator + lines[i]
			}
			if let photos = photos(in: line) {
				append(object(photos), .init(kind: .photo), to: out)
			} else {
				let (paragraph, text) = split(line)
				if paragraph.kind == .divider {
					append(NSAttributedString(), paragraph, to: out)
				} else {
					append(inline(text), paragraph, to: out)
				}
			}
			i += 1
		}
		number(out)
		return out
	}

	static func number(_ out: NSMutableAttributedString) {
		var position = 0
		while position < out.length {
			let range = (out.string as NSString).paragraphRange(for: NSRange(location: position, length: 0))
			if (out.attribute(.noteParagraph, at: range.location, effectiveRange: nil) as? NoteParagraph)?.kind == .numbered,
			   out.attribute(.noteNumber, at: range.location, effectiveRange: nil) == nil {
				NoteStyler.renumber(out, around: range.location)
			}
			position = NSMaxRange(range)
		}
	}

	/// The other ways to end a line, as the one the note uses.
	static func plainBreaks(_ text: String) -> String {
		guard text.contains(where: { $0 == "\r\n" || $0 == "\r" || $0 == "\u{2029}" }) else { return text }
		return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n")
	}

	private static func closes(_ line: String, _ length: Int) -> Bool {
		let line = line.trimmingCharacters(in: .whitespaces)
		return line.count >= length && line.allSatisfy { $0 == "`" }
	}

	static func append(_ text: NSAttributedString, _ paragraph: NoteParagraph, to out: NSMutableAttributedString) {
		let start = out.length
		out.append(text)
		out.append(NSAttributedString(string: "\n"))
		out.addAttribute(.noteParagraph, value: paragraph, range: NSRange(location: start, length: out.length - start))
	}

	static func object(_ attachment: NSTextAttachment) -> NSAttributedString {
		NSAttributedString(string: "\u{FFFC}", attributes: [.attachment: attachment])
	}

	private static func breaksLine(_ line: String) -> Bool {
		line.reversed().prefix(while: { $0 == "\\" }).count % 2 == 1
	}

	/// The kind written at the start of a line, and the rest of it.
	static func split(_ line: String) -> (NoteParagraph, String) {
		if ["---", "***", "___"].contains(line.trimmingCharacters(in: .whitespaces)) { return (.init(kind: .divider), "") }
		let hashes = line.prefix(while: { $0 == "#" }).count
		if (1...6).contains(hashes), line.dropFirst(hashes).first == " " {
			return (.init(kind: .heading(hashes)), String(line.dropFirst(hashes + 1)))
		}
		if line.hasPrefix("> ") || line == ">" { return (.init(kind: .quote), String(line.dropFirst(2))) }

		var spaces = 0
		var rest = Substring(line)
		while let c = rest.first, c == " " || c == "\t" { spaces += c == "\t" ? 4 : 1; rest = rest.dropFirst() }
		let level = (spaces + 2) / 4
		for (prefix, checked) in [("- [ ]", false), ("- [x]", true), ("- [X]", true), ("[ ]", false), ("[x]", true)] where rest.hasPrefix(prefix) {
			let after = rest.dropFirst(prefix.count)
			if after.isEmpty || after.first == " " { return (.init(kind: .checkbox(checked), level: level), String(after.dropFirst())) }
		}
		if rest.hasPrefix("- ") || rest.hasPrefix("* ") { return (.init(kind: .bullet, level: level), String(rest.dropFirst(2))) }
		let digits = rest.prefix(while: \.isNumber).count
		if digits > 0, digits < 4, rest.dropFirst(digits).hasPrefix(". ") {
			return (.init(kind: .numbered, level: level), String(rest.dropFirst(digits + 2)))
		}
		return (.text, line)
	}

	private static let photoRegex = try! NSRegularExpression(pattern: #"!\[((?:\\.|[^\]\\])*)\]\(([^)\s]+)(?:\s+"([^"]*)")?\)"#)

	/// A line made only of photos is one carousel, nil for any other line. Its size is
	/// written on the first photo.
	private static func photos(in line: String) -> PhotoAttachment? {
		guard line.contains("![") else { return nil }
		let ns = line as NSString
		let full = NSRange(location: 0, length: ns.length)
		let matches = photoRegex.matches(in: line, range: full)
		let rest = photoRegex.stringByReplacingMatches(in: line, range: full, withTemplate: "")
		guard !matches.isEmpty, rest.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
		let title = matches[0].range(at: 3).location == NSNotFound ? "" : ns.substring(with: matches[0].range(at: 3))
		let percent = Double(title.replacingOccurrences(of: "%", with: "")) ?? 100
		return PhotoAttachment(
			items: matches.map { .init(reference: ns.substring(with: $0.range(at: 2)), caption: unescaped(ns.substring(with: $0.range(at: 1)))) },
			fraction: min(max(percent / 100, PhotoAttachment.minimumFraction), 1)
		)
	}

	/// `isRaw` reads the text of the old block editor, which had no backslash escapes and
	/// kept addresses as they were typed.
	static func inline(_ source: String, isRaw: Bool = false) -> NSAttributedString {
		let out = NSMutableAttributedString()
		parse(Array(source), [:], isRaw: isRaw, into: out)
		return out
	}

	private static let escapable = Set("\\*~`[]|!#->+._:")

	/// An underscore opens italics only at the start of a word, so snake_case and #a_tag
	/// are left alone.
	private static func startsWord(after previous: Character?) -> Bool {
		guard let previous else { return true }
		return previous.isWhitespace || "([{<\"'*~“‘«—–-_".contains(previous)
	}

	private static func parse(_ c: [Character], _ attributes: [NSAttributedString.Key: Any], isRaw: Bool = false, into out: NSMutableAttributedString) {
		var i = 0
		var buffer = ""
		func flush() {
			if !buffer.isEmpty { out.append(NSAttributedString(string: buffer, attributes: attributes)); buffer = "" }
		}
		func nested(_ range: Range<Int>, _ key: NSAttributedString.Key, _ value: Any = true) {
			flush()
			var inner = attributes
			inner[key] = value
			parse(Array(c[range]), inner, isRaw: isRaw && key != .noteLink, into: out)
		}
		while i < c.count {
			let ch = c[i]
			if !isRaw, ch == "\\", i + 1 < c.count, escapable.contains(c[i + 1]) {
				buffer.append(c[i + 1]); i += 2; continue
			}
			if !isRaw, String(ch) == markSeparator, i > 0, i + 1 < c.count, "*~".contains(c[i - 1]), "*~".contains(c[i + 1]) { i += 1; continue }
			if isRaw, ch == "h", let end = address(in: c, from: i) {
				buffer += String(c[i..<end]); i = end; continue
			}
			if ch == "`", let (code, end) = code(in: c, from: i) {
				flush()
				var inner = attributes
				inner[.noteCode] = true
				out.append(NSAttributedString(string: code, attributes: inner))
				i = end; continue
			}
			if ch == "*" || ch == "~" || (ch == "_" && startsWord(after: i > 0 ? c[i - 1] : nil)) {
				var double = i + 1 < c.count && c[i + 1] == ch
				// Three open both marks: the one that closes last is the outer one.
				if double, i + 2 < c.count, c[i + 2] == ch, ch != "~", let single = closing(ch, width: 1, in: c, from: i + 1),
				   single + 1 > (closing(ch, width: 2, in: c, from: i + 2) ?? -2) + 2 { double = false }
				let width = double ? 2 : 1
				if double || ch != "~", let end = closing(ch, width: width, in: c, from: i + width) {
					nested((i + width)..<end, ch == "~" ? .noteStrike : (double ? .noteBold : .noteItalic))
					i = end + width; continue
				}
				for _ in 0..<width { buffer.append(ch) }
				i += width; continue
			}
			if ch == "[", let (label, url, end) = link(in: c, from: i) {
				let labelText = unescaped(String(c[label]))
				if let parsed = URL(string: url), EditorLocationLink.isLocation(label: labelText, url: parsed), let place = EditorLocationLink.place(from: parsed) {
					flush()
					out.append(locationChip(place: place, label: labelText, url: url))
				} else {
					nested(label, .noteLink, url)
				}
				i = end; continue
			}
			buffer.append(ch); i += 1
		}
		flush()
	}

	/// Where a `*`, `**` or `~~` closes. A longer run closes what was opened inside first.
	private static func closing(_ mark: Character, width: Int, in c: [Character], from start: Int) -> Int? {
		guard start < c.count, !c[start].isWhitespace else { return nil }
		var i = start
		var isOtherOpen = false
		while i < c.count {
			if c[i] == "\\" { i += 2; continue }
			// Stars in code and in addresses are not marks.
			if c[i] == "`", let (_, end) = code(in: c, from: i) { i = end; continue }
			if c[i] == "[", let (_, _, end) = link(in: c, from: i) { i = end; continue }
			guard c[i] == mark else { i += 1; continue }
			var end = i
			while end < c.count, c[end] == mark { end += 1 }
			let run = end - i
			let fits = width == 2 ? run >= 2 : run % 2 == 1
			let endsWord = mark != "_" || end == c.count || !(c[end].isLetter || c[end].isNumber)
			if fits, endsWord, i > start, !c[i - 1].isWhitespace { return run == width || isOtherOpen ? end - width : i }
			// The other of the two marks, opening or closing inside this one.
			if width == 2 ? run % 2 == 1 : run == 2 { isOtherOpen.toggle() }
			i = end
		}
		return nil
	}

	/// Code between backticks: as many at the end as at the start, so code can hold some.
	private static func code(in c: [Character], from start: Int) -> (code: String, end: Int)? {
		let count = c[start...].prefix { $0 == "`" }.count
		var i = start + count
		while i < c.count {
			guard c[i] == "`" else { i += 1; continue }
			let run = c[i...].prefix { $0 == "`" }.count
			guard run == count else { i += run; continue }
			var code = String(c[(start + count)..<i])
			if count > 1, code.count > 2, code.hasPrefix(" "), code.hasSuffix(" ") { code = String(code.dropFirst().dropLast()) }
			return (code, i + run)
		}
		return nil
	}

	/// The end of a web address that starts here.
	private static func address(in c: [Character], from start: Int) -> Int? {
		guard ["http://", "https://"].contains(where: { c[start...].starts(with: Array($0)) }) else { return nil }
		return c[start...].firstIndex { $0.isWhitespace || "<>\")]".contains($0) } ?? c.count
	}

	private static func link(in c: [Character], from start: Int) -> (label: Range<Int>, url: String, end: Int)? {
		var i = start + 1
		while i < c.count, c[i] != "]" { i += c[i] == "\\" ? 2 : 1 }
		guard i + 1 < c.count, c[i + 1] == "(", i > start + 1 else { return nil }
		guard let end = c[(i + 2)...].firstIndex(of: ")"), end > i + 2 else { return nil }
		let url = String(c[(i + 2)..<end])
		guard !url.contains(" ") else { return nil }
		return ((start + 1)..<i, url, end + 1)
	}

	static func locationChip(place: EditorLocationLink.Place, label: String, url: String) -> NSAttributedString {
		let chip = LocationChipAttachment(place: place, label: label, font: NoteStyler.bodyFont)
		return NSAttributedString(string: "\u{FFFC}", attributes: [
			.attachment: chip, .appInlineLocationLabel: label, .noteLink: url
		])
	}

	private static func unescaped(_ s: String) -> String {
		var out = ""
		var escaping = false
		for ch in s {
			if !escaping, ch == "\\" { escaping = true; continue }
			if escaping, !escapable.contains(ch) { out.append("\\") }
			out.append(ch); escaping = false
		}
		return escaping ? out + "\\" : out
	}

	// MARK: - Writing

	static func hasObject(_ text: NSAttributedString) -> Bool {
		var found = false
		text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, stop in
			if value is NoteObjectAttachment { found = true; stop.pointee = true }
		}
		return found
	}

	/// Photos and tables have a line of their own: one that came to share a line with words or
	/// with another gets its own back. Nil when nothing has to move, or else where the new
	/// line breaks went in, counted in `text`.
	static func separatingObjects(in text: NSAttributedString) -> (text: NSMutableAttributedString, breaks: [Int])? {
		let ns = text.string as NSString
		var breaks: Set<Int> = []
		var objects: [(at: Int, kind: NoteParagraph)] = []
		text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: ns.length)) { value, range, _ in
			guard let object = value as? NoteObjectAttachment else { return }
			let after = NSMaxRange(range)
			let count = breaks.count
			if range.location > 0, ns.character(at: range.location - 1) != 10 { breaks.insert(range.location) }
			if after < ns.length, ns.character(at: after) != 10 { breaks.insert(after) }
			if breaks.count > count || breaks.contains(range.location) { objects.append((range.location, NoteParagraph(kind: object is TableAttachment ? .table : .photo))) }
		}
		guard !breaks.isEmpty else { return nil }
		let out = NSMutableAttributedString(attributedString: text)
		for (at, _) in objects {
			let line = ns.paragraphRange(for: NSRange(location: at, length: 0))
			let kind = text.attribute(.noteParagraph, at: NSMaxRange(line) - 1, effectiveRange: nil) as? NoteParagraph ?? .text
			out.addAttribute(.noteParagraph, value: kind.isObject ? .text : kind, range: line)
		}
		for (at, kind) in objects { out.addAttribute(.noteParagraph, value: kind, range: NSRange(location: at, length: min(2, ns.length - at))) }
		let sorted = breaks.sorted(), starts = Dictionary(objects.map { ($0.at, $0.kind) }, uniquingKeysWith: { a, _ in a })
		for at in sorted.reversed() {
			// The break ends the line before it: an object's, or the words'.
			let line = ns.paragraphRange(for: NSRange(location: at - 1, length: 0))
			let kind = text.attribute(.noteParagraph, at: NSMaxRange(line) - 1, effectiveRange: nil) as? NoteParagraph ?? .text
			// What an object's second character was marked as is the words' again.
			if starts[at] == nil { out.addAttribute(.noteParagraph, value: kind.isObject ? .text : kind, range: NSRange(location: at, length: 1)) }
			out.insert(NSAttributedString(string: "\n", attributes: [.noteParagraph: starts[at - 1] ?? (kind.isObject ? .text : kind)]), at: at)
		}
		NoteStyler.style(out, in: NSRange(location: 0, length: out.length))
		return (out, sorted)
	}

	static func markdown(from text: NSAttributedString) -> String {
		let text = separatingObjects(in: text)?.text ?? text
		var lines: [String] = []
		let ns = text.string as NSString
		var location = 0
		while location < ns.length {
			let range = ns.paragraphRange(for: NSRange(location: location, length: 0))
			location = NSMaxRange(range)
			let ended = ns.character(at: NSMaxRange(range) - 1) == 10
			let content = text.attributedSubstring(from: NSRange(location: range.location, length: range.length - (ended ? 1 : 0)))
			let paragraph = text.attribute(.noteParagraph, at: NSMaxRange(range) - 1, effectiveRange: nil) as? NoteParagraph ?? .text
			let number = text.attribute(.noteNumber, at: NSMaxRange(range) - 1, effectiveRange: nil) as? Int ?? 1
			lines.append(line(content, paragraph, number: number))
		}
		return lines.joined(separator: "\n")
	}

	private static func line(_ content: NSAttributedString, _ paragraph: NoteParagraph, number: Int) -> String {
		let indent = String(repeating: "    ", count: paragraph.level)
		switch paragraph.kind {
		case .text: return asText(inlineMarkdown(content))
		case .heading(let n): return String(repeating: "#", count: n) + " " + inlineMarkdown(content)
		case .bullet: return indent + "- " + inlineMarkdown(content)
		case .numbered: return indent + "\(number). " + inlineMarkdown(content)
		case .checkbox(let on): return indent + (on ? "- [x] " : "- [ ] ") + inlineMarkdown(content)
		case .quote: return "> " + inlineMarkdown(content)
		case .code:
			let code = content.string.replacingOccurrences(of: noteLineSeparator, with: "\n")
			var fence = "```"
			while code.contains(fence) { fence += "`" }
			return fence + paragraph.language + "\n" + code + "\n" + fence
		case .divider: return "---"
		case .photo, .table:
			var out: [String] = []
			content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.length)) { value, _, _ in
				if let photo = value as? PhotoAttachment { out.append(photo.markdown) }
				if let table = value as? TableAttachment { out.append(table.table.markdown) }
			}
			return out.joined(separator: " ")
		}
	}

	/// Text that would read as a list, a heading or a table keeps being text.
	private static func asText(_ line: String) -> String {
		let start = line.prefix { $0 == " " || $0 == "\t" }
		let rest = line.dropFirst(start.count)
		guard let first = rest.first, "#->+|_0123456789:".contains(first) else { return line }
		let written = line.components(separatedBy: "\n")[0]
		let isTableRule = written.contains("-") && written.contains("|") && written.allSatisfy { "-:| ".contains($0) }
		guard first == "|" || isTableRule || split(written).0.kind != .text else { return line }
		let digits = rest.prefix(while: \.isNumber)
		return start + digits + "\\" + rest.dropFirst(digits.count)
	}

	/// The text in runs that differ in meaning, not just in how they are drawn.
	private static func runs(_ text: NSAttributedString) -> [(string: String, attributes: [NSAttributedString.Key: Any])] {
		let ns = text.string as NSString
		var out: [(string: String, attributes: [NSAttributedString.Key: Any])] = []
		text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
			let string = ns.substring(with: range)
			if attributes[.attachment] == nil, let last = out.last, last.attributes[.attachment] == nil,
			   NSAttributedString.Key.noteInline.allSatisfy({ (last.attributes[$0] as? NSObject) == (attributes[$0] as? NSObject) }) {
				out[out.count - 1].string += string
			} else {
				out.append((string, attributes))
			}
		}
		return out
	}

	/// Keeps apart two marks that touch. It has no width, and is not part of the text.
	private static let markSeparator = "\u{200B}"

	static func inlineMarkdown(_ text: NSAttributedString) -> String {
		var out = ""
		var open: [NSAttributedString.Key] = []
		var openLink: String?
		let marks: [NSAttributedString.Key: String] = [.noteBold: "**", .noteItalic: "*", .noteStrike: "~~"]

		var endOfMark = 0

		/// "!" right before a link would make it a picture.
		func openBracket() {
			if out.last == "!" { out.removeLast(); out += "\\!" }
			out += "["
		}

		func close(downTo count: Int) {
			// A mark never closes after a space: the space moves outside it.
			var trailing = ""
			if open.count > count { while let last = out.last, last.isWhitespace { trailing.insert(out.removeLast(), at: trailing.startIndex) } }
			while open.count > count {
				let key = open.removeLast()
				if key == .noteLink { out += "](\(openLink ?? ""))"; openLink = nil } else { out += marks[key] ?? "" }
				endOfMark = out.count
			}
			out += trailing
		}

		let runs = runs(text), hasStrike = runs.contains { $0.attributes[.noteStrike] != nil }
		/// How many runs in a row have this from here on: what lasts longer goes outside.
		func lasting(_ key: NSAttributedString.Key, from index: Int) -> Int { runs[index...].prefix { $0.attributes[key] != nil }.count }
		for (index, (string, attributes)) in runs.enumerated() {
			if attributes[.attachment] != nil {
				close(downTo: 0)
				if let label = attributes[.appInlineLocationLabel] as? String, let url = attributes[.noteLink] as? String {
					openBracket()
					out += "\(escaped(label, isLabel: true, hasStrike: hasStrike))](\(url))"
				}
				continue
			}
			let link = attributes[.noteLink] as? String
			var wanted: [NSAttributedString.Key] = link == nil ? [] : [.noteLink]
			// What is already open stays outside.
			let keys = [.noteBold, .noteItalic, .noteStrike].filter { attributes[$0] != nil }
			wanted += open.filter(keys.contains) + keys.filter { !open.contains($0) }.sorted { lasting($0, from: index) > lasting($1, from: index) }
			var shared = 0
			while shared < open.count, shared < wanted.count, open[shared] == wanted[shared],
				  open[shared] != .noteLink || openLink == link { shared += 1 }
			close(downTo: shared)
			var body = Substring(string)
			if wanted.count > shared {
				while let first = body.first, first.isWhitespace { out.append(first); body = body.dropFirst() }
				guard !body.isEmpty else { continue }
			}
			for key in wanted[shared...] {
				open.append(key)
				if key == .noteLink { openBracket(); openLink = link; continue }
				// In the middle of a word one mark can start right where another ends.
				if out.count == endOfMark, out.last == marks[key]?.first { out += markSeparator }
				out += marks[key] ?? ""
			}
			out += attributes[.noteCode] != nil ? code(String(body)) : escaped(String(body), isLabel: link != nil, hasStrike: hasStrike)
		}
		close(downTo: 0)
		return out.replacingOccurrences(of: noteLineSeparator, with: "\\\n")
	}

	private static func code(_ s: String) -> String {
		// A line break is written outside the marks.
		if s.contains(noteLineSeparator) { return s.components(separatedBy: noteLineSeparator).map { $0.isEmpty ? "" : code($0) }.joined(separator: noteLineSeparator) }
		guard s.contains("`") else { return "`\(s)`" }
		var fence = "``"
		while s.contains(fence) { fence += "`" }
		return "\(fence) \(s) \(fence)"
	}

	/// Beside struck words a ~ of the text could join their marks.
	private static func escaped(_ s: String, isLabel: Bool, hasStrike: Bool) -> String {
		var out = ""
		var previous: Character?
		for ch in s {
			if "\\*`[".contains(ch) || (isLabel && ch == "]") || (ch == "_" && startsWord(after: previous)) { out.append("\\") }
			out.append(ch)
			previous = ch
		}
		return out.replacingOccurrences(of: hasStrike ? "~" : "~~", with: hasStrike ? "\\~" : "\\~\\~")
	}
}
