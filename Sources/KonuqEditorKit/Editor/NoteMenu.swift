import UIKit

/// Something the slash menu, the block menu or the format bar can do.
struct NoteCommand {
	/// In English, what the command is known by.
	let title: String
	var label: String { L.t(title) }
	let image: String
	/// Other words that find it.
	var words = ""
	var hint = ""
	var section = ""
	var isDestructive = false
	/// The one in use, among choices.
	var isOn = false
	let run: (NoteTextView) -> Void

	/// 0 for the best match, nil for none.
	func rank(_ query: String) -> Int? {
		guard !query.isEmpty else { return 0 }
		func plain(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
		let query = plain(query), label = plain(label)
		if label.hasPrefix(query) { return 0 }
		if label.split(separator: " ").contains(where: { $0.hasPrefix(query) }) { return 1 }
		if plain(title).split(separator: " ").contains(where: { $0.hasPrefix(query) }) { return 2 }
		return words.split(separator: " ").contains { $0.hasPrefix(query) } ? 3 : nil
	}

	private static func kind(_ title: String, _ image: String, _ kind: NoteParagraph.Kind, words: String, hint: String = "", section: String = "") -> NoteCommand {
		NoteCommand(title: title, image: image, words: words, hint: hint, section: section) { $0.convert(to: kind) }
	}

	static func kinds(section: String = "") -> [NoteCommand] {
		[
			kind("Text", "text.alignleft", .text, words: "paragraph plain body", hint: "⇧⌘B", section: section),
			kind("Title", "textformat.size.larger", .heading(1), words: "h1 heading1 #", hint: "⇧⌘T", section: section),
			kind("Heading", "textformat.size", .heading(2), words: "h2 heading2 header ##", hint: "⇧⌘H", section: section),
			kind("Subheading", "textformat.size.smaller", .heading(3), words: "h3 heading3 header ###", hint: "⇧⌘J", section: section),
			kind("Bulleted list", "list.bullet", .bullet, words: "ul - unordered", hint: "-", section: section),
			kind("Numbered list", "list.number", .numbered, words: "ol 1 ordered", hint: "1.", section: section),
			kind("Checkbox", "checkmark.square", .checkbox(false), words: "todo task checklist []", hint: "⇧⌘L", section: section),
			kind("Quote", "text.quote", .quote, words: "citation >", hint: ">", section: section),
			kind("Code", "chevron.left.forwardslash.chevron.right", .code, words: "snippet monospace ```", hint: "```", section: section)
		]
	}
}

/// A list to pick from, by touch, pointer or keyboard. Typing filters it.
final class NoteMenuView: UIView {
	static let width: CGFloat = 264
	private static let rowHeight: CGFloat = 40
	private static let headerHeight: CGFloat = 26

	private let commands: [NoteCommand]
	private let showsHints: Bool
	private let pick: (NoteCommand) -> Void
	private let scroll = UIScrollView()
	private var rows: [Row] = []
	/// The commands that match what was typed, best first.
	var shown: [NoteCommand] { rows.map(\.command) }
	private var highlighted = 0
	private(set) var contentHeight: CGFloat = 0
	/// What was typed, when the menu was not opened from the text.
	var query = ""

	init(_ commands: [NoteCommand], showsHints: Bool, pick: @escaping (NoteCommand) -> Void) {
		self.commands = commands
		self.showsHints = showsHints
		self.pick = pick
		super.init(frame: .zero)
		accessibilityIdentifier = "note.menu"
		layer.shadowOpacity = 0.18
		layer.shadowRadius = 18
		layer.shadowOffset = CGSize(width: 0, height: 6)
		let card = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
		card.layer.cornerRadius = 14
		card.layer.cornerCurve = .continuous
		card.layer.borderWidth = 0.5
		card.layer.borderColor = UIColor.separator.cgColor
		card.clipsToBounds = true
		card.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		addSubview(card)
		scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		card.contentView.addSubview(scroll)
		addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hover)))
		filter("")
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	/// False when nothing matches.
	@discardableResult
	func filter(_ text: String) -> Bool {
		let found = commands.enumerated().compactMap { index, command in command.rank(text).map { (index, $0, command) } }
			.sorted { text.isEmpty ? $0.0 < $1.0 : ($0.1, $0.0) < ($1.1, $1.0) }.map(\.2)
		guard !found.isEmpty else { return false }
		scroll.subviews.forEach { $0.removeFromSuperview() }
		rows = []
		var y: CGFloat = 6
		var section = ""
		for command in found {
			if text.isEmpty, command.section != section {
				section = command.section
				let label = UILabel(frame: CGRect(x: 14, y: y, width: Self.width - 28, height: Self.headerHeight))
				label.text = L.t(section)
				label.font = .appDMSans(size: 12, weight: .medium)
				label.textColor = .secondaryLabel
				scroll.addSubview(label)
				y += Self.headerHeight
			}
			let row = Row(command, showsHint: showsHints)
			row.frame = CGRect(x: 6, y: y, width: Self.width - 12, height: Self.rowHeight)
			row.addAction(UIAction { [weak self] _ in self?.pick(command) }, for: .touchUpInside)
			scroll.addSubview(row)
			rows.append(row)
			y += Self.rowHeight
		}
		contentHeight = y + 6
		scroll.contentSize = CGSize(width: Self.width, height: contentHeight)
		highlight(0)
		return true
	}

	/// Half a row at the bottom says there is more below.
	func heightCuttingARow(within height: CGFloat) -> CGFloat {
		rows.last { $0.frame.midY <= height }?.frame.midY ?? height
	}

	private func highlight(_ index: Int) {
		highlighted = index
		for (i, row) in rows.enumerated() { row.isLit = i == index }
		if index == 0 { scroll.contentOffset = .zero } else if rows.indices.contains(index) { scroll.scrollRectToVisible(rows[index].frame.insetBy(dx: 0, dy: -8), animated: false) }
	}

	func move(by step: Int) { highlight((highlighted + step + rows.count) % max(rows.count, 1)) }
	func pickHighlighted() { if rows.indices.contains(highlighted) { pick(rows[highlighted].command) } }

	@objc private func hover(_ recognizer: UIHoverGestureRecognizer) {
		let point = recognizer.location(in: scroll)
		guard let index = rows.firstIndex(where: { $0.frame.contains(point) }), index != highlighted else { return }
		highlighted = index
		for (i, row) in rows.enumerated() { row.isLit = i == index }
	}

	private final class Row: UIControl {
		let command: NoteCommand
		var isLit = false { didSet { refresh() } }
		override var isHighlighted: Bool { didSet { refresh() } }

		init(_ command: NoteCommand, showsHint: Bool) {
			self.command = command
			super.init(frame: CGRect(x: 0, y: 0, width: NoteMenuView.width - 12, height: NoteMenuView.rowHeight))
			layer.cornerRadius = 9
			layer.cornerCurve = .continuous
			let color: UIColor = command.isDestructive ? .systemRed : .label
			let icon = UIImageView(image: UIImage(systemName: command.image, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .regular)))
			icon.tintColor = command.isDestructive ? .systemRed : KonuqEditor.theme.accent
			icon.contentMode = .center
			icon.frame = CGRect(x: 6, y: 0, width: 30, height: bounds.height)
			let start: CGFloat = command.image.isEmpty ? 14 : 44
			let title = UILabel(frame: CGRect(x: start, y: 0, width: bounds.width - 60 - start, height: bounds.height))
			title.text = command.label
			title.font = .appDMSans(size: 15)
			title.textColor = color
			let hint = UILabel(frame: CGRect(x: bounds.width - 64, y: 0, width: 54, height: bounds.height))
			hint.text = command.isOn ? "✓" : showsHint ? command.hint : nil
			hint.font = .systemFont(ofSize: 12)
			hint.textColor = .tertiaryLabel
			hint.textAlignment = .right
			[icon, title, hint].forEach(addSubview)
			isAccessibilityElement = true
			accessibilityTraits = .button
			accessibilityLabel = command.label
			accessibilityIdentifier = "note.menu.\(command.title)"
		}

		required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

		private func refresh() { backgroundColor = isLit || isHighlighted ? KonuqEditor.theme.accent.withAlphaComponent(0.16) : .clear }
	}
}

/// Styles for the selected words, over the selection. Pointer devices only: on a phone the
/// system's own menu sits there and carries the same commands.
final class NoteFormatBar: UIView {
	private var toggles: [(UIButton, NSAttributedString.Key)] = []

	init(turnInto: @escaping () -> Void, toggle: @escaping (NSAttributedString.Key) -> Void) {
		super.init(frame: CGRect(x: 0, y: 0, width: 238, height: 38))
		accessibilityIdentifier = "note.formatBar"
		layer.shadowOpacity = 0.18
		layer.shadowRadius = 12
		layer.shadowOffset = CGSize(width: 0, height: 4)
		let card = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
		card.frame = bounds
		card.layer.cornerRadius = 11
		card.layer.cornerCurve = .continuous
		card.layer.borderWidth = 0.5
		card.layer.borderColor = UIColor.separator.cgColor
		card.clipsToBounds = true
		addSubview(card)
		let stack = UIStackView(frame: bounds.insetBy(dx: 6, dy: 4))
		card.contentView.addSubview(stack)

		let turn = UIButton(type: .system)
		turn.setTitle(L.t("Turn into"), for: .normal)
		turn.titleLabel?.adjustsFontSizeToFitWidth = true
		turn.titleLabel?.font = .appDMSans(size: 14)
		turn.tintColor = .label
		turn.addAction(UIAction { _ in turnInto() }, for: .touchUpInside)
		turn.widthAnchor.constraint(equalToConstant: 82).isActive = true
		stack.addArrangedSubview(turn)
		let styles: [(String, String, NSAttributedString.Key)] = [
			("bold", "Bold", .noteBold), ("italic", "Italic", .noteItalic), ("strikethrough", "Strikethrough", .noteStrike),
			("chevron.left.forwardslash.chevron.right", "Code", .noteCode)
		]
		for (image, label, key) in styles {
			let button = UIButton(type: .system)
			button.setImage(UIImage(systemName: image, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)), for: .normal)
			button.accessibilityLabel = L.t(label)
			button.layer.cornerRadius = 7
			button.widthAnchor.constraint(equalToConstant: 36).isActive = true
			button.addAction(UIAction { _ in toggle(key) }, for: .touchUpInside)
			stack.addArrangedSubview(button)
			toggles.append((button, key))
		}
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	func refresh(isOn: (NSAttributedString.Key) -> Bool) {
		for (button, key) in toggles {
			let on = isOn(key)
			button.tintColor = on ? KonuqEditor.theme.accent : .label
			button.backgroundColor = on ? KonuqEditor.theme.accent.withAlphaComponent(0.16) : .clear
		}
	}
}
