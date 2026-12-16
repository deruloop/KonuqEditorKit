import SwiftUI
import Photos
import UIKit

/// "Photos from this day": opens on the day the note is about, with the system picker
/// one tap away. Shown only with access to the photo library; without it the editor
/// opens the system picker as before.
@MainActor
final class DayPhotosModel: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
	struct Day: Identifiable {
		let start: Date
		let assets: [PHAsset]
		var id: Date { start }
	}

	@Published private(set) var start: Date
	@Published private(set) var dayCount: Int
	@Published private(set) var source: PhotoDayGuess.Source?
	@Published private(set) var days: [Day] = []
	@Published private(set) var isLoading = true
	@Published private(set) var earlierDay: Date?
	@Published private(set) var laterDay: Date?
	@Published private(set) var isLimited = false
	@Published var selection: [String] = []

	let imagesOnly: Bool
	let calendar: Calendar
	let locale: Locale
	private var loadGeneration = 0

	init(guess: PhotoDayGuess, imagesOnly: Bool, calendar: Calendar = .current) {
		self.start = guess.start
		self.dayCount = guess.dayCount
		self.source = guess.source
		self.imagesOnly = imagesOnly
		self.calendar = calendar
		self.locale = KonuqEditor.preferredLanguageCode.map { Locale(identifier: $0) } ?? .current
		super.init()
		PHPhotoLibrary.shared().register(self)
		reload()
	}

	deinit {
		PHPhotoLibrary.shared().unregisterChangeObserver(self)
	}

	nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
		Task { @MainActor in self.reload() }
	}

	var end: Date {
		calendar.date(byAdding: .day, value: dayCount, to: start) ?? start
	}

	var canGoForward: Bool {
		end <= calendar.startOfDay(for: Date())
	}

	var assetCount: Int { days.reduce(0) { $0 + $1.assets.count } }

	/// Moves the shown days back or forward by their own length.
	func shift(by direction: Int) {
		guard let moved = calendar.date(byAdding: .day, value: direction * dayCount, to: start) else { return }
		show(start: moved, dayCount: dayCount)
	}

	func show(start newStart: Date, dayCount newCount: Int = 1) {
		start = calendar.startOfDay(for: newStart)
		dayCount = max(1, newCount)
		source = nil
		reload()
	}

	func toggle(_ asset: PHAsset) {
		if let index = selection.firstIndex(of: asset.localIdentifier) {
			selection.remove(at: index)
		} else {
			selection.append(asset.localIdentifier)
		}
	}

	func selectedAssets() -> [PHAsset] {
		let all = days.flatMap(\.assets)
		var byId: [String: PHAsset] = [:]
		for asset in all { byId[asset.localIdentifier] = asset }
		let missing = selection.filter { byId[$0] == nil }
		if missing.isEmpty == false {
			// Picked on another day before moving: still added.
			PHAsset.fetchAssets(withLocalIdentifiers: missing, options: nil).enumerateObjects { asset, _, _ in
				byId[asset.localIdentifier] = asset
			}
		}
		return selection.compactMap { byId[$0] }
	}

	func reload() {
		loadGeneration += 1
		let generation = loadGeneration
		let start = start, end = end, imagesOnly = imagesOnly, calendar = calendar
		isLimited = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited
		isLoading = days.isEmpty
		Task.detached(priority: .userInitiated) {
			let result = Self.fetch(start: start, end: end, imagesOnly: imagesOnly, calendar: calendar)
			await MainActor.run {
				guard generation == self.loadGeneration else { return }
				self.days = result.days
				self.earlierDay = result.earlier
				self.laterDay = result.later
				self.isLoading = false
			}
		}
	}

	private nonisolated static func mediaPredicate(imagesOnly: Bool) -> NSPredicate {
		imagesOnly
			? NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
			: NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
	}

	private nonisolated static func fetch(start: Date, end: Date, imagesOnly: Bool, calendar: Calendar) -> (days: [Day], earlier: Date?, later: Date?) {
		let media = mediaPredicate(imagesOnly: imagesOnly)

		let options = PHFetchOptions()
		options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
			NSPredicate(format: "creationDate >= %@ AND creationDate < %@", start as NSDate, end as NSDate), media
		])
		options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
		var grouped: [(Date, [PHAsset])] = []
		PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
			let day = calendar.startOfDay(for: asset.creationDate ?? start)
			if let last = grouped.last, last.0 == day {
				grouped[grouped.count - 1].1.append(asset)
			} else {
				grouped.append((day, [asset]))
			}
		}

		func nearest(before: Bool) -> Date? {
			let options = PHFetchOptions()
			let bound = before
				? NSPredicate(format: "creationDate < %@", start as NSDate)
				: NSPredicate(format: "creationDate >= %@ AND creationDate <= %@", end as NSDate, Date() as NSDate)
			options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [bound, media])
			options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: !before)]
			options.fetchLimit = 1
			return PHAsset.fetchAssets(with: options).firstObject?.creationDate.map { calendar.startOfDay(for: $0) }
		}

		let days = grouped.map { Day(start: $0.0, assets: $0.1) }
		return (days, nearest(before: true), nearest(before: false))
	}

	// MARK: - Wording

	var title: String {
		if dayCount == 1 {
			return start.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(locale))
		}
		let formatter = DateIntervalFormatter()
		formatter.locale = locale
		formatter.calendar = calendar
		formatter.dateStyle = .long
		formatter.timeStyle = .none
		let last = calendar.date(byAdding: .day, value: dayCount - 1, to: start) ?? start
		return formatter.string(from: start, to: last)
	}

	var sourceText: String? {
		switch source {
		case .line(let text): return String(format: L.t("editor.dayphotos.source.line"), text)
		case .carousel: return L.t("editor.dayphotos.source.carousel")
		case .photosAbove: return L.t("editor.dayphotos.source.photos_above")
		case .noteDate: return L.t("editor.dayphotos.source.note")
		case .today, nil: return nil
		}
	}

	func shortDay(_ date: Date) -> String {
		date.formatted(.dateTime.day().month(.abbreviated).locale(locale))
	}

	func dayHeader(_ date: Date) -> String {
		date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale))
	}
}

struct DayPhotosView: View {
	@ObservedObject var model: DayPhotosModel
	var onCancel: () -> Void
	var onAdd: ([PHAsset]) -> Void
	var onAllPhotos: () -> Void
	var onManageLimited: () -> Void

	@State private var isChoosingDate = false
	@State private var chosenDate = Date()

	private let thumbnails = PHCachingImageManager()
	private var accent: Color { Color(KonuqEditor.theme.accent) }

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(spacing: 0) {
					header
					if model.isLimited { limitedNote }
					content
				}
			}
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button(L.t("editor.cancel"), action: onCancel)
				}
				ToolbarItem(placement: .confirmationAction) {
					Button(addTitle) { onAdd(model.selectedAssets()) }
						.fontWeight(.semibold)
						.disabled(model.selection.isEmpty)
				}
				// Text rather than an icon: the toolbar would show a bare icon, and this
				// is the way back to every photo.
				ToolbarItem(placement: .bottomBar) {
					Button(L.t("editor.dayphotos.all"), action: onAllPhotos)
				}
			}
		}
		.tint(accent)
	}

	private var addTitle: String {
		model.selection.isEmpty
			? L.t("editor.dayphotos.add")
			: String(format: L.t("editor.dayphotos.add_count"), model.selection.count)
	}

	// MARK: Header

	private var header: some View {
		VStack(spacing: 4) {
			HStack(spacing: 8) {
				arrow("chevron.left", label: L.t("editor.dayphotos.previous")) { model.shift(by: -1) }
				Button {
					chosenDate = model.start
					isChoosingDate = true
				} label: {
					HStack(spacing: 4) {
						Text(model.title)
							.font(.headline)
							.foregroundStyle(Color(KonuqEditor.theme.primaryText))
							.multilineTextAlignment(.center)
						Image(systemName: "chevron.down")
							.font(.caption.weight(.semibold))
							.foregroundStyle(accent)
					}
					.frame(maxWidth: .infinity)
				}
				.accessibilityHint(L.t("editor.dayphotos.choose_date"))
				.popover(isPresented: $isChoosingDate) { datePicker }
				arrow("chevron.right", label: L.t("editor.dayphotos.next")) { model.shift(by: 1) }
					.disabled(model.canGoForward == false)
			}
			if let sourceText = model.sourceText {
				Text(sourceText)
					.font(.footnote)
					.foregroundStyle(Color(KonuqEditor.theme.secondaryText))
					.lineLimit(1)
					.truncationMode(.middle)
			}
		}
		.padding(.horizontal, 12)
		.padding(.top, 8)
		.padding(.bottom, 12)
	}

	private func arrow(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
		Button(action: action) {
			Image(systemName: symbol)
				.font(.body.weight(.semibold))
				.frame(width: 40, height: 40)
				.contentShape(Rectangle())
		}
		.accessibilityLabel(label)
	}

	private var datePicker: some View {
		VStack(spacing: 8) {
			DatePicker("", selection: $chosenDate, in: ...Date(), displayedComponents: .date)
				.datePickerStyle(.graphical)
				.environment(\.locale, model.locale)
				.labelsHidden()
			Button(L.t("editor.done")) {
				isChoosingDate = false
				model.show(start: chosenDate)
			}
			.fontWeight(.semibold)
			.padding(.bottom, 8)
		}
		.padding(12)
		.frame(minWidth: 320)
		.tint(accent)
		.presentationCompactAdaptation(.popover)
	}

	private var limitedNote: some View {
		HStack(spacing: 8) {
			Text(L.t("editor.dayphotos.limited"))
				.font(.footnote)
				.foregroundStyle(Color(KonuqEditor.theme.secondaryText))
			Spacer(minLength: 4)
			Button(L.t("editor.dayphotos.limited.manage"), action: onManageLimited)
				.font(.footnote.weight(.semibold))
		}
		.padding(.horizontal, 16)
		.padding(.bottom, 10)
	}

	// MARK: Content

	@ViewBuilder
	private var content: some View {
		if model.isLoading {
			ProgressView().padding(.top, 60)
		} else if model.days.isEmpty {
			emptyState
		} else {
			LazyVStack(alignment: .leading, spacing: 12, pinnedViews: []) {
				ForEach(model.days) { day in
					if model.dayCount > 1 {
						Text(model.dayHeader(day.start))
							.font(.subheadline.weight(.semibold))
							.foregroundStyle(Color(KonuqEditor.theme.secondaryText))
							.padding(.horizontal, 16)
					}
					grid(day.assets)
				}
			}
			.padding(.bottom, 16)
		}
	}

	private func grid(_ assets: [PHAsset]) -> some View {
		LazyVGrid(columns: [GridItem(.adaptive(minimum: 96, maximum: 180), spacing: 2)], spacing: 2) {
			ForEach(assets, id: \.localIdentifier) { asset in
				DayPhotoCell(
					asset: asset,
					manager: thumbnails,
					order: model.selection.firstIndex(of: asset.localIdentifier).map { $0 + 1 },
					accent: accent
				)
				.onTapGesture { model.toggle(asset) }
			}
		}
	}

	private var emptyState: some View {
		VStack(spacing: 14) {
			Image(systemName: "photo")
				.font(.system(size: 34, weight: .regular))
				.foregroundStyle(Color(KonuqEditor.theme.secondaryText))
			Text(L.t(model.dayCount > 1 ? "editor.dayphotos.empty_range" : "editor.dayphotos.empty"))
				.font(.headline)
				.foregroundStyle(Color(KonuqEditor.theme.primaryText))
			HStack(spacing: 12) {
				if let earlier = model.earlierDay {
					Button { model.show(start: earlier) } label: {
						Label(model.shortDay(earlier), systemImage: "chevron.left")
					}
					.buttonStyle(.bordered)
				}
				if let later = model.laterDay {
					Button { model.show(start: later) } label: {
						HStack(spacing: 4) {
							Text(model.shortDay(later))
							Image(systemName: "chevron.right")
						}
					}
					.buttonStyle(.bordered)
				}
			}
		}
		.frame(maxWidth: .infinity)
		.padding(.top, 60)
		.padding(.horizontal, 24)
	}
}

private struct DayPhotoCell: View {
	let asset: PHAsset
	let manager: PHCachingImageManager
	let order: Int?
	let accent: Color

	@State private var image: UIImage?
	@Environment(\.displayScale) private var scale

	var body: some View {
		Color(UIColor.secondarySystemBackground)
			.aspectRatio(1, contentMode: .fit)
			.overlay {
				if let image {
					Image(uiImage: image)
						.resizable()
						.scaledToFill()
				}
			}
			.clipped()
			.overlay(alignment: .bottomLeading) {
				if asset.mediaType == .video {
					Text(Self.duration(asset.duration))
						.font(.caption2.weight(.semibold))
						.foregroundStyle(.white)
						.shadow(radius: 2)
						.padding(5)
				}
			}
			.overlay {
				if order != nil {
					Rectangle().fill(Color.black.opacity(0.18))
					Rectangle().strokeBorder(accent, lineWidth: 3)
				}
			}
			.overlay(alignment: .topTrailing) {
				badge.padding(6)
			}
			.contentShape(Rectangle())
			.accessibilityElement()
			.accessibilityLabel(Text(asset.creationDate?.formatted(date: .omitted, time: .shortened) ?? ""))
			.accessibilityAddTraits(order != nil ? [.isButton, .isSelected] : .isButton)
			.task(id: asset.localIdentifier) { load() }
	}

	@ViewBuilder
	private var badge: some View {
		if let order {
			Text("\(order)")
				.font(.caption.weight(.bold))
				.foregroundStyle(.white)
				.frame(width: 24, height: 24)
				.background(Circle().fill(accent))
				.overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
		} else {
			Circle()
				.strokeBorder(.white, lineWidth: 1.5)
				.background(Circle().fill(Color.black.opacity(0.15)))
				.frame(width: 24, height: 24)
				.shadow(color: .black.opacity(0.25), radius: 2)
		}
	}

	private func load() {
		let options = PHImageRequestOptions()
		options.deliveryMode = .opportunistic
		options.isNetworkAccessAllowed = true
		options.resizeMode = .fast
		let side = 200 * scale
		manager.requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: options) { result, _ in
			if let result { image = result }
		}
	}

	private static func duration(_ seconds: TimeInterval) -> String {
		let total = Int(seconds.rounded())
		return String(format: "%d:%02d", total / 60, total % 60)
	}
}
