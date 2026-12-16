import SwiftUI
import XCTest
import KonuqEditorKit

/// The usage example from the README, kept here so it keeps compiling against the
/// public API. If this file stops building, the README needs the same change.
private struct NoteScreen: View {
	@StateObject private var editor = NoteEditorModel()
	@Binding var note: String

	var body: some View {
		NoteEditor(editor)
			.onAppear {
				editor.onOpenURL = { UIApplication.shared.open($0) }
				editor.load(note)
			}
			.onChange(of: editor.revision) { note = editor.markdown }
	}
}

final class ReadmeExampleTests: XCTestCase {
	@MainActor
	func testExampleBuildsAView() {
		_ = NoteScreen(note: .constant("# Iceland, day two\nUp early for the **waterfall**.\n- [ ] Book the glacier walk"))
	}

	@MainActor
	func testOptionsFromTheReadme() {
		let editor = NoteEditorModel(markdown: "Hello")
		editor.noteDate = Date()
		editor.knownTags = ["idea", "travel", "recipes"]
		editor.onLinkToNote = { [weak editor] in editor?.insert("[Packing list](myapp://note/42)") }
		editor.onSendBlocks = { markdown in print(markdown) }
		let previous = KonuqEditor.suggestsPhotosByDay
		KonuqEditor.suggestsPhotosByDay = false
		KonuqEditor.suggestsPhotosByDay = previous
		XCTAssertEqual(editor.markdown, "Hello")
	}

	/// Snapshots written before captions existed have no `caption` key and still decode.
	func testOldBlocksBecomeMarkdown() throws {
		let json = #"[{"id":"b","kind":{"image":{"reference":"media:a.jpg","displayStyle":"medium"}},"position":1},{"id":"a","kind":{"text":{"text":"Kyoto","style":"title"}},"position":0}]"#
		let blocks = try JSONDecoder().decode([EditorBlockSnapshot].self, from: Data(json.utf8))
		XCTAssertEqual(blocks.markdown, "# Kyoto\n![](media:a.jpg)")
	}

	func testAppearanceSettersFromTheReadme() {
		KonuqEditor.theme = .app(accent: .systemIndigo)
		KonuqEditor.preferredLanguageCode = "it"
		KonuqEditor.theme = .konuq
		KonuqEditor.preferredLanguageCode = nil
	}
}
