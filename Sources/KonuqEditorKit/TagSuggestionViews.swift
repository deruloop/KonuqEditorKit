import UIKit

/// A suggested tag, colored like the same tag in the text.
enum TagSuggestionChip {
	static func make(tag: String, highlighted: Bool = false, onTap: @escaping (String) -> Void) -> UIButton {
		let style = BlockCell.tagStyle(for: tag)
		var config = UIButton.Configuration.filled()
		config.baseBackgroundColor = style.background
		config.baseForegroundColor = style.text
		config.cornerStyle = .fixed
		config.background.cornerRadius = 9
		config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
		let font = UIFontMetrics(forTextStyle: .callout).scaledFont(for: UIFont.appDMSans(size: 15, weight: .medium))
		config.attributedTitle = AttributedString("#\(tag)", attributes: AttributeContainer([.font: font]))
		config.titleLineBreakMode = .byTruncatingTail
		if highlighted {
			config.background.strokeColor = .appAccent
			config.background.strokeWidth = 2
		}
		let button = UIButton(configuration: config, primaryAction: UIAction { _ in onTap(tag) })
		button.accessibilityLabel = "#\(tag)"
		button.setContentCompressionResistancePriority(.required, for: .horizontal)
		return button
	}
}

/// Mac: the tags matching the one being typed, floating under the caret. Clicks
/// on a chip complete the tag; the text view keeps the keyboard (↑ ↓ to move,
/// Tab or Return to complete, Esc to close).
final class TagSuggestionPopover: UIView {
	var onPick: ((String) -> Void)?
	private var chips: [UIButton] = []
	private let maxWidth: CGFloat = 340
	private let padding: CGFloat = 8
	private let spacing: CGFloat = 6

	override init(frame: CGRect) {
		super.init(frame: frame)
		backgroundColor = KonuqEditor.theme.background
		layer.cornerRadius = 12
		layer.cornerCurve = .continuous
		layer.borderWidth = 1
		layer.borderColor = UIColor.separator.cgColor
		layer.shadowColor = UIColor.black.cgColor
		layer.shadowOpacity = 0.18
		layer.shadowRadius = 12
		layer.shadowOffset = CGSize(width: 0, height: 4)
		accessibilityIdentifier = "editor.tagSuggestions"
	}

	required init?(coder: NSCoder) { fatalError() }

	override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
		super.traitCollectionDidChange(previousTraitCollection)
		layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
		backgroundColor = KonuqEditor.theme.background
	}

	func setTags(_ tags: [String], highlighted: Int) {
		chips.forEach { $0.removeFromSuperview() }
		chips = tags.enumerated().map { index, tag in
			TagSuggestionChip.make(tag: tag, highlighted: index == highlighted) { [weak self] picked in
				self?.onPick?(picked)
			}
		}
		chips.forEach(addSubview)
		bounds.size = layoutChips(apply: false)
		layoutChips(apply: true)
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		layoutChips(apply: true)
	}

	/// Chips in rows that wrap at `maxWidth`. Returns the size the popover needs.
	@discardableResult
	private func layoutChips(apply: Bool) -> CGSize {
		let limit = maxWidth - padding * 2
		var x: CGFloat = 0
		var y: CGFloat = 0
		var rowHeight: CGFloat = 0
		var widest: CGFloat = 0
		for chip in chips {
			var size = chip.sizeThatFits(CGSize(width: limit, height: .greatestFiniteMagnitude))
			size.width = min(size.width, limit)
			if x > 0, x + size.width > limit {
				x = 0
				y += rowHeight + spacing
				rowHeight = 0
			}
			if apply {
				chip.frame = CGRect(x: padding + x, y: padding + y, width: size.width, height: size.height)
			}
			x += size.width + spacing
			rowHeight = max(rowHeight, size.height)
			widest = max(widest, x - spacing)
		}
		return CGSize(width: widest + padding * 2, height: y + rowHeight + padding * 2)
	}
}
