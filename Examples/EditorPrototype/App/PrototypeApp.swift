import SwiftUI
import KonuqEditorKit

@main
struct PrototypeApp: App {
	/// The demo itself is only in English, and a package follows its app unless told.
	init() {
		let languages = ["en", "ar", "de", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "zh-Hans"]
		KonuqEditor.preferredLanguageCode = Bundle.preferredLocalizations(from: languages, forPreferences: Locale.preferredLanguages).first
	}

	var body: some Scene {
		WindowGroup { PrototypeView() }
	}
}

struct PrototypeView: View {
	@StateObject private var model = NoteEditorModel(markdown: Samples.initial)
	@State private var showsMarkdown = false
	@State private var openedURL: URL?
	@State private var linksNote = false
	@State private var sent: String?

	var body: some View {
		NavigationStack {
			NoteEditor(model)
				.navigationTitle("Konuq editor")
				.navigationBarTitleDisplayMode(.inline)
				.toolbar {
					ToolbarItemGroup(placement: .topBarLeading) {
						Menu("Samples", systemImage: "doc.text") {
							Button("Sample note") { model.load(Samples.note) }
							Button("Long note") { model.load(Samples.long) }
							Button("Empty note") { model.load("") }
						}
					}
					ToolbarItemGroup(placement: .topBarTrailing) {
						Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }.disabled(!model.canUndo)
						Button("Redo", systemImage: "arrow.uturn.forward") { model.redo() }.disabled(!model.canRedo)
						Button("Markdown", systemImage: "chevron.left.forwardslash.chevron.right") { showsMarkdown = true }
					}
				}
		}
		.onAppear {
			model.onOpenURL = { openedURL = $0 }
			model.knownTags = ["travel", "kyoto", "tea", "trains", "work"]
			model.noteDate = Date()
			model.onLinkToNote = { linksNote = true }
			model.onSendBlocks = { sent = $0 }
			if ProcessInfo.processInfo.arguments.contains("--fake-picker") {
				model.onRequestPlace = { $0(Samples.place) }
				model.onRequestPhotos = { $0([Samples.photo(1), Samples.photo(2)]) }
			}
		}
		.confirmationDialog("Link to note", isPresented: $linksNote) {
			Button("Packing list") { model.insert("[Packing list](konuq://note/42)") }
		}
		.alert("Sent", isPresented: Binding(get: { sent != nil }, set: { if !$0 { sent = nil } })) {
			Button("OK") {}
		} message: { Text(sent ?? "") }
		.sheet(isPresented: $showsMarkdown) { MarkdownSheet(markdown: model.markdown) }
		.alert("Opened", isPresented: Binding(get: { openedURL != nil }, set: { if !$0 { openedURL = nil } })) {
			Button("OK") {}
		} message: { Text(openedURL?.absoluteString ?? "") }
	}
}

struct MarkdownSheet: View {
	let markdown: String
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		NavigationStack {
			ScrollView {
				Text(markdown).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
					.frame(maxWidth: .infinity, alignment: .leading).padding()
					.accessibilityIdentifier("markdown.text")
			}
			.navigationTitle("Saved as").navigationBarTitleDisplayMode(.inline)
			.toolbar { Button("Done") { dismiss() } }
		}
	}
}
