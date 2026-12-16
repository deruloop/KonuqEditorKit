import XCTest
@testable import KonuqEditorKit

/// Undo and redo through the real editor: typing goes in through the text view, so
/// every styling pass that used to empty the history runs here too.
@MainActor
final class UndoHistoryTests: XCTestCase {
	private var window: UIWindow!
	private var editor: BlocksEditorViewController!

	override func setUp() async throws {
		editor = BlocksEditorViewController()
		editor.autoFocusOnAppear = false
		window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
		window.rootViewController = editor
		window.makeKeyAndVisible()
		window.layoutIfNeeded()
	}

	override func tearDown() async throws {
		window.isHidden = true
		window = nil
		editor = nil
	}

	private func load(_ texts: [(String, TextStyle)]) {
		editor.setBlocks(texts.enumerated().map { index, item in
			EditorBlockSnapshot(id: "b\(index)", kind: .text(text: item.0, style: item.1), parentId: nil, position: index)
		})
		window.layoutIfNeeded()
		settle()
	}

	private func settle(_ seconds: TimeInterval = 0.05) {
		RunLoop.main.run(until: Date().addingTimeInterval(seconds))
	}

	private func cells(in view: UIView) -> [BlockCell] {
		(view as? BlockCell).map { [$0] } ?? view.subviews.flatMap { cells(in: $0) }
	}

	private func cell(_ id: String) -> BlockCell {
		cells(in: editor.view).first { $0.blockId == id }!
	}

	private func focus(_ id: String) -> BlocksEditorTextView {
		let textView = cell(id).textView
		textView.becomeFirstResponder()
		textView.selectedRange = NSRange(location: textView.attributedText.length, length: 0)
		settle()
		return textView
	}

	private func type(_ text: String, in textView: UITextView) {
		for character in text {
			textView.insertText(String(character))
			settle(0.005)
		}
	}

	private var texts: [String] {
		editor.snapshotBlocks().map { if case let .text(text, _) = $0.kind { return text } else { return "<media>" } }
	}

	func testTypingIsUndoneAndRedone() {
		load([("Hello", .text)])
		let textView = focus("b0")
		type(" big world", in: textView)
		XCTAssertEqual(texts, ["Hello big world"])
		XCTAssertTrue(editor.editorUndoManager.canUndo)

		editor.performDocumentUndo()
		settle()
		XCTAssertEqual(texts, ["Hello"])
		XCTAssertEqual(cell("b0").textView.text, "Hello")
		XCTAssertEqual(cell("b0").textView.selectedRange.location, 5)

		editor.performDocumentRedo()
		settle()
		XCTAssertEqual(texts, ["Hello big world"])
	}

	/// Tags, links and checkboxes rewrite the text view's attributed text while typing.
	func testTypingThatIsRestyledStaysOneStep() {
		load([("[ ] Call", .checkbox)])
		let textView = focus("b0")
		type(" #home deruloop.dev", in: textView)
		XCTAssertTrue(texts[0].contains("#home"))
		editor.performDocumentUndo()
		settle()
		XCTAssertEqual(texts, ["[ ] Call"])
		XCTAssertFalse(editor.editorUndoManager.canUndo, "one stretch of typing is one step")
	}

	func testTheTextViewAndTheEditorShareOneHistory() {
		load([("A", .text)])
		let textView = focus("b0")
		XCTAssertTrue(textView.undoManager === editor.editorUndoManager)
		type("bc", in: textView)
		textView.undoManager?.undo()
		settle()
		XCTAssertEqual(texts, ["A"])
		XCTAssertFalse(editor.editorUndoManager.canUndo, "UIKit must not add steps of its own")
	}

	func testDeletingAfterTypingIsItsOwnStep() {
		load([("", .text)])
		let textView = focus("b0")
		type("word", in: textView)
		textView.deleteBackward()
		textView.deleteBackward()
		settle()
		XCTAssertEqual(texts, ["wo"])
		editor.performDocumentUndo()
		settle()
		XCTAssertEqual(texts, ["word"])
		editor.performDocumentUndo()
		settle()
		XCTAssertEqual(texts, [""])
	}

	func testAPauseStartsANewStep() {
		load([("", .text)])
		let textView = focus("b0")
		type("one", in: textView)
		settle(BlocksEditorViewController.TypingRun.pause + 0.2)
		type(" two", in: textView)
		editor.performDocumentUndo()
		settle()
		XCTAssertEqual(texts, ["one"])
	}

	func testALateCorrectionUndoesWithTheWordItCorrects() {
		load([("Hello", .text)])
		let textView = focus("b0")
		type(" teh", in: textView)
		settle(BlocksEditorViewController.TypingRun.pause + 0.2)
		let start = textView.position(from: textView.endOfDocument, offset: -3)!
		textView.replace(textView.textRange(from: start, to: textView.endOfDocument)!, withText: "the")
		settle()
		XCTAssertEqual(texts, ["Hello the"])
		editor.performDocumentUndo()
		settle()
		XCTAssertEqual(texts, ["Hello"])
	}

	func testALinkTakingItsTitleIsNotAStep() {
		load([("See", .text), ("Below", .text)])
		let textView = focus("b0")
		type(" [site](https://example.com)", in: textView)
		_ = focus("b1")
		settle(0.2)
		XCTAssertEqual(texts.first, "See [site](https://example.com)")
		editor.performDocumentUndo()
		settle()
		XCTAssertEqual(texts.first, "See")
	}

	/// An app can set the blocks before the editor is on screen, so the first frame
	/// already shows them.
	func testBlocksSetBeforeTheEditorAppearsAreThereAndFocusWaits() {
		let early = BlocksEditorViewController()
		early.setBlocks([EditorBlockSnapshot(id: "e", kind: .text(text: "Ready", style: .text), parentId: nil, position: 0)])
		window.rootViewController = early
		window.layoutIfNeeded()
		XCTAssertEqual(cells(in: early.view).map(\.textView.text), ["Ready"])
		settle(0.4)
		XCTAssertEqual(cells(in: early.view).map(\.textView.isFirstResponder), [true])
	}

	func testTypingAcrossBlocksUndoesInOrder() {
		load([("First", .text), ("Second", .text)])
		type("!", in: focus("b0"))
		type("?", in: focus("b1"))
		XCTAssertEqual(texts, ["First!", "Second?"])
		editor.performDocumentUndo()
		settle()
		XCTAssertEqual(texts, ["First!", "Second"])
		editor.performDocumentUndo()
		settle()
		XCTAssertEqual(texts, ["First", "Second"])
		editor.performDocumentRedo()
		editor.performDocumentRedo()
		settle()
		XCTAssertEqual(texts, ["First!", "Second?"])
	}

	func testReturnIsUndoneWithTheKeyboardStillUp() {
		load([("HelloWorld", .text)])
		let textView = focus("b0")
		textView.selectedRange = NSRange(location: 5, length: 0)
		_ = textView.delegate?.textView?(textView, shouldChangeTextIn: NSRange(location: 5, length: 0), replacementText: "\n")
		settle(0.5)
		XCTAssertEqual(texts, ["Hello", "World"])
		editor.performDocumentUndo()
		settle(0.5)
		XCTAssertEqual(texts, ["HelloWorld"])
		XCTAssertTrue(cell("b0").textView.isFirstResponder)
		XCTAssertEqual(cell("b0").textView.selectedRange.location, 5)
		editor.performDocumentRedo()
		settle(0.5)
		XCTAssertEqual(texts, ["Hello", "World"])
	}

	func testBoldIsUndone() {
		load([("Hello", .text)])
		let textView = focus("b0")
		textView.selectedRange = NSRange(location: 0, length: 5)
		cell("b0").toggleBold()
		settle()
		XCTAssertEqual(texts, ["**Hello**"])
		editor.performDocumentUndo()
		settle()
		XCTAssertEqual(texts, ["Hello"])
	}

	/// Backspace at the start of a checkbox used to lose its tick for good.
	func testRemovingACheckboxIsUndoneWithItsTick() {
		load([("[x] Done", .checkbox)])
		let textView = focus("b0")
		_ = textView.delegate?.textView?(textView, shouldChangeTextIn: NSRange(location: 3, length: 1), replacementText: "")
		settle()
		XCTAssertEqual(texts, ["Done"])
		editor.performDocumentUndo()
		settle()
		XCTAssertEqual(texts, ["[x] Done"])
	}

	func testUndoWithTheKeyboardClosedKeepsItClosed() {
		load([("Hello", .text)])
		type("!", in: focus("b0"))
		window.endEditing(true)
		settle()
		editor.performDocumentUndo()
		settle()
		XCTAssertEqual(texts, ["Hello"])
		XCTAssertFalse(cell("b0").textView.isFirstResponder)
	}

	func testOpeningAnotherNoteClearsTheHistory() {
		load([("Hello", .text)])
		var states: [Bool] = []
		editor.onUndoStateChange = { canUndo, _ in states.append(canUndo) }
		type("!", in: focus("b0"))
		XCTAssertEqual(states.last, true)
		load([("Another", .text)])
		XCTAssertEqual(states.last, false)
		editor.performDocumentUndo()
		XCTAssertEqual(texts, ["Another"])
	}
}
