import Photos
import UIKit
import UniformTypeIdentifiers

/// Hands the photos and videos of a note out as files: saved, copied, or dragged to another app.
enum NoteMediaExport {
	typealias Item = PhotoAttachment.Item

	// MARK: Files

	/// Copies made for others live here. What an earlier run left is of no use to anyone.
	private static let folder: URL = {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("NoteMediaExport", isDirectory: true)
		try? FileManager.default.removeItem(at: folder)
		return folder
	}()

	private static let nameDate: DateFormatter = {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
		return formatter
	}()

	/// What the file is called, without its extension: the caption, or when it was taken. In
	/// the note it has a name nobody would recognise.
	static func name(of item: Item) -> String {
		let caption = item.caption.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.newlines).union(.controlCharacters)).joined(separator: " ")
			.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
		if !caption.isEmpty { return String(caption.prefix(60)).trimmingCharacters(in: .whitespaces) }
		let kind = L.t(MediaReferenceResolver.isVideo(item.reference) ? "Video" : "Photo")
		return MediaCaptureDate.date(forReference: item.reference).map { "\(kind) \(nameDate.string(from: $0))" } ?? kind
	}

	private static func asset(_ item: Item) -> PHAsset? {
		MediaReferenceResolver.assetIdentifier(from: item.reference).flatMap { PHAsset.fetchAssets(withLocalIdentifiers: [$0], options: nil).firstObject }
	}

	/// The photo as it looks in the library, with its edits.
	private static func resource(_ asset: PHAsset) -> PHAssetResource? {
		let all = PHAssetResource.assetResources(for: asset)
		let wanted: [PHAssetResourceType] = asset.mediaType == .video ? [.fullSizeVideo, .video] : [.fullSizePhoto, .photo]
		return wanted.lazy.compactMap { type in all.first { $0.type == type } }.first
	}

	private static func localFile(_ item: Item) -> URL? {
		MediaReferenceResolver.localFileURL(from: item.reference).flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
	}

	/// Copies the original, under a readable name. `done` may run on any thread, with nil for a
	/// file that is not on this device.
	static func file(for item: Item, _ done: @escaping (URL?) -> Void) {
		DispatchQueue.global(qos: .userInitiated).async {
			let own = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
			func place(_ pathExtension: String) -> URL? {
				guard (try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)) != nil else { return nil }
				return own.appendingPathComponent(name(of: item)).appendingPathExtension(pathExtension)
			}
			if let resource = asset(item).flatMap(resource) {
				guard let url = place((resource.originalFilename as NSString).pathExtension) else { done(nil); return }
				let options = PHAssetResourceRequestOptions()
				options.isNetworkAccessAllowed = true
				PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { done($0 == nil ? url : nil) }
				return
			}
			guard let source = localFile(item), let url = place(source.pathExtension), (try? FileManager.default.copyItem(at: source, to: url)) != nil else { done(nil); return }
			done(url)
		}
	}

	// MARK: Dragging

	/// The original for another app, copied only when it is dropped. Nil for a file that is not
	/// on this device.
	static func dragItem(for item: Item) -> UIDragItem? {
		let type: UTType
		if let resource = asset(item).flatMap(resource) {
			type = UTType(resource.uniformTypeIdentifier) ?? .data
		} else if let file = localFile(item) {
			type = UTType(filenameExtension: file.pathExtension) ?? (MediaReferenceResolver.isVideo(item.reference) ? .movie : .jpeg)
		} else {
			return nil
		}
		let provider = NSItemProvider()
		provider.suggestedName = name(of: item)
		provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) { completion in
			file(for: item) { completion($0, false, $0 == nil ? CocoaError(.fileNoSuchFile) : nil) }
			return nil
		}
		return UIDragItem(itemProvider: provider)
	}

	// MARK: Copying

	static func copyTitle(_ item: Item) -> String { MediaReferenceResolver.isVideo(item.reference) ? "Copy video" : "Copy photo" }

	/// The file and what is in it: Finder pastes the one, a message or a document the other.
	static func copy(_ item: Item, from presenter: UIViewController) {
		file(for: item) { url in
			guard let url, let provider = NSItemProvider(contentsOf: url) else { fail("Couldn’t copy", from: presenter); return }
			DispatchQueue.main.async {
				UIPasteboard.general.itemProviders = [provider]
				DoneBadge.show("Copied", over: presenter)
			}
		}
	}

	// MARK: Saving

	static func saveTitle(_ item: Item) -> String { MediaReferenceResolver.isVideo(item.reference) ? "Save video" : "Save photo" }

	/// To the photo library, or on a Mac to wherever the person says. Without access to the
	/// library it asks for a place in Files.
	static func save(_ item: Item, from presenter: UIViewController) {
		guard !isMacRuntimeHost(), Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") != nil else { saveToFiles(item, from: presenter); return }
		// It is there already, and saving it would only make a second one.
		if asset(item) != nil { DoneBadge.show("Saved to Photos", over: presenter); return }
		PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
			guard status == .authorized || status == .limited else {
				DispatchQueue.main.async { saveToFiles(item, from: presenter) }
				return
			}
			file(for: item) { url in
				guard let url else { fail("Couldn’t save", from: presenter); return }
				PHPhotoLibrary.shared().performChanges {
					PHAssetCreationRequest.forAsset().addResource(with: MediaReferenceResolver.isVideo(item.reference) ? .video : .photo, fileURL: url, options: nil)
				} completionHandler: { isSaved, _ in
					try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
					if isSaved { DispatchQueue.main.async { DoneBadge.show("Saved to Photos", over: presenter) } } else { fail("Couldn’t save", from: presenter) }
				}
			}
		}
	}

	private static func saveToFiles(_ item: Item, from presenter: UIViewController) {
		file(for: item) { url in
			guard let url else { fail("Couldn’t save", from: presenter); return }
			DispatchQueue.main.async { presenter.present(UIDocumentPickerViewController(forExporting: [url], asCopy: true), animated: true) }
		}
	}

	private static func fail(_ title: String, from presenter: UIViewController) {
		DispatchQueue.main.async {
			let alert = UIAlertController(title: L.t(title), message: L.t("The file may not be on this device yet."), preferredStyle: .alert)
			alert.addAction(UIAlertAction(title: "OK", style: .default))
			presenter.present(alert, animated: true)
		}
	}
}

/// The button that saves what is shown full screen.
final class MediaSaveButton: UIButton {
	init(_ item: NoteMediaExport.Item?, _ save: @escaping () -> Void) {
		super.init(frame: .zero)
		var look = UIButton.Configuration.filled()
		look.image = UIImage(systemName: "square.and.arrow.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
		look.baseForegroundColor = .white
		look.baseBackgroundColor = UIColor(white: 0.18, alpha: 0.75)
		look.cornerStyle = .capsule
		configuration = look
		accessibilityLabel = item.map { L.t(NoteMediaExport.saveTitle($0)) }
		accessibilityIdentifier = "note.media.save"
		addAction(UIAction { _ in save() }, for: .touchUpInside)
		translatesAutoresizingMaskIntoConstraints = false
		NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 44), heightAnchor.constraint(equalToConstant: 44)])
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// Says for a moment that something is done: saved to the photo library, or copied.
private final class DoneBadge: UIVisualEffectView {
	static func show(_ text: String, over presenter: UIViewController) {
		guard let host = presenter.view.window else { return }
		let badge = DoneBadge(effect: UIBlurEffect(style: .systemThickMaterial))
		let label = UILabel()
		label.text = L.t(text)
		label.font = .preferredFont(forTextStyle: .subheadline)
		let mark = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
		mark.tintColor = KonuqEditor.theme.accent
		let row = UIStackView(arrangedSubviews: [mark, label])
		row.spacing = 8
		row.alignment = .center
		row.translatesAutoresizingMaskIntoConstraints = false
		badge.contentView.addSubview(row)
		badge.layer.cornerRadius = 20
		badge.clipsToBounds = true
		badge.isUserInteractionEnabled = false
		badge.translatesAutoresizingMaskIntoConstraints = false
		host.addSubview(badge)
		NSLayoutConstraint.activate([
			row.leadingAnchor.constraint(equalTo: badge.contentView.leadingAnchor, constant: 16),
			row.trailingAnchor.constraint(equalTo: badge.contentView.trailingAnchor, constant: -16),
			row.topAnchor.constraint(equalTo: badge.contentView.topAnchor, constant: 10),
			row.bottomAnchor.constraint(equalTo: badge.contentView.bottomAnchor, constant: -10),
			badge.centerXAnchor.constraint(equalTo: host.centerXAnchor),
			badge.bottomAnchor.constraint(equalTo: host.safeAreaLayoutGuide.bottomAnchor, constant: -72)
		])
		UINotificationFeedbackGenerator().notificationOccurred(.success)
		UIAccessibility.post(notification: .announcement, argument: label.text)
		badge.alpha = 0
		UIView.animate(withDuration: 0.2) { badge.alpha = 1 } completion: { _ in
			UIView.animate(withDuration: 0.3, delay: 1.4) { badge.alpha = 0 } completion: { _ in badge.removeFromSuperview() }
		}
	}
}
