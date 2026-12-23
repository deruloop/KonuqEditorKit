import AVKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Copies photos and videos into the note's media folder.
enum NoteMedia {
	/// Saved as a JPEG, which drops the metadata. The capture date alone is written back, so
	/// the photo sheet can later open on the day of the photos already in a note.
	static func save(image data: Data, taken: Date? = nil) -> String? {
		let name = "\(UUID().uuidString).jpg"
		var data = data
		if let jpeg = UIImage(data: data)?.jpegData(compressionQuality: 0.92) {
			data = (MediaCaptureDate.date(inImageData: data) ?? taken).map { MediaCaptureDate.stamp(jpeg: jpeg, with: $0) } ?? jpeg
		}
		guard (try? data.write(to: MediaReferenceResolver.mediaDirectory().appendingPathComponent(name), options: .atomic)) != nil else { return nil }
		return MediaReferenceResolver.makeMediaReference(filename: name)
	}

	static func save(video url: URL) -> String? {
		let name = "\(UUID().uuidString).\(url.pathExtension.isEmpty ? "mov" : url.pathExtension.lowercased())"
		guard (try? FileManager.default.copyItem(at: url, to: MediaReferenceResolver.mediaDirectory().appendingPathComponent(name))) != nil else { return nil }
		return MediaReferenceResolver.makeMediaReference(filename: name)
	}

	static func save(_ asset: PHAsset, _ done: @escaping (String?) -> Void) {
		if asset.mediaType == .video {
			let options = PHVideoRequestOptions()
			options.isNetworkAccessAllowed = true
			options.deliveryMode = .highQualityFormat
			PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { video, _, _ in done((video as? AVURLAsset).flatMap { save(video: $0.url) }) }
			return
		}
		let options = PHImageRequestOptions()
		options.isNetworkAccessAllowed = true
		options.deliveryMode = .highQualityFormat
		options.version = .current
		PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
			DispatchQueue.global(qos: .userInitiated).async { done(data.flatMap { save(image: $0, taken: asset.creationDate) }) }
		}
	}

	/// What another app or the system picker hands over.
	static func save(_ provider: NSItemProvider, asset: String? = nil, _ done: @escaping (String?) -> Void) {
		func fromLibrary() {
			guard [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)),
				  let found = asset.flatMap({ PHAsset.fetchAssets(withLocalIdentifiers: [$0], options: nil).firstObject }) else { done(nil); return }
			save(found, done)
		}
		if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
			// The file is gone when this returns.
			provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, _ in
				if let reference = url.flatMap({ save(video: $0) }) { done(reference) } else { fromLibrary() }
			}
			return
		}
		provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
			if let reference = data.flatMap({ save(image: $0) }) { done(reference) } else { fromLibrary() }
		}
	}

	/// Runs every load at once and hands the references back in the order they were given.
	static func collect(_ loads: [(@escaping (String?) -> Void) -> Void], _ done: @escaping ([String]) -> Void) {
		var found = [String?](repeating: nil, count: loads.count)
		let lock = NSLock(), group = DispatchGroup()
		for (index, load) in loads.enumerated() {
			group.enter()
			load { reference in
				lock.lock(); found[index] = reference; lock.unlock()
				group.leave()
			}
		}
		group.notify(queue: .main) { done(found.compactMap { $0 }) }
	}
}

/// Asks for photos: the ones of the day the note is about when the library can be read, the
/// system picker otherwise.
final class NoteMediaPicker: NSObject, PHPickerViewControllerDelegate {
	private let presenter: UIViewController
	private let guess: () -> PhotoDayGuess
	private let done: ([String]) -> Void

	/// `done` always runs, with nothing when the person changed their mind.
	init(from presenter: UIViewController, guess: @escaping () -> PhotoDayGuess, done: @escaping ([String]) -> Void) {
		self.presenter = presenter
		self.guess = guess
		self.done = done
	}

	func start() {
		let explanation = Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") as? String
		guard KonuqEditor.suggestsPhotosByDay, explanation?.isEmpty == false else { showAll(); return }
		switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
		case .authorized, .limited: showDay()
		case .notDetermined:
			PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
				DispatchQueue.main.async { status == .authorized || status == .limited ? self.showDay() : self.showAll() }
			}
		default: showAll()
		}
	}

	private func showDay() {
		let model = MainActor.assumeIsolated { DayPhotosModel(guess: guess(), imagesOnly: false) }
		var isOver = false
		weak var sheet: UIViewController?
		let view = DayPhotosView(
			model: model,
			onCancel: { sheet?.dismiss(animated: true); self.done([]) },
			onAdd: { assets in
				isOver = true
				sheet?.dismiss(animated: true)
				NoteMedia.collect(assets.map { asset in { NoteMedia.save(asset, $0) } }, self.done)
			},
			onAllPhotos: {
				isOver = true
				sheet?.dismiss(animated: true) { self.showAll() }
			},
			onManageLimited: { sheet.map { PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: $0) } }
		)
		let controller = SheetController(rootView: view)
		controller.onSwipeAway = { if !isOver { self.done([]) } }
		controller.presentationController?.delegate = controller
		sheet = controller
		presenter.present(controller, animated: true)
	}

	private func showAll() {
		var configuration = PHPickerConfiguration(photoLibrary: .shared())
		configuration.selectionLimit = 0
		configuration.selection = .ordered
		configuration.filter = .any(of: [.images, .videos])
		let picker = PHPickerViewController(configuration: configuration)
		picker.delegate = self
		keep = self
		presenter.present(picker, animated: true)
	}

	/// The picker does not hold its delegate.
	private var keep: NoteMediaPicker?

	func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
		picker.dismiss(animated: true)
		keep = nil
		NoteMedia.collect(results.map { result in { NoteMedia.save(result.itemProvider, asset: result.assetIdentifier, $0) } }, done)
	}

	private final class SheetController: UIHostingController<DayPhotosView>, UIAdaptivePresentationControllerDelegate {
		var onSwipeAway: (() -> Void)?
		func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { onSwipeAway?() }
	}
}

private final class PlaceSheet: UIHostingController<EditorLocationSearchSheet> {
	var onClose: (() -> Void)?

	override func viewDidDisappear(_ animated: Bool) {
		super.viewDidDisappear(animated)
		if isBeingDismissed { onClose?() }
	}
}

extension NoteTextView {
	/// The view controller to present from.
	var presenter: UIViewController? {
		var found = window?.rootViewController
		while let next = found?.presentedViewController, !next.isBeingDismissed { found = next }
		return found
	}

	/// Photos for a new carousel, or for `photos` when they join one.
	func askForPhotos(joining photos: PhotoAttachment? = nil, _ done: @escaping ([String]) -> Void) {
		if let onRequestPhotos { onRequestPhotos(done); return }
		guard let presenter else { return }
		let wasWriting = isFirstResponder
		closeKeyboard()
		NoteMediaPicker(from: presenter, guess: { [weak self] in
			self?.photoDay(joining: photos) ?? PhotoDateFinder().guess(carouselDates: [], current: nil, above: [], noteDate: nil)
		}) { [weak self] references in
			if !references.isEmpty { done(references) }
			if wasWriting { _ = self?.becomeFirstResponder() }
		}.start()
	}

	func askForPlace(_ done: @escaping (EditorLocationLink.Place) -> Void) {
		if let onRequestPlace { onRequestPlace(done); return }
		guard let presenter else { return }
		let wasWriting = isFirstResponder
		let sheet = PlaceSheet(rootView: EditorLocationSearchSheet(allowsTintChoice: true, onPick: done))
		sheet.onClose = { [weak self] in if wasWriting { _ = self?.becomeFirstResponder() } }
		closeKeyboard()
		presenter.present(sheet, animated: true)
	}

	func play(_ item: PhotoAttachment.Item) {
		let controller = AVPlayerViewController()
		closeKeyboard()
		let save = MediaSaveButton(item) { [weak controller] in controller.map { NoteMediaExport.save(item, from: $0) } }
		controller.view.addSubview(save)
		// Under the player's own buttons, which take the corners.
		NSLayoutConstraint.activate([
			save.topAnchor.constraint(equalTo: controller.view.safeAreaLayoutGuide.topAnchor, constant: 72),
			save.trailingAnchor.constraint(equalTo: controller.view.safeAreaLayoutGuide.trailingAnchor, constant: -16)
		])
		presenter?.present(controller, animated: true)
		NotePicture.player(item.reference) { controller.player = $0; $0?.play() }
	}

	/// The day the photos about to be added belong to, read from the note around them.
	func photoDay(joining photos: PhotoAttachment? = nil) -> PhotoDayGuess {
		func dates(_ photos: PhotoAttachment) -> [Date] { photos.items.compactMap { MediaCaptureDate.date(forReference: $0.reference) } }
		let here = paragraphRange(at: photos.flatMap { location(of: $0) } ?? selectedRange.location)
		var current: PhotoDateFinder.Line?
		var above: [PhotoDateFinder.Line] = []
		func line(_ range: NSRange) -> PhotoDateFinder.Line? {
			if let found = attachment(in: range) as? PhotoAttachment {
				let days = dates(found)
				return days.isEmpty ? nil : .photos(days)
			}
			let text = string.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
			return text.isEmpty || paragraph(at: range.location).isObject ? nil : .text(text, isSectionStart: isSectionStart(range))
		}
		if photos == nil {
			let own = line(here)
			if paragraph(at: here.location).isObject { own.map { above.append($0) } } else { current = own }
		}
		var position = here.location
		for _ in 0..<400 where position > 0 {
			let range = paragraphRange(at: position - 1)
			line(range).map { above.append($0) }
			position = range.location
		}
		return PhotoDateFinder().guess(carouselDates: photos.map(dates) ?? [], current: current, above: above, noteDate: noteDate)
	}

	/// Headings, and lines that are bold from end to end.
	private func isSectionStart(_ range: NSRange) -> Bool {
		switch paragraph(at: range.location).kind {
		case .heading: return true
		case .code: return false
		default: return isOn(.noteBold, in: range)
		}
	}
}

// MARK: - Pictures dropped in from other apps

extension NoteTextView: UIDropInteractionDelegate {
	private static let pictures = [UTType.image.identifier, UTType.movie.identifier]

	func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
		session.localDragSession == nil && session.hasItemsConforming(toTypeIdentifiers: Self.pictures)
	}

	func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
		if let position = closestPosition(to: session.location(in: self)) {
			if !isFirstResponder { _ = becomeFirstResponder() }
			selectedRange = NSRange(location: offset(from: beginningOfDocument, to: position), length: 0)
		}
		return UIDropProposal(operation: .copy)
	}

	func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
		insertPhotos(from: session.items.map(\.itemProvider).filter { item in Self.pictures.contains { item.hasItemConformingToTypeIdentifier($0) } })
	}
}
