import AVFoundation
import ImageIO
import Photos
import UIKit

/// One photo, or several to swipe through. However many there are it is one object in the
/// text with one size: resizing, moving and deleting are about the whole carousel.
final class PhotoAttachment: NoteObjectAttachment {
	struct Item: Equatable {
		var reference: String
		var caption = ""
	}

	static let minimumFraction: CGFloat = 0.25
	static let snaps: [CGFloat] = [0.25, 1 / 3, 0.5, 2 / 3, 0.75, 1]

	var items: [Item]
	/// Width as a part of the text's width.
	var fraction: CGFloat

	init(items: [Item], fraction: CGFloat = 1) {
		self.items = items
		self.fraction = fraction
		super.init()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func size(forWidth width: CGFloat) -> CGSize {
		let own = (width * fraction).rounded(.down)
		return CGSize(width: own, height: PhotoMetrics(items, width: own).height)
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

	/// Photos side by side: two when the carousel is wide enough for both to be worth looking at.
	let columns: Int
	let page: CGFloat
	let image: CGSize
	let caption: CGFloat
	let dots: CGFloat

	var height: CGFloat { image.height + caption + dots }
	var step: CGFloat { page + Self.gap }

	init(_ items: [PhotoAttachment.Item], width: CGFloat) {
		columns = items.count > 1 && width >= 560 ? 2 : 1
		let page = ((width - CGFloat(columns - 1) * Self.gap) / CGFloat(columns)).rounded(.down)
		self.page = page
		let size = items.first.flatMap { NotePicture.size(of: $0.reference) } ?? CGSize(width: 3, height: 2)
		let aspect = min(max(size.height / max(size.width, 1), 0.3), items.count > 1 ? 1.25 : 1.6)
		image = CGSize(width: page, height: (page * aspect).rounded())
		caption = items.map { item -> CGFloat in
			guard !item.caption.isEmpty else { return Self.minimumCaption }
			let text = (item.caption as NSString).boundingRect(
				with: CGSize(width: page - Self.captionInset.left - Self.captionInset.right, height: .greatestFiniteMagnitude),
				options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: Self.captionFont], context: nil
			)
			return max((text.height + Self.captionInset.top + Self.captionInset.bottom).rounded(.up), Self.minimumCaption)
		}.max() ?? Self.minimumCaption
		dots = items.count > columns ? 18 : 0
	}

	static var captionFont: UIFont {
		let font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .appDMSans(size: 14))
		return font.fontDescriptor.withSymbolicTraits(.traitItalic).map { UIFont(descriptor: $0, size: font.pointSize) } ?? font
	}
}

/// Reads sizes and pictures of references, each once. A video has the picture of its start.
enum NotePicture {
	private static var sizes: [String: CGSize] = [:]
	private static let cache: NSCache<NSString, UIImage> = {
		let cache = NSCache<NSString, UIImage>()
		cache.countLimit = 80
		return cache
	}()

	private static func asset(_ reference: String) -> PHAsset? {
		MediaReferenceResolver.assetIdentifier(from: reference).flatMap { PHAsset.fetchAssets(withLocalIdentifiers: [$0], options: nil).firstObject }
	}

	static func size(of reference: String) -> CGSize? {
		if let known = sizes[reference] { return known }
		var size: CGSize?
		if let asset = asset(reference) {
			size = CGSize(width: asset.pixelWidth, height: asset.pixelHeight)
		} else if let url = MediaReferenceResolver.localFileURL(from: reference) {
			size = MediaReferenceResolver.isVideo(reference) ? videoSize(url) : imageSize(url)
		}
		guard let size, size.width > 0, size.height > 0 else { return nil }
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

	static func load(_ reference: String, maxPixels: CGFloat = 1600, _ done: @escaping (UIImage?) -> Void) {
		if let cached = cache.object(forKey: reference as NSString) { done(cached); return }
		func finish(_ image: UIImage?) {
			DispatchQueue.main.async {
				if let image { cache.setObject(image, forKey: reference as NSString) }
				done(image)
			}
		}
		if let asset = asset(reference) {
			let options = PHImageRequestOptions()
			options.isNetworkAccessAllowed = true
			options.deliveryMode = .highQualityFormat
			PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: maxPixels, height: maxPixels), contentMode: .aspectFit, options: options) { image, _ in finish(image) }
			return
		}
		guard let url = MediaReferenceResolver.localFileURL(from: reference) else { done(nil); return }
		DispatchQueue.global(qos: .userInitiated).async {
			if MediaReferenceResolver.isVideo(reference) {
				let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
				generator.appliesPreferredTrackTransform = true
				generator.maximumSize = CGSize(width: maxPixels, height: maxPixels)
				finish((try? generator.copyCGImage(at: .zero, actualTime: nil)).map { UIImage(cgImage: $0) })
				return
			}
			let options = [
				kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
				kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels
			] as CFDictionary
			finish(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) }.map { UIImage(cgImage: $0) })
		}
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

	private let pager = UIScrollView()
	private var pages: [PhotoPage] = []
	private let dots = UIPageControl()
	private let addButton = PhotoPage.roundButton("plus", "Add photos", "note.photo.add")
	private let grip = UIView()

	init(_ attachment: PhotoAttachment) {
		self.attachment = attachment
		super.init(frame: .zero)
		pager.showsHorizontalScrollIndicator = false
		pager.decelerationRate = .fast
		pager.clipsToBounds = true
		pager.delegate = self
		dots.hidesForSinglePage = true
		dots.currentPageIndicatorTintColor = KonuqEditor.theme.primaryText
		dots.pageIndicatorTintColor = KonuqEditor.theme.secondaryText.withAlphaComponent(0.35)
		dots.addAction(UIAction { [weak self] _ in self.map { $0.show($0.dots.currentPage, animated: true) } }, for: .valueChanged)
		addButton.addAction(UIAction { [weak self] _ in self?.onAdd?() }, for: .touchUpInside)
		grip.isUserInteractionEnabled = false
		grip.backgroundColor = .white
		grip.layer.cornerRadius = 3
		grip.layer.shadowOpacity = 0.35
		grip.layer.shadowRadius = 2
		grip.layer.shadowOffset = .zero
		[pager, dots, addButton, grip].forEach(addSubview)
		accessibilityIdentifier = "note.photos"
		rebuild()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	private func rebuild() {
		pages.forEach { $0.removeFromSuperview() }
		pages = attachment.items.enumerated().map { index, item in
			let page = PhotoPage(item)
			page.caption.delegate = self
			page.caption.tag = index
			page.caption.history = { [weak self] in self?.history }
			page.caption.inputAccessoryView = accessory
			page.caption.onEscape = { [weak self] in self?.onSelect?() }
			page.removeButton.addAction(UIAction { [weak self] _ in self?.remove(index) }, for: .touchUpInside)
			page.onOpen = { [weak self] in self?.onOpen?(index) }
			pager.addSubview(page)
			return page
		}
		setNeedsLayout()
	}

	override func reload() {
		if pages.map(\.reference) == attachment.items.map(\.reference) {
			for (page, item) in zip(pages, attachment.items) where page.caption.text != item.caption {
				page.caption.text = item.caption
				page.refreshPlaceholder()
			}
		} else {
			rebuild()
		}
		setNeedsLayout()
	}

	override var accessory: UIView? { didSet { pages.forEach { $0.caption.inputAccessoryView = accessory } } }
	override var focusedField: UITextView? { pages.lazy.map(\.caption).first(where: \.isFirstResponder) }

	private var metrics: PhotoMetrics { PhotoMetrics(attachment.items, width: bounds.width) }

	override func layoutSubviews() {
		super.layoutSubviews()
		guard bounds.width > 0 else { return }
		let metrics = metrics
		let shown = index
		pager.frame = CGRect(x: 0, y: 0, width: bounds.width, height: metrics.image.height + metrics.caption)
		pager.contentSize = CGSize(width: CGFloat(pages.count) * metrics.step - PhotoMetrics.gap, height: pager.frame.height)
		let showsControls = metrics.page > 130
		for (index, page) in pages.enumerated() {
			page.frame = CGRect(x: CGFloat(index) * metrics.step, y: 0, width: metrics.page, height: pager.frame.height)
			page.imageHeight = metrics.image.height
			page.removeButton.isHidden = !showsControls
		}
		// Resizing keeps the same photo in view.
		if !pager.isDragging, !pager.isDecelerating, step != metrics.step { show(shown, animated: false) }
		step = metrics.step
		dots.numberOfPages = max(pages.count - metrics.columns + 1, 1)
		dots.currentPage = index
		dots.frame = CGRect(x: 0, y: pager.frame.maxY - 4, width: bounds.width, height: 22)
		dots.isHidden = metrics.dots == 0
		addButton.isHidden = !showsControls
		addButton.frame = CGRect(x: bounds.width - 40, y: 8, width: 32, height: 32)
		grip.frame = CGRect(x: bounds.width - 13, y: metrics.image.height - 38, width: 6, height: 28)
	}

	// MARK: Pages

	private var step: CGFloat = 0
	var index: Int { step > 0 ? min(max(Int((pager.contentOffset.x / step).rounded()), 0), max(pages.count - 1, 0)) : 0 }

	func show(_ index: Int, animated: Bool) {
		let x = min(CGFloat(index) * metrics.step, max(pager.contentSize.width - pager.bounds.width, 0))
		pager.setContentOffset(CGPoint(x: max(x, 0), y: 0), animated: animated)
	}

	func scrollViewDidScroll(_ scrollView: UIScrollView) { dots.currentPage = index }
	func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { focusedField?.resignFirstResponder() }

	func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
		guard step > 0 else { return }
		let position = scrollView.contentOffset.x / step
		let page = velocity.x > 0.3 ? position.rounded(.up) : velocity.x < -0.3 ? position.rounded(.down) : position.rounded()
		targetContentOffset.pointee.x = min(max(page * step, 0), max(scrollView.contentSize.width - scrollView.bounds.width, 0))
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
		let at = min(index + 1, attachment.items.count)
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
		let side = min(44, bounds.width / 3), bottom = metrics.image.height
		return CGRect(x: bounds.width - side, y: bottom - 56, width: side + 8, height: 60).contains(point)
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
		pages[index].refreshPlaceholder()
		if metrics.height != before { onSizeChange?() }
		onEdit?()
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
		NotePicture.load(item.reference) { [weak self] in self?.image.image = $0 }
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
