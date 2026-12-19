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
}
