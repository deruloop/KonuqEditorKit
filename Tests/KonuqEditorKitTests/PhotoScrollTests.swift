import XCTest
@testable import KonuqEditorKit

/// A trip journal: a photo at the top and many carousels, some of whose photos are not on the
/// device yet (still on their way from the cloud). Scrolling through it must move the note
/// every time, in both directions.
final class PhotoScrollTests: XCTestCase {
	private var window: UIWindow!
	private var view: NoteTextView!

	override func setUp() {
		super.setUp()
		window = UIWindow(frame: CGRect(x: 0, y: 0, width: 905, height: 1316))
		view = NoteTextView()
		let editor = NoteEditorView(view)
		editor.frame = window.bounds
		window.addSubview(editor)
		window.isHidden = false
	}

	private static func picture(_ size: CGSize) -> URL {
		let format = UIGraphicsImageRendererFormat(); format.scale = 1
		let image = UIGraphicsImageRenderer(size: size, format: format).image { c in
			UIColor(hue: CGFloat.random(in: 0...1), saturation: 0.6, brightness: 0.8, alpha: 1).setFill(); c.fill(CGRect(origin: .zero, size: size))
		}
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("scroll-\(UUID().uuidString).jpg")
		try! image.jpegData(compressionQuality: 0.8)!.write(to: url)
		return url
	}

	private func settle(_ seconds: Double = 0.016) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

	func testAJournalWithPhotosScrollsBackUpWithoutJumps() {
		let shapes = [CGSize(width: 1200, height: 800), CGSize(width: 800, height: 1200), CGSize(width: 1000, height: 1000)]
		let here = (0..<6).map { Self.picture(shapes[$0 % 3]).absoluteString }
		var n = 0
		func photo() -> String {
			defer { n += 1 }
			return n % 3 == 0 ? "![](file:///missing/cloud-\(n).jpg)" : "![](\(here[n % here.count]))"
		}
		var lines = [photo(), "# Manchester to London", "Three days by train."]
		for day in 1...5 {
			lines.append("## Day \(day)")
			for k in 0..<4 {
				lines.append(Array(repeating: "Walked along the canal and found a café with a view of the old mills.", count: 1 + (day + k) % 4).joined(separator: " "))
				lines.append((0..<(1 + (day * 3 + k) % 6)).map { _ in photo() }.joined(separator: " "))
				lines.append("")
			}
		}
		view.load(lines.joined(separator: "\n"))
		view.layoutIfNeeded(); settle(0.3)
		let height = view.contentSize.height

		// A flick to the end passes over most of the note without stopping.
		view.contentOffset.y = view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height
		view.layoutIfNeeded(); settle(0.3)
		XCTAssertEqual(view.contentSize.height, height, accuracy: 1, "the height was a guess")

		// Back up a screen at a time: every step lands where it was sent.
		var pushed = 0
		while view.contentOffset.y > 0 {
			let target = max(view.contentOffset.y - 500, -view.adjustedContentInset.top)
			view.contentOffset.y = target
			view.layoutIfNeeded(); settle()
			if abs(view.contentOffset.y - target) > 1 { pushed += 1 }
			if target <= -view.adjustedContentInset.top { break }
		}
		XCTAssertEqual(pushed, 0)
		XCTAssertEqual(view.contentSize.height, height, accuracy: 1)
	}

	/// Each block of the note starts where the one above it ends: none stands on another,
	/// and no gap is left where something used to be.
	private func blocksFollowEachOther(_ label: String) {
		guard let manager = view.textLayoutManager else { return XCTFail("no layout") }
		var bottom: CGFloat?, overlaps = 0
		manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: []) { fragment in
			if let bottom, abs(fragment.layoutFragmentFrame.minY - bottom) > 1 { overlaps += 1 }
			bottom = fragment.layoutFragmentFrame.maxY
			return true
		}
		XCTAssertEqual(overlaps, 0, label)
		// And the photos on screen stand where their blocks are.
		let shown = view.subviews.compactMap { $0 as? PhotoView }.filter { !$0.isHidden }.sorted { $0.frame.minY < $1.frame.minY }
		for (upper, lower) in zip(shown, shown.dropFirst()) where upper.frame.maxY > lower.frame.minY + 1 {
			XCTFail("\(label): a photo at \(Int(lower.frame.minY)) stands on the one at \(Int(upper.frame.minY))-\(Int(upper.frame.maxY))")
		}
	}

	func testResizingAPhotoMovesWhatIsBelowIt() {
		let pictures = (0..<4).map { _ in Self.picture(CGSize(width: 1200, height: 800)).absoluteString }
		var lines = ["# Trip"]
		for k in 0..<12 {
			lines.append("Walked along the canal and found a café with a view of the old mills.")
			lines.append(k % 2 == 0 ? "![](\(pictures[k % 4])) ![](\(pictures[(k + 1) % 4]))" : "![](\(pictures[k % 4]))")
		}
		view.load(lines.joined(separator: "\n"))
		view.layoutIfNeeded(); settle(0.3)
		blocksFollowEachOther("after opening")

		var photos: [PhotoAttachment] = []
		view.textStorage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: view.textStorage.length)) { value, _, _ in
			if let photo = value as? PhotoAttachment { photos.append(photo) }
		}
		XCTAssertGreaterThan(photos.count, 3)
		let height = view.contentSize.height

		// The carousel a third of the way down, near the top of the screen.
		let carousel = photos[4]
		XCTAssertGreaterThan(carousel.items.count, 1)
		view.contentOffset.y = 1400
		view.layoutIfNeeded(); settle(0.1)

		// Narrower, step by step as the finger moves, then back.
		for fraction in stride(from: 1.0, through: 0.5, by: -0.05) {
			carousel.fraction = fraction
			view.relayout(carousel)
			settle()
		}
		settle(0.1)
		blocksFollowEachOther("after making a photo narrower")
		XCTAssertLessThan(view.contentSize.height, height - 50, "the note did not get shorter")

		carousel.fraction = 1
		view.relayout(carousel)
		settle(0.1)
		blocksFollowEachOther("after making it wide again")
		XCTAssertEqual(view.contentSize.height, height, accuracy: 1)
	}
}
