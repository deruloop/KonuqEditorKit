import UIKit

/// The bar over the on-screen keyboard. While a tag is typed, the tags that match take the
/// place of its buttons. In a table cell only the line break is left, in a caption none.
///
/// The keyboard is as wide as the screen, the note may not be: the bar floats over the note
/// alone, and what stands beside the note stays clear and can be touched.
///
/// The line break needs a button of its own: an app is never told that Shift is down on the
/// on-screen keyboard, so there ⇧Return arrives as a plain Return.
final class NoteKeyboardBar: UIInputView {
	private struct Item {
		let id: String
		let image: String
		let label: String
		var isOn: (NoteTextView) -> Bool = { _ in false }
		var isShown: (NoteTextView) -> Bool = { _ in true }
		let run: (NoteTextView) -> Void
	}

	private static let items: [Item] = [
		Item(id: "tag", image: "number", label: "Tag") { $0.startTag() },
		Item(id: "add", image: "plus", label: "Add block") { $0.openInsertMenu() },
		Item(id: "style", image: "textformat", label: "Turn into", isShown: { !$0.isOnObject }) { $0.openTurnIntoMenu() },
		Item(id: "bold", image: "bold", label: "Bold", isOn: { $0.isActive(.noteBold) }) { $0.toggle(.noteBold) },
		Item(id: "italic", image: "italic", label: "Italic", isOn: { $0.isActive(.noteItalic) }) { $0.toggle(.noteItalic) },
		Item(id: "checkbox", image: "checkmark.square", label: "Checkbox", isOn: { if case .checkbox = $0.paragraph(at: $0.selectedRange.location).kind { true } else { false } }) { $0.toggleCheckbox() },
		Item(id: "bullet", image: "list.bullet", label: "Bulleted list", isOn: { $0.paragraph(at: $0.selectedRange.location).kind == .bullet }) { $0.setKind(.bullet) },
		Item(id: "outdent", image: "decrease.indent", label: "Move left", isShown: { $0.paragraph(at: $0.selectedRange.location).isList }) { $0.indent(by: -1) },
		Item(id: "indent", image: "increase.indent", label: "Move right", isShown: { $0.paragraph(at: $0.selectedRange.location).isList }) { $0.indent(by: 1) },
		Item(id: "break", image: "return", label: "Line break", isShown: { $0.canBreakLine }) { $0.breakLineAtCaret() },
		Item(id: "photos", image: "photo.on.rectangle", label: "Photos") { $0.addPhotos() },
		Item(id: "place", image: "mappin.and.ellipse", label: "Place") { $0.addPlace() },
		Item(id: "link", image: "link", label: "Link") { $0.askForLink() },
		Item(id: "note", image: "drop", label: "Link to note", isShown: { $0.onLinkToNote != nil }) { $0.onLinkToNote?() }
	]

	private static let height: CGFloat = 56
	private weak var note: NoteTextView?
	private let surface = UIView()
	private let buttons = UIStackView()
	private let buttonScroll = UIScrollView()
	private let tags = UIStackView()
	private let tagScroll = UIScrollView()
	private let close = UIButton(type: .system)
	private var shownTags: [String] = []
	private var wasInObject = false

	init(_ note: NoteTextView) {
		self.note = note
		super.init(frame: CGRect(x: 0, y: 0, width: 0, height: Self.height), inputViewStyle: .default)
		autoresizingMask = .flexibleWidth
		accessibilityIdentifier = "note.bar"
		surface.backgroundColor = KonuqEditor.theme.background
		surface.layer.borderWidth = 1
		surface.layer.shadowColor = UIColor.black.cgColor
		surface.layer.shadowOpacity = 0.1
		surface.layer.shadowRadius = 8
		surface.layer.shadowOffset = CGSize(width: 0, height: 2)
		addSubview(surface)
		for (scroll, stack) in [(buttonScroll, buttons), (tagScroll, tags)] {
			scroll.showsHorizontalScrollIndicator = false
			scroll.alwaysBounceHorizontal = true
			scroll.contentInset = UIEdgeInsets(top: 0, left: 4, bottom: 0, right: 8)
			stack.alignment = .center
			scroll.addSubview(stack)
			surface.addSubview(scroll)
		}
		tags.spacing = 8
		tagScroll.isHidden = true
		tagScroll.accessibilityIdentifier = "note.tagSuggestions"
		for item in Self.items {
			let button = Self.button(item.image, L.t(item.label), "note.bar.\(item.id)")
			button.addAction(UIAction { [weak self] _ in self?.note.map(item.run) }, for: .touchUpInside)
			buttons.addArrangedSubview(button)
		}
		Self.style(close, "keyboard.chevron.compact.down", L.t("Hide keyboard"), "note.bar.close")
		close.addAction(UIAction { [weak self] _ in self?.note?.closeKeyboard() }, for: .touchUpInside)
		surface.addSubview(close)
		refresh()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	private static func button(_ image: String, _ label: String, _ id: String) -> UIButton {
		let button = UIButton(type: .system)
		style(button, image, label, id)
		button.widthAnchor.constraint(equalToConstant: 44).isActive = true
		button.heightAnchor.constraint(equalToConstant: 40).isActive = true
		return button
	}

	private static func style(_ button: UIButton, _ image: String, _ label: String, _ id: String) {
		button.setImage(UIImage(systemName: image, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)), for: .normal)
		button.tintColor = KonuqEditor.theme.primaryText
		button.layer.cornerRadius = 10
		button.accessibilityLabel = label
		button.accessibilityIdentifier = id
	}

	override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: Self.height) }

	override func layoutSubviews() {
		super.layoutSubviews()
		var area = bounds.inset(by: UIEdgeInsets(top: 0, left: safeAreaInsets.left, bottom: 0, right: safeAreaInsets.right))
		if let span = noteSpan {
			let left = max(area.minX, span.lowerBound), right = min(area.maxX, span.upperBound)
			if right - left > 200 { area.origin.x = left; area.size.width = right - left }
		}
		surface.frame = CGRect(x: area.minX + 8, y: 2, width: area.width - 16, height: 48)
		surface.layer.cornerRadius = 24
		surface.layer.shadowPath = UIBezierPath(roundedRect: surface.bounds, cornerRadius: 24).cgPath
		close.frame = CGRect(x: surface.bounds.maxX - 56, y: 0, width: 50, height: 48)
		for (scroll, stack) in [(buttonScroll, buttons), (tagScroll, tags)] {
			scroll.frame = CGRect(x: 8, y: 0, width: close.frame.minX - 16, height: 48)
			let width = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
			stack.frame = CGRect(x: 0, y: 0, width: width, height: 48)
			scroll.contentSize = stack.bounds.size
		}
	}

	/// Where the note is across the screen, in the bar's own measure.
	private var noteSpan: ClosedRange<CGFloat>? {
		guard let note, let from = note.window, let to = window else { return nil }
		let frame = convert(to.convert(from.convert(note.convert(note.bounds, to: nil), to: from.screen.coordinateSpace), from: to.screen.coordinateSpace), from: nil)
		return frame.minX...max(frame.minX, frame.maxX)
	}

	/// Beside the bar the touch is for what is under it.
	override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { surface.frame.contains(point) }

	func refresh() {
		guard let note else { return }
		surface.layer.borderColor = KonuqEditor.theme.primaryText.resolvedColor(with: traitCollection).withAlphaComponent(0.1).cgColor
		let isInObject = note.focusedObject != nil
		if isInObject != wasInObject {
			// Another set of buttons starts from its beginning.
			wasInObject = isInObject
			buttonScroll.contentOffset = CGPoint(x: -buttonScroll.contentInset.left, y: 0)
		}
		for (button, item) in zip(buttons.arrangedSubviews, Self.items) {
			let isShown = item.isShown(note) && (!isInObject || item.id == "break"), isOn = isShown && item.isOn(note)
			if button.isHidden == isShown { button.isHidden = !isShown; setNeedsLayout() }
			button.backgroundColor = isOn ? KonuqEditor.theme.accent.withAlphaComponent(0.2) : .clear
			button.tintColor = isOn ? KonuqEditor.theme.accent : KonuqEditor.theme.primaryText
			if isOn { button.accessibilityTraits.insert(.selected) } else { button.accessibilityTraits.remove(.selected) }
		}
		buttonScroll.isHidden = !isInObject && !shownTags.isEmpty
		tagScroll.isHidden = isInObject || shownTags.isEmpty
	}

	/// No tags brings the buttons back.
	func show(_ list: [String]) {
		guard list != shownTags else { return }
		shownTags = list
		tags.arrangedSubviews.forEach { $0.removeFromSuperview() }
		for tag in list { tags.addArrangedSubview(TagSuggestionChip.make(tag: tag) { [weak self] in self?.note?.completeTag($0) }) }
		tagScroll.contentOffset = CGPoint(x: -tagScroll.contentInset.left, y: 0)
		setNeedsLayout()
		refresh()
	}
}
