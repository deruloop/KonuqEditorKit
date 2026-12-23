import SwiftUI
import XCTest
@testable import KonuqEditorKit

final class NoteEditorTests: XCTestCase {
	private var window: UIWindow!
	private var view: NoteTextView!

	override func setUp() {
		super.setUp()
		view = NoteTextView()
		window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
		view.frame = window.bounds
		window.addSubview(view)
		window.isHidden = false
	}

	/// A keystroke as the system delivers it: the delegate is asked first.
	private func type(_ text: String) {
		for character in text {
			if view.delegate?.textView?(view, shouldChangeTextIn: view.selectedRange, replacementText: String(character)) != false { view.insertText(String(character)) }
		}
	}

	private func caret(after text: String) {
		let range = (view.textStorage.string as NSString).range(of: text)
		XCTAssertNotEqual(range.location, NSNotFound, "no “\(text)”")
		view.selectedRange = NSRange(location: NSMaxRange(range), length: 0)
	}

	private func select(from: String, to: String) {
		let ns = view.textStorage.string as NSString
		let start = ns.range(of: from).location
		view.selectedRange = NSRange(location: start, length: NSMaxRange(ns.range(of: to)) - start)
	}

	// MARK: Markdown

	func testMarkdownRoundTrip() {
		let chip = EditorLocationLink.markdown(name: "Fushimi Inari", latitude: 34.9, longitude: 135.7, area: "Kyoto", tintHex: "B5563C")
		let source = """
		# Title

		Plain, **bold**, *italic*, ***both***, ~~gone~~, `code` and [a link](https://konuq.app/x).
		**bold *and italic***
		At \(chip) with #tag
		- [x] done
		- [ ] todo
		- one
		    - nested
		1. first
		2. second
		> quoted
		```
		let a = 1
		# not a heading
		```
		---
		![The path](/a/b.jpg)
		![](/a/b.jpg "50%") ![Second](/a/c.jpg)
		one line\\
		and *another\\
		one* here
		- item\\
		    goes on
		ends with a slash \\\\
		| A | B |
		| --- | --- |
		| x \\| y | two<br>lines |
		2 \\* 3 \\* 4
		"""
		XCTAssertEqual(NoteMarkdown.markdown(from: NoteMarkdown.attributed(from: source)), source)
	}

	func testEveryLoadedNoteSavesBackUnchanged() {
		for source in ["", "one", "one\n", "\n\n", "a\n\nb", "- ", "5 * 3 = 15", "a_b_c", "#tag first", "**open", "[x", "|", "a | b"] {
			view.load(source)
			let saved = view.markdown
			view.load(saved)
			XCTAssertEqual(view.markdown, saved)
			XCTAssertEqual(view.textStorage.string, NoteMarkdown.attributed(from: source).string, source)
		}
	}

	func testStaysOnTheCurrentTextEngine() {
		view.load("a\n| A |\n| --- |\n| b |\n![](/x.jpg)")
		view.layoutIfNeeded()
		type("x")
		XCTAssertTrue(view.usesTextKit2)
	}

	// MARK: Typing

	func testMarkdownShortcuts() {
		for (typed, saved) in [("# T", "# T"), ("## T", "## T"), ("- a", "- a"), ("1. a", "1. a"), ("[] a", "- [ ] a"), ("> a", "> a"),
							   ("a **b** c", "a **b** c"), ("a *b* c", "a *b* c"), ("~~b~~ c", "~~b~~ c"), ("`b` c", "`b` c"),
							   ("[k](https://k.app) c", "[k](https://k.app) c")] {
			view.load("")
			type(typed)
			XCTAssertEqual(view.markdown, saved, typed)
		}
	}

	func testReturnInEachKind() {
		for (typed, saved) in [("# T\na", "# T\na"), ("- a\nb", "- a\n- b"), ("- a\n\nb", "- a\nb"), ("1. a\nb\nc", "1. a\n2. b\n3. c"),
							   ("[] a\nb", "- [ ] a\n- [ ] b"), ("> a\n\nb", "> a\nb"), ("``` a\nb\n\nc", "```\na\nb\n\nc\n```"), ("``` a\nb\n\n\nc", "```\na\nb\n```\nc")] {
			view.load("")
			type(typed)
			XCTAssertEqual(view.markdown, saved, typed)
		}
	}

	func testReturnInTheMiddle() {
		view.load("- [x] onetwo\nend")
		caret(after: "one")
		type("\n")
		XCTAssertEqual(view.markdown, "- [x] one\n- [ ] two\nend")
		view.load("## onetwo")
		view.selectedRange = NSRange(location: 0, length: 0)
		type("\n")
		XCTAssertEqual(view.markdown, "\n## onetwo")
	}

	func testBackspaceAtTheStart() {
		view.load("one\n- two")
		caret(after: "one\n")
		view.deleteBackward()
		XCTAssertEqual(view.markdown, "one\ntwo")
		view.deleteBackward()
		XCTAssertEqual(view.markdown, "onetwo")
		type("X")
		XCTAssertEqual(view.markdown, "oneXtwo")
	}

	func testBackspaceSelectsAnObjectBeforeDeletingIt() {
		view.load("a\n| A |\n| --- |\n| b |\nafter")
		caret(after: "\u{FFFC}\n")
		view.deleteBackward()
		XCTAssertEqual(view.selectedRange.length, 1)
		XCTAssertTrue(view.markdown.contains("| A |"))
		view.deleteBackward()
		XCTAssertEqual(view.markdown, "a\n\nafter")
	}

	func testDeletingAcrossParagraphsAndObjects() {
		view.load("# Heading here\ntext\n- [ ] item\n![](/x.jpg)\n> quote there")
		select(from: "ing here", to: "quote")
		view.deleteBackward()
		XCTAssertEqual(view.markdown, "# Head there")
		view.undoManager?.undo()
		XCTAssertEqual(view.markdown, "# Heading here\ntext\n- [ ] item\n![](/x.jpg)\n> quote there")
		view.undoManager?.redo()
		XCTAssertEqual(view.markdown, "# Head there")
	}

	func testSelectAllAndDeleteLeavesAnEmptyNote() {
		view.load("# a\n- b\n| A |\n| --- |\n| b |")
		view.selectAll(nil)
		XCTAssertEqual(view.selectedRange, NSRange(location: 0, length: 1), "the block first")
		view.selectAll(nil)
		view.deleteBackward()
		type("x")
		XCTAssertEqual(view.markdown, "x")
	}

	func testTypingBesideAnObjectGoesBelowIt() {
		view.load("![](/x.jpg)\nnext")
		view.selectedRange = NSRange(location: 1, length: 0)
		type("ab")
		XCTAssertEqual(view.markdown, "![](/x.jpg)\nab\nnext")
	}

	func testStylesOverSeveralParagraphs() {
		view.load("one\ntwo\nthree")
		select(from: "two", to: "three")
		view.setKind(.numbered)
		XCTAssertEqual(view.markdown, "one\n1. two\n2. three")
		select(from: "ne", to: "two")
		view.toggle(.noteBold)
		XCTAssertEqual(view.markdown, "o**ne**\n1. **two**\n2. three")
		view.toggle(.noteBold)
		XCTAssertEqual(view.markdown, "one\n1. two\n2. three")
		view.undoManager?.undo()
		view.undoManager?.undo()
		view.undoManager?.undo()
		XCTAssertEqual(view.markdown, "one\ntwo\nthree")
	}

	func testPasteReadsMarkdown() {
		view.load("start end")
		caret(after: "start")
		view.insertMarkdown(" **mid**", in: view.selectedRange)
		XCTAssertEqual(view.markdown, "start **mid** end")
		view.load("a\nb")
		caret(after: "a")
		view.insertMarkdown("- x\n- y", in: view.selectedRange)
		XCTAssertEqual(view.markdown, "a\n- x\n- y\nb")
	}

	func testTypingInALongNoteStaysQuick() {
		view.load((1...3000).map { "Paragraph \($0) with **bold** and #tag in it" }.joined(separator: "\n"))
		view.layoutIfNeeded()
		caret(after: "Paragraph 1500 ")
		view.scrollRangeToVisible(view.selectedRange)
		view.layoutIfNeeded()
		let start = CACurrentMediaTime()
		for _ in 0..<50 { type("a"); view.layoutIfNeeded() }
		let perKey = (CACurrentMediaTime() - start) / 50 * 1000
		print("ms per key: \(perKey)")
		XCTAssertLessThan(perKey, 16)
	}

	// MARK: Scrolling

	/// Where a paragraph's first line sits, as the top of the view would have to be to show it there.
	private func top(of text: String) -> CGFloat {
		let location = (view.textStorage.string as NSString).range(of: text).location
		let position = view.position(from: view.beginningOfDocument, offset: location)!
		return view.caretRect(for: position).minY - view.adjustedContentInset.top - 12
	}

	private func jump(_ forward: Bool) -> CGFloat? {
		guard let y = view.scrollToParagraph(forward: forward) else { return nil }
		view.setContentOffset(CGPoint(x: 0, y: y), animated: false)
		view.layoutIfNeeded()
		return y
	}

	func testParagraphJumpsPassEmptyLinesAndCrossLongParagraphs() {
		let long = Array(repeating: "Words that wrap across many lines of the note, one after another.", count: 120).joined(separator: " ")
		view.load((["Zero", "One", "", "", "Two", long, "Three"] + (1...40).map { "Line \($0)" }).joined(separator: "\n"))
		view.layoutIfNeeded()
		let page = view.bounds.height - view.adjustedContentInset.top - view.adjustedContentInset.bottom
		XCTAssertEqual(jump(true) ?? -1, top(of: "One"), accuracy: 8)
		XCTAssertEqual(jump(true) ?? -1, top(of: "Two"), accuracy: 8, "empty lines are passed over")
		let longTop = jump(true) ?? -1
		XCTAssertEqual(longTop, top(of: "Words that"), accuracy: 8)
		XCTAssertEqual(jump(true) ?? -1, longTop + page - 48, accuracy: 1, "a long paragraph is crossed a screen at a time")
		XCTAssertEqual(jump(false) ?? -1, longTop, accuracy: 8, "back goes to the start of the paragraph at the top")
		XCTAssertEqual(jump(false) ?? -1, top(of: "Two"), accuracy: 8)
		view.setContentOffset(CGPoint(x: 0, y: -view.adjustedContentInset.top), animated: false)
		view.layoutIfNeeded()
		XCTAssertNil(view.scrollToParagraph(forward: false), "nothing above the first paragraph")
	}

	func testHeadingJumpsPassBodyText() {
		let body = (1...60).map { "Line \($0) of plain text." }
		view.load((["# Trip", "Intro"] + body + ["## Day 1", "Walked."] + body + ["### Evening", "Dinner."]).joined(separator: "\n"))
		view.layoutIfNeeded()
		func heading(_ forward: Bool) -> CGFloat? {
			guard let y = view.scrollToParagraph(forward: forward, headings: true) else { return nil }
			view.setContentOffset(CGPoint(x: 0, y: y), animated: false)
			view.layoutIfNeeded()
			return y
		}
		// A title lands with the space above it.
		XCTAssertEqual(heading(true) ?? -1, top(of: "Day 1"), accuracy: 16, "body text is passed over")
		let end = view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height
		XCTAssertEqual(heading(true) ?? -1, min(top(of: "Evening"), end), accuracy: 16)
		XCTAssertEqual(heading(false) ?? -1, top(of: "Day 1"), accuracy: 16)
		XCTAssertEqual(heading(false) ?? -1, top(of: "Trip"), accuracy: 16)
	}

	// MARK: Blocks

	private func block(_ text: String) -> NSRange { view.blockRange(at: (view.textStorage.string as NSString).range(of: text).location) }

	private func host() {
		view.removeFromSuperview()
		let editor = NoteEditorView(view)
		editor.frame = window.bounds
		window.addSubview(editor)
		editor.layoutIfNeeded()
	}

	func testLineBreakStaysInTheBlock() {
		view.load("- one")
		caret(after: "one")
		view.breakLine()
		type("two\nthree")
		XCTAssertEqual(view.markdown, "- one\\\ntwo\n- three")
		view.load(view.markdown)
		XCTAssertEqual(view.paragraphRanges(in: NSRange(location: 0, length: view.textStorage.length)).count, 2)
	}

	func testMovingABlockTakesItsNestedItems() {
		view.load("1. a\n    - a1\n    - a2\n2. b\ntext")
		XCTAssertEqual(block("a").length, 8)
		view.selectBlocks(block("a"))
		view.moveBlocks(by: 1)
		XCTAssertEqual(view.markdown, "1. b\n2. a\n    - a1\n    - a2\ntext")
		view.moveBlocks(by: 1)
		XCTAssertEqual(view.markdown, "1. b\ntext\n1. a\n    - a1\n    - a2")
		view.moveBlocks(by: 1)
		view.moveBlocks(by: -1)
		view.moveBlocks(by: -1)
		XCTAssertEqual(view.markdown, "1. a\n    - a1\n    - a2\n2. b\ntext")
	}

	func testMovingTheLinesATextSelectionTouches() {
		view.load("one\ntwo\nthree\nfour")
		let text = view.textStorage.string as NSString
		let start = text.range(of: "wo").location
		view.selectedRange = NSRange(location: start, length: text.range(of: "thr").location + 3 - start)
		view.moveBlocks(by: 1)
		XCTAssertEqual(view.markdown, "one\nfour\ntwo\nthree")
		XCTAssertEqual((view.textStorage.string as NSString).substring(with: view.selectedRange), "wo\nthr", "the selection moves with its text")
		view.moveBlocks(by: -1)
		view.moveBlocks(by: -1)
		XCTAssertEqual(view.markdown, "two\nthree\none\nfour")
	}

	func testMovingIntoAnotherPlaceFitsTheLevel() {
		view.load("- a\n    - b\n        - c\ntext")
		view.move(block("b"), to: view.textStorage.length)
		XCTAssertEqual(view.markdown, "- a\ntext\n- b\n    - c")
	}

	func testMovingKeepsTheSameObject() {
		view.load("a\n| A |\n| --- |\n| b |\nc")
		let before = view.textStorage.attribute(.attachment, at: 2, effectiveRange: nil) as? TableAttachment
		view.move(NSRange(location: 2, length: 2), to: 0)
		XCTAssertTrue(view.textStorage.attribute(.attachment, at: 0, effectiveRange: nil) as? TableAttachment === before)
		XCTAssertEqual(view.markdown, "| A |\n| --- |\n| b |\na\nc")
	}

	func testDuplicateMakesAnotherObject() {
		view.load("![x](/x.jpg)\nc")
		view.selectBlocks(NSRange(location: 0, length: 2))
		view.duplicateBlocks()
		XCTAssertEqual(view.markdown, "![x](/x.jpg)\n![x](/x.jpg)\nc")
		XCTAssertFalse(view.textStorage.attribute(.attachment, at: 0, effectiveRange: nil) as AnyObject === view.textStorage.attribute(.attachment, at: 2, effectiveRange: nil) as AnyObject)
		view.deleteBackward()
		XCTAssertEqual(view.markdown, "![x](/x.jpg)\nc")
	}

	func testBlockSelectionByKeyboard() {
		view.load("one\ntwo\nthree")
		caret(after: "two")
		view.escape_()
		XCTAssertEqual(view.blocks, block("two"))
		type("x")
		XCTAssertEqual(view.markdown, "one\ntwo\nthree", "typing does not replace a block")
		view.extendDown_()
		XCTAssertEqual(view.blocks, NSRange(location: 4, length: 10))
		view.convert(to: .bullet)
		XCTAssertEqual(view.markdown, "one\n- two\n- three")
		view.deleteBackward()
		XCTAssertEqual(view.markdown, "one")
		XCTAssertNil(view.blocks)
		type("!")
		XCTAssertEqual(view.markdown, "one!")
	}

	func testSlashMenu() {
		host()
		view.load("")
		type("/")
		XCTAssertNotNil(view.menu)
		type("hea\n")
		XCTAssertNil(view.menu)
		type("Plan")
		XCTAssertEqual(view.markdown, "## Plan")
		type(" /nothing like it")
		XCTAssertNil(view.menu)
		XCTAssertEqual(view.markdown, "## Plan /nothing like it")
		view.load("say ")
		caret(after: "say ")
		type("/to")
		view.down_()
		view.escape_()
		XCTAssertNil(view.menu)
		XCTAssertEqual(view.markdown, "say /to")
		view.load("1/2")
		caret(after: "1/2")
		type("/")
		XCTAssertNil(view.menu, "a slash inside a word is a slash")
	}

	func testSlashTurnsALineWithTextIntoAnother() {
		host()
		view.load("buy milk ")
		caret(after: "milk ")
		type("/todo\n")
		XCTAssertEqual(view.markdown, "- [ ] buy milk ")
	}

	func testPlusOpensTheMenuOnANewLine() {
		host()
		view.load("one\ntwo")
		view.addBlock(below: 0)
		type("quo")
		XCTAssertNotNil(view.menu)
		type("\nhi")
		XCTAssertEqual(view.markdown, "one\n> hi\ntwo")
	}

	// MARK: Carousels

	private func photos() -> (PhotoAttachment, PhotoView)? {
		view.layoutIfNeeded()
		return view.object(in: NSRange(location: 0, length: view.textStorage.length)).flatMap { entry in (entry.attachment as? PhotoAttachment).flatMap { a in (entry.view as? PhotoView).map { (a, $0) } } }
	}

	func testCarouselAddRemoveAndReorder() throws {
		view.undoManager?.groupsByEvent = false
		defer { view.undoManager?.groupsByEvent = true }
		func step(_ body: () -> Void) { view.undoManager?.beginUndoGrouping(); body(); view.undoManager?.endUndoGrouping() }
		view.load("![a](/a.jpg \"50%\")\nend")
		let (attachment, carousel) = try XCTUnwrap(photos())
		step { carousel.add(["/b.jpg", "/c.jpg"]) }
		XCTAssertEqual(view.markdown, "![a](/a.jpg \"50%\") ![](/b.jpg) ![](/c.jpg)\nend")
		step { carousel.move(0, by: 1) }
		step { carousel.remove(0) }
		XCTAssertEqual(view.markdown, "![a](/a.jpg \"50%\") ![](/c.jpg)\nend")
		for _ in 0..<3 { view.undoManager?.undo() }
		XCTAssertEqual(view.markdown, "![a](/a.jpg \"50%\")\nend")
		XCTAssertEqual(attachment.items.count, 1)
		view.undoManager?.redo()
		XCTAssertEqual(attachment.items.count, 3)
		step { carousel.remove(2) }
		step { carousel.remove(1) }
		step { carousel.remove(0) }
		XCTAssertEqual(view.markdown, "end")
		view.undoManager?.undo()
		XCTAssertEqual(view.markdown, "![a](/a.jpg \"50%\")\nend")
	}

	func testCarouselKeepsOneHeight() {
		let items: [PhotoAttachment.Item] = [.init(reference: "/a"), .init(reference: "/b", caption: "two")]
		XCTAssertEqual(PhotoMetrics(items, width: 300).height, PhotoMetrics(items.reversed(), width: 300).height)
		XCTAssertEqual(PhotoMetrics(items, width: 720).columns, 2)
	}

	func testSmallerCarouselShowsTheNextPhotos() {
		let items = (0..<3).map { PhotoAttachment.Item(reference: "/\($0)") }
		let full = PhotoMetrics(items, width: 370)
		XCTAssertEqual(full.page, 370)
		XCTAssertEqual(full.stops, [0, 378, 756])
		// Two beside each other, then the third: the last stop ends with the text.
		let half = PhotoMetrics(items, width: 370, fraction: 0.5)
		XCTAssertEqual(half.page, 181)
		XCTAssertEqual(half.stops, [0, 189])
		let most = PhotoMetrics(items, width: 370, fraction: 0.75)
		XCTAssertEqual(most.stops.last, most.scroll)
		XCTAssertEqual(most.stops.count, 3)
		// All three fit: nothing to scroll and no dots.
		let third = PhotoMetrics(items, width: 370, fraction: 1 / 3)
		XCTAssertEqual(third.stops, [0])
		XCTAssertEqual(third.dots, 0)
		// The object keeps the text's width; a single photo takes its own.
		XCTAssertEqual(PhotoAttachment(items: items, fraction: 0.5).size(forWidth: 370).width, 370)
		XCTAssertEqual(PhotoAttachment(items: [items[0]], fraction: 0.5).size(forWidth: 370).width, 185)
		for width in stride(from: CGFloat(300), through: 900, by: 37) {
			for count in 2...7 {
				let items = (0..<count).map { PhotoAttachment.Item(reference: "/\($0)") }
				for fraction in stride(from: CGFloat(0.25), through: 1, by: 0.01) {
					let metrics = PhotoMetrics(items, width: width, fraction: fraction)
					XCTAssertEqual(metrics.stops, metrics.stops.sorted())
					XCTAssertEqual(metrics.stops.last, metrics.scroll)
					for (a, b) in zip(metrics.stops, metrics.stops.dropFirst()) where metrics.scroll > metrics.step * 0.25 { XCTAssertGreaterThan(b - a, metrics.step * 0.2) }
				}
			}
		}
	}

	/// A note can hold a hundred photos, and each page is a text field and a few views.
	func testCarouselMakesOnlyThePagesInView() throws {
		view.load((0..<10).map { "![\($0)](/\($0).jpg)" }.joined(separator: " ") + "\nend")
		host()
		RunLoop.main.run(until: Date().addingTimeInterval(0.1))
		let (_, carousel) = try XCTUnwrap(photos())
		carousel.layoutIfNeeded()
		func captions() -> [String] {
			let pager = carousel.subviews.compactMap { $0 as? UIScrollView }.first
			return pager?.subviews.flatMap(\.subviews).compactMap { ($0 as? NoteCaptionView)?.text } ?? []
		}
		XCTAssertEqual(captions(), ["0", "1"])
		carousel.show(9, animated: false)
		XCTAssertEqual(captions(), ["0", "1", "8", "9"])
		carousel.show(5, animated: false)
		XCTAssertEqual(captions(), ["0", "1", "4", "5", "6", "8", "9"])
		XCTAssertEqual(carousel.front, 5)
	}

	/// Words joined to a photo's line would not be saved, or the photo would not.
	func testPhotosKeepALineOfTheirOwn() {
		let note = "one\n![](/a.jpg)\ntwo"
		func check(_ from: Int, _ to: Int, _ text: String, _ expected: String, line: UInt = #line) {
			view.load(note)
			_ = view.becomeFirstResponder()
			view.selectedRange = NSRange(location: from, length: to - from)
			text.isEmpty ? view.deleteBackward() : type(text)
			XCTAssertEqual(view.markdown, expected, line: line)
			let saved = view.markdown
			view.load(saved)
			XCTAssertEqual(view.markdown, saved, line: line)
		}
		// "one", its line break, the photo, its line break, "two".
		check(0, 4, "x", "x\n![](/a.jpg)\ntwo")
		check(1, 4, "x", "ox\n![](/a.jpg)\ntwo")
		check(1, 4, "", "o\n![](/a.jpg)\ntwo")
		check(0, 4, "", "![](/a.jpg)\ntwo")
		check(5, 7, "x", "one\n![](/a.jpg)\nxwo")
		check(5, 7, "", "one\n![](/a.jpg)\nwo")
		check(1, 7, "x", "oxwo")
		check(4, 5, "x", "one\nx\ntwo")
		view.load(note)
		view.insertMarkdown("# T\nend", in: NSRange(location: 5, length: 0))
		XCTAssertEqual(view.markdown, "one\n![](/a.jpg)\n# T\nend\ntwo")
		view.load(note)
		view.insertMarkdown("word", in: NSRange(location: 0, length: 4))
		XCTAssertEqual(view.markdown, "word\n![](/a.jpg)\ntwo")
		// However it came about, saving loses nothing.
		let odd = NSMutableAttributedString(attributedString: NoteMarkdown.attributed(from: "# ab"))
		odd.insert(NoteMarkdown.object(PhotoAttachment(items: [.init(reference: "/p.jpg")])), at: 1)
		odd.insert(NoteMarkdown.object(TableAttachment(table: .init(rows: [["h"], ["c"]]))), at: 2)
		XCTAssertEqual(NoteMarkdown.markdown(from: odd), "# a\n![](/p.jpg)\n| h |\n| --- |\n| c |\n# b")
	}

	/// A touch makes the system forget what the next character looks like: the line decides.
	func testReturnAsksTheLineNotTheTypingLook() {
		let lines: [(String, below: String, above: String)] = [
			("- [ ] one", "- [ ] one\n- [ ] ", "- [ ] \n- [ ] one"), ("- [x] one", "- [x] one\n- [ ] ", "- [ ] \n- [x] one"),
			("- one", "- one\n- ", "- \n- one"), ("1. one", "1. one\n2. ", "1. \n2. one"), ("> one", "> one\n> ", "> \n> one"),
			("one", "one\n", "\none"), ("# one", "# one\n", "\n# one"), ("- a\n    - [ ] one", "- a\n    - [ ] one\n    - [ ] ", "- a\n    - [ ] \n    - [ ] one")
		]
		for (line, below, above) in lines {
			for (start, expected) in [(false, below), (true, above)] {
				view.load(line)
				let end = view.textStorage.length - 1
				view.selectedRange = NSRange(location: start ? end - 3 : end, length: 0)
				for look in [[:], [.noteParagraph: NoteParagraph(kind: .quote)]] as [[NSAttributedString.Key: Any]] {
					view.typingAttributes = look
					if view.textView(view, shouldChangeTextIn: view.selectedRange, replacementText: "\n") { view.insertText("\n") }
					XCTAssertEqual(view.markdown, expected, line)
					view.load(line)
					view.selectedRange = NSRange(location: start ? end - 3 : end, length: 0)
				}
			}
		}
	}

	func testTwoTablesInARowStayTwo() {
		let note = "| a | b |\n| --- | --- |\n| 1 | 2 |\n| c |\n| --- |\n| \\-- |\n| d |\n| --- |"
		view.load(note)
		XCTAssertEqual(view.markdown, note)
		XCTAssertEqual(NotePart.parts(of: note).map(\.kind), [.table([["a", "b"], ["1", "2"]]), .table([["c"], ["--"]]), .table([["d"]])])
	}

	// MARK: Undo inside objects

	func testTableTypingIsInTheNotesUndo() throws {
		view.undoManager?.groupsByEvent = false
		defer { view.undoManager?.groupsByEvent = true }
		func step(_ body: () -> Void) { view.undoManager?.beginUndoGrouping(); body(); view.undoManager?.endUndoGrouping() }
		view.load("a\n| A | B |\n| --- | --- |\n| x | y |")
		view.layoutIfNeeded()
		let table = try XCTUnwrap(view.object(in: NSRange(location: 2, length: 2))?.view as? TableView)
		table.focus(row: 1, column: 0)
		let cell = try XCTUnwrap(table.focusedField)
		step { cell.insertText("1"); cell.insertText("2") }
		XCTAssertTrue(view.markdown.contains("| x12 | y |"))
		cell.undoManager?.undo()
		XCTAssertTrue(view.markdown.contains("| x | y |"))
		XCTAssertEqual(cell.text, "x")
		cell.undoManager?.redo()
		XCTAssertTrue(view.markdown.contains("| x12 | y |"))
	}

	// MARK: Line breaks and code

	private func caretX() -> CGFloat { view.layoutIfNeeded(); return view.caretRect(for: view.selectedTextRange!.end).minX }

	func testCaretStartsTheLineAfterALineBreak() {
		host()
		for (markdown, words) in [("some words here", "here"), ("- an item", "item"), ("> a quote", "quote"), ("```\nsome code\n```", "code")] {
			view.load(markdown + "\nafter")
			view.layoutIfNeeded()
			let start = (view.textStorage.string as NSString).range(of: words).location
			view.selectedRange = NSRange(location: view.paragraphRange(at: start).location, length: 0)
			let left = caretX(), top = view.caretRect(for: view.selectedTextRange!.end).minY
			caret(after: words)
			view.breakLine()
			XCTAssertEqual(caretX(), left, accuracy: 1, markdown)
			XCTAssertGreaterThan(view.caretRect(for: view.selectedTextRange!.end).minY, top + 10, markdown)
			view.breakLine()
			XCTAssertEqual(caretX(), left, accuracy: 1, "\(markdown), second break")
			type("x")
			XCTAssertGreaterThan(caretX(), left + 3, markdown)
		}
	}

	private func tokens(_ language: String, _ code: String) -> [String: CodeLanguage.Token] {
		let code = code.replacingOccurrences(of: "\n", with: noteLineSeparator)
		let found = CodeLanguage.named(language)!.tokens(in: code, range: NSRange(location: 0, length: (code as NSString).length))
		return Dictionary(found.map { ((code as NSString).substring(with: $0.0), $0.1) }, uniquingKeysWith: { a, _ in a })
	}

	func testEveryLanguageReadsItsOwnCode() {
		let samples: [(String, String, [String: CodeLanguage.Token])] = [
			("bash", "echo \"hi\" $HOME # note\nls -la", ["echo": .keyword, "\"hi\"": .string, "$HOME": .property, "# note": .comment, "-la": .property]),
			("c", "#include <a.h>\nint main() { return 0; } // end", ["#include": .property, "int": .keyword, "main": .function, "0": .number, "// end": .comment]),
			("c++", "class Box { char c = 'x'; };", ["class": .keyword, "Box": .type, "'x'": .string]),
			("css", "a:hover { color: #ff0000; width: 10px } /* x */", ["color": .property, "#ff0000": .number, "10px": .number, "/* x */": .comment]),
			("go", "func main() { x := `raw` }", ["func": .keyword, "main": .function, "`raw`": .string]),
			("html", "<a href=\"x\">it's</a><!-- c -->", ["<a": .keyword, "href": .property, "\"x\"": .string, "</a": .keyword, "<!-- c -->": .comment]),
			("java", "@Override public String name() { return \"a\"; }", ["@Override": .property, "public": .keyword, "String": .type, "\"a\"": .string]),
			("js", "const a = `x ${b}`; /* two\nlines */ run('z')", ["const": .keyword, "`x ${b}`": .string, "/* two\(noteLineSeparator)lines */": .comment, "run": .function, "'z'": .string]),
			("json", "{\"key\": \"value\", \"n\": -1.5, \"b\": true}", ["\"key\"": .property, "\"value\"": .string, "-1.5": .number, "true": .keyword]),
			("kotlin", "fun main() { val a = 1 }", ["fun": .keyword, "main": .function, "val": .keyword, "1": .number]),
			("php", "<?php echo $name; # c", ["<?php": .property, "echo": .keyword, "$name": .property, "# c": .comment]),
			("py", "@cached\ndef hi(a):\n    return 'x' # c", ["@cached": .property, "def": .keyword, "hi": .function, "return": .keyword, "'x'": .string, "# c": .comment]),
			("rust", "fn f<'a>(s: &'a str) { println!(\"x\") }", ["fn": .keyword, "'a": .property, "println!": .property, "\"x\"": .string]),
			("sql", "SELECT name FROM users WHERE id = 3 -- c", ["SELECT": .keyword, "FROM": .keyword, "3": .number, "-- c": .comment]),
			("swift", "@State var name: String = \"\"\"\na\n\"\"\" // c", ["@State": .property, "var": .keyword, "String": .type, "// c": .comment]),
			("ts", "interface A { b: number }", ["interface": .keyword, "A": .type, "number": .keyword]),
			("yaml", "name: Konuq # c\non: true\nport: 80", ["name": .property, "# c": .comment, "true": .keyword, "80": .number])
		]
		XCTAssertEqual(Set(samples.map { CodeLanguage.named($0.0)!.id }), Set(CodeLanguage.all.map(\.id)), "a language without a sample")
		for (language, code, expected) in samples {
			let found = tokens(language, code)
			for (word, token) in expected { XCTAssertEqual(found[word], token, "\(language): \(word) in \(found)") }
		}
		XCTAssertNil(tokens("json", "{\"key\": 1}")["\"key\": 1}"])
		XCTAssertNil(tokens("css", "a:hover { color: red }")["a"])
	}

	func testReadingCodeStaysQuick() {
		let line = "let value = compute(\"a string\", 42) // and why "
		let code = Array(repeating: line, count: 400).joined(separator: noteLineSeparator)
		for language in CodeLanguage.all {
			for text in [code, String(repeating: "\"", count: 3000), String(repeating: "a", count: 20_000), String(repeating: "/* ", count: 3000)] {
				let start = CACurrentMediaTime()
				_ = language.tokens(in: text, range: NSRange(location: 0, length: (text as NSString).length))
				XCTAssertLessThan(CACurrentMediaTime() - start, 0.25, "\(language.id) on \(text.prefix(12))")
			}
		}
	}

	func testCodeLanguageIsSavedAndChanged() {
		for markdown in ["```swift\nlet a = 1\n\nlet b = 2\n```", "```\nplain\n```", "```mermaid\ngraph TD\n```", "````markdown\n```swift\nx\n```\n````"] {
			view.load(markdown)
			XCTAssertEqual(view.markdown, markdown)
		}
		view.load("```\nlet a = 1\n```\nafter")
		func color(_ word: String) -> UIColor? { view.textStorage.attribute(.foregroundColor, at: (view.textStorage.string as NSString).range(of: word).location, effectiveRange: nil) as? UIColor }
		XCTAssertEqual(color("let"), KonuqEditor.theme.primaryText)
		view.setLanguage("swift", at: 3)
		XCTAssertEqual(view.markdown, "```swift\nlet a = 1\n```\nafter")
		XCTAssertEqual(color("let"), CodeLanguage.color(.keyword))
		caret(after: "= 1")
		type(" // why")
		XCTAssertEqual(color("why"), CodeLanguage.color(.comment))
		XCTAssertEqual(color("after"), KonuqEditor.theme.primaryText)
	}

	func testACodeBlockAtTheTopIsWhole() throws {
		host()
		for markdown in ["```\na\n```", "a\n```\na\n```"] {
			view.load(markdown)
			view.layoutIfNeeded()
			let block = try XCTUnwrap(view.paragraphFrame(at: view.textStorage.length - 2)?.block)
			XCTAssertGreaterThanOrEqual(block.minY, 15, markdown)
			XCTAssertGreaterThan(block.height, NoteStyler.codeTop + NoteStyler.codePadding + 10, markdown)
		}
	}

	func testTypingCode() {
		view.load("")
		type("```swift\nif a {\n    b\n\nc\n\n\nout")
		XCTAssertEqual(view.markdown, "```swift\nif a {\n    b\n    \n    c\n```\nout")
		view.load("")
		type("```py x")
		XCTAssertEqual(view.markdown, "```py\nx\n```")
		type("“a”—")
		XCTAssertEqual(view.markdown, "```py\nx\"a\"--\n```")
	}

	func testCodeKeepsPastedLinesAndCopiesWithoutFences() {
		view.load("```swift\nab\n```\nafter")
		caret(after: "a")
		_ = view.delegate?.textView?(view, shouldChangeTextIn: view.selectedRange, replacementText: "\n# one\n- two\n")
		XCTAssertEqual(view.markdown, "```swift\na\n# one\n- two\nb\n```\nafter")
		XCTAssertEqual(view.copied((view.textStorage.string as NSString).range(of: "# one\(noteLineSeparator)- two")), "# one\n- two")
		view.load("## A **big** day")
		XCTAssertEqual(view.copied((view.textStorage.string as NSString).range(of: "big day")), "**big** day")
	}

	// MARK: Rows and columns

	private static let grid = "| A | B | C |\n| --- | --- | --- |\n| a1 | b1 | c1 |\n| a2 | b2 | c2 |"

	func testWholeRowsAndColumns() {
		let table = NoteTable(rows: [["A", "B", "C"], ["a", "b", "c"]])
		func after(_ body: (inout NoteTable) -> Void) -> [[String]] { var copy = table; body(&copy); return copy.rows }
		XCTAssertEqual(after { $0.insert(.row(1)) }, [["A", "B", "C"], ["", "", ""], ["a", "b", "c"]])
		XCTAssertEqual(after { $0.insert(.column(3)) }, [["A", "B", "C", ""], ["a", "b", "c", ""]])
		XCTAssertEqual(after { $0.duplicate(.column(0)) }, [["A", "A", "B", "C"], ["a", "a", "b", "c"]])
		XCTAssertEqual(after { $0.clear(.column(1)) }, [["A", "", "C"], ["a", "", "c"]])
		XCTAssertEqual(after { $0.move(.column(0), to: 2) }, [["B", "C", "A"], ["b", "c", "a"]])
		XCTAssertEqual(after { $0.move(.row(1), to: 0) }, [["a", "b", "c"], ["A", "B", "C"]])
		XCTAssertEqual(after { $0.remove(.column(1)) }, [["A", "C"], ["a", "c"]])
		XCTAssertEqual(after { $0.remove(.row(0)); $0.remove(.row(0)) }, [["a", "b", "c"]], "the last row stays")
	}

	func testHandleCommandsAreOneStepOfUndoEach() throws {
		host()
		window.makeKeyAndVisible()
		view.undoManager?.groupsByEvent = false
		defer { view.undoManager?.groupsByEvent = true }
		view.load(Self.grid)
		view.layoutIfNeeded()
		let table = try XCTUnwrap(view.object(in: NSRange(location: 0, length: 2))?.view as? TableView)
		let handles = TableHandles()
		handles.attach(to: table, scroll: UIScrollView(), grid: TableGridView(frame: .zero))
		table.focus(row: 2, column: 1)
		for line in [NoteTable.Line.row(1), .column(1)] {
			for command in handles.commands(for: line) {
				XCTAssertNotNil(UIImage(systemName: command.image), "no symbol \(command.image)")
				let before = view.markdown
				view.undoManager?.beginUndoGrouping()
				command.run(view)
				view.undoManager?.endUndoGrouping()
				XCTAssertNotEqual(view.markdown, before, command.title)
				XCTAssertNotNil(table.focusedField, "\(command.title) lost the keyboard")
				view.undoManager?.undo()
				XCTAssertEqual(view.markdown, before, command.title)
			}
		}
		XCTAssertEqual(handles.commands(for: .row(0)).map(\.title), ["Insert above", "Insert below", "Delete row", "Duplicate", "Move down", "Clear contents"])
		XCTAssertEqual(handles.commands(for: .column(2)).map(\.title), ["Insert left", "Insert right", "Delete column", "Duplicate", "Move line left", "Clear contents"])
		view.load("| A |\n| --- |")
		view.layoutIfNeeded()
		let single = try XCTUnwrap(view.object(in: NSRange(location: 0, length: 2))?.view as? TableView)
		handles.attach(to: single, scroll: UIScrollView(), grid: TableGridView(frame: .zero))
		XCTAssertFalse(handles.commands(for: .row(0)).contains { $0.isDestructive })
		XCTAssertFalse(handles.commands(for: .column(0)).contains { $0.isDestructive })
	}

	// MARK: Staying still

	/// Types at the end of a note longer than the screen and watches every scroll position,
	/// not just the last: the text may only ever move up, a line at a time.
	func testTextNeverMovesBackWhileTypingAtTheEnd() {
		// Without a host app animated scrolls never run, so they happen at once here.
		UIView.setAnimationsEnabled(false)
		defer { UIView.setAnimationsEnabled(true) }
		host()
		view.load((1...60).map { "Line \($0)" }.joined(separator: "\n"))
		view.layoutIfNeeded()
		window.makeKeyAndVisible()
		XCTAssertTrue(view.becomeFirstResponder())
		view.selectedRange = NSRange(location: view.textStorage.length - 1, length: 0)
		RunLoop.main.run(until: Date().addingTimeInterval(0.8))
		view.scrollRectToVisible(view.caretRect(for: view.selectedTextRange!.end), animated: false)
		view.layoutIfNeeded()
		var seen: [CGFloat] = [view.contentOffset.y]
		let watch = view.observe(\.contentOffset) { view, _ in if view.contentOffset.y != seen.last { seen.append(view.contentOffset.y) } }
		for character in "\nabc\ndef\n- one\ntwo\n\nend" {
			type(String(character))
			view.layoutIfNeeded()
			RunLoop.main.run(until: Date().addingTimeInterval(0.05))
		}
		RunLoop.main.run(until: Date().addingTimeInterval(0.6))
		watch.invalidate()
		let back = zip(seen, seen.dropFirst()).filter { $1 < $0 - 0.5 }
		XCTAssertTrue(back.isEmpty, "moved back: \(back) in \(seen.map { Int($0) })")
		let caret = view.caretRect(for: view.selectedTextRange!.end)
		XCTAssertLessThan(caret.maxY, view.contentOffset.y + view.bounds.height - view.adjustedContentInset.bottom, "\(seen.map { Int($0) }) content \(view.contentSize.height)")
	}

	/// Typing in the middle moves nothing above it.
	func testTypingLeavesWhatIsAboveInPlace() {
		host()
		view.load((1...60).map { "Line \($0)" }.joined(separator: "\n"))
		view.layoutIfNeeded()
		caret(after: "Line 12")
		let above = view.paragraphFrame(at: 40)?.block
		let offset = view.contentOffset
		for character in " and more text than fits on one line of this narrow window, so it wraps\nnew" { type(String(character)); view.layoutIfNeeded() }
		XCTAssertEqual(view.paragraphFrame(at: 40)?.block, above)
		XCTAssertEqual(view.contentOffset, offset)
	}

	/// After a photo the system asks to show everything from the photo to the caret.
	func testAskingForAnAreaTallerThanTheScreenKeepsTheCaret() {
		UIView.setAnimationsEnabled(false)
		defer { UIView.setAnimationsEnabled(true) }
		host()
		view.load((1...60).map { "Line \($0)" }.joined(separator: "\n"))
		view.layoutIfNeeded()
		window.makeKeyAndVisible()
		XCTAssertTrue(view.becomeFirstResponder())
		caret(after: "Line 50")
		// The first jump goes by estimated heights, the next ones by measured ones.
		for _ in 0..<6 {
			view.scrollRectToVisible(view.caretRect(for: view.selectedTextRange!.end), animated: false)
			view.layoutIfNeeded()
		}
		let offset = view.contentOffset.y
		let caret = view.caretRect(for: view.selectedTextRange!.end)
		XCTAssertGreaterThan(offset, 0)
		view.scrollRectToVisible(CGRect(x: 0, y: caret.maxY - 1000, width: 300, height: 1000), animated: false)
		XCTAssertEqual(view.contentOffset.y, offset, accuracy: 1)
	}

	// MARK: Tags

	func testTagSuggestionsAndCompletion() {
		view.load("Trip")
		view.knownTags = ["travel", "tea", "work"]
		_ = view.becomeFirstResponder()
		caret(after: "Trip")
		type(" #t")
		XCTAssertEqual(view.tagSuggestions, ["travel", "tea"])
		type("e")
		XCTAssertEqual(view.tagSuggestions, ["tea"])
		view.completeTag("tea")
		XCTAssertEqual(view.markdown, "Trip #tea ")
		XCTAssertEqual(view.tagSuggestions, [])
		type("ok")
		XCTAssertEqual(view.markdown, "Trip #tea ok")
	}

	func testNoTagSuggestionsWhereThereIsNoTag() {
		view.knownTags = ["travel"]
		_ = view.becomeFirstResponder()
		for (note, after) in [("a#tr", "#tr"), ("```\n#tr\n```", "#tr"), ("[x #tr](https://a.b)", "#tr"), ("# tr", "tr")] {
			view.load(note)
			caret(after: after)
			XCTAssertEqual(view.tagSuggestions, [], note)
		}
	}

	func testClosedSuggestionsStayClosedForThatTag() {
		view.knownTags = ["travel"]
		view.load("")
		_ = view.becomeFirstResponder()
		type("#tr")
		view.closeTags()
		type("a")
		XCTAssertEqual(view.tagSuggestions, [])
		type(" #tr")
		XCTAssertEqual(view.tagSuggestions.first, "travel")
	}

	// MARK: Links

	func testAddressesOpenWithoutChangingTheNote() {
		view.load("Go to konuq.app/x or `a.com`, not file.md")
		XCTAssertEqual(view.textStorage.attribute(.noteAddress, at: 7, effectiveRange: nil) as? String, "https://konuq.app/x")
		XCTAssertNil(view.textStorage.attribute(.noteAddress, at: 23, effectiveRange: nil))
		XCTAssertEqual(view.markdown, "Go to konuq.app/x or `a.com`, not file.md")
	}

	func testLinkIsSetAndRemoved() {
		view.load("See the site now")
		select(from: "the", to: "site")
		view.setLink("https://a.b/c(d)", on: view.selectedRange)
		XCTAssertEqual(view.markdown, "See [the site](https://a.b/c%28d%29) now")
		view.setLink(nil, on: (view.textStorage.string as NSString).range(of: "the site"))
		XCTAssertEqual(view.markdown, "See the site now")
	}

	func testNewLinkAtTheCaret() {
		view.load("See ")
		caret(after: "See ")
		view.setLink("https://konuq.app", on: view.selectedRange, words: "the site")
		XCTAssertEqual(view.markdown, "See [the site](https://konuq.app)")
		type(" and")
		XCTAssertEqual(view.markdown, "See [the site](https://konuq.app) and")
	}

	// MARK: Dictation

	func testDictationReplacesItsOwnWordsAndIsOneStepOfUndo() {
		view.load("Start")
		view.dictate("hello")
		view.dictate("hello there")
		view.dictate("Hello there, friend.")
		XCTAssertEqual(view.markdown, "Start Hello there, friend.")
		view.dictation = nil
		RunLoop.main.run(until: Date().addingTimeInterval(0.05))
		view.dictate("Again")
		XCTAssertEqual(view.markdown, "Start Hello there, friend. Again")
		view.undoManager?.undo()
		XCTAssertEqual(view.markdown, "Start Hello there, friend.")
		view.undoManager?.undo()
		XCTAssertEqual(view.markdown, "Start")
		view.undoManager?.redo()
		XCTAssertEqual(view.markdown, "Start Hello there, friend.")
	}

	/// The system can clear the history while words come in, which turns undo on again.
	func testDictationSurvivesAClearedHistory() {
		view.load("Start")
		view.onEdit = { [weak view] in view?.undoManager?.removeAllActions() }
		view.dictate("one")
		view.dictate("one two")
		XCTAssertEqual(view.markdown, "Start one two")
	}

	func testTypingInterruptsDictation() {
		var interruptions = 0
		view.onDictationInterrupted = { interruptions += 1 }
		view.load("")
		_ = view.becomeFirstResponder()
		view.dictate("one")
		XCTAssertEqual(interruptions, 0)
		type("!")
		XCTAssertEqual(interruptions, 1)
		view.dictate("two")
		XCTAssertEqual(view.markdown, "one! two")
	}

	// MARK: Clipboard

	/// The pasteboard itself is closed to tests without an app: the UI tests copy and paste.
	func testCopiesForOtherApps() throws {
		let note = "# Trip\nGo **now** to [site](https://a.b)\n- one\n    - [x] two\n| a | b |\n| --- | --- |\n| 1 | 2 |"
		view.load(note)
		let item = NoteClipboard.item(markdown: note, text: view.textStorage, format: .formatted)
		XCTAssertEqual(item["public.utf8-plain-text"] as? String, "Trip\nGo now to site\n• one\n    ☑ two\na\tb\n1\t2")
		let html = try XCTUnwrap(item["public.html"] as? String)
		XCTAssertTrue(html.contains("<h1>Trip</h1><p>Go <strong>now</strong> to <a href=\"https://a.b\">site</a></p><ul><li>one</li><ul><li>☑ two</li></ul></ul><table>"), html)
		XCTAssertNotNil(item["public.rtf"])
		XCTAssertEqual(NoteClipboard.item(markdown: note, text: view.textStorage, format: .markdown)["public.utf8-plain-text"] as? String, note)
	}

	func testReadsTheBlocksOfANote() {
		let parts = NotePart.parts(of: "# Trip\nGo **now** to [📍 Roma](https://maps.apple.com/?q=Roma)\\\nlater\n1. one\n    - [x] two\n2. three\n\n```swift\nlet a = 1\n```\n![Sea \\] view](media:a.jpg \"50%\") ![](media:b.mov)\n---\n> said\n| a | b |\n| --- | --- |\n| 1 | x<br>y |")
		XCTAssertEqual(parts.map(\.kind), [
			.heading(1), .text, .numbered(1), .checkbox(true), .numbered(2), .text, .code(language: "swift"),
			.photos([.init(reference: "media:a.jpg", caption: "Sea ] view"), .init(reference: "media:b.mov")], width: 0.5),
			.divider, .quote, .table([["a", "b"], ["1", "x\ny"]])
		])
		XCTAssertEqual(parts[1].runs, [
			.init("Go "), .init("now", isBold: true), .init(" to "), .init("📍 Roma", link: "https://maps.apple.com/?q=Roma"), .init("\nlater")
		])
		XCTAssertEqual(parts[3].level, 1)
		guard case .photos(let photos, _) = parts[7].kind else { return XCTFail() }
		XCTAssertEqual(photos.map(\.isVideo), [false, true])
		XCTAssertEqual(parts.plainText, "Trip\nGo now to 📍 Roma\nlater\n1. one\n    ☑ two\n2. three\n\nlet a = 1\n---\nsaid\na\tb\n1\tx y")
		XCTAssertEqual(NotePart.runs(of: "1. a **b** \\#c"), [.init("1. a "), .init("b", isBold: true), .init(" #c")])
	}

	/// A host gives the note before the editor is on screen.
	@MainActor func testScrollsANoteLoadedBeforeItIsShown() {
		let model = NoteEditorModel()
		model.load("# Title\n" + (1...60).map { "Line \($0)" }.joined(separator: "\n") + "\n![](media:a.jpg) ![](media:b.jpg)\nend")
		let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
		let host = UIHostingController(rootView: NoteEditor(model))
		window.rootViewController = host
		window.isHidden = false
		window.layoutIfNeeded()
		RunLoop.main.run(until: Date().addingTimeInterval(0.5))
		XCTAssertGreaterThan(model.textView.contentSize.height, 1500)
	}

	// MARK: Languages

	func testEveryLanguageHasEveryText() throws {
		func texts(_ language: String) throws -> [String: String] {
			let url = try XCTUnwrap(Bundle.module.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language))
			return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
		}
		let english = try texts("en")
		XCTAssertEqual(english["Turn into"], "Turn into")
		for language in ["ar", "de", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "zh-Hans"] {
			XCTAssertEqual(Set(try texts(language).keys), Set(english.keys), language)
		}
		let previous = KonuqEditor.preferredLanguageCode
		KonuqEditor.preferredLanguageCode = "it"
		defer { KonuqEditor.preferredLanguageCode = previous }
		view.load("")
		_ = view.becomeFirstResponder()
		type("/")
		XCTAssertEqual(view.menu?.shown.first?.label, "Testo")
		// Found by its name and by the English one.
		type("tito")
		XCTAssertEqual(view.menu?.shown.first?.title, "Title")
	}

	// MARK: The model

	@MainActor func testModelKeepsANoteThatDidNotChange() {
		let model = NoteEditorModel(markdown: "One")
		model.insert("two")
		XCTAssertEqual(model.markdown, "One" + "two")
		XCTAssertEqual(model.revision, 1)
		model.load("One")
		XCTAssertEqual(model.markdown, "One")
		XCTAssertEqual(model.revision, 1)
		XCTAssertFalse(model.isEmpty)
		model.load("")
		XCTAssertTrue(model.isEmpty)
	}

	/// What is typed as text is text when the note opens again.
	func testEveryLineOfTextSurvivesSaving() {
		for line in ["a*b*c", "**", "__init__", "_x", "x_", "#_a_", "\\", "[a](b", "~~~", "`", "``x", "a\\*b", "!", "![x](y)", "[x](y z)", "*a **b*", "1986. A year", "<br>", "&amp;", ":--", "| - |"] {
			let text = NSMutableAttributedString()
			NoteMarkdown.append(NSAttributedString(string: line), .text, to: text)
			let saved = NoteMarkdown.markdown(from: text)
			XCTAssertEqual(NoteMarkdown.attributed(from: saved).string, line + "\n", saved)
		}
	}
}
