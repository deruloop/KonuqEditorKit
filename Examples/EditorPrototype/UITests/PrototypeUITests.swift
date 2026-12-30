import XCTest

/// Real touches and the real keyboard: what unit tests cannot say about an editor.
final class PrototypeUITests: XCTestCase {
	private let app = XCUIApplication()
	private var text: XCUIElement { app.textViews["note.text"] }

	override func setUp() {
		continueAfterFailure = false
	}

	private func launch(_ argument: String) {
		app.launchArguments = [argument, "--fake-picker", "-AppleLanguages", "(en)"]
		app.launch()
		XCTAssertTrue(text.waitForExistence(timeout: 10))
	}

	/// Taps a button of the bar once the keyboard has stopped carrying it up.
	private func bar(_ name: String) {
		let button = app.buttons["note.bar.\(name)"]
		XCTAssertTrue(button.waitForExistence(timeout: 5), name)
		var last = CGRect.null
		for _ in 0..<20 where last != button.frame { last = button.frame; usleep(250_000) }
		let close = app.buttons["note.bar.close"].frame
		for _ in 0..<4 where button.frame.isEmpty || button.frame.midX > close.minX || button.frame.midX < 10 {
			let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: close.minX - 30, dy: close.midY))
			from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: -200, dy: 0)))
			usleep(700_000)
		}
		button.tap()
	}

	private func saved() -> String {
		app.buttons["Markdown"].firstMatch.tap()
		let label = app.staticTexts["markdown.text"]
		XCTAssertTrue(app.navigationBars["Saved as"].waitForExistence(timeout: 5))
		let value = label.exists ? label.label : ""
		app.buttons["Done"].firstMatch.tap()
		return value
	}

	private func shot(_ name: String) {
		let attachment = XCTAttachment(screenshot: app.screenshot())
		attachment.name = name
		attachment.lifetime = .keepAlways
		add(attachment)
	}

	func test_typingANoteWithTheKeyboard() {
		launch("--empty")
		text.tap()
		text.typeText("# Trip\nFirst **day** here\n- milk\nbread\n\n[] call\n")
		XCTAssertEqual(saved(), "# Trip\nFirst **day** here\n- milk\n- bread\n- [ ] call\n- [ ] ")
	}

	/// A caret put on a line by hand knows what the line is, just like one that typed it.
	func test_returnOnALineReachedByTouch() {
		continueAfterFailure = true
		for (typed, expected) in [
			("[] one\nlast", "- [ ] one\n- [ ] last\n- [ ] new"),
			("- one\nlast", "- one\n- last\n- new"),
			("1. one\nlast", "1. one\n2. last\n3. new"),
			("> one\nlast", "> one\n> last\n> new"),
			("one\nlast", "one\nlast\nnew"),
			("[] one\n\nlast", "- [ ] one\nlast\nnew"),
			("one\nlast **bold**", "one\nlast **bold**\nnew")
		] {
			launch("--empty")
			text.tap()
			text.typeText(typed)
			// Up to the first line and back to the end of the last one, by touch.
			let origin = text.coordinate(withNormalizedOffset: .zero)
			let caret = app.buttons["note.bar.style"]
			XCTAssertTrue(caret.waitForExistence(timeout: 5))
			origin.withOffset(CGVector(dx: 300, dy: 30)).tap()
			usleep(900_000)
			origin.withOffset(CGVector(dx: 300, dy: 62)).tap()
			usleep(900_000)
			shot("block-return-\(typed.prefix(3))")
			app.typeText("\nnew")
			XCTAssertEqual(saved(), expected, typed)
		}
	}

	func test_returnAtTheStartOfALineReachedByTouch() {
		continueAfterFailure = true
		for (typed, expected) in [
			("[] one\nlast", "- [ ] new\n- [ ] one\n- [ ] last"),
			("[x] one", "- [ ] new\n- [x] one"),
			("- one\nlast", "- new\n- one\n- last"),
			("1. one\nlast", "1. new\n2. one\n3. last"),
			("> one", "> new\n> one"),
			("# one", "new\n# one")
		] {
			launch("--empty")
			text.tap()
			text.typeText(typed)
			let origin = text.coordinate(withNormalizedOffset: .zero)
			origin.withOffset(CGVector(dx: 300, dy: 200)).tap()
			usleep(900_000)
			// The first letter's left half.
			origin.withOffset(CGVector(dx: typed.hasPrefix("#") ? 30 : typed.hasPrefix(">") ? 36 : 52, dy: 30)).tap()
			usleep(900_000)
			shot("block-start-\(typed.prefix(3))")
			app.typeText("\n")
			app.typeKey(.upArrow, modifierFlags: [])
			app.typeText("new")
			XCTAssertEqual(saved(), expected, typed)
		}
	}

	/// Taps one after the other, faster than the test could ask for them one by one.
	private func tapFast(_ points: [CGPoint], every interval: Double) {
		typealias Make = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Unmanaged<AnyObject>
		typealias Lift = @convention(c) (AnyObject, Selector, Double) -> Void
		typealias Record = @convention(c) (AnyObject, Selector, NSString, Int) -> Unmanaged<AnyObject>
		typealias Send = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> Bool
		func call<T>(_ object: AnyObject, _ name: String, as type: T.Type) -> T { unsafeBitCast(object.method(for: Selector((name))), to: type) }
		func new(_ name: String) -> AnyObject { (NSClassFromString(name) as AnyObject).perform(Selector(("alloc")))!.takeUnretainedValue() }
		let blank = new("XCSynthesizedEventRecord")
		let record = call(blank, "initWithName:interfaceOrientation:", as: Record.self)(blank, Selector(("initWithName:interfaceOrientation:")), "taps", 1).takeUnretainedValue()
		for (index, point) in points.enumerated() {
			let raw = new("XCPointerEventPath"), start = Double(index) * interval
			let path = call(raw, "initForTouchAtPoint:offset:", as: Make.self)(raw, Selector(("initForTouchAtPoint:offset:")), point, start).takeUnretainedValue()
			call(path, "liftUpAtOffset:", as: Lift.self)(path, Selector(("liftUpAtOffset:")), start + 0.05)
			_ = record.perform(Selector(("addPointerEventPath:")), with: path)
		}
		var error: NSError?
		XCTAssertTrue(call(record, "synthesizeWithError:", as: Send.self)(record, Selector(("synthesizeWithError:")), &error), "\(error as Any)")
	}

	/// The system takes a touch near the caret for a drag of the caret, and puts it back.
	func test_tapOnTheLineNextToTheCaret() {
		continueAfterFailure = true
		launch("--empty")
		text.tap()
		text.typeText("one\nlast")
		let origin = text.coordinate(withNormalizedOffset: .zero)
		for x in [47, 52, 60, 70, 80] {
			origin.withOffset(CGVector(dx: 300, dy: 62)).tap()
			usleep(1_500_000)
			origin.withOffset(CGVector(dx: x, dy: 28)).tap()
			usleep(700_000)
			app.typeText("X")
			let value = text.value as? String ?? ""
			XCTAssertTrue(["oneX\nlast\n", "Xone\nlast\n"].contains(value), "at \(x): \(value)")
			app.typeText(XCUIKeyboardKey.delete.rawValue)
		}
	}

	/// Two taps on two lines are two taps, however fast. On the same word they select it.
	func test_fastTapsOnDifferentLines() {
		continueAfterFailure = true
		for (interval, lines) in [(0.14, [0, 1]), (0.25, [0, 1]), (0.25, [2, 1]), (0.2, [0, 1, 2]), (0.2, [3, 2, 1, 2]), (0.18, [1, 1]), (0.2, [0, 1, 1])] {
			launch("--empty")
			text.tap()
			text.typeText("[] home\nriver\ntable\ngreen")
			usleep(500_000)
			let top = text.frame.origin
			tapFast(lines.map { CGPoint(x: top.x + 70, y: top.y + 30 + CGFloat($0) * 30) }, every: interval)
			usleep(900_000)
			app.typeText("X")
			var words = ["home", "river", "table", "green"]
			let value = saved()
			if lines.suffix(2) == [1, 1] { words[1] = "X"; XCTAssertEqual(value, words.map { "- [ ] " + $0 }.joined(separator: "\n"), "twice on a word") } else {
				let hit = value.components(separatedBy: "\n").firstIndex { $0.contains("X") }
				XCTAssertEqual(hit, lines.last, "\(lines) every \(interval): \(value)")
				XCTAssertEqual(value.replacingOccurrences(of: "X", with: ""), words.map { "- [ ] " + $0 }.joined(separator: "\n"))
			}
		}
	}

	/// What is typed after a link or under a bold line is plain, also when a touch put the caret there.
	func test_typingOnALineReachedByTouch() {
		continueAfterFailure = true
		for (typed, expected) in [
			("[site](https://a.it)", "[site](https://a.it) more"),
			("one **bold**", "one **bold more**"),
			("**bold**\nlast", "**bold**\nlast more"),
			("# Title\nlast", "# Title\nlast more")
		] {
			launch("--empty")
			text.tap()
			text.typeText(typed)
			let origin = text.coordinate(withNormalizedOffset: .zero)
			origin.withOffset(CGVector(dx: 300, dy: 300)).tap()
			usleep(900_000)
			origin.withOffset(CGVector(dx: 30, dy: 30)).tap()
			usleep(900_000)
			origin.withOffset(CGVector(dx: 300, dy: typed.contains("\n") ? (typed.hasPrefix("#") ? 78 : 62) : 30)).tap()
			usleep(900_000)
			app.typeText(" more")
			XCTAssertEqual(saved(), expected, typed)
		}
	}

	func test_undoTakesBackTypingAndStructureInOrder() {
		launch("--empty")
		text.tap()
		text.typeText("one")
		bar("style")
		select("Heading")
		text.typeText(" two")
		XCTAssertEqual(saved(), "## one two")
		app.buttons["Undo"].firstMatch.tap()
		XCTAssertEqual(saved(), "## one")
		app.buttons["Undo"].firstMatch.tap()
		XCTAssertEqual(saved(), "one")
		app.buttons["Undo"].firstMatch.tap()
		XCTAssertEqual(saved(), "")
		for _ in 0..<3 { app.buttons["Redo"].firstMatch.tap() }
		XCTAssertEqual(saved(), "## one two")
	}

	func test_tableCellKeepsTheKeyboardWhileItGrows() {
		launch("--table")
		let cell = app.textViews["note.table.cell.1.0"]
		XCTAssertTrue(cell.waitForExistence(timeout: 5))
		let height = cell.frame.height
		cell.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
		cell.typeText(" is a long name that needs several lines in here")
		XCTAssertGreaterThan(cell.frame.height, height * 1.8)
		XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
		sleep(1)
		shot("table-grown")
		app.typeText("\t5")
		app.typeText("\tTokyo\t6")
		XCTAssertEqual(saved(), "Before\n| City | Nights |\n| --- | --- |\n| Kyoto is a long name that needs several lines in here | 45 |\n| Tokyo | 6 |\nAfter")
	}

	func test_newTableTakesTheKeyboard() {
		launch("--empty")
		text.tap()
		text.typeText("Plan\n")
		bar("add")
		select("Table")
		app.typeText("A\tB\tC\t1")
		XCTAssertTrue(saved().hasPrefix("Plan\n| A | B | C |\n| --- | --- | --- |\n| 1 |  |  |"))
	}

	func test_draggingTheCornerResizesTheWholeCarousel() {
		launch("--sample")
		let photo = app.images["note.photo"].firstMatch
		for _ in 0..<3 where !photo.isHittable || photo.frame.maxY > app.frame.height * 0.72 { text.swipeUp(velocity: 250) }
		let before = photo.frame
		let corner = photo.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -10, dy: -20))
		corner.press(forDuration: 0.05, thenDragTo: corner.withOffset(CGVector(dx: -before.width * 0.5, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.2)
		shot("photo-resized")
		XCTAssertEqual(photo.frame.width, before.width * 0.5, accuracy: 14)
		let markdown = saved()
		XCTAssertEqual(markdown.components(separatedBy: "%\")").count, 2, "one size for the three")
		XCTAssertTrue(markdown.contains("%\") ![The river]("))
		app.buttons["Undo"].firstMatch.tap()
		XCTAssertEqual(photo.frame.width, before.width, accuracy: 2)
	}

	func test_smallerCarouselShowsTheNextPhotos() {
		launch("--sample")
		let photos = app.images.matching(identifier: "note.photo")
		let photo = photos.firstMatch
		for _ in 0..<3 where !photo.isHittable || photo.frame.maxY > app.frame.height * 0.72 { text.swipeUp(velocity: 250) }
		let before = photo.frame
		func drag(_ photo: XCUIElement, by part: CGFloat) {
			let corner = photo.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 1)).withOffset(CGVector(dx: -10, dy: -20))
			corner.press(forDuration: 0.05, thenDragTo: corner.withOffset(CGVector(dx: before.width * part, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.2)
			sleep(1)
		}
		drag(photo, by: -0.33)
		shot("photo-next")
		XCTAssertEqual(photo.frame.minX, before.minX, accuracy: 1)
		XCTAssertEqual(photos.element(boundBy: 1).frame.minX, photo.frame.maxX + 8, accuracy: 1)
		// To the end: the last photo ends with the text and has the corner.
		photos.element(boundBy: 1).swipeLeft()
		sleep(1)
		shot("photo-next-middle")
		photos.element(boundBy: 2).swipeLeft()
		sleep(1)
		let last = photos.element(boundBy: 2)
		shot("photo-next-end")
		XCTAssertEqual(last.frame.maxX, before.maxX, accuracy: 1)
		drag(last, by: -0.2)
		shot("photo-next-half")
		XCTAssertEqual(last.frame.maxX, before.maxX, accuracy: 1)
		XCTAssertEqual(last.frame.width, before.width / 2, accuracy: 10)
		XCTAssertGreaterThan(app.buttons["note.photo.add"].frame.minX, photos.element(boundBy: 1).frame.maxX)
		// Holding a photo is about that photo, not the first one.
		last.press(forDuration: 0.8)
		XCTAssertTrue(app.buttons["note.menu.Move photo left"].waitForExistence(timeout: 4))
		XCTAssertFalse(app.buttons["note.menu.Move photo right"].exists)
	}

	func test_selectionHandlesCrossParagraphs() {
		launch("--sample")
		text.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 46, dy: 220)).doubleTap()
		sleep(1)
		// The lower handle sits just under the end of “Kyoto”, the second heading.
		let handle = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 100, dy: 338))
		handle.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 156, dy: 503)), withVelocity: .slow, thenHoldForDuration: 0.3)
		sleep(1)
		shot("selection-paragraphs")
		text.typeText("X")
		let markdown = saved()
		XCTAssertFalse(markdown.contains("Start early"))
		XCTAssertFalse(markdown.contains("Book the ryokan"))
		XCTAssertTrue(markdown.contains("## X"))
		app.buttons["Undo"].firstMatch.tap()
		XCTAssertTrue(saved().contains("## Kyoto\nStart early at"))
	}

	func test_selectAllCoversObjectsToo() {
		launch("--sample")
		text.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 150, dy: 130)).tap()
		XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
		text.typeText("z")
		// Once for the block, again for the note.
		text.typeKey("a", modifierFlags: .command)
		text.typeKey("a", modifierFlags: .command)
		sleep(1)
		shot("selection-all")
		text.typeText("gone")
		XCTAssertEqual(saved(), "# gone")
		app.buttons["Undo"].firstMatch.tap()
		XCTAssertTrue(saved().contains("| Rail pass |  | 310 |"))
	}

	func test_shortcutsOnAHardwareKeyboard() {
		launch("--empty")
		text.tap()
		text.typeText("Day one")
		text.typeKey("h", modifierFlags: [.command, .shift])
		XCTAssertEqual(saved(), "## Day one")
	}

	func test_tappingACheckboxAndAPlace() {
		launch("--sample")
		let origin = app.coordinate(withNormalizedOffset: .zero)
		// “Buy the rail pass”, then the chip of Fushimi Inari.
		origin.withOffset(CGVector(dx: 35, dy: 500)).tap()
		XCTAssertTrue(saved().contains("- [x] Buy the rail pass"))
		origin.withOffset(CGVector(dx: 231, dy: 359)).tap()
		XCTAssertTrue(app.alerts["Opened"].waitForExistence(timeout: 4))
	}

	func test_scrollingALongNote() {
		launch("--long")
		let start = Date()
		for _ in 0..<6 { text.swipeUp(velocity: .fast) }
		XCTAssertLessThan(Date().timeIntervalSince(start), 25)
		shot("selection-long")
	}

	func test_tappedLineStaysAboveTheBar() {
		launch("--sample")
		app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 179, dy: 530)).tap()
		XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
		sleep(1)
		shot("selection-caret")
		text.typeText("Q")
		XCTAssertTrue(saved().contains("Q"))
	}

	func test_copyAndPasteKeepTheWholeNote() {
		launch("--empty")
		text.tap()
		text.typeText("# Trip\nGo **now** there\n- milk\nbread\n")
		// Once for the block, again for the note.
		text.typeKey("a", modifierFlags: .command)
		text.typeKey("a", modifierFlags: .command)
		text.typeKey("c", modifierFlags: .command)
		text.typeText(XCUIKeyboardKey.delete.rawValue)
		XCTAssertEqual(saved(), "")
		text.typeKey("v", modifierFlags: .command)
		sleep(1)
		XCTAssertEqual(saved(), "# Trip\nGo **now** there\n- milk\n- bread\n- ")
	}

	// MARK: The bar over the keyboard

	func test_tagSuggestionsTakeTheBarsPlace() {
		launch("--empty")
		text.tap()
		text.typeText("On the way ")
		bar("tag")
		text.typeText("ky")
		let chip = app.buttons["#kyoto"]
		XCTAssertTrue(chip.waitForExistence(timeout: 4))
		shot("block-tags")
		chip.tap()
		XCTAssertTrue(app.buttons["note.bar.add"].waitForExistence(timeout: 4))
		text.typeText("today")
		XCTAssertEqual(saved(), "On the way #kyoto today")
	}

	func test_linkFromTheBarAndToANote() {
		launch("--empty")
		text.tap()
		text.typeText("See ")
		shot("block-bar")
		bar("link")
		app.textFields["Text"].typeText("the site")
		app.textFields["note.link.address"].tap()
		app.textFields["note.link.address"].typeText("konuq.app")
		// The prompt moves up for the keyboard.
		sleep(1)
		shot("block-link")
		app.alerts.buttons["Add"].tap()
		text.typeText(" and /link to")
		select("Link to note")
		app.buttons["Packing list"].tap()
		XCTAssertEqual(saved(), "See [the site](https://konuq.app) and [Packing list](konuq://note/42)")
	}

	func test_placeFromTheBar() {
		launch("--empty")
		text.tap()
		bar("place")
		XCTAssertTrue(saved().hasPrefix("[📍 Fushimi Inari](https://maps.apple.com/"))
	}

	func test_lineBreakInATableCell() {
		launch("--table")
		app.textViews["note.table.cell.1.0"].tap()
		app.textViews["note.table.cell.1.0"].typeText("!")
		bar("break")
		app.textViews["note.table.cell.1.0"].typeText("more")
		shot("table-linebreak")
		XCTAssertTrue(saved().contains("!<br>more"), saved())
	}

	func test_tagIsTheFirstButtonOfTheBar() {
		launch("--empty")
		text.tap()
		XCTAssertTrue(app.buttons["note.bar.tag"].waitForExistence(timeout: 5))
		sleep(1)
		XCTAssertLessThan(app.buttons["note.bar.tag"].frame.maxX, app.buttons["note.bar.add"].frame.minX + 1)
		// The bar scrolls to the line break, which breaks more than once in a row.
		text.typeText("one")
		bar("break")
		bar("break")
		shot("bar-scrolled")
		text.typeText("two")
		XCTAssertEqual(text.value as? String, "one\u{2028}\u{2028}two\n")
	}

	/// A bar scrolled far to the right still shows the line break in a cell.
	func test_lineBreakInACellAfterScrollingTheBar() {
		launch("--table")
		text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)).tap()
		let close = app.buttons["note.bar.close"]
		XCTAssertTrue(close.waitForExistence(timeout: 5))
		sleep(1)
		let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: close.frame.minX - 30, dy: close.frame.midY))
		for _ in 0..<2 { from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: -250, dy: 0))); usleep(500_000) }
		shot("bar-end")
		app.textViews["note.table.cell.1.0"].tap()
		sleep(1)
		shot("bar-cell")
		XCTAssertTrue(app.buttons["note.bar.break"].isHittable)
		XCTAssertFalse(app.buttons["note.bar.link"].isHittable)
	}

	func test_barInATableCellBreaksLinesAndClosesTheKeyboard() {
		launch("--table")
		app.textViews["note.table.cell.1.0"].tap()
		XCTAssertTrue(app.buttons["note.bar.close"].waitForExistence(timeout: 5))
		XCTAssertFalse(app.buttons["note.bar.add"].isHittable)
		XCTAssertTrue(app.buttons["note.bar.break"].isHittable)
		shot("table-bar")
		app.buttons["note.bar.close"].tap()
		sleep(1)
		shot("table-closed")
		XCTAssertFalse(app.buttons["note.bar.close"].exists)
	}

	/// The editor's own sheets, which the other tests replace.
	func test_photosFromThisDayAndPlaceSheets() {
		app.resetAuthorizationStatus(for: .photos)
		app.launchArguments = ["--empty", "-AppleLanguages", "(en)"]
		app.launch()
		XCTAssertTrue(text.waitForExistence(timeout: 10))
		text.tap()
		text.typeText("Hill walk, 8 August 2012\n")
		bar("photos")
		let ask = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
		if ask.waitForExistence(timeout: 5) { ask.buttons.element(boundBy: ask.buttons.count - 2).tap() }
		sleep(2)
		shot("photo-ask")
		let cancel = app.buttons["Cancel"].firstMatch
		XCTAssertTrue(cancel.waitForExistence(timeout: 8))
		sleep(2)
		shot("photo-day")
		cancel.tap()
		sleep(1)
		bar("place")
		XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 5))
		sleep(1)
		shot("block-place")
		app.buttons["Cancel"].firstMatch.tap()
		sleep(1)
		text.typeText("after")
		XCTAssertEqual(saved(), "Hill walk, 8 August 2012\nafter")
	}

	func test_menusInAnotherLanguage() {
		app.launchArguments = ["--empty", "-AppleLanguages", "(it)"]
		app.launch()
		XCTAssertTrue(text.waitForExistence(timeout: 10))
		text.tap()
		shot("block-italian")
		text.typeText("/elenco punt\n")
		text.typeText("latte")
		text.typeText("\n/")
		sleep(1)
		shot("slash-italian")
		select("Quote")
		XCTAssertEqual(saved(), "- latte\n> ")
	}

	// MARK: Blocks

	private func select(_ command: String) {
		let row = app.buttons["note.menu.\(command)"]
		XCTAssertTrue(row.waitForExistence(timeout: 4), command)
		for _ in 0..<4 where !row.isHittable { app.otherElements["note.menu"].firstMatch.swipeUp(velocity: 300) }
		row.tap()
	}

	func test_slashMenuFromTheKeyboardAndByTouch() {
		launch("--empty")
		text.tap()
		text.typeText("/title\n")
		text.typeText("Trip\n/")
		sleep(1)
		shot("slash-menu")
		select("Checkbox")
		text.typeText("pack\n\n/quo")
		select("Quote")
		text.typeText("slow")
		XCTAssertEqual(saved(), "# Trip\n- [ ] pack\n> slow")
	}

	func test_lineBreakStaysInTheBlock() {
		launch("--empty")
		text.tap()
		text.typeText("- one")
		// The test tool cannot send ⇧Return, so this is the bar's button.
		bar("break")
		text.typeText("still one\ntwo")
		shot("block-linebreak")
		XCTAssertEqual(saved(), "- one\\\nstill one\n- two")
	}

	func test_gripMovesABlockAndOpensItsMenu() {
		launch("--empty")
		text.tap()
		text.typeText("one\ntwo\nthree")
		let grip = app.buttons["note.grip"]
		XCTAssertTrue(grip.waitForExistence(timeout: 4))
		let start = grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
		start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 4, dy: -80)), withVelocity: .slow, thenHoldForDuration: 0.3)
		XCTAssertEqual(saved(), "three\none\ntwo")
		grip.tap()
		select("Duplicate")
		XCTAssertEqual(saved(), "three\nthree\none\ntwo")
		grip.tap()
		select("Delete")
		app.buttons["Undo"].firstMatch.tap()
		app.buttons["Undo"].firstMatch.tap()
		XCTAssertEqual(saved(), "three\none\ntwo")
		app.buttons["Undo"].firstMatch.tap()
		XCTAssertEqual(saved(), "one\ntwo\nthree")
	}

	func test_blocksFromAHardwareKeyboard() {
		launch("--empty")
		text.tap()
		text.typeText("one\ntwo\nthree")
		// The test tool cannot send Escape: the grip selects the block, and moves it nowhere, as it is the last.
		app.buttons["note.grip"].tap()
		select("Move down")
		text.typeKey(.upArrow, modifierFlags: .shift)
		sleep(1)
		shot("block-selection")
		text.typeKey(.upArrow, modifierFlags: [.command, .shift])
		XCTAssertEqual(saved(), "two\nthree\none")
		text.typeKey("d", modifierFlags: .command)
		XCTAssertEqual(saved(), "two\nthree\ntwo\nthree\none")
		text.typeText(XCUIKeyboardKey.delete.rawValue)
		XCTAssertEqual(saved(), "two\nthree\none")
	}

	// MARK: Carousels

	func test_carouselAddsCaptionsAndRemovesPhotos() {
		launch("--empty")
		text.tap()
		text.typeText("Day\n/pho\n")
		let photos = app.images.matching(identifier: "note.photo")
		XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 4))
		app.buttons["note.photo.add"].tap()
		sleep(1)
		shot("photo-carousel")
		XCTAssertEqual(saved().components(separatedBy: "![").count - 1, 4)
		photos.element(boundBy: 1).swipeRight()
		sleep(1)
		let caption = app.textViews.matching(identifier: "note.photo.caption").firstMatch
		caption.tap()
		caption.typeText("Dawn")
		sleep(1)
		shot("photo-caption")
		XCTAssertTrue(saved().contains("![Dawn]("))
		app.buttons["Undo"].firstMatch.tap()
		XCTAssertFalse(saved().contains("Dawn"))
		app.buttons.matching(identifier: "note.photo.remove").firstMatch.tap()
		XCTAssertEqual(saved().components(separatedBy: "![").count - 1, 3)
	}

	func test_holdingAPhotoMovesItOrOpensItsMenu() {
		launch("--empty")
		text.tap()
		text.typeText("/pho\n")
		let photo = app.images["note.photo"].firstMatch
		XCTAssertTrue(photo.waitForExistence(timeout: 4))
		photo.press(forDuration: 0.8)
		XCTAssertTrue(app.buttons["note.menu.Move photo right"].waitForExistence(timeout: 4))
		sleep(1)
		shot("photo-menu")
		let before = saved()
		select("Move photo right")
		XCTAssertNotEqual(saved(), before)
		photo.tap()
		sleep(1)
		shot("photo-fullscreen")
	}

	func test_draggingAHeldPhotoMovesIt() {
		launch("--empty")
		text.tap()
		text.typeText("one\ntwo\n/pho\n")
		let photo = app.images["note.photo"].firstMatch
		XCTAssertTrue(photo.waitForExistence(timeout: 4))
		let middle = photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
		middle.press(forDuration: 0.6, thenDragTo: app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: 130)), withVelocity: .slow, thenHoldForDuration: 0.4)
		let markdown = saved()
		XCTAssertTrue(markdown.hasPrefix("![]("), markdown)
		XCTAssertTrue(markdown.contains("\none\ntwo"), markdown)
	}

	// MARK: Rows and columns

	private func cell(_ row: Int, _ column: Int) -> XCUIElement { app.textViews["note.table.cell.\(row).\(column)"] }
	private var rowHandle: XCUIElement { app.buttons["note.table.rowHandle"] }
	private var columnHandle: XCUIElement { app.buttons["note.table.columnHandle"] }
	private func rows(_ markdown: String) -> [String] { markdown.split(separator: "\n").filter { $0.hasPrefix("|") && !$0.contains("---") }.map(String.init) }

	func test_tableHandlesRemoveAndUndo() {
		launch("--grid")
		XCTAssertFalse(rowHandle.exists && rowHandle.isHittable)
		cell(2, 1).tap()
		XCTAssertTrue(rowHandle.waitForExistence(timeout: 4))
		sleep(1)
		shot("table-handles")
		rowHandle.tap()
		XCTAssertTrue(app.buttons["note.menu.Delete row"].waitForExistence(timeout: 3))
		sleep(1)
		shot("table-rowmenu")
		app.buttons["note.menu.Delete row"].tap()
		XCTAssertTrue(app.keyboards.firstMatch.exists)
		XCTAssertEqual(rows(saved()), ["| A | B | C | D |", "| a1 | b1 | c1 | d1 |", "| a3 | b3 | c3 | d3 |"])
		cell(1, 1).tap()
		sleep(1)
		columnHandle.tap()
		sleep(1)
		shot("table-columnmenu")
		app.buttons["note.menu.Delete column"].tap()
		XCTAssertEqual(rows(saved()), ["| A | C | D |", "| a1 | c1 | d1 |", "| a3 | c3 | d3 |"])
		app.buttons["Undo"].firstMatch.tap()
		app.buttons["Undo"].firstMatch.tap()
		XCTAssertEqual(rows(saved()).count, 4)
		XCTAssertEqual(rows(saved())[0], "| A | B | C | D |")
	}

	func test_draggingTableHandlesReorders() {
		launch("--grid")
		cell(1, 0).tap()
		sleep(1)
		let below = cell(3, 0).coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.9))
		rowHandle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: below, withVelocity: .slow, thenHoldForDuration: 0.3)
		sleep(1)
		XCTAssertEqual(rows(saved()), ["| A | B | C | D |", "| a2 | b2 | c2 | d2 |", "| a3 | b3 | c3 | d3 |", "| a1 | b1 | c1 | d1 |"])
		cell(1, 0).tap()
		sleep(1)
		// Held at the edge, the table scrolls on to its last column.
		let edge = columnHandle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
		edge.press(forDuration: 0.1, thenDragTo: edge.withOffset(CGVector(dx: 250, dy: 0)), withVelocity: .slow, thenHoldForDuration: 1.5)
		sleep(1)
		shot("table-dragged")
		XCTAssertEqual(rows(saved())[0], "| B | C | D | A |")
	}

	func test_tableMenuClosesAndTheTableKeepsWorking() {
		launch("--grid")
		cell(1, 1).tap()
		sleep(1)
		columnHandle.tap()
		XCTAssertTrue(app.buttons["note.menu.Insert right"].waitForExistence(timeout: 3))
		// Beside the menu, which covers the rest of the table.
		cell(3, 0).tap()
		XCTAssertFalse(app.buttons["note.menu.Insert right"].exists)
		cell(3, 0).typeText("x")
		sleep(1)
		columnHandle.tap()
		app.buttons["note.menu.Insert right"].tap()
		app.typeText("new")
		let saved = rows(saved())
		XCTAssertTrue(saved[3].contains("x"), "\(saved)")
		XCTAssertTrue(saved.contains { $0.contains("| new | b") }, "\(saved)")
		XCTAssertEqual(saved[0], "| A |  | B | C | D |")
	}

	// MARK: Line breaks and code

	func test_codeLanguageAndCaretAfterABreak() {
		launch("--code")
		let labels = app.buttons.matching(identifier: "note.code.language")
		XCTAssertEqual(labels.count, 2)
		XCTAssertEqual(labels.element(boundBy: 0).label, "Python")
		shot("block-code")
		labels.element(boundBy: 1).tap()
		XCTAssertTrue(app.buttons["note.menu.Bash"].waitForExistence(timeout: 3))
		sleep(1)
		shot("block-languages")
		app.buttons["note.menu.C++"].tap()
		XCTAssertEqual(labels.element(boundBy: 1).label, "C++")
		app.buttons["Undo"].firstMatch.tap()
		XCTAssertEqual(labels.element(boundBy: 1).label, "Plain text")
		// The last line of the last block: the case where the caret stayed to the right.
		text.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: labels.element(boundBy: 1).frame.maxY - text.frame.minY + 16)).tap()
		text.typeText(" x")
		bar("break")
		sleep(1)
		shot("block-codecaret")
		text.typeText("y")
		XCTAssertTrue(saved().hasSuffix("```\nplain x\ny\n```"))
	}

	func test_caretAfterABreakInText() {
		launch("--empty")
		text.tap()
		text.typeText("Some words")
		bar("break")
		sleep(1)
		shot("block-textcaret")
		text.typeText("more")
		XCTAssertEqual(saved(), "Some words\\\nmore")
	}
}
