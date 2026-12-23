import UniformTypeIdentifiers
import XCTest
@testable import KonuqEditorKit

final class NoteMediaExportTests: XCTestCase {
	private func picture(taken: Date? = nil) throws -> URL {
		let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 40, height: 30)) }.jpegData(compressionQuality: 0.9)!
		let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
		try (taken.map { MediaCaptureDate.stamp(jpeg: jpeg, with: $0) } ?? jpeg).write(to: url)
		return url
	}

	private func export(_ item: NoteMediaExport.Item) -> URL? {
		let done = expectation(description: "exported")
		var found: URL?
		NoteMediaExport.file(for: item) { found = $0; done.fulfill() }
		wait(for: [done], timeout: 5)
		return found
	}

	func testTheFileIsTheOriginalUnderItsCaption() throws {
		let source = try picture()
		let file = try XCTUnwrap(export(.init(reference: source.absoluteString, caption: "Canal/mills: day 1\n")))
		XCTAssertEqual(file.lastPathComponent, "Canal mills  day 1.jpg")
		XCTAssertEqual(try Data(contentsOf: file), try Data(contentsOf: source))
	}

	func testWithoutACaptionTheNameIsWhenItWasTaken() throws {
		let taken = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 12, hour: 14, minute: 5, second: 9)))
		let source = try picture(taken: taken)
		XCTAssertEqual(NoteMediaExport.name(of: .init(reference: source.absoluteString)), "\(L.t("Photo")) 2026-10-12 14.05.09")
		XCTAssertEqual(NoteMediaExport.name(of: .init(reference: "media:clip.mov")), L.t("Video"))
	}

	func testAFileThatIsNotHereIsNotHandedOut() {
		let missing = NoteMediaExport.Item(reference: "file:///missing/cloud.jpg")
		XCTAssertNil(export(missing))
		XCTAssertNil(NoteMediaExport.dragItem(for: missing))
	}

	func testADraggedPhotoArrivesAsAFile() throws {
		let source = try picture()
		let provider = try XCTUnwrap(NoteMediaExport.dragItem(for: .init(reference: source.absoluteString, caption: "Mills"))).itemProvider
		XCTAssertEqual(provider.registeredTypeIdentifiers, [UTType.jpeg.identifier])
		XCTAssertEqual(provider.suggestedName, "Mills")
		let done = expectation(description: "dropped")
		var dropped: Data?
		provider.loadFileRepresentation(forTypeIdentifier: UTType.jpeg.identifier) { url, _ in dropped = url.flatMap { try? Data(contentsOf: $0) }; done.fulfill() }
		wait(for: [done], timeout: 5)
		XCTAssertEqual(dropped, try Data(contentsOf: source))
	}

	func testACopiedPhotoIsAFileAndAPicture() throws {
		let source = try picture()
		let presenter = UIViewController(), window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
		window.rootViewController = presenter
		window.isHidden = false
		UIPasteboard.general.items = []
		NoteMediaExport.copy(.init(reference: source.absoluteString, caption: "Mills"), from: presenter)
		let copied = expectation(for: NSPredicate { _, _ in UIPasteboard.general.hasImages }, evaluatedWith: nil)
		wait(for: [copied], timeout: 5)
		// Only the kinds: a test without an app may not read what is on the clipboard.
		XCTAssertTrue(UIPasteboard.general.contains(pasteboardTypes: [UTType.fileURL.identifier]))
		XCTAssertTrue(UIPasteboard.general.contains(pasteboardTypes: [UTType.jpeg.identifier]))
		UIPasteboard.general.items = []
	}

	func testTheAddressOfACopiedPhotoIsNotPasted() {
		XCTAssertNil(NoteClipboard.words("file:///tmp/Mills.jpg", besidePictures: true))
		XCTAssertEqual(NoteClipboard.words("file:///tmp/notes.pdf", besidePictures: false), "file:///tmp/notes.pdf")
		XCTAssertEqual(NoteClipboard.words("Mills", besidePictures: true), "Mills")
	}

	func testTheMenuOfAPhotoStartsWithSave() throws {
		let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
		let note = NoteTextView(), editor = NoteEditorView(note)
		editor.frame = window.bounds
		window.addSubview(editor)
		window.isHidden = false
		note.load("Hello\n\n![](\(try picture().absoluteString)) ![](media:clip.mov)\n")
		window.layoutIfNeeded()
		let photos = try XCTUnwrap(note.objectViews.values.compactMap { $0.view as? PhotoView }.first)
		XCTAssertEqual(note.contextMenu(for: photos, at: 0)?.children.first?.title, L.t("Save photo"))
		XCTAssertEqual(note.contextMenu(for: photos, at: 1)?.children.first?.title, L.t("Save video"))
		XCTAssertEqual(note.contextMenu(for: photos, at: 0)?.children.dropFirst().first?.title, L.t("Copy photo"))
		XCTAssertEqual(note.contextMenu(for: photos, at: 1)?.children.dropFirst().first?.title, L.t("Copy video"))
		XCTAssertNil(photos.pressed)
	}
}
