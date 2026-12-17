import XCTest
@testable import KonuqEditorKit

/// The editor under thousands of random edits: no crash, no endless layout, nothing lost on
/// saving, and undo back to the start. The sequences listed here each broke it once; more can
/// be run with the environment variable TEST_RUNNER_SEEDS, as in 1000-1200.
final class StressTests: XCTestCase {
	private struct Random: RandomNumberGenerator {
		var state: UInt64
		mutating func next() -> UInt64 { state &+= 0x9E3779B97F4A7C15; var z = state; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
	}
	private var random = Random(state: 1)
	private func pick(_ n: Int) -> Int { n <= 0 ? 0 : Int.random(in: 0..<n, using: &random) }
	private func one<T>(_ a: [T]) -> T { a[pick(a.count)] }

	private var window: UIWindow!
	private var view: NoteTextView!
	private var editor: NoteEditorView!
	private var files: [String] = []

	override func setUp() {
		super.setUp()
		window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
		view = NoteTextView()
		editor = NoteEditorView(view)
		editor.frame = window.bounds
		window.addSubview(editor)
		window.isHidden = false
	}

	private static func picture(_ size: CGSize, _ text: String) -> URL {
		let format = UIGraphicsImageRendererFormat(); format.scale = 1
		let image = UIGraphicsImageRenderer(size: size, format: format).image { c in
			for i in 0..<20 { UIColor(hue: CGFloat.random(in: 0...1), saturation: 0.7, brightness: 0.8, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: CGFloat(i) * size.height / 20, width: size.width, height: size.height / 20)) }
			(text as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 80)])
		}
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("stress-\(UUID().uuidString).jpg")
		try! image.jpegData(compressionQuality: 0.85)!.write(to: url)
		return url
	}

	private func settle(_ seconds: Double = 0.01) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
	private var ns: NSString { view.textStorage.string as NSString }

	private func carousels() -> [(PhotoAttachment, PhotoView)] {
		var out: [(PhotoAttachment, PhotoView)] = []
		view.textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: view.textStorage.length)) { value, _, _ in
			if let a = value as? PhotoAttachment, let v = view.view(for: a) as? PhotoView { out.append((a, v)) }
		}
		return out
	}

	private func pages(_ carousel: PhotoView) -> [(caption: NoteCaptionView, image: UIImageView, page: UIView)] {
		(carousel.subviews.compactMap { $0 as? UIScrollView }.first?.subviews ?? []).compactMap { page in
			guard let caption = page.subviews.compactMap({ $0 as? NoteCaptionView }).first, let image = page.subviews.compactMap({ $0 as? UIImageView }).first else { return nil }
			return (caption, image, page)
		}
	}

	private func check(_ what: String, pictures: Bool = false) {
		view.layoutIfNeeded()
		view.textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: view.textStorage.length)) { value, range, _ in
			guard value is NoteObjectAttachment else { return }
			let line = ns.substring(with: ns.paragraphRange(for: range))
			if line != "\u{FFFC}\n" { XCTFail("\(what): object in a line: \(line.debugDescription)") }
		}
		XCTAssertTrue(view.contentSize.height.isFinite && view.contentSize.height < 1_000_000, what)
		for (attachment, carousel) in carousels() {
			XCTAssertFalse(attachment.items.isEmpty, what)
			XCTAssertTrue(attachment.items.indices.contains(carousel.front), "\(what): front \(carousel.front) of \(attachment.items.count)")
			let pages = pages(carousel)
			XCTAssertEqual(pages.map(\.caption.tag), pages.map(\.caption.tag).sorted(), what + " order")
			for page in pages {
				guard attachment.items.indices.contains(page.caption.tag) else { XCTFail("\(what): page \(page.caption.tag) of \(attachment.items.count)"); continue }
				XCTAssertEqual(page.caption.text, attachment.items[page.caption.tag].caption, what + " caption")
			}
			guard pictures, !carousel.isHidden, carousel.frame.intersects(view.bounds) else { continue }
			let pager = carousel.subviews.compactMap { $0 as? UIScrollView }.first!
			for page in pages where page.page.frame.intersects(pager.bounds.insetBy(dx: 2, dy: 0)) && attachment.items[page.caption.tag].reference.contains("stress-") {
				XCTAssertNotNil(page.image.image, "\(what): no picture in photo \(page.caption.tag)")
			}
			let shown = (0..<attachment.items.count).filter { i in pages.contains { $0.caption.tag == i } }
			XCTAssertFalse(shown.isEmpty, what + " no pages")
		}
	}

	private var words = ["ciao", "London", "#trip", "**b**", "a.com", "é", "👨‍👩‍👧", " ", "  ", "- x", "# T", "> q", "1. n", "`c`", "|", "![", "](", "\\", "*", "/ph", "漢字", "[]"]

	private func type(_ text: String) {
		for c in text where view.delegate?.textView?(view, shouldChangeTextIn: view.selectedRange, replacementText: String(c)) != false { view.insertText(String(c)) }
	}

	private func whole(_ range: NSRange) -> NSRange { range.length == 0 && range.location >= ns.length ? range : NSRange(location: ns.rangeOfComposedCharacterSequence(at: min(range.location, ns.length - 1)).location, length: range.length == 0 ? 0 : ns.rangeOfComposedCharacterSequences(for: range).length) }

	/// Words and their looks, without the looks of spaces.
	private func meaning(_ text: NSAttributedString) -> String {
		var out = "", last = ""
		text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { a, range, _ in
			let isCode = (a[.noteParagraph] as? NoteParagraph)?.kind == .code
			let keys = isCode ? "code" : [NSAttributedString.Key.noteBold, .noteItalic, .noteStrike, .noteCode].map { a[$0] == nil ? "0" : "1" }.joined() + "\(a[.noteLink] ?? "")" + "\((a[.noteParagraph] as? NoteParagraph)?.kind ?? .text)"
			for c in (text.string as NSString).substring(with: range) { if a[.attachment] != nil { out.append("O"); continue }; if c.isWhitespace { out.append(c); continue }; if keys != last { out += "<\(keys)>"; last = keys }; out.append(c) }
		}
		return out
	}

	private func checkReopening(_ what: String) {
		let first = NoteTextView(), second = NoteTextView(), third = NoteTextView()
		first.load(view.markdown); second.load(first.markdown); third.load(second.markdown)
		let a = meaning(view.textStorage), b = meaning(first.textStorage)
		if a != b { XCTFail("\(what) reopening changes the note\n--- \(a)\n+++ \(b)") }
		if second.markdown != third.markdown { XCTFail("\(what) never settles\n--- \(second.markdown)\n+++ \(third.markdown)") }
	}

	private func act() -> String {
		let length = view.textStorage.length
		switch pick(26) {
		case 0, 1, 2: view.leaveBlocks(); view.selectedRange = whole(NSRange(location: pick(length), length: 0)); let w = one(words), at = view.selectedRange.location, l = ns.substring(with: ns.paragraphRange(for: view.selectedRange)); type(w); return "type \(w) at \(at) in \(l.debugDescription)"
		case 3: view.selectedRange = whole(NSRange(location: pick(length), length: 0)); type("\n"); return "return"
		case 4: view.selectedRange = whole(NSRange(location: pick(length), length: 0)); view.breakLineAtCaret(); return "break"
		case 5: let at = pick(length); view.selectedRange = whole(NSRange(location: at, length: min(pick(30), max(length - at - 1, 0)))); let d = ns.substring(with: view.selectedRange), l = ns.substring(with: ns.paragraphRange(for: view.selectedRange)); view.deleteBackward(); return "delete \(d.debugDescription) of \(l.debugDescription)"
		case 6, 7: let at = pick(length); view.selectedRange = whole(NSRange(location: at, length: 0)); view.insertPhotos((0...pick(8)).map { _ in one(files + ["/missing.jpg"]) }); return "insert photos"
		case 8, 9: if let c = carousels().randomElement(using: &random) { c.1.add((0...pick(4)).map { _ in one(files) }) }; return "add"
		case 10, 11: if let c = carousels().randomElement(using: &random) { c.1.remove(pick(c.0.items.count)) }; return "remove"
		case 12: if let c = carousels().randomElement(using: &random) { c.1.move(pick(c.0.items.count), by: one([-1, 1])) }; return "move photo"
		case 13, 14: if let c = carousels().randomElement(using: &random) { c.1.show(pick(c.0.items.count), animated: pick(2) == 0) }; return "show"
		case 15: if let c = carousels().randomElement(using: &random) { view.objectWillChange(c.0, key: nil); c.0.fraction = one(PhotoAttachment.snaps); view.relayout(c.0) }; return "resize"
		case 16: if let c = carousels().randomElement(using: &random), let p = pages(c.1).randomElement(using: &random) { _ = p.caption.becomeFirstResponder(); p.caption.insertText(one(words)); _ = p.caption.resignFirstResponder() }; return "caption"
		case 17: view.selectBlocks(view.blockRange(at: pick(length))); view.moveBlocks(by: one([-1, 1])); return "move block"
		case 18: if length < 4000 { view.selectBlocks(view.blockRange(at: pick(length))); view.duplicateBlocks() }; return "duplicate"
		case 19: view.selectBlocks(view.blockRange(at: pick(length))); view.deleteBlocks(); return "delete blocks"
		case 20: view.leaveBlocks(); view.selectedRange = whole(NSRange(location: pick(length), length: 0)); for t in ["hello", "hello there", "Hello there, #trip friend."] { view.dictate(t); if pick(4) == 0 { settle() } }; view.dictation = nil; return "dictate"
		case 21: view.selectedRange = whole(NSRange(location: pick(length), length: 0)); view.insertMarkdown("# P\n![a](\(one(files))) ![b](\(one(files)) \"33%\")\n| a | b |\n| --- | --- |\n| 1 | 2 |\nend", in: view.selectedRange); return "paste"
		case 22: view.contentOffset.y = CGFloat(pick(max(Int(view.contentSize.height) - 600, 1))); return "scroll"
		case 23: editor.frame.size.width = one([402, 874, 320, 1100, 600]); editor.layoutIfNeeded(); return "width"
		case 24: view.selectedRange = whole(NSRange(location: pick(length), length: 0)); view.setKind(one([.text, .heading(2), .bullet, .numbered, .checkbox(false), .quote, .code])); return "kind"
		default: let at = pick(length); view.selectedRange = whole(NSRange(location: at, length: min(20, max(length - at - 1, 0)))); view.toggle(one([.noteBold, .noteItalic, .noteStrike])); return "bold"
		}
	}

	private static var beat = (what: "", at: CACurrentMediaTime())
	private static func watch() {
		Thread.detachNewThread { while true { sleep(2); let b = beat; if CACurrentMediaTime() - b.at > 20 { print("The editor is stuck: \(b.what)"); fflush(stdout); abort() } } }
	}

	func testLeaks() {
		weak var leaked: NoteTextView?, object: PhotoView?
		autoreleasepool {
			let box = UIView(frame: window.bounds); window.addSubview(box)
			var note: NoteTextView? = NoteTextView(); note!.frame = box.bounds; box.addSubview(note!)
			note!.load("a\n![](/a.jpg) ![](/b.jpg)\n| a |\n| --- |\n```\nx\n```"); note!.layoutIfNeeded(); settle(0.2)
			_ = note!.becomeFirstResponder(); note!.insertText("x"); note!.dictate("hello")
			object = note!.object(in: NSRange(location: 0, length: note!.textStorage.length))?.view as? PhotoView
			XCTAssertNotNil(object)
			_ = note!.resignFirstResponder(); leaked = note; box.removeFromSuperview(); note = nil
		}
		settle(0.5)
		XCTAssertNil(leaked, "the editor stays in memory"); XCTAssertNil(object, "a carousel stays in memory")
	}

	func testRandomEditing() {
		Self.watch()
		defer { Self.beat = ("done", .infinity) }
		let only = ProcessInfo.processInfo.environment["SEEDS"]?.split(separator: "-").compactMap { Int($0) }
		files = (0..<14).map { Self.picture(one([CGSize(width: 1600, height: 1200), CGSize(width: 900, height: 1600), CGSize(width: 3000, height: 700)]), "\($0)").path }
		defer { files.forEach { try? FileManager.default.removeItem(atPath: $0) } }
		let start = "# Trip\nfirst line\n![one](\(files[0])) ![two](\(files[1])) ![three](\(files[2]))\n- a\n    - b\n| a | b |\n| --- | --- |\n| 1 | 2 |\nend"
		for seed in only.map { Array($0[0]..<$0[1]) } ?? [102, 115, 298, 316, 434, 556] {
			autoreleasepool {
			random = Random(state: UInt64(seed) &* 7919 &+ 13)
			view.load(start); editor.frame.size.width = 402; editor.layoutIfNeeded()
			let first = view.markdown
			_ = view.becomeFirstResponder()
			let history = view.undoManager!
			settle()
			history.groupsByEvent = false
			var trace: [String] = []
			for step in 0..<60 {
				history.beginUndoGrouping()
				Self.beat = ("seed \(seed) step \(step) after \(trace.suffix(2))", CACurrentMediaTime())
				trace.append(act())
				history.endUndoGrouping()
				view.closeMenu()
				check("seed \(seed) step \(step) \(trace.suffix(3))")
				if step % 15 == 14 { settle(0.4); check("seed \(seed) step \(step) settled \(trace.suffix(3))", pictures: true) }
				if testRun!.failureCount > 0, trace.count > 0 { break }
			}
			view.leaveBlocks()
			let last = view.markdown
			checkReopening("seed \(seed)")
			var count = 0
			Self.beat = ("seed \(seed) undo", CACurrentMediaTime())
			while history.canUndo, count < 2000 { history.undo(); count += 1 }
			check("seed \(seed) undone")
			if view.markdown != first { XCTFail("seed \(seed) undo: \(trace)\n--- \(first)\n+++ \(view.markdown)") }
			Self.beat = ("seed \(seed) redo", CACurrentMediaTime())
			while history.canRedo, count < 5000 { history.redo(); count += 1 }
			check("seed \(seed) redone")
			settle(0.1)
			// As a finger does: to the end, step by step.
			view.contentOffset.y = 0; view.layoutIfNeeded()
			for _ in 0..<400 { let end = max(view.contentSize.height - view.bounds.height, 0); if view.contentOffset.y >= end { break }; view.contentOffset.y = min(view.contentOffset.y + 300, end); view.layoutIfNeeded() }
			view.textLayoutManager!.ensureLayout(for: view.textLayoutManager!.documentRange)
			let real = view.textLayoutManager!.usageBoundsForTextContainer.height + view.textContainerInset.top + view.textContainerInset.bottom
			if abs(view.contentSize.height - real) > 30 || view.contentOffset.y > view.contentSize.height { XCTFail("seed \(seed) height \(view.contentSize.height), real \(real), at \(view.contentOffset.y)") }
			if view.markdown != last { XCTFail("seed \(seed) redo: \(trace)\n--- \(last)\n+++ \(view.markdown)") }
			history.groupsByEvent = true
			}
		}
	}

	/// Dictation while the history is cleared, the note is edited, scrolled and replaced.
	func testDictationUnderFire() {
		for seed in 0..<25 {
			random = Random(state: UInt64(seed))
			view.load("Start\n- one\n| a | b |\n| --- | --- |\n| 1 | 2 |\n![x](/a.jpg)\nend")
			view.onEdit = { [unowned self] in if view.isDictating, pick(3) == 0 { view.undoManager?.removeAllActions() } }
			for _ in 0..<40 {
				switch pick(9) {
				case 0: view.selectedRange = whole(NSRange(location: pick(view.textStorage.length), length: 0))
				case 1: type(one(words))
				case 2: view.undoManager?.undo()
				case 3: view.undoManager?.redo()
				case 4: _ = pick(2) == 0 ? view.becomeFirstResponder() : view.resignFirstResponder()
				case 5 where pick(4) == 0: view.load("New\nnote")
				case 6: view.selectBlocks(view.blockRange(at: pick(view.textStorage.length)))
				default: view.dictate((0...pick(12)).map { _ in one(["and", "then", "we", "went", "to", "#rome", "\n"]) }.joined(separator: " "))
				}
				if pick(3) == 0 { settle(0.001) }
			}
			view.closeMenu(); view.leaveBlocks()
			checkReopening("dictation seed \(seed)")
			view.onEdit = nil
		}
	}

	func testExportOfOddFiles() async throws {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("stress-odd-\(UUID().uuidString)")
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: folder) }
		func write(_ name: String, _ data: Data) -> String { let u = folder.appendingPathComponent(name); try! data.write(to: u); return u.path }
		let good = try Data(contentsOf: Self.picture(CGSize(width: 3000, height: 2000), "g"))
		let image = UIImage(data: good)!
		func turned(_ type: CFString, _ orientation: Int) -> Data {
			let d = NSMutableData(), to = CGImageDestinationCreateWithData(d, type, 1, nil)!
			CGImageDestinationAddImage(to, image.cgImage!, [kCGImagePropertyOrientation: orientation, kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 51.5, kCGImagePropertyGPSLongitude: 0.1]] as CFDictionary)
			CGImageDestinationFinalize(to); return d as Data
		}
		let clear = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300)).image { c in UIColor.red.setFill(); c.fill(CGRect(x: 0, y: 0, width: 100, height: 100)) }.pngData()!
		let cases: [(String, String, CGSize?)] = [
			("empty", write("e.jpg", Data()), nil), ("not an image", write("t.jpg", Data("hello".utf8)), nil),
			("cut short", write("c.jpg", good.prefix(good.count / 3)), CGSize(width: 2048, height: 1365)), ("missing", "/no/such.jpg", nil), ("bad reference", "phasset:", nil), ("no scheme", "http://a.b/c.jpg", nil), ("missing asset", "phasset:NOPE/L0/001", nil),
			("clear png", write("p.png", clear), UIImage(data: clear)!.size), ("turned", write("r.jpg", turned("public.jpeg" as CFString, 6)), CGSize(width: 1365, height: 2048)),
			("heic", write("h.heic", turned("public.heic" as CFString, 1)), CGSize(width: 2048, height: 1365)), ("tiny", Self.picture(CGSize(width: 1, height: 1), "").path, CGSize(width: 1, height: 1)),
			("panorama", Self.picture(CGSize(width: 12000, height: 900), "pano").path, CGSize(width: 2048, height: 154)), ("folder", folder.path, nil)
		]
		for (name, path, size) in cases {
			let data = await KonuqEditorMedia.loadJPEGData(for: path)
			let found = data.flatMap { UIImage(data: $0) }?.size
			if let data, let values = CGImageSourceCreateWithData(data as CFData, nil).flatMap({ CGImageSourceCopyPropertiesAtIndex($0, 0, nil) }) as? [CFString: Any] { XCTAssertNil(values[kCGImagePropertyGPSDictionary], "\(name) says where it was taken") }
			XCTAssertEqual(found == nil, size == nil, name)
			if let found, let size { XCTAssertEqual(found.width, size.width, accuracy: 2, name); XCTAssertEqual(found.height, size.height, accuracy: 2, name) }
		}
		// The same files in a carousel.
		await MainActor.run {
			view.load("odd\n" + cases.filter { !$0.1.contains(" ") }.map { "![\($0.0)](\($0.1))" }.joined(separator: " "))
			settle(0.3)
			let c = carousels()[0]
			for i in c.0.items.indices { c.1.show(i, animated: false); settle(0.05); check("odd \(i)") }
		}
	}
}
