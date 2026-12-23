import AVFoundation
import ImageIO
import Photos
import UIKit

/// One photo, or several to swipe through. However many there are it is one object in the
/// text with one size: resizing, moving and deleting are about the whole carousel. Smaller,
/// a carousel keeps the text's whole width and the next photos fill what the first one leaves.
final class PhotoAttachment: NoteObjectAttachment {
	struct Item: Equatable {
		var reference: String
		var caption = ""
	}

	static let minimumFraction: CGFloat = 0.25
	static let snaps: [CGFloat] = [0.25, 1 / 3, 0.5, 2 / 3, 0.75, 1]

	var items: [Item] { didSet { known = nil } }
	/// Width of what is seen first, as a part of the text's width.
	var fraction: CGFloat { didSet { known = nil } }
	/// The sizes last worked out. They are asked for many times in every frame of a swipe.
	private var known: (metrics: PhotoMetrics, width: CGFloat, font: UIFont, until: CFTimeInterval)?

	init(items: [Item], fraction: CGFloat = 1) {
		self.items = items
		self.fraction = fraction
		super.init()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func size(forWidth width: CGFloat) -> CGSize {
		let own = (items.count > 1 ? width : width * fraction).rounded(.down)
		return CGSize(width: own, height: metrics(width: own).height)
	}

	/// For the width of the object itself.
	func metrics(width: CGFloat) -> PhotoMetrics {
		let now = CACurrentMediaTime(), font = PhotoMetrics.captionFont
		if let known, known.width == width, known.font === font, known.until > now { return known.metrics }
		let metrics = PhotoMetrics(items, width: width, fraction: items.count > 1 ? fraction : 1)
		// A photo that is not here yet may still come, with a shape of its own.
		known = (metrics, width, font, metrics.isSizeKnown ? .infinity : now + 2)
		return metrics
	}

	override func makeView() -> NoteObjectView { PhotoView(self) }

	override var snapshot: Any {
		get { (items, fraction) }
		set { if let (items, fraction) = newValue as? ([Item], CGFloat) { self.items = items; self.fraction = fraction } }
	}

	var markdown: String {
		items.enumerated().map { index, item in
			let size = index == 0 && fraction < 1 ? " \"\(Int((fraction * 100).rounded()))%\"" : ""
			var caption = ""
			for ch in item.caption { if "\\[]".contains(ch) { caption.append("\\") }; caption.append(ch == "\n" ? " " : ch) }
			return "![\(caption)](\(item.reference)\(size))"
		}.joined(separator: " ")
	}
}

/// Sizes worked out without a view, so a carousel off screen takes its real height.
struct PhotoMetrics {
	static let gap: CGFloat = 8
	static let minimumCaption: CGFloat = 32
	static let captionInset = UIEdgeInsets(top: 7, left: 6, bottom: 5, right: 6)

	/// Photos side by side in a carousel of full size: two when both are worth looking at.
	let columns: Int
	/// Those photos together: what the corner resizes. The rest of the width shows the next ones.
	let group: CGFloat
	let page: CGFloat
	/// How far the photos can be scrolled.
	let scroll: CGFloat
	let image: CGSize
	let caption: CGFloat
	let dots: CGFloat
	let isSizeKnown: Bool

	var height: CGFloat { image.height + caption + dots }
	var step: CGFloat { page + Self.gap }

	init(_ items: [PhotoAttachment.Item], width: CGFloat, fraction: CGFloat = 1) {
		columns = items.count > 1 && width >= 560 ? 2 : 1
		// With the gaps counted in, half the width is two photos exactly and a third is three.
		let group = (fraction * (width + Self.gap) - Self.gap).rounded(.down)
		let page = ((group - CGFloat(columns - 1) * Self.gap) / CGFloat(columns)).rounded(.down)
		self.group = group
		self.page = page
		let content = CGFloat(items.count) * (page + Self.gap) - Self.gap
		// A point or two is rounding.
		scroll = content > width + 2 ? content - width : 0
		let known = items.first.flatMap { NotePicture.size(of: $0.reference) }
		isSizeKnown = known != nil
		let size = known ?? CGSize(width: 3, height: 2)
		let font = Self.captionFont
		let aspect = min(max(size.height / max(size.width, 1), 0.3), items.count > 1 ? 1.25 : 1.6)
		image = CGSize(width: page, height: (page * aspect).rounded())
		caption = items.map { item -> CGFloat in
			guard !item.caption.isEmpty else { return Self.minimumCaption }
			let text = (item.caption as NSString).boundingRect(
				with: CGSize(width: page - Self.captionInset.left - Self.captionInset.right, height: .greatestFiniteMagnitude),
				options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil
			)
			return max((text.height + Self.captionInset.top + Self.captionInset.bottom).rounded(.up), Self.minimumCaption)
		}.max() ?? Self.minimumCaption
		dots = scroll > 0 ? 18 : 0
	}

	/// Where the photos come to rest: each at the left edge, and the last at the right one.
	/// A rest very close to the end would be a swipe that does nothing, so the end replaces it.
	var stops: [CGFloat] {
		var stops = (0...max(Int(scroll / step), 0)).map { CGFloat($0) * step }
		if scroll > 0, stops.count > 1, scroll - stops[stops.count - 1] < step * 0.25 { stops.removeLast() }
		return scroll > 0 ? stops + [scroll] : [0]
	}

	private static var fonts: [UIContentSizeCategory: UIFont] = [:]
	static var captionFont: UIFont {
		let category = UIApplication.shared.preferredContentSizeCategory
		if let known = fonts[category] { return known }
		let scaled = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .appDMSans(size: 14))
		let font = scaled.fontDescriptor.withSymbolicTraits(.traitItalic).map { UIFont(descriptor: $0, size: scaled.pointSize) } ?? scaled
		fonts[category] = font
		return font
	}
}

/// Reads sizes and pictures of references. A video has the picture of its start.
enum NotePicture {
	private static var sizes: [String: CGSize] = [:]
	private static let cache: NSCache<NSString, UIImage> = {
		let cache = NSCache<NSString, UIImage>()
		// In bytes: about twenty photos as wide as a phone.
		cache.totalCostLimit = 160 << 20
		return cache
	}()
	/// A few at a time: ten large photos decoded together leave nothing for the scrolling.
	private static let queue: OperationQueue = {
		let queue = OperationQueue()
		queue.maxConcurrentOperationCount = 3
		queue.qualityOfService = .userInitiated
		return queue
	}()

	private static func asset(_ reference: String) -> PHAsset? {
		MediaReferenceResolver.assetIdentifier(from: reference).flatMap { PHAsset.fetchAssets(withLocalIdentifiers: [$0], options: nil).firstObject }
	}

	/// When a photo that is not here was last looked for. Looking asks the photo library,
	/// which is slow, and a note can hold dozens of photos still on their way.
	private static var missing: [String: CFTimeInterval] = [:]

	static func size(of reference: String) -> CGSize? {
		if let known = sizes[reference] { return known }
		let now = CACurrentMediaTime()
		if let looked = missing[reference], now - looked < 5 { return nil }
		var size: CGSize?
		if let asset = asset(reference) {
			size = CGSize(width: asset.pixelWidth, height: asset.pixelHeight)
		} else if let url = MediaReferenceResolver.localFileURL(from: reference) {
			size = MediaReferenceResolver.isVideo(reference) ? videoSize(url) : imageSize(url)
		}
		guard let size, size.width > 0, size.height > 0 else { missing[reference] = now; return nil }
		missing[reference] = nil
		sizes[reference] = size
		return size
	}

	private static func imageSize(_ url: URL) -> CGSize? {
		guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
			  let values = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
			  let width = values[kCGImagePropertyPixelWidth] as? CGFloat, let height = values[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
		let turned = (values[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
		return turned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
	}

	private static func videoSize(_ url: URL) -> CGSize? {
		guard let track = AVURLAsset(url: url).tracks(withMediaType: .video).first else { return nil }
		let size = track.naturalSize.applying(track.preferredTransform)
		return CGSize(width: abs(size.width), height: abs(size.height))
	}

	/// A picture on its way. Cancelled, it never arrives.
	final class Request {
		fileprivate var operation: Operation?
		fileprivate var library: PHImageRequestID?
		fileprivate(set) var isCancelled = false

		func cancel() {
			isCancelled = true
			operation?.cancel()
			if let library { PHImageManager.default().cancelImageRequest(library) }
		}
	}

	/// `done` runs on the main thread, right away for a picture that is at hand.
	@discardableResult
	static func load(_ reference: String, maxPixels: CGFloat = 1600, _ done: @escaping (UIImage?) -> Void) -> Request? {
		let key = "\(Int(maxPixels)) \(reference)" as NSString
		if let cached = cache.object(forKey: key) { done(cached); return nil }
		let request = Request()
		func finish(_ image: UIImage?) {
			DispatchQueue.main.async {
				if let image { cache.setObject(image, forKey: key, cost: image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0) }
				if !request.isCancelled { done(image) }
			}
		}
		let operation = BlockOperation()
		operation.addExecutionBlock { [unowned operation] in
			guard !operation.isCancelled else { return }
			if let asset = asset(reference) {
				let options = PHImageRequestOptions()
				options.isNetworkAccessAllowed = true
				options.deliveryMode = .highQualityFormat
				let id = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: maxPixels, height: maxPixels), contentMode: .aspectFit, options: options) { image, _ in finish(image) }
				DispatchQueue.main.async { request.library = id; if request.isCancelled { request.cancel() } }
				return
			}
			guard let url = MediaReferenceResolver.localFileURL(from: reference) else { finish(nil); return }
			if MediaReferenceResolver.isVideo(reference) {
				let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
				generator.appliesPreferredTrackTransform = true
				generator.maximumSize = CGSize(width: maxPixels, height: maxPixels)
				finish((try? generator.copyCGImage(at: .zero, actualTime: nil)).map { UIImage(cgImage: $0) })
			} else {
				finish(thumbnail(url, maxPixels: maxPixels).map { UIImage(cgImage: $0) })
			}
		}
		request.operation = operation
		queue.addOperation(operation)
		return request
	}

	/// Reads a picture at the size it is needed, without opening all of it first. Any thread.
	static func thumbnail(_ source: CGImageSource, maxPixels: CGFloat) -> CGImage? {
		CGImageSourceCreateThumbnailAtIndex(source, 0, [
			kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
			kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels
		] as CFDictionary)
	}

	static func thumbnail(_ url: URL, maxPixels: CGFloat) -> CGImage? {
		CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { thumbnail($0, maxPixels: maxPixels) }
	}

	static func player(_ reference: String, _ done: @escaping (AVPlayer?) -> Void) {
		if let asset = asset(reference) {
			let options = PHVideoRequestOptions()
			options.isNetworkAccessAllowed = true
			options.deliveryMode = .highQualityFormat
			PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in
				DispatchQueue.main.async { done(item.map { AVPlayer(playerItem: $0) }) }
			}
			return
		}
		done(MediaReferenceResolver.localFileURL(from: reference).map { AVPlayer(url: $0) })
	}
}

// MARK: - View

final class PhotoView: NoteObjectView, UIScrollViewDelegate, UITextViewDelegate {
	let attachment: PhotoAttachment
	var onAdd: (() -> Void)?
	var onOpen: ((Int) -> Void)?
	/// The last photo was removed: the block goes with it.
	var onEmpty: (() -> Void)?

	/// The photo that was held, while the menu for it is put together.
	var pressed: Int?
	/// The menu of a right click on a photo.
	var onContextMenu: ((Int) -> UIMenu?)?

	private let pager = PhotoPager()
	/// Made when they come near: a page is a text field and a few views, and a note can hold
	/// a hundred photos.
	private var pages: [PhotoPage?] = []
	private var references: [String] = []
	private let dots = UIPageControl()
	private let addButton = PhotoPage.roundButton("plus", "Add photos", "note.photo.add")
	private let grip = UIView()

	init(_ attachment: PhotoAttachment) {
		self.attachment = attachment
		super.init(frame: .zero)
		pager.showsHorizontalScrollIndicator = false
		pager.decelerationRate = .fast
		pager.clipsToBounds = true
		pager.contentInsetAdjustmentBehavior = .never
		pager.delegate = self
		dots.hidesForSinglePage = true
		dots.currentPageIndicatorTintColor = KonuqEditor.theme.primaryText
		dots.pageIndicatorTintColor = KonuqEditor.theme.secondaryText.withAlphaComponent(0.35)
		dots.addAction(UIAction { [weak self] _ in
			guard let self, metrics.stops.indices.contains(dots.currentPage) else { return }
			scroll(to: metrics.stops[dots.currentPage], animated: true)
		}, for: .valueChanged)
		addButton.addAction(UIAction { [weak self] _ in self?.onAdd?() }, for: .touchUpInside)
		grip.isUserInteractionEnabled = false
		grip.backgroundColor = .white
		grip.layer.cornerRadius = 3
		grip.layer.shadowOpacity = 0.35
		grip.layer.shadowRadius = 2
		grip.layer.shadowOffset = .zero
		[pager, dots, addButton, grip].forEach(addSubview)
		accessibilityIdentifier = "note.photos"
		// Under a finger, holding a photo already lifts it to move it in the note.
		if isMacRuntimeHost() { addInteraction(UIContextMenuInteraction(delegate: self)) }
		rebuild()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	private func rebuild() {
		pages.forEach { $0?.removeFromSuperview() }
		references = attachment.items.map(\.reference)
		pages = Array(repeating: nil, count: references.count)
		setNeedsLayout()
	}

	private func makePage(_ index: Int) -> PhotoPage {
		let page = PhotoPage(attachment.items[index])
		page.caption.delegate = self
		page.caption.tag = index
		page.caption.history = { [weak self] in self?.history }
		page.caption.inputAccessoryView = accessory
		page.caption.onEscape = { [weak self] in self?.onSelect?() }
		page.removeButton.addAction(UIAction { [weak self] _ in self?.remove(index) }, for: .touchUpInside)
		page.onOpen = { [weak self] in self?.onOpen?(index) }
		// In the order of the photos, which is the order VoiceOver reads them in.
		if let next = pages[index...].lazy.compactMap({ $0 }).first { pager.insertSubview(page, belowSubview: next) } else { pager.addSubview(page) }
		pages[index] = page
		return page
	}

	/// Makes and places the pages in view and the ones beside them, and lets go of the
	/// pictures of the others.
	private func fillPages(_ metrics: PhotoMetrics) {
		guard metrics.step > 0, !pages.isEmpty, pager.frame.width > 0 else { return }
		let first = Int((pager.contentOffset.x / metrics.step).rounded(.down)) - 1
		let last = Int(((pager.contentOffset.x + pager.frame.width) / metrics.step).rounded(.down)) + 1
		let near = isHidden ? 0..<0 : min(max(first, 0), pages.count)..<min(max(last + 1, 0), pages.count)
		let pixels = max(metrics.image.width, metrics.image.height) * traitCollection.displayScale
		for index in pages.indices {
			guard near.contains(index) || pages[index] != nil else { continue }
			let page = pages[index] ?? makePage(index)
			let frame = CGRect(x: CGFloat(index) * metrics.step, y: 0, width: metrics.page, height: pager.frame.height)
			if page.frame != frame { page.frame = frame }
			if page.imageHeight != metrics.image.height { page.imageHeight = metrics.image.height }
			page.showPicture(near.contains(index) ? pixels : nil)
			if abs(index - first) > 20, !near.contains(index), !page.caption.isFirstResponder {
				page.removeFromSuperview()
				pages[index] = nil
			}
		}
	}

	override var isHidden: Bool { didSet { if isHidden != oldValue { fillPages(metrics) } } }

	override func reload() {
		if references == attachment.items.map(\.reference) {
			for (page, item) in zip(pages, attachment.items) {
				guard let page, page.caption.text != item.caption else { continue }
				page.caption.text = item.caption
				page.refreshPlaceholder()
			}
		} else {
			rebuild()
		}
		setNeedsLayout()
	}

	override var accessory: UIView? { didSet { pages.forEach { $0?.caption.inputAccessoryView = accessory } } }
	override var focusedField: UITextView? { pages.lazy.compactMap { $0?.caption }.first(where: \.isFirstResponder) }

	private var metrics: PhotoMetrics { attachment.metrics(width: bounds.width) }

	/// The page's margin on the right. A smaller carousel goes on into it, to the screen's edge.
	var margin: CGFloat = 0 { didSet { if margin != oldValue { setNeedsLayout() } } }
	private var overflow: CGFloat { isSmaller ? min(margin, (1 - attachment.fraction) * bounds.width) : 0 }
	private var isSmaller: Bool { attachment.items.count > 1 && attachment.fraction < 1 }

	override func layoutSubviews() {
		super.layoutSubviews()
		guard bounds.width > 0 else { return }
		let metrics = metrics
		let shown = front
		pager.frame = CGRect(x: 0, y: 0, width: bounds.width + overflow, height: metrics.image.height + metrics.caption)
		pager.contentInset.right = overflow
		pager.contentSize = CGSize(width: CGFloat(pages.count) * metrics.step - PhotoMetrics.gap, height: pager.frame.height)
		if let held {
			// The photo under the finger stays where it is, even past the end of the carousel.
			pager.contentOffset.x = CGFloat(held.index) * metrics.step - held.x
			step = metrics.step
		} else if step != metrics.step || (!isMoving && pager.contentOffset.x > metrics.scroll) {
			// Another size keeps the same photo in view.
			step = metrics.step
			if !pager.isDragging, !pager.isDecelerating { show(shown, animated: false) }
		}
		fillPages(metrics)
		dots.numberOfPages = metrics.stops.count
		dots.currentPage = stop
		dots.frame = CGRect(x: 0, y: pager.frame.maxY - 4, width: bounds.width, height: 22)
		dots.isHidden = metrics.dots == 0
		placeControls()
	}

	override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.contains(point) || pager.frame.contains(point) }

	// MARK: Pages

	private var step: CGFloat = 0
	private var isMoving = false

	/// The first photo that can be seen whole: the one the buttons and the corner are on.
	var front: Int { step > 0 ? min(max(Int(((pager.contentOffset.x - step * 0.1) / step).rounded(.up)), 0), max(pages.count - 1, 0)) : 0 }
	private var stop: Int {
		let stops = metrics.stops, x = pager.contentOffset.x
		return stops.indices.min { abs(stops[$0] - x) < abs(stops[$1] - x) } ?? 0
	}

	/// What the corner resizes, where it is now.
	private var group: CGRect { group(metrics) }
	private func group(_ metrics: PhotoMetrics) -> CGRect {
		return CGRect(x: isSmaller ? CGFloat(front) * metrics.step - pager.contentOffset.x : 0, y: 0, width: min(metrics.group, bounds.width), height: metrics.image.height)
	}

	/// The photos move under the buttons of a full carousel. In a smaller one the buttons
	/// belong to one photo, so they wait until the photos have stopped.
	private func placeControls() {
		let metrics = metrics, group = group(metrics)
		let showsControls = metrics.page > 130
		addButton.isHidden = !showsControls
		// Not on a photo cut off at the left edge, where half of the button would be left.
		for case let page? in pages { page.removeButton.isHidden = !showsControls || (isSmaller && page.frame.minX < pager.contentOffset.x - 8) }
		addButton.frame = CGRect(x: group.maxX - 40, y: 8, width: 32, height: 32)
		grip.frame = CGRect(x: group.maxX - 13, y: group.maxY - 38, width: 6, height: 28)
		let alpha: CGFloat = isMoving && isSmaller ? 0 : 1
		guard addButton.alpha != alpha else { return }
		UIView.animate(withDuration: 0.15, delay: 0, options: .allowUserInteraction) { self.addButton.alpha = alpha; self.grip.alpha = alpha }
	}

	func show(_ index: Int, animated: Bool) { scroll(to: min(CGFloat(index) * metrics.step, metrics.scroll), animated: animated) }

	private func scroll(to x: CGFloat, animated: Bool) {
		isMoving = animated && abs(pager.contentOffset.x - x) > 0.5
		pager.setContentOffset(CGPoint(x: x, y: 0), animated: isMoving)
		placeControls()
	}

	func photo(at point: CGPoint) -> Int? { pages.firstIndex { $0.map { $0.convert($0.bounds, to: self).contains(point) } ?? false } }

	/// The photo whose picture is at a point, not its caption, its buttons or its corner.
	private func picture(at point: CGPoint) -> Int? {
		guard !isGrip(point), !(hitTest(point, with: nil) is UIControl) else { return nil }
		return pages.firstIndex { $0.map { $0.image.convert($0.image.bounds, to: self).contains(point) } ?? false }
	}

	func scrollViewDidScroll(_ scrollView: UIScrollView) {
		let stop = stop
		if dots.currentPage != stop { dots.currentPage = stop }
		fillPages(metrics)
		placeControls()
	}

	func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
		isMoving = true
		focusedField?.resignFirstResponder()
	}

	func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { if !decelerate { stopped() } }
	func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { stopped() }
	func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { stopped() }

	private func stopped() {
		isMoving = false
		placeControls()
	}

	func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
		let stops = metrics.stops, x = scrollView.contentOffset.x
		let next = velocity.x > 0.3 ? stops.first { $0 > x } ?? stops.last : velocity.x < -0.3 ? stops.last { $0 < x } ?? stops.first : stops[stop]
		targetContentOffset.pointee.x = next ?? 0
	}

	// MARK: Resizing

	private var held: (index: Int, x: CGFloat)?

	/// How much of the width one point of the finger is, so the corner stays under it.
	func beginResizing() -> CGFloat {
		let index = front
		held = (index, CGFloat(index) * metrics.step - pager.contentOffset.x)
		return 1 / (bounds.width + PhotoMetrics.gap)
	}

	func endResizing() {
		guard let held else { return }
		self.held = nil
		show(held.index, animated: true)
	}

	// MARK: Changing the carousel

	private func change(show index: Int, _ body: (inout [PhotoAttachment.Item]) -> Void) {
		onWillEdit?(nil)
		body(&attachment.items)
		rebuild()
		onSizeChange?()
		onEdit?()
		layoutIfNeeded()
		show(index, animated: true)
	}

	func add(_ references: [String]) {
		guard !references.isEmpty else { return }
		let at = min(front + 1, attachment.items.count)
		change(show: at) { $0.insert(contentsOf: references.map { .init(reference: $0) }, at: at) }
	}

	func remove(_ index: Int) {
		guard attachment.items.indices.contains(index) else { return }
		if attachment.items.count == 1 { onEmpty?(); return }
		change(show: min(index, attachment.items.count - 2)) { $0.remove(at: index) }
	}

	func move(_ index: Int, by offset: Int) {
		guard attachment.items.indices.contains(index), attachment.items.indices.contains(index + offset) else { return }
		change(show: index + offset) { $0.swapAt(index, index + offset) }
	}

	/// The part of the carousel that resizes it: its bottom right corner.
	func isGrip(_ point: CGPoint) -> Bool {
		let group = group, side = min(44, group.width / 3)
		return CGRect(x: group.maxX - side, y: group.maxY - 56, width: side + 8, height: 60).contains(point)
	}

	// MARK: Captions

	func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
		guard text.contains("\n") else { return true }
		onLeave?(1)
		return false
	}

	func textViewDidChange(_ textView: UITextView) {
		let index = textView.tag
		guard attachment.items.indices.contains(index), attachment.items[index].caption != textView.text else { return }
		onWillEdit?("caption \(index)")
		let before = metrics.height
		attachment.items[index].caption = textView.text
		pages[index]?.refreshPlaceholder()
		if metrics.height != before { onSizeChange?() }
		onEdit?()
	}
}

/// With the mouse: a right click for the menu.
extension PhotoView: UIContextMenuInteractionDelegate {
	func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
		guard let index = picture(at: location), let menu = onContextMenu?(index) else { return nil }
		return UIContextMenuConfiguration(identifier: index as NSNumber, previewProvider: nil) { _ in menu }
	}

	func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: NSCopying) -> UITargetedPreview? {
		(identifier as? Int).flatMap { pages.indices.contains($0) ? pages[$0]?.image : nil }.map { UITargetedPreview(view: $0) }
	}
}

/// A photo and the caption under it.
private final class PhotoPage: UIView {
	let reference: String
	let image = UIImageView()
	let caption = NoteCaptionView()
	let removeButton = roundButton("xmark", "Remove photo", "note.photo.remove")
	private let placeholder = UILabel()
	private let play = UIImageView()
	var onOpen: (() -> Void)?
	var imageHeight: CGFloat = 0 { didSet { setNeedsLayout() } }

	init(_ item: PhotoAttachment.Item) {
		reference = item.reference
		super.init(frame: .zero)
		let theme = KonuqEditor.theme
		image.backgroundColor = theme.secondaryText.withAlphaComponent(0.15)
		image.contentMode = .scaleAspectFill
		image.clipsToBounds = true
		image.layer.cornerRadius = 12
		image.layer.cornerCurve = .continuous
		image.isUserInteractionEnabled = true
		image.isAccessibilityElement = true
		image.accessibilityIdentifier = "note.photo"
		image.accessibilityLabel = item.caption
		image.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(open)))
		caption.text = item.caption
		caption.font = PhotoMetrics.captionFont
		caption.textColor = theme.secondaryText
		caption.tintColor = theme.accent
		placeholder.text = L.t("Add a caption")
		placeholder.font = PhotoMetrics.captionFont
		placeholder.textColor = theme.secondaryText.withAlphaComponent(0.45)
		placeholder.textAlignment = .center
		[image, placeholder, caption, removeButton].forEach(addSubview)
		if MediaReferenceResolver.isVideo(item.reference) {
			play.image = UIImage(systemName: "play.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 44, weight: .regular))
			play.tintColor = .white
			play.contentMode = .center
			play.layer.shadowOpacity = 0.35
			play.layer.shadowRadius = 4
			play.layer.shadowOffset = .zero
			addSubview(play)
		}
		refreshPlaceholder()
	}

	private var pixels: CGFloat?
	private var request: NotePicture.Request?

	/// The picture for a photo this large, or none for a photo out of sight.
	func showPicture(_ wanted: CGFloat?) {
		// Few sizes, so a photo being resized is not read again at every step.
		let wanted = wanted.map { $0 <= 600 ? 600 : $0 <= 1100 ? 1100 : 1600 as CGFloat }
		guard wanted != pixels else { return }
		// A photo made smaller keeps the picture it has.
		if let wanted, let pixels, wanted < pixels { return }
		pixels = wanted
		request?.cancel()
		request = nil
		guard let wanted else { image.image = nil; return }
		request = NotePicture.load(reference, maxPixels: wanted) { [weak self] in self?.image.image = $0 }
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	func refreshPlaceholder() { placeholder.isHidden = !caption.text.isEmpty }

	@objc private func open() { onOpen?() }

	override func layoutSubviews() {
		super.layoutSubviews()
		image.frame = CGRect(x: 0, y: 0, width: bounds.width, height: imageHeight)
		play.frame = image.frame
		caption.frame = CGRect(x: 0, y: imageHeight, width: bounds.width, height: max(bounds.height - imageHeight, 0))
		placeholder.frame = CGRect(x: 0, y: imageHeight, width: bounds.width, height: PhotoMetrics.minimumCaption)
		removeButton.frame = CGRect(x: 8, y: 8, width: 32, height: 32)
	}

	static func roundButton(_ image: String, _ label: String, _ identifier: String) -> UIButton {
		let button = UIButton(type: .system)
		button.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.78)
		button.layer.cornerRadius = 16
		button.setImage(UIImage(systemName: image, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)), for: .normal)
		button.tintColor = .label
		button.accessibilityLabel = L.t(label)
		button.accessibilityIdentifier = identifier
		return button
	}
}

final class NoteCaptionView: UITextView {
	var history: (() -> UndoManager?)?
	var onEscape: (() -> Void)?
	override var undoManager: UndoManager? { history?() ?? super.undoManager }

	init() {
		super.init(frame: .zero, textContainer: nil)
		isScrollEnabled = false
		backgroundColor = .clear
		textAlignment = .center
		textContainerInset = PhotoMetrics.captionInset
		textContainer.lineFragmentPadding = 0
		returnKeyType = .done
		accessibilityIdentifier = "note.photo.caption"
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override var keyCommands: [UIKeyCommand]? { [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape))] }
	@objc private func escape() { onEscape?() }
}

/// The strip of a carousel. It takes a swipe only when the swipe goes sideways: one that goes
/// up or down, even at a slant, scrolls the note, so a finger may start a scroll on a photo.
private final class PhotoPager: UIScrollView {
	override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
		if recognizer === panGestureRecognizer {
			var move = panGestureRecognizer.translation(in: self)
			if move == .zero { move = panGestureRecognizer.velocity(in: self) }
			if abs(move.x) < abs(move.y) * 1.5 { return false }
		}
		return super.gestureRecognizerShouldBegin(recognizer)
	}
}
