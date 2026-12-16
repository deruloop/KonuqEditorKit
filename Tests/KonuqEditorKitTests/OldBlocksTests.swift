import XCTest
@testable import KonuqEditorKit

/// Notes of the block editor turned into markdown, and back on screen with the same words.
final class OldBlocksTests: XCTestCase {
	private func note(_ kinds: EditorBlockKind...) -> String {
		kinds.enumerated().map { EditorBlockSnapshot(id: "\($0)", kind: $1, parentId: nil, position: $0) }.markdown
	}
	private func text(_ text: String, _ style: TextStyle = .text) -> EditorBlockKind { .text(text: text, style: style) }
	/// What the note shows, without its marks.
	private func shown(_ markdown: String) -> String { String(NoteMarkdown.attributed(from: markdown).string.dropLast()) }

	func testStyles() {
		XCTAssertEqual(
			note(text("Trip", .title), text("Plan", .description), text("Day", .heading3), text("milk", .listBullet), text("[x] call", .checkbox), text("[ ] pay", .checkbox),
				 text("aside", .toggle), text("let a = **1**\nb", .code), text("----"), text(""), text("end")),
			"# Trip\n## Plan\n### Day\n- milk\n- [x] call\n- [ ] pay\n> aside\n```\nlet a = **1**\nb\n```\n---\n\nend"
		)
	}

	func testTextThatLooksLikeABlockStaysText() {
		for line in ["# not a title", "- dash", "* star", "+ plus", "> more", "7. seven", "1. one alone", "[ ] box", "- [x] done", "---", "```", "| a | b |", "  - inside", "12) twelve", "___"] {
			let saved = note(text("before"), text(line), text("after"))
			if line == "---" { XCTAssertEqual(saved, "before\n---\nafter"); continue }
			let read = NoteMarkdown.attributed(from: saved)
			XCTAssertEqual(read.string, "before\n\(line)\nafter\n", saved)
			XCTAssertEqual(NoteMarkdown.markdown(from: read), saved)
			read.enumerateAttribute(.noteParagraph, in: NSRange(location: 0, length: read.length)) { value, _, _ in XCTAssertEqual((value as? NoteParagraph)?.kind, .text, saved) }
		}
	}

	func testATableTypedAsTextStaysText() {
		let saved = note(text("a | b"), text("--- | ---"), text("1 | 2"))
		XCTAssertEqual(shown(saved), "a | b\n--- | ---\n1 | 2")
	}

	func testNumberedLines() {
		XCTAssertEqual(note(text("1. one"), text("2. two"), text("3. three"), text("5. five")), "1. one\n2. two\n3. three\n5\\. five")
	}

	func testInlineMarksOfTheOldEditor() {
		let saved = note(text("**bold** __also__ *it* _it too_ ~~gone~~ `co_de` snake_case_word 2 * 3 * 4 #a_tag_b"))
		XCTAssertEqual(saved, "**bold** **also** *it* *it too* ~~gone~~ `co_de` snake_case_word 2 \\* 3 \\* 4 #a_tag_b")
		XCTAssertEqual(shown(saved), "bold also it it too gone co_de snake_case_word 2 * 3 * 4 #a_tag_b")
	}

	func testAddressesAndLinksAreKept() {
		let address = "https://x.org/a_b_c/*d*?q=_1_"
		XCTAssertEqual(shown(note(text("see \(address) now"))), "see \(address) now")
		let link = "[the *site*](https://x.org/a_b_c)"
		let read = NoteMarkdown.attributed(from: note(text("see \(link)")))
		XCTAssertEqual(read.attribute(.noteLink, at: 5, effectiveRange: nil) as? String, "https://x.org/a_b_c")
		let place = EditorLocationLink.markdown(name: "Saiho-ji", latitude: 34.9, longitude: 135.6, area: "Kyoto", tintHex: "3B82F6")
		XCTAssertEqual(note(text("at \(place)")), "at \(place)")
	}

	func testLineBreaksAndBackslashes() {
		let saved = note(text("one\ntwo\\three \\* four"))
		XCTAssertEqual(shown(saved), "one\u{2028}two\\three \\* four")
	}

	func testMediaBecomesCarousels() {
		XCTAssertEqual(
			note(.image(reference: "media:a.jpg", displayStyle: .medium, caption: "The **path** [x]"), .image(reference: "media:b.jpg", displayStyle: .medium), text(""),
				 .image(reference: "media:c.jpg", displayStyle: .small), .video(reference: "media:d.mov", displayStyle: .large), .video(reference: "phasset:E/L0/001", displayStyle: .large)),
			"![The path \\[x\\]](media:a.jpg) ![](media:b.jpg)\n\n![](media:c.jpg \"50%\")\n![](media:d.mov)\n![](phasset:E/L0/001#video)"
		)
	}

	func testBlocksAreReadInTheirOrder() {
		let blocks = [EditorBlockSnapshot(id: "b", kind: text("two"), parentId: nil, position: 5), EditorBlockSnapshot(id: "a", kind: text("one"), parentId: nil, position: 1)]
		XCTAssertEqual(blocks.markdown, "one\ntwo")
		XCTAssertEqual([EditorBlockSnapshot]().markdown, "")
	}

	private struct Dice: RandomNumberGenerator {
		var state: UInt64
		mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ (state >> 29) }
	}

	/// What each stretch of text is, however the stretches are cut.
	private func meaning(_ text: NSAttributedString) -> [String] {
		(text.string as NSString).length == 0 ? [] : (0..<text.length).map { i in
			let attributes = text.attributes(at: i, effectiveRange: nil)
			// Spaces at the edge of bold words are saved outside the marks.
			let character = (text.string as NSString).character(at: i)
			if UnicodeScalar(character).map(CharacterSet.whitespacesAndNewlines.contains) == true { return " " }
			let marks = NSAttributedString.Key.noteInline.compactMap { key in attributes[key].map { "\(key.rawValue)=\($0)" } }.sorted()
			return "\(character) " + marks.joined(separator: ",")
		}
	}

	/// Thousands of notes made of marks in odd places: the words, what is bold and what is
	/// a list are the same after saving, and saving again changes nothing.
	func testNothingIsLostInOddNotes() {
		let pieces = ["a", "word", " ", " ", "*", "**", "***", "_", "__", "~~", "~", "`", "``", "\\", "[", "]", "(", ")", "[x](https://a.b/c_d)", "https://a.b/_x_", "#tag_a", "#", "- ", "1. ", "2) ", "> ", "|", "---", "![", "!", "\n", "é", "👨‍👩‍👧", "[ ] ", "<br>", ".", "<https://a.b>", "\t"]
		let styles: [TextStyle] = [.text, .text, .text, .title, .heading3, .listBullet, .checkbox, .toggle, .code]
		var dice = Dice(state: 42)
		var failures = 0
		for _ in 0..<6000 where failures < 5 {
			let kinds = (0..<Int.random(in: 1...4, using: &dice)).map { _ in
				(text: (0..<Int.random(in: 0...9, using: &dice)).map { _ in pieces.randomElement(using: &dice)! }.joined(), style: styles.randomElement(using: &dice)!)
			}
			let saved = kinds.enumerated().map { EditorBlockSnapshot(id: "\($0)", kind: .text(text: $1.text, style: $1.style), parentId: nil, position: $0) }.markdown
			let read = NoteMarkdown.attributed(from: saved)
			let again = NoteMarkdown.markdown(from: read)
			if again != saved { failures += 1; XCTFail("saved again as\n\(again)\nfrom\n\(saved)") }
			// One paragraph per block, with the words the old block showed.
			let lines = read.string.components(separatedBy: "\n").dropLast()
			guard lines.count == kinds.count else { failures += 1; XCTFail("\(kinds) became\n\(saved)"); continue }
			var start = 0
			for (line, kind) in zip(lines, kinds) {
				let length = (line as NSString).length
				defer { start += length + 1 }
				var source = kind.text.replacingOccurrences(of: "\n", with: "\u{2028}")
				if kind.style == .code { XCTAssertEqual(line, source); continue }
				if kind.style == .text, ["---", "----"].contains(kind.text.trimmingCharacters(in: .whitespaces)) { continue }
				if kind.style == .checkbox, source == "[ ]" || source.hasPrefix("[ ] ") { source = String(source.dropFirst(source.hasPrefix("[ ] ") ? 4 : 3)) }
				let paragraph = read.attribute(.noteParagraph, at: start, effectiveRange: nil) as? NoteParagraph
				if kind.style == .text, paragraph?.kind == .numbered { continue }
				let shown = meaning(read.attributedSubstring(from: NSRange(location: start, length: length))), wanted = meaning(NoteMarkdown.inline(source, isRaw: true))
				if shown != wanted { failures += 1; XCTFail("\(kind)\nshows \(line)\nsaved as\n\(saved)") }
				if kind.style == .text, paragraph?.kind != .text { failures += 1; XCTFail("\(kind) is a \(String(describing: paragraph?.kind))\nsaved as\n\(saved)") }
			}
		}
	}
}
