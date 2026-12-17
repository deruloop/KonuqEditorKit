import UIKit

/// The text and what floats over it: the grip beside a block, menus, the line that shows
/// where a dragged block lands. They live next to the text view, not in it, so showing or
/// moving them never lays the text out again.
final class NoteEditorView: UIView {
	let text: NoteTextView

	init(_ text: NoteTextView) {
		self.text = text
		super.init(frame: .zero)
		clipsToBounds = true
		addSubview(text)
		text.attachChrome(to: self)
		addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hover)))
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func layoutSubviews() {
		super.layoutSubviews()
		if text.frame != bounds { text.frame = bounds }
	}

	@objc private func hover(_ recognizer: UIHoverGestureRecognizer) {
		switch recognizer.state {
		case .began, .changed: text.hover(at: recognizer.location(in: text))
		default: text.hover(at: nil)
		}
	}
}

/// The grip that stands for a block: drag it to move the block, tap it for what can be
/// done with it. With a pointer there is a plus before it.
final class NoteGutterView: UIView {
	static let pointerWidth: CGFloat = 52
	static let touchWidth: CGFloat = 26

	let plus = UIButton(type: .system)
	let grip = UIButton(type: .system)
	var showsPlus = false { didSet { plus.isHidden = !showsPlus; setNeedsLayout() } }

	/// Beside a table the edge belongs to the handle of its first row.
	var leavesEdge = false

	override init(frame: CGRect) {
		super.init(frame: frame)
		let cross = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium))
		for (button, image, label, id) in [(plus, cross, "Add block below", "note.plus"), (grip, Self.dots, "Block", "note.grip")] {
			button.setImage(image, for: .normal)
			button.tintColor = KonuqEditor.theme.secondaryText.withAlphaComponent(0.55)
			button.accessibilityLabel = L.t(label)
			button.accessibilityIdentifier = id
			button.layer.cornerRadius = 6
			button.isPointerInteractionEnabled = true
			addSubview(button)
		}
		plus.isHidden = true
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	private static let dots = UIGraphicsImageRenderer(size: CGSize(width: 9, height: 15)).image { _ in
		for row in 0..<3 { for column in 0..<2 { UIBezierPath(ovalIn: CGRect(x: CGFloat(column) * 6, y: CGFloat(row) * 6, width: 3, height: 3)).fill() } }
	}.withRenderingMode(.alwaysTemplate)

	override func layoutSubviews() {
		super.layoutSubviews()
		let side: CGFloat = 24
		grip.frame = CGRect(x: bounds.width - side - 2, y: (bounds.height - side) / 2, width: side, height: side)
		plus.frame = grip.frame.offsetBy(dx: -side, dy: 0)
	}

	/// A finger is wider than the grip, but the first letter of the line is the text's.
	override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
		var area = bounds.insetBy(dx: showsPlus ? 0 : -8, dy: showsPlus ? 0 : -8)
		if !showsPlus { area.size.width = bounds.width - 4 - area.minX }
		if leavesEdge { area.size.width = bounds.width - 9 - area.minX }
		return !isHidden && area.contains(point)
	}

	override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
		guard self.point(inside: point, with: event) else { return nil }
		return showsPlus && point.x < grip.frame.minX ? plus : grip
	}
}

/// The language of a code block, at the top of it. A tap opens the list of languages.
final class CodeLabel: UIButton {
	var location = 0
	private var name = ""

	init() {
		super.init(frame: .zero)
		titleLabel?.font = .appDMSans(size: 13, weight: .medium)
		titleLabel?.adjustsFontForContentSizeCategory = false
		setTitleColor(KonuqEditor.theme.secondaryText, for: .normal)
		setImage(UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold)), for: .normal)
		tintColor = KonuqEditor.theme.secondaryText.withAlphaComponent(0.7)
		semanticContentAttribute = .forceRightToLeft
		layer.cornerRadius = 7
		isPointerInteractionEnabled = true
		accessibilityIdentifier = "note.code.language"
		accessibilityHint = L.t("Changes the language")
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	func show(_ name: String, at origin: CGPoint) {
		isHidden = false
		if name != self.name {
			self.name = name
			UIView.performWithoutAnimation { setTitle(name, for: .normal); layoutIfNeeded() }
		}
		let frame = CGRect(x: origin.x, y: origin.y, width: ceil(intrinsicContentSize.width) + 20, height: 28)
		if frame != self.frame { self.frame = frame }
	}
}
