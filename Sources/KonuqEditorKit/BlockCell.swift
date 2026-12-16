import UIKit

private extension NSAttributedString.Key {
	static let appInlineBold = NSAttributedString.Key("app.inline.bold")
	static let appInlineItalic = NSAttributedString.Key("app.inline.italic")
	static let appInlineCode = NSAttributedString.Key("app.inline.code")
	static let appInlineStrike = NSAttributedString.Key("app.inline.strike")
	static let appInlineTagName = NSAttributedString.Key("app.inline.tag.name")
	static let appInlineTagFinal = NSAttributedString.Key("app.inline.tag.final")
	static let appInlineLinkUrl = NSAttributedString.Key("app.inline.link.url")
	static let appInlineLinkHidden = NSAttributedString.Key("app.inline.link.hidden")
	/// Marks links produced by auto-detection (as opposed to markdown `[x](y)`, map
	/// and note links, whose url attribute is persistent). Auto-links are recomputed
	/// from scratch on every pass, so a partial match typed a keystroke ago
	/// ("…calicchia.de") can't survive and block the full one ("…calicchia.dev").
	static let appInlineAutoLink = NSAttributedString.Key("app.inline.link.auto")
	static let appInlineNoteLinkId = NSAttributedString.Key("app.inline.note.link.id")
	static let appInlineCheckboxHidden = NSAttributedString.Key("app.inline.checkbox.hidden")
	static let appInlineCheckboxDimmed = NSAttributedString.Key("app.inline.checkbox.dimmed")
	static let appInlineCheckboxAutoStrike = NSAttributedString.Key("app.inline.checkbox.auto.strike")
}

final class BlocksEditorTextView: UITextView {
	weak var ownerCell: BlockCell?

	override var keyCommands: [UIKeyCommand]? {
		var commands: [UIKeyCommand] = []

		// Mac tag suggestions: ↑ ↓ move, Tab or Return complete, Esc closes. They
		// replace the arrow keys' block-to-block moves while the list is open.
		let showsTagSuggestions = isMacRuntime() && (ownerCell?.tagSuggestions.isEmpty == false)
		if showsTagSuggestions {
			let tagCommands = [
				UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(handleTagSuggestionUp)),
				UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(handleTagSuggestionDown)),
				UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(handleTagSuggestionAccept)),
				UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(handleTagSuggestionAccept)),
				UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(handleTagSuggestionDismiss)),
			]
			for command in tagCommands {
				if #available(iOS 15.0, *) { command.wantsPriorityOverSystemBehavior = true }
			}
			commands.append(contentsOf: tagCommands)
		}

		let bold = UIKeyCommand(input: "b", modifierFlags: .command, action: #selector(handleCommandBold))
		bold.discoverabilityTitle = L.t("editor.bold")
		if #available(iOS 15.0, *) { bold.wantsPriorityOverSystemBehavior = true }
		commands.append(bold)

		let italic = UIKeyCommand(input: "i", modifierFlags: .command, action: #selector(handleCommandItalic))
		italic.discoverabilityTitle = L.t("editor.italic")
		if #available(iOS 15.0, *) { italic.wantsPriorityOverSystemBehavior = true }
		commands.append(italic)

		let link = UIKeyCommand(input: "k", modifierFlags: .command, action: #selector(handleCommandLink))
		link.discoverabilityTitle = L.t("editor.link")
		if #available(iOS 15.0, *) { link.wantsPriorityOverSystemBehavior = true }
		commands.append(link)

		let undo = UIKeyCommand(input: "z", modifierFlags: .command, action: #selector(handleUndoCommand))
		undo.discoverabilityTitle = L.t("editor.undo")
		if #available(iOS 15.0, *) { undo.wantsPriorityOverSystemBehavior = true }
		commands.append(undo)

		let redo = UIKeyCommand(input: "z", modifierFlags: [.command, .shift], action: #selector(handleRedoCommand))
		redo.discoverabilityTitle = L.t("editor.redo")
		if #available(iOS 15.0, *) { redo.wantsPriorityOverSystemBehavior = true }
		commands.append(redo)

		if selectedRange.length > 0 {
			let copyMarkdown = UIKeyCommand(input: "c", modifierFlags: [.command, .shift], action: #selector(handleCommandCopyMarkdown))
			copyMarkdown.discoverabilityTitle = L.t("editor.copy_markdown")
			if #available(iOS 15.0, *) { copyMarkdown.wantsPriorityOverSystemBehavior = true }
			commands.append(copyMarkdown)
		}

		if isMacRuntime() {
			let textBlock = UIKeyCommand(input: "b", modifierFlags: [.command, .shift], action: #selector(handleCommandMakeTextBlock))
			textBlock.discoverabilityTitle = L.t("editor.block.text")
			commands.append(textBlock)

			let titleBlock = UIKeyCommand(input: "t", modifierFlags: [.command, .shift], action: #selector(handleCommandMakeTitleBlock))
			titleBlock.discoverabilityTitle = L.t("editor.block.title")
			commands.append(titleBlock)

			let headerBlock = UIKeyCommand(input: "h", modifierFlags: [.command, .shift], action: #selector(handleCommandMakeHeaderBlock))
			headerBlock.discoverabilityTitle = L.t("editor.block.header")
			commands.append(headerBlock)

			let paragraphBlock = UIKeyCommand(input: "j", modifierFlags: [.command, .shift], action: #selector(handleCommandMakeParagraphBlock))
			paragraphBlock.discoverabilityTitle = L.t("editor.block.paragraph")
			commands.append(paragraphBlock)

			let sel = selectedRange
			if sel.length == 0, showsTagSuggestions == false {
				if sel.location == 0 {
					let up = UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(handleUpArrow))
					if #available(iOS 15.0, *) { up.wantsPriorityOverSystemBehavior = true }
					commands.append(up)
				}
				if sel.location == attributedText.length {
					let down = UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(handleDownArrow))
					if #available(iOS 15.0, *) { down.wantsPriorityOverSystemBehavior = true }
					commands.append(down)
				}
			}
		}

		return commands
	}

	/// UITextView only writes plain text when `allowsEditingTextAttributes` is off,
	/// so copy is done by hand: RTF + HTML carry bold/italic/strike/links and the
	/// block's heading level, the plain form has no markup.
	override func copy(_ sender: Any?) {
		guard let cell = ownerCell, selectedRange.length > 0 else {
			super.copy(sender)
			return
		}
		let selection = LocationChips.expanded(attributedText.attributedSubstring(from: selectedRange))
		let content = ClipboardExport.richContent(inline: selection, style: cell.blockStyle)
		UIPasteboard.general.setItems([content.pasteboardItem()], options: [:])
	}

	override func cut(_ sender: Any?) {
		guard selectedRange.length > 0, let range = selectedTextRange else {
			super.cut(sender)
			return
		}
		copy(sender)
		// `replace` goes through shouldChangeTextIn like typing, so the cell's
		// bookkeeping and the text view's undo stack both see the deletion.
		replace(range, withText: "")
	}

	/// ⌘⇧C: the selection as inline markdown (`**bold**`, `[label](url)`), plain text.
	@objc private func handleCommandCopyMarkdown() {
		guard let cell = ownerCell, selectedRange.length > 0 else { return }
		let selection = attributedText.attributedSubstring(from: selectedRange)
		let markdown = cell.delegate?.blockCell(cell, markdownFor: selection) ?? selection.string
		UIPasteboard.general.setItems([[EditorClipboard.plainText: markdown]], options: [:])
	}

	override func paste(_ sender: Any?) {
		let pb = UIPasteboard.general
		// Structured block paste (lossless) takes priority over the plain-text form.
		if pb.contains(pasteboardTypes: [EditorClipboard.blocksType]),
		   let data = pb.data(forPasteboardType: EditorClipboard.blocksType),
		   let snapshots = try? JSONDecoder().decode([EditorBlockSnapshot].self, from: data),
		   !snapshots.isEmpty,
		   let cell = ownerCell {
			cell.delegate?.blockCell(cell, didPasteBlocks: snapshots)
			return
		}
		// A bare URL pasted over selected text turns the selection into a link
		// instead of replacing it (the way most editors treat ⌘V on a selection).
		if selectedRange.length > 0,
		   let cell = ownerCell,
		   cell.supportsInlineLinks,
		   pb.hasStrings,
		   let string = pb.string,
		   let url = BlockCell.pastedURL(from: string) {
			cell.applyLink(url: url, to: selectedRange)
			return
		}
		// A paste is a step of its own, not part of the typing around it.
		ownerCell?.delegate?.blockCellWillPaste()
		super.paste(sender)
		ownerCell?.delegate?.blockCellWillPaste()
	}

	/// The note's one undo history. The text view's own can't be used: every pass that
	/// restyles tags, links or checkboxes assigns `attributedText`, which empties it.
	/// Handing out the note's here makes the system gestures (three-finger swipe,
	/// shake) and the Mac's Edit menu act on the same history as ⌘Z.
	override var undoManager: UndoManager? {
		ownerCell?.delegate?.editorUndoManager ?? super.undoManager
	}

	@objc private func handleUndoCommand() {
		guard let cell = ownerCell else { return }
		cell.delegate?.blockCellRequestsDocumentUndo(cell)
	}

	@objc private func handleRedoCommand() {
		guard let cell = ownerCell else { return }
		cell.delegate?.blockCellRequestsDocumentRedo(cell)
	}

	@objc private func handleCommandBold() { ownerCell?.toggleBold() }
	@objc private func handleCommandItalic() { ownerCell?.toggleItalic() }
	@objc private func handleCommandLink() { ownerCell?.insertLinkAction() }
	@objc private func handleCommandMakeTextBlock() { ownerCell?.applyBlockStyleCommand(.text) }
	@objc private func handleCommandMakeTitleBlock() { ownerCell?.applyBlockStyleCommand(.title) }
	@objc private func handleCommandMakeHeaderBlock() { ownerCell?.applyBlockStyleCommand(.description) }
	@objc private func handleCommandMakeParagraphBlock() { ownerCell?.applyBlockStyleCommand(.heading3) }
	@objc private func handleUpArrow() { ownerCell?.requestMoveFocusUp() }
	@objc private func handleTagSuggestionUp() { ownerCell?.moveTagHighlight(by: -1) }
	@objc private func handleTagSuggestionDown() { ownerCell?.moveTagHighlight(by: 1) }
	@objc private func handleTagSuggestionAccept() { ownerCell?.acceptHighlightedTag() }
	@objc private func handleTagSuggestionDismiss() { ownerCell?.dismissTagSuggestions() }
	@objc private func handleDownArrow() { ownerCell?.requestMoveFocusDown() }

	override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
		guard isMacRuntime(), ownerCell?.tagSuggestions.isEmpty != false else {
			super.pressesBegan(presses, with: event)
			return
		}

		for press in presses {
			switch press.type {
			case .upArrow:
				let sel = selectedRange
				if sel.length == 0, sel.location == 0 {
					ownerCell?.requestMoveFocusUp()
					return
				}
			case .downArrow:
				let sel = selectedRange
				if sel.length == 0, sel.location == attributedText.length {
					ownerCell?.requestMoveFocusDown()
					return
				}
			default:
				break
			}
		}

		super.pressesBegan(presses, with: event)
	}

	private func isMacRuntime() -> Bool {
		if #available(iOS 14.0, *) { return ProcessInfo.processInfo.isiOSAppOnMac }
		return false
	}
}

enum BlockFocusMoveDirection {
	case up
	case down
}

/// Which action the trailing keyboard-accessory button performs. Hosts that provide an
/// "add stop" handler get the pin button; hosts that provide only a "link to note" handler
/// get the drop button; otherwise the button is hidden.
enum KeyboardTrailingButtonMode {
	case linkToNote
	case hidden
}

protocol BlockCellDelegate: AnyObject {
    func blockCell(_ cell: BlockCell, didChangeText text: NSAttributedString)
    func blockCell(_ cell: BlockCell, didTrigger action: KeyboardAction)
    func blockCell(_ cell: BlockCell, didPasteBlocks snapshots: [EditorBlockSnapshot])
	/// Inline markdown for part of the cell's text (⌘⇧C copy as markdown).
	func blockCell(_ cell: BlockCell, markdownFor text: NSAttributedString) -> String
	func blockCell(_ cell: BlockCell, didTapURL url: URL)
	/// Mac runtime: the cell hands its accessory bar over to be docked at the bottom
	/// of the editor pane (inputAccessoryView would span the whole window there).
	func blockCell(_ cell: BlockCell, dockAccessory accessory: UIView)
	/// The note's undo history: typing and structural edits (merge, split, delete,
	/// paste, move) on one timeline.
	var editorUndoManager: UndoManager { get }
	/// Closes the current run of typing, so what comes next is its own undo step.
	func blockCellWillPaste()
	/// ⌘Z / ⇧⌘Z while editing.
	func blockCellRequestsDocumentUndo(_ cell: BlockCell)
	func blockCellRequestsDocumentRedo(_ cell: BlockCell)
	func blockCell(_ cell: BlockCell, didChangeInlineTypingModeBold isBold: Bool, italic isItalic: Bool)
	func blockCell(_ cell: BlockCell, didRequestMoveFocus direction: BlockFocusMoveDirection)
	var keyboardTrailingButtonMode: KeyboardTrailingButtonMode { get }
	/// Whether the host wants the dedicated location button (insert a `📍 place` link).
	var keyboardLocationButtonEnabled: Bool { get }
	/// Whether the "Start typing…" placeholder may show at all: only while the note
	/// is a single empty block. Once a second block exists the user has clearly
	/// started, and an empty first row must not keep inviting them to.
	var editorShowsPlaceholder: Bool { get }
	/// Tags to offer while `query` follows a "#" at the caret. `localTags` are the
	/// other tags already in this block.
	func blockCell(_ cell: BlockCell, tagSuggestionsFor query: String, localTags: [String]) -> [String]
	/// Mac: show the suggestions near `caretRect` (text view coordinates); an empty
	/// list hides them.
	func blockCell(_ cell: BlockCell, showTagSuggestions tags: [String], highlighted: Int, caretRect: CGRect)
}

protocol BlockSelectableCell: AnyObject {
	var isSelectionMode: Bool { get set }
	var blockId: String { get }
}

final class BlockCell: UITableViewCell, UITextViewDelegate, UITextDropDelegate, BlockSelectableCell {
    static let reuseId = "BlockCell"
    
    weak var delegate: BlockCellDelegate?
    private(set) var blockId: String = ""
    private var style: TextStyle = .text
	var blockStyle: TextStyle { style }
    private var lastTextWasEmpty = true
    private var isFirstBlock = false
    
    private let cardView = UIView()
    private let prefixContainer = UIView()
    private let prefixLabel = UILabel()
	private let checkboxButton = UIButton(type: .system)
    private let stack = UIStackView()
    private var prefixWidthConstraint: NSLayoutConstraint?
	private var prefixHeightConstraint: NSLayoutConstraint?
	/// Active only for checkbox blocks: pins the prefix container's height to the
	/// text's first line height, so the square centers on the first line of text
	/// (without it the container height is ambiguous and the square drifts).
	private var checkboxLineHeightConstraint: NSLayoutConstraint?
    private var minTextViewHeightConstraint: NSLayoutConstraint?
    let textView = BlocksEditorTextView()
	private let dividerView = UIView()
    private let placeholderLabel = UILabel()
    private var keyboardAccessoryView: KeyboardActionAccessoryView?
	private var pasteboardObservers: [NSObjectProtocol] = []
    private var transientBoldMode = false
    private var transientItalicMode = false
	private var isApplyingInlineTagAttributes = false
	private var isApplyingInlineLinkAttributes = false
	private var isApplyingInlineChecklistAttributes = false
	private var isApplyingBaseTextAttributes = false

	private static let tagRegex = try! NSRegularExpression(
		pattern: "(?<![\\p{L}\\p{N}_])#([\\p{L}\\p{N}_\\-\\p{So}\\p{Sk}\\p{Mn}\\p{Mc}\\p{Cf}]+)",
		options: []
	)
	private static let markdownLinkRegex = try! NSRegularExpression(
		pattern: "\\[([^\\]]+)\\]\\(([^\\s\\)]+)\\)",
		options: []
	)
	/// Explicit auto-link recognition, in priority order: email, URL with an
	/// explicit scheme, bare domain (optionally www / port / path).
	///
	/// NSDataDetector was used before but it validates the TLD against a built-in
	/// list, so "deruloop.dev/packd" matched only "deruloop.de" (a known TLD) and
	/// left the rest dangling — and emails fell into the same domain heuristics
	/// instead of becoming mailto links.
	private static let autoLinkRegex: NSRegularExpression = {
		let label = "[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?"
		let domain = "\(label)(?:\\.\(label))*\\.[A-Za-z]{2,}"
		let email = "[A-Za-z0-9._%+-]+@\(domain)"
		let schemeUrl = "[A-Za-z][A-Za-z0-9+.-]*://[^\\s<>\"]+"
		let bareUrl = "(?:www\\.)?\(domain)(?::\\d{2,5})?(?:/[^\\s<>\"]*)?"
		return try! NSRegularExpression(pattern: "(?:\(email))|(?:\(schemeUrl))|(?:\(bareUrl))", options: [])
	}()

	/// Extensions that are far more likely to be filenames than domains in a note
	/// ("README.md", "shot.png"). Only consulted for bare tokens — an explicit
	/// scheme ("https://foo.zip") always wins. Real TLDs we care about (app, dev,
	/// io, co, me) are deliberately absent.
	private static let nonDomainFileExtensions: Set<String> = [
		"txt", "md", "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers",
		"png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "bmp", "tiff",
		"zip", "rar", "tar", "gz", "dmg", "pkg", "exe",
		"mp3", "mp4", "mov", "avi", "wav", "m4a",
		"csv", "json", "xml", "yml", "yaml", "log", "env",
		"swift", "kt", "java", "py", "rb", "php", "html", "css", "js", "ts"
	]

	private static func autoLinkMatches(in text: String) -> [(range: NSRange, url: URL)] {
		let ns = text as NSString
		var results: [(range: NSRange, url: URL)] = []
		let fullRange = NSRange(location: 0, length: ns.length)
		for match in autoLinkRegex.matches(in: text, options: [], range: fullRange) {
			var range = match.range
			guard range.length > 0 else { continue }

			// Never start mid-token (e.g. the domain part of an address already matched).
			if range.location > 0 {
				let previous = ns.substring(with: NSRange(location: range.location - 1, length: 1))
				let midToken = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "@"))
				if previous.rangeOfCharacter(from: midToken) != nil { continue }
			}

			// Trailing sentence punctuation is not part of the link.
			var token = ns.substring(with: range)
			while let last = token.last, ".,;:!?\"'".contains(last) {
				token.removeLast()
				range.length -= 1
			}
			if token.hasSuffix(")"), token.contains("(") == false {
				token.removeLast()
				range.length -= 1
			}
			guard token.isEmpty == false else { continue }

			let urlString: String
			if token.contains("://") {
				urlString = token
			} else if token.contains("@") {
				urlString = "mailto:\(token)"
			} else {
				// Bare token: skip things that are plainly filenames.
				let host = token.split(separator: "/").first.map(String.init) ?? token
				let ext = host.split(separator: ".").last.map { $0.lowercased() } ?? ""
				if Self.nonDomainFileExtensions.contains(ext) { continue }
				urlString = "https://\(token)"
			}
			guard let url = URL(string: urlString) else { continue }
			results.append((range, url))
		}
		return results
	}
    var isSelectionMode: Bool = false {
        didSet {
            textView.isEditable = !isSelectionMode
            textView.isUserInteractionEnabled = !isSelectionMode
            updateSelectionAppearance()
            updatePlaceholderVisibility()
			updateDividerVisibility()
        }
    }
    
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        
        selectionStyle = .none
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        
        contentView.addSubview(cardView)
        cardView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 1),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -1),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: EditorRowMetrics.sideMargin),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -EditorRowMetrics.sideMargin)
        ])
        
        cardView.layer.cornerRadius = 12
        cardView.layer.masksToBounds = true
        cardView.backgroundColor = .clear
        
		prefixLabel.font = UIFont.preferredFont(forTextStyle: .body)
		prefixLabel.adjustsFontForContentSizeCategory = true
		prefixLabel.textColor = .secondaryLabel
		prefixLabel.textAlignment = .center

		prefixContainer.translatesAutoresizingMaskIntoConstraints = false
		prefixContainer.addSubview(prefixLabel)
		prefixLabel.translatesAutoresizingMaskIntoConstraints = false
		NSLayoutConstraint.activate([
			prefixLabel.centerXAnchor.constraint(equalTo: prefixContainer.centerXAnchor),
			prefixLabel.centerYAnchor.constraint(equalTo: prefixContainer.centerYAnchor),
			prefixLabel.leadingAnchor.constraint(greaterThanOrEqualTo: prefixContainer.leadingAnchor),
			prefixLabel.trailingAnchor.constraint(lessThanOrEqualTo: prefixContainer.trailingAnchor),
			prefixLabel.topAnchor.constraint(greaterThanOrEqualTo: prefixContainer.topAnchor),
			prefixLabel.bottomAnchor.constraint(lessThanOrEqualTo: prefixContainer.bottomAnchor),
		])

		checkboxButton.translatesAutoresizingMaskIntoConstraints = false
		checkboxButton.tintColor = .appAccent
		checkboxButton.contentHorizontalAlignment = .center
		checkboxButton.contentVerticalAlignment = .center
		checkboxButton.addTarget(self, action: #selector(didTapCheckbox), for: .touchUpInside)
		prefixContainer.addSubview(checkboxButton)
		NSLayoutConstraint.activate([
			checkboxButton.centerXAnchor.constraint(equalTo: prefixContainer.centerXAnchor),
			checkboxButton.centerYAnchor.constraint(equalTo: prefixContainer.centerYAnchor),
			checkboxButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 22),
			checkboxButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),
		])
        
        stack.axis = .horizontal
        stack.alignment = .top
        stack.spacing = 8
        stack.addArrangedSubview(prefixContainer)
        stack.addArrangedSubview(textView)
        
        cardView.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),
        ])
        let prefixWidth = prefixContainer.widthAnchor.constraint(equalToConstant: 0)
        prefixWidth.isActive = true
        prefixWidthConstraint = prefixWidth
		let prefixHeight = prefixContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 0)
		prefixHeight.isActive = true
		prefixHeightConstraint = prefixHeight

		let checkboxLineHeight = prefixContainer.heightAnchor.constraint(equalToConstant: 22)
		checkboxLineHeight.priority = .defaultHigh
		checkboxLineHeightConstraint = checkboxLineHeight

        let minHeight = textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 0)
        minHeight.isActive = true
        minTextViewHeightConstraint = minHeight

		dividerView.backgroundColor = .separator
		dividerView.layer.cornerRadius = 0.5
		dividerView.layer.masksToBounds = true
		dividerView.isHidden = true
		dividerView.translatesAutoresizingMaskIntoConstraints = false
		cardView.addSubview(dividerView)
		NSLayoutConstraint.activate([
			dividerView.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
			dividerView.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
			dividerView.centerYAnchor.constraint(equalTo: stack.centerYAnchor),
			dividerView.heightAnchor.constraint(equalToConstant: 1)
		])
        
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
		textView.textColor = baseTextColor()
        textView.font = UIFont.preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
		textView.smartDashesType = .no
		textView.smartQuotesType = .no
		textView.smartInsertDeleteType = .no
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.delegate = self
        textView.returnKeyType = .default
        textView.textDropDelegate = self
		textView.isSelectable = true
		textView.ownerCell = self
		textView.linkTextAttributes = [
			.foregroundColor: UIColor.appAccent,
			.underlineStyle: NSUnderlineStyle.single.rawValue
		]

		let tap = UITapGestureRecognizer(target: self, action: #selector(didTapTextView(_:)))
		tap.delegate = self
		tap.cancelsTouchesInView = false
		textView.addGestureRecognizer(tap)

        placeholderLabel.text = L.t("editor.placeholder")
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.numberOfLines = 1
        placeholderLabel.adjustsFontForContentSizeCategory = true
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        textView.addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.leadingAnchor.constraint(equalTo: textView.leadingAnchor),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: textView.trailingAnchor),
            placeholderLabel.topAnchor.constraint(equalTo: textView.topAnchor),
        ])

        let keyboardAccessoryView = KeyboardActionAccessoryView(
			onMedia: { [weak self] in
				guard let self else { return }
				self.delegate?.blockCell(self, didTrigger: .pickMedia)
			},
			onPaste: { [weak self] in
				guard let self else { return }
				guard UIPasteboard.general.hasStrings else { return }
				self.textView.paste(nil)
			},
            onHash: { [weak self] in
                self?.textView.insertText("#")
            },
            onBold: { [weak self] in
                self?.toggleBold()
            },
            onItalic: { [weak self] in
                self?.toggleItalic()
            },
			onLink: { [weak self] in
				self?.insertLinkAction()
			},
			onCodeBlock: { [weak self] in
				guard let self else { return }
				guard self.style != .code else { return }
				let text = self.textView.attributedText ?? NSAttributedString(string: "")
				self.delegate?.blockCell(self, didTrigger: .markdownTurnInto(style: .code, text: text))
			},
			onCheckbox: { [weak self] in
				guard let self else { return }
				guard self.style != .code else { return }
				let current = self.textView.attributedText ?? NSAttributedString(string: "")
				// Toggle: tapping the checkbox button on an existing checkbox reverts it
				// to a plain text block (stripping the hidden "[ ] "/"[x] " prefix).
				if self.style == .checkbox {
					let stripped = NSMutableAttributedString(attributedString: current)
					let ns = stripped.string as NSString
					if ns.length >= 4 {
						let prefix = ns.substring(with: NSRange(location: 0, length: 4)).lowercased()
						if prefix == "[ ] " || prefix == "[x] " {
							stripped.deleteCharacters(in: NSRange(location: 0, length: 4))
						}
					}
					self.delegate?.blockCell(self, didTrigger: .markdownTurnInto(style: .text, text: stripped))
					return
				}
				let updated = NSMutableAttributedString(attributedString: current)
				let ns = updated.string as NSString
				if ns.length < 4 || !(ns.hasPrefix("[ ] ") || ns.substring(with: NSRange(location: 0, length: 4)).lowercased() == "[x] ") {
					updated.replaceCharacters(in: NSRange(location: 0, length: 0), with: "[ ] ")
				}
				self.delegate?.blockCell(self, didTrigger: .markdownTurnInto(style: .checkbox, text: updated))
			},
			onDivider: { [weak self] in
				guard let self else { return }
				self.delegate?.blockCell(self, didTrigger: .insertDivider)
			},
			onTrailingAction: { [weak self] in
				guard let self else { return }
				switch self.delegate?.keyboardTrailingButtonMode ?? .hidden {
				case .linkToNote:
					self.delegate?.blockCell(self, didTrigger: .presentLinkToNoteSheet)
				case .hidden:
					break
				}
			},
			onLocation: { [weak self] in
				guard let self else { return }
				self.delegate?.blockCell(self, didTrigger: .insertLocation)
			},
			onDone: { [weak self] in
				self?.textView.resignFirstResponder()
			}
        )
        if isMacRuntimeHost() == false {
            textView.inputAccessoryView = keyboardAccessoryView
        }
		keyboardAccessoryView.onPickTag = { [weak self] tag in
			self?.completeTag(tag)
		}
        self.keyboardAccessoryView = keyboardAccessoryView

		let nc = NotificationCenter.default
		pasteboardObservers.append(
			nc.addObserver(forName: UIPasteboard.changedNotification, object: nil, queue: .main) { [weak self] _ in
				self?.updateKeyboardAccessoryState()
			}
		)
		pasteboardObservers.append(
			nc.addObserver(forName: UIPasteboard.removedNotification, object: nil, queue: .main) { [weak self] _ in
				self?.updateKeyboardAccessoryState()
			}
		)
        
        updateSelectionAppearance()
    }

	deinit {
		let nc = NotificationCenter.default
		for token in pasteboardObservers {
			nc.removeObserver(token)
		}
	}
    
    func textDroppableView(_ textDroppableView: UIView & UITextDroppable, proposalForDrop drop: UITextDropRequest) -> UITextDropProposal {
        UITextDropProposal(operation: .cancel)
    }
    
    func textDroppableView(_ textDroppableView: UIView & UITextDroppable, performDrop drop: UITextDropRequest) {
    }
    
    required init?(coder: NSCoder) {
        fatalError()
    }
    
    func configure(blockId: String, text: NSAttributedString, style: TextStyle, isFirstBlock: Bool) {
        if self.blockId != blockId {
			clearEnforcedSelection()
			if tagSuggestions.isEmpty == false { showTagSuggestions([]) }
		}
        self.blockId = blockId
        self.style = style
        self.isFirstBlock = isFirstBlock
		if isFirstBlock {
			textView.accessibilityIdentifier = "note.editor.firstBlock"
		} else {
			textView.accessibilityIdentifier = nil
		}
		let sanitizedText: NSAttributedString = {
			guard text.length > 0 else { return text }
			let updated = NSMutableAttributedString(attributedString: text)
			updated.removeAttribute(.foregroundColor, range: NSRange(location: 0, length: updated.length))
			return updated
		}()
        if textView.attributedText != sanitizedText {
            textView.attributedText = sanitizedText
		}
        lastTextWasEmpty = text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        applyStyle()
		applyInlineChecklistAttributesIfNeeded(preservingSelection: textView.selectedRange)
		applyInlineTagAttributesIfNeeded(preservingSelection: textView.selectedRange)
		applyInlineLinkAttributesIfNeeded(preservingSelection: textView.selectedRange)
		applyBaseTextAttributesIfNeeded()
        updateSelectionAppearance()
        updatePlaceholderVisibility()
		updateDividerVisibility()
        updateKeyboardAccessoryState()
    }

	func didExternallySetText(preservingSelection selection: NSRange? = nil) {
		if let selection {
			textView.selectedRange = selection
		}
		applyInlineChecklistAttributesIfNeeded(preservingSelection: textView.selectedRange)
		applyInlineTagAttributesIfNeeded(preservingSelection: textView.selectedRange)
		applyInlineLinkAttributesIfNeeded(preservingSelection: textView.selectedRange)
		applyBaseTextAttributesIfNeeded()
		lastTextWasEmpty = textView.attributedText.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		updatePlaceholderVisibility()
		updateDividerVisibility()
		updateKeyboardAccessoryState()
	}
    
    func textViewDidChange(_ textView: UITextView) {
		if isApplyingInlineTagAttributes { return }
		if isApplyingInlineLinkAttributes { return }
		if isApplyingInlineChecklistAttributes { return }
		if isApplyingBaseTextAttributes { return }
		applyInlineChecklistAttributesIfNeeded(preservingSelection: textView.selectedRange)
		applyInlineTagAttributesIfNeeded(preservingSelection: textView.selectedRange)
		applyInlineLinkAttributesIfNeeded(preservingSelection: textView.selectedRange)
		applyBaseTextAttributesIfNeeded()
		clearLinkTypingAttributesIfEmpty()
        let newIsEmpty = textView.attributedText.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        lastTextWasEmpty = newIsEmpty
        updatePlaceholderVisibility()
		updateDividerVisibility()
        updateKeyboardAccessoryState()
		updateAutocapitalizationForTagContext()
        delegate?.blockCell(self, didChangeText: textView.attributedText)
		updateTagSuggestions()
    }

    // Suppress the text view's built-in link opening. Links are routed through our own tap
    // gesture (`didTapTextView` → `didTapURL` → the host's `onOpenURL`) so the host can decide
    // what happens — e.g. apply the user's "which map app" choice. Without this, tapping a link
    // fired BOTH: the system opened it immediately AND our handler ran, so a location link went
    // straight to Apple Maps while the "ask" chooser also appeared.
    //
    // The replacement must be a real (no-op) action rather than nil: with no primary action
    // UIKit treats a tap like a long press and pops the Open/Share menu on every tap. The
    // menu stays reachable through an actual long press.
    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        if case .link = textItem.content {
            return UIAction { _ in }
        }
        return defaultAction
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        updateKeyboardAccessoryState()
        if let keyboardAccessoryView {
            if isMacRuntimeHost() {
                // Mac: dock the SAME accessory inside the editor pane instead of the
                // window-wide keyboard accessory area.
                delegate?.blockCell(self, dockAccessory: keyboardAccessoryView)
            } else {
                textView.inputAccessoryView = keyboardAccessoryView
            }
        }
		applyStyle()
		applyInlineChecklistAttributesIfNeeded(preservingSelection: textView.selectedRange)
		if isInlineTypingActive() {
			applyTransientTypingAttributes()
		} else {
			var typing = textView.typingAttributes
			typing[.font] = resolvedBaseFontForCurrentStyle()
			textView.typingAttributes = typing
		}
		clearLinkTypingAttributesIfEmpty()
        textView.reloadInputViews()
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        // Mac: the docked bar persists in the pane (focus hops between cells would
        // otherwise flicker it); on touch platforms detach as before.
        if keyboardAccessoryView != nil, isMacRuntimeHost() == false {
            textView.inputAccessoryView = nil
        }
		dismissedTagStart = nil
		if tagSuggestions.isEmpty == false { showTagSuggestions([]) }
		if isApplyingInlineTagAttributes { return }
		if isApplyingInlineLinkAttributes { return }
		if isApplyingInlineChecklistAttributes { return }
		applyInlineChecklistAttributesIfNeeded(preservingSelection: textView.selectedRange)
		applyInlineTagAttributesIfNeeded(preservingSelection: textView.selectedRange)
		applyInlineLinkAttributesIfNeeded(preservingSelection: textView.selectedRange)
    }

	/// Selection enforced for a short window after a programmatic caret placement
	/// (split/merge focus). Any selection change in the window — UIKit's async caret
	/// restoration on focus, inline-attribute passes, table updates — is corrected
	/// back to the target, because every change lands in textViewDidChangeSelection.
	private var enforcedSelection: NSRange?
	private var enforcedSelectionDeadline: CFTimeInterval = 0

	func enforceSelection(_ range: NSRange, for duration: TimeInterval = 0.35) {
		let length = textView.attributedText.length
		var location = min(max(range.location, 0), length)
		if style == .checkbox { location = max(location, min(4, length)) }
		let target = NSRange(location: location, length: 0)
		enforcedSelection = target
		enforcedSelectionDeadline = CACurrentMediaTime() + duration
		textView.selectedRange = target
	}

	func clearEnforcedSelection() {
		enforcedSelection = nil
	}

    func textViewDidChangeSelection(_ textView: UITextView) {
        if style == .code { return }
        if isSelectionMode { return }
		if let enforced = enforcedSelection {
			if CACurrentMediaTime() < enforcedSelectionDeadline {
				if textView.selectedRange != enforced {
					textView.selectedRange = enforced
					return
				}
			} else {
				enforcedSelection = nil
			}
		}
		if isApplyingInlineChecklistAttributes { return }
		if isApplyingInlineTagAttributes { return }
		if isApplyingInlineLinkAttributes { return }
		if isApplyingBaseTextAttributes { return }
		updateAutocapitalizationForTagContext()
		updateTagSuggestions()
		// Markdown links are left literal while the caret is inside them; the moment
		// the caret moves out (a tap elsewhere, arrow keys) they must become links
		// without waiting for the next keystroke.
		if textView.markedTextRange == nil, textView.attributedText.string.contains("](") {
			if applyInlineLinkAttributesIfNeeded(preservingSelection: textView.selectedRange) {
				delegate?.blockCell(self, didChangeText: textView.attributedText)
			}
		}
		if style == .checkbox {
			let length = textView.attributedText.length
			// Keep the selection out of the hidden "[ ] " prefix (first 4 chars) but
			// PRESERVE its length — collapsing to length 0 here would kill double-tap
			// word selection and drag selection inside the checkbox text.
			let sel = textView.selectedRange
			let start = min(max(sel.location, 4), length)
			let end = min(max(sel.location + sel.length, 4), length)
			let clamped = NSRange(location: start, length: max(0, end - start))
			if sel != clamped {
				textView.selectedRange = clamped
				return
			}

			let shouldRefreshInlineChecklist = textView.attributedText.length >= 4
				&& textView.attributedText.attribute(.appInlineCheckboxHidden, at: 0, effectiveRange: nil) == nil
			if shouldRefreshInlineChecklist {
				applyInlineChecklistAttributesIfNeeded(preservingSelection: textView.selectedRange)
			}

			let ns = textView.attributedText.string as NSString
			let isChecked: Bool = {
				guard ns.length >= 2 else { return false }
				return ns.substring(with: NSRange(location: 1, length: 1)).lowercased() == "x"
			}()

			let baseFont = textView.font ?? UIFont.preferredFont(forTextStyle: .body)
			var typing = textView.typingAttributes
			typing[.font] = baseFont
			typing.removeValue(forKey: .foregroundColor)
			// The hidden "[ ] " prefix carries a negative kern to cancel its width;
			// a typed character must never inherit it, or every glyph is pulled back
			// over the previous one.
			typing.removeValue(forKey: .kern)
			textView.typingAttributes = typing
			clearLinkTypingAttributesIfEmpty()
			updateKeyboardAccessoryState()
			return
		}

        let length = textView.attributedText.length
		if length == 0 {
			var typing = textView.typingAttributes
			typing[.font] = resolvedBaseFontForCurrentStyle()
			textView.typingAttributes = typing
			clearLinkTypingAttributesIfEmpty()
			if isInlineTypingActive() {
				applyTransientTypingAttributes()
			} else {
				enforcePlainTypingAfterWhitespaceIfNeeded()
			}
			updateKeyboardAccessoryState()
			return
		}

        let sel = textView.selectedRange
        let index = min(max(sel.location, 0), max(length - 1, 0))
		var linkEffectiveRange = NSRange(location: NSNotFound, length: 0)
        let attrs = textView.attributedText.attributes(at: index, effectiveRange: &linkEffectiveRange)

        var typing = textView.typingAttributes
        if let font = attrs[.font] as? UIFont {
            typing[.font] = font
        } else if let font = textView.font {
            typing[.font] = font
        }

		let hasLinkHere = attrs[.link] != nil || attrs[.appInlineLinkUrl] != nil || attrs[.appInlineNoteLinkId] != nil
		let isCaretAtLinkBoundary: Bool = {
			guard sel.length == 0 else { return false }
			guard linkEffectiveRange.location != NSNotFound else { return false }
			let upper = linkEffectiveRange.location + linkEffectiveRange.length
			return sel.location == linkEffectiveRange.location || sel.location == upper
		}()

        func carry(_ key: NSAttributedString.Key) {
            if let v = attrs[key] {
                typing[key] = v
            } else {
                typing.removeValue(forKey: key)
            }
        }

		// A selection that reaches outside the link (select-all, drag across it) is
		// about to be replaced by plain text: what is typed must not inherit the link.
		let selectionSpillsOutOfLink: Bool = {
			guard sel.length > 0, hasLinkHere, linkEffectiveRange.location != NSNotFound else { return false }
			return sel.location < linkEffectiveRange.location || NSMaxRange(sel) > NSMaxRange(linkEffectiveRange)
		}()

		if hasLinkHere && (isCaretAtLinkBoundary || selectionSpillsOutOfLink) {
			typing.removeValue(forKey: .link)
			typing.removeValue(forKey: .appInlineLinkUrl)
			typing.removeValue(forKey: .appInlineNoteLinkId)
		} else {
			carry(.link)
			carry(.appInlineLinkUrl)
			carry(.appInlineNoteLinkId)
		}
		// A freshly typed character must NEVER inherit the auto-link marker: the
		// detection pass would then find a marked range it has to clean up, decide
		// the string changed and reassign attributedText mid-keystroke — which
		// resets the text input session and duplicates what you are typing.
		// Detection re-applies the marker itself when the character is part of a link.
		typing.removeValue(forKey: .appInlineAutoLink)
		// What is typed next to a location chip is ordinary text, never part of the chip.
		typing.removeValue(forKey: .attachment)
		typing.removeValue(forKey: .appInlineLocationLabel)
		// Same for the checkbox prefix kern (see the checkbox branch above).
		typing.removeValue(forKey: .kern)

        carry(.appInlineBold)
        carry(.appInlineItalic)
        carry(.appInlineCode)
        carry(.appInlineStrike)

        textView.typingAttributes = typing
        if isInlineTypingActive() {
            applyTransientTypingAttributes()
        } else {
            enforcePlainTypingAfterWhitespaceIfNeeded()
        }
        updateKeyboardAccessoryState()
    }
    
    func textView(
        _ textView: UITextView,
        shouldChangeTextIn range: NSRange,
        replacementText text: String
    ) -> Bool {
		// Real user input lifts any programmatic caret enforcement immediately.
		clearEnforcedSelection()
		if isDividerBlock() {
			if text == "\n" {
				delegate?.blockCell(self, didTrigger: .enterAtTheEnd(string: textView.attributedText, range: range))
				return false
			}
			if text.isEmpty {
				delegate?.blockCell(self, didTrigger: .delete)
				return false
			}
			delegate?.blockCell(self, didTrigger: .insertNewBlockWithText(text: text))
			return false
		}

		if style == .checkbox, text.isEmpty {
			let full = textView.attributedText.string as NSString
			let prefixLen = 4
			let remainder: String = {
				if full.length <= prefixLen { return "" }
				return full.substring(from: prefixLen)
			}()
			let isEffectivelyEmpty = remainder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			if range.location < prefixLen {
				if isEffectivelyEmpty {
					style = .text
					let baseFont = textView.font ?? UIFont.preferredFont(forTextStyle: .body)
					textView.attributedText = NSAttributedString(string: "", attributes: [.font: baseFont])
					textView.selectedRange = NSRange(location: 0, length: 0)
					var typing = textView.typingAttributes
					typing[.font] = baseFont
					typing.removeValue(forKey: .foregroundColor)
					typing.removeValue(forKey: .kern)
					textView.typingAttributes = typing
					applyStyle()
					lastTextWasEmpty = true
					updatePlaceholderVisibility()
					updateDividerVisibility()
					updateKeyboardAccessoryState()
					delegate?.blockCell(self, didTrigger: .markdownTurnInto(style: .text, text: NSAttributedString(string: "")))
				} else {
					// Backspace at the visible start of a checkbox with content:
					// remove the checkbox and demote the block to plain text.
					let remainderAttr = textView.attributedText.attributedSubstring(
						from: NSRange(location: prefixLen, length: full.length - prefixLen)
					)
					let cleaned = NSMutableAttributedString(attributedString: remainderAttr)
					let fullRange = NSRange(location: 0, length: cleaned.length)
					// Match the sanitize in configure() so the follow-up reconfigure
					// sees identical text and leaves the caret alone.
					cleaned.removeAttribute(.foregroundColor, range: fullRange)
					cleaned.removeAttribute(.appInlineCheckboxHidden, range: fullRange)
					cleaned.removeAttribute(.appInlineCheckboxDimmed, range: fullRange)
					cleaned.enumerateAttribute(.appInlineCheckboxAutoStrike, in: fullRange, options: []) { value, r, _ in
						if value != nil {
							cleaned.removeAttribute(.strikethroughStyle, range: r)
							cleaned.removeAttribute(.appInlineCheckboxAutoStrike, range: r)
						}
					}
					style = .text
					textView.attributedText = cleaned
					enforceSelection(NSRange(location: 0, length: 0))
					let baseFont = textView.font ?? UIFont.preferredFont(forTextStyle: .body)
					var typing = textView.typingAttributes
					typing[.font] = baseFont
					typing.removeValue(forKey: .foregroundColor)
					typing.removeValue(forKey: .kern)
					textView.typingAttributes = typing
					applyStyle()
					lastTextWasEmpty = false
					updatePlaceholderVisibility()
					updateDividerVisibility()
					updateKeyboardAccessoryState()
					delegate?.blockCell(self, didTrigger: .markdownTurnInto(style: .text, text: cleaned))
				}
				return false
			}
		}

		if style != .code, text == "-" {
			let updated = NSMutableAttributedString(attributedString: textView.attributedText)
			updated.replaceCharacters(in: range, with: "-")
			let trimmed = updated.string.trimmingCharacters(in: .whitespacesAndNewlines)
			if trimmed == "---" || trimmed == "----" {
				textView.attributedText = updated
				textView.selectedRange = NSRange(location: range.location + 1, length: 0)
				updateKeyboardAccessoryState()
				delegate?.blockCell(self, didTrigger: .insertDivider)
				return false
			}
		}

        if (style == .title || style == .description || style == .heading3 || style == .heading4 || style == .heading5 || style == .heading6),
           text.isEmpty,
           range.location == 0,
           range.length == 0,
           textView.attributedText.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            lastTextWasEmpty = true
            delegate?.blockCell(self, didTrigger: .markdownTurnInto(style: .text, text: NSAttributedString(string: "")))
            return false
        }

        if style == .code, text == "\n" {
            let full = textView.attributedText.string as NSString
            let isAtEnd = range.location == full.length
            let prevNewlineRange = full.range(of: "\n", options: .backwards, range: NSRange(location: 0, length: range.location))
            let lineStart = prevNewlineRange.location != NSNotFound ? prevNewlineRange.location + prevNewlineRange.length : 0
            let isCurrentLineEmpty = range.location == lineStart
            
            if isAtEnd && isCurrentLineEmpty {
                delegate?.blockCell(self, didTrigger: .enterAtTheEnd(string: textView.attributedText, range: range))
                return false
            }
            
            let updated = NSMutableAttributedString(attributedString: textView.attributedText)
            updated.replaceCharacters(in: range, with: "\n")
            applyCodeAttributes(to: updated)
            
            textView.attributedText = updated
            textView.selectedRange = NSRange(location: range.location + 1, length: 0)
            updateKeyboardAccessoryState()
            delegate?.blockCell(self, didChangeText: updated)
            return false
        }

		if style != .code, text != "\n", (text.contains("\n") || text.contains("\r")) {
			delegate?.blockCell(self, didTrigger: .pasteMultiline(text: text, range: range))
			return false
		}
        
        if let change = inlineMarkdownChange(textView: textView, replacementText: text, range: range) {
            textView.attributedText = change.text
            textView.selectedRange = change.focusRange
			applyInlineChecklistAttributesIfNeeded(preservingSelection: change.focusRange)
			applyInlineTagAttributesIfNeeded(preservingSelection: change.focusRange)
			applyInlineLinkAttributesIfNeeded(preservingSelection: change.focusRange)
            updateKeyboardAccessoryState()
            delegate?.blockCell(self, didChangeText: change.text)
            return false
        }
        if let action = KeyboardAction.build(attributedText: textView.attributedText, range: range, replacement: text) {
            delegate?.blockCell(self, didTrigger: action)
            return false
        }

		if shouldExitLinkTypingOnWhitespace(range: range, replacementText: text) {
			clearLinkTypingAttributes()
		}

		// Only take over insertion for active inline bold/italic typing. Heading styles used to
		// be forced through here too, but manual insertion reassigns `attributedText` on every
		// keystroke, which resets the text-input session — that flickered the shift key and let
		// autocorrect inject characters. Their font comes from typingAttributes, so plain
		// insertion handles them correctly.
		if style != .code, text != "\n", text.isEmpty == false, isInlineTypingActive() {
			applyManualInsert(text: text, range: range)
			return false
		}

        return true
    }

	private func resolvedBaseFontForCurrentStyle() -> UIFont {
		func scaled(_ font: UIFont, textStyle: UIFont.TextStyle) -> UIFont {
			UIFontMetrics(forTextStyle: textStyle).scaledFont(for: font)
		}

		switch style {
		case .title:
			return scaled(UIFont.appSpaceGrotesk(size: 32, weight: .bold), textStyle: .largeTitle)
		case .description:
			return scaled(UIFont.appSpaceGrotesk(size: 26, weight: .bold), textStyle: .title2)
		case .heading3:
			return scaled(UIFont.appSpaceGrotesk(size: 22, weight: .semibold), textStyle: .title3)
		case .heading4:
			return scaled(UIFont.appSpaceGrotesk(size: 19, weight: .semibold), textStyle: .headline)
		case .heading5:
			return scaled(UIFont.appSpaceGrotesk(size: 17, weight: .medium), textStyle: .subheadline)
		case .heading6:
			return scaled(UIFont.appSpaceGrotesk(size: 15, weight: .medium), textStyle: .callout)
		case .code:
			return UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont.monospacedSystemFont(ofSize: 17, weight: .regular))
		default:
			return scaled(UIFont.appDMSans(size: 17, weight: .regular), textStyle: .body)
		}
	}

	/// The middle of the first line of text, from the top of the row.
	var firstLineCenterY: CGFloat {
		7 + resolvedBaseFontForCurrentStyle().lineHeight / 2
	}

	private func applyManualInsert(text: String, range: NSRange) {
		let current = textView.attributedText ?? NSAttributedString(string: "")
		let updated = NSMutableAttributedString(attributedString: current)

		var attrs = textView.typingAttributes
		let baseFont = resolvedBaseFontForCurrentStyle()
		var desiredTraits: UIFontDescriptor.SymbolicTraits = []
		if transientBoldMode { desiredTraits.insert(.traitBold) }
		if transientItalicMode { desiredTraits.insert(.traitItalic) }
		attrs[.font] = desiredTraits.isEmpty ? baseFont : baseFont.withTraits(desiredTraits)
		attrs[.appInlineBold] = transientBoldMode ? true : nil
		attrs[.appInlineItalic] = transientItalicMode ? true : nil

		updated.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: attrs))
		textView.attributedText = updated
		let newLocation = range.location + (text as NSString).length
		textView.selectedRange = NSRange(location: newLocation, length: 0)
		didExternallySetText(preservingSelection: textView.selectedRange)
		delegate?.blockCell(self, didChangeText: textView.attributedText)
	}
    
    override func setSelected(_ selected: Bool, animated: Bool) {
        super.setSelected(selected, animated: animated)
        updateSelectionAppearance()
    }

	@objc
	private func didTapTextView(_ recognizer: UITapGestureRecognizer) {
		guard recognizer.state == .ended else { return }
		guard isSelectionMode == false else { return }

		let location = recognizer.location(in: textView)
		let index = characterIndex(at: location)
		guard index != NSNotFound else { return }
		guard index >= 0, index < textView.attributedText.length else { return }

		let attrs = textView.attributedText.attributes(at: index, effectiveRange: nil)
		if let url = BlockCell.tappableURL(in: attrs) {
			delegate?.blockCell(self, didTapURL: url)
			return
		}

		if style == .checkbox {
			if textView.isFirstResponder == false {
				textView.becomeFirstResponder()
			}
			// Place the caret where tapped (never in the hidden prefix), but don't
			// disturb an active selection — otherwise a double-tap word selection is
			// collapsed the instant the single-tap recognizer fires.
			if textView.selectedRange.length == 0 {
				let target = min(max(index, 4), textView.attributedText.length)
				textView.selectedRange = NSRange(location: target, length: 0)
			}
			updateKeyboardAccessoryState()
		}
	}

	@objc
	private func didTapCheckbox() {
		guard isSelectionMode == false else { return }
		guard style == .checkbox else { return }
		clearEnforcedSelection()

		let current = textView.attributedText ?? NSAttributedString(string: "")
		let updated = NSMutableAttributedString(attributedString: current)
		var sel = textView.selectedRange

		if let baseFont = textView.font {
			var missingFontRanges: [NSRange] = []
			updated.enumerateAttribute(.font, in: NSRange(location: 0, length: updated.length), options: []) { value, range, _ in
				if value == nil {
					missingFontRanges.append(range)
				}
			}
			for range in missingFontRanges {
				updated.addAttribute(.font, value: baseFont, range: range)
			}
		}

		let ns = updated.string as NSString
		if ns.length >= 6, (ns.hasPrefix("- ") || ns.hasPrefix("* ")) {
			let checkboxPrefix = ns.substring(with: NSRange(location: 2, length: 4)).lowercased()
			if checkboxPrefix == "[ ] " || checkboxPrefix == "[x] " {
				updated.deleteCharacters(in: NSRange(location: 0, length: 2))
				sel = NSRange(location: max(sel.location - 2, 0), length: 0)
			}
		}

		let ns2 = updated.string as NSString
		let prefixLen = 4
		if ns2.length < prefixLen || !(ns2.hasPrefix("[ ] ") || ns2.lowercased.hasPrefix("[x] ")) {
			updated.replaceCharacters(in: NSRange(location: 0, length: 0), with: "[ ] ")
			sel = NSRange(location: sel.location + prefixLen, length: 0)
		}

		if updated.length >= 2 {
			let flagRange = NSRange(location: 1, length: 1)
			let flag = (updated.string as NSString).substring(with: flagRange).lowercased()
			updated.replaceCharacters(in: flagRange, with: flag == "x" ? " " : "x")
		}

		textView.attributedText = updated
		textView.selectedRange = NSRange(location: max(sel.location, prefixLen), length: 0)
		applyInlineChecklistAttributesIfNeeded(preservingSelection: textView.selectedRange)
		applyInlineTagAttributesIfNeeded(preservingSelection: textView.selectedRange)
		applyInlineLinkAttributesIfNeeded(preservingSelection: textView.selectedRange)
		updateKeyboardAccessoryState()
		delegate?.blockCell(self, didChangeText: textView.attributedText)
	}

	override func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
		guard isSelectionMode == false else { return false }

		let location = touch.location(in: textView)
		let index = characterIndex(at: location)
		guard index != NSNotFound else { return false }
		guard index >= 0, index < textView.attributedText.length else { return false }

		let attrs = textView.attributedText.attributes(at: index, effectiveRange: nil)
		return BlockCell.tappableURL(in: attrs) != nil
	}

	/// The URL a tap at these attributes opens: the `.link` of an ordinary link, or the
	/// stored URL of a location chip (which carries no `.link`, so the text view does not
	/// paint link styling over it).
	static func tappableURL(in attrs: [NSAttributedString.Key: Any]) -> URL? {
		if let u = attrs[.link] as? URL { return u }
		if let s = attrs[.link] as? String { return URL(string: s) }
		guard attrs[.appInlineLocationLabel] != nil else { return nil }
		if let s = attrs[.appInlineLinkUrl] as? String { return URL(string: s) }
		return attrs[.appInlineLinkUrl] as? URL
	}

	override func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
		true
	}

	private func characterIndex(at location: CGPoint) -> Int {
		let manager = textView.layoutManager
		let container = textView.textContainer
		var point = location
		point.x -= textView.textContainerInset.left
		point.y -= textView.textContainerInset.top

		let glyphIndex = manager.glyphIndex(for: point, in: container)
		let rect = manager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1), in: container)
		guard rect.contains(point) else { return NSNotFound }
		return manager.characterIndexForGlyph(at: glyphIndex)
	}
    
    /// Location chips are drawn with the colours of the current appearance; redraw them
    /// when light and dark switch.
    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else { return }
        let length = textView.attributedText.length
        guard length > 0 else { return }
        var hasChip = false
        textView.attributedText.enumerateAttribute(.appInlineLocationLabel, in: NSRange(location: 0, length: length), options: []) { value, _, stop in
            if value != nil { hasChip = true; stop.pointee = true }
        }
        guard hasChip else { return }
        textView.layoutManager.invalidateDisplay(forCharacterRange: NSRange(location: 0, length: length))
        textView.setNeedsDisplay()
    }

    private func updateSelectionAppearance() {
        if isSelectionMode && isSelected {
            cardView.layer.borderWidth = 2
            cardView.layer.borderColor = UIColor.appAccent.cgColor
            cardView.backgroundColor = UIColor.appAccent.withAlphaComponent(0.06)
        } else {
            cardView.layer.borderWidth = 0
            cardView.layer.borderColor = nil
            if style == .code {
                cardView.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.8)
            } else {
                cardView.backgroundColor = .clear
            }
        }
    }
    
    private func applyStyle() {
        func scaled(_ font: UIFont, textStyle: UIFont.TextStyle) -> UIFont {
            UIFontMetrics(forTextStyle: textStyle).scaledFont(for: font)
        }
        
        switch style {
        case .title:
            let font = scaled(UIFont.appSpaceGrotesk(size: 32, weight: .bold), textStyle: .largeTitle)
            textView.font = font
            textView.typingAttributes[.font] = font
            prefixLabel.text = ""
			prefixLabel.isHidden = true
			checkboxButton.isHidden = true
			prefixContainer.isHidden = true
            prefixWidthConstraint?.constant = 0
        case .description:
            let font = scaled(UIFont.appSpaceGrotesk(size: 26, weight: .bold), textStyle: .title2)
            textView.font = font
            textView.typingAttributes[.font] = font
            prefixLabel.text = ""
			prefixLabel.isHidden = true
			checkboxButton.isHidden = true
			prefixContainer.isHidden = true
            prefixWidthConstraint?.constant = 0
        case .heading3:
            let font = scaled(UIFont.appSpaceGrotesk(size: 22, weight: .semibold), textStyle: .title3)
            textView.font = font
            textView.typingAttributes[.font] = font
            prefixLabel.text = ""
			prefixLabel.isHidden = true
			checkboxButton.isHidden = true
			prefixContainer.isHidden = true
            prefixWidthConstraint?.constant = 0
        case .heading4:
            let font = scaled(UIFont.appSpaceGrotesk(size: 19, weight: .semibold), textStyle: .headline)
            textView.font = font
            textView.typingAttributes[.font] = font
            prefixLabel.text = ""
			prefixLabel.isHidden = true
			checkboxButton.isHidden = true
			prefixContainer.isHidden = true
            prefixWidthConstraint?.constant = 0
        case .heading5:
            let font = scaled(UIFont.appSpaceGrotesk(size: 17, weight: .medium), textStyle: .subheadline)
            textView.font = font
            textView.typingAttributes[.font] = font
            prefixLabel.text = ""
			prefixLabel.isHidden = true
			checkboxButton.isHidden = true
			prefixContainer.isHidden = true
            prefixWidthConstraint?.constant = 0
        case .heading6:
            let font = scaled(UIFont.appSpaceGrotesk(size: 15, weight: .medium), textStyle: .callout)
            textView.font = font
            textView.typingAttributes[.font] = font
            prefixLabel.text = ""
			prefixLabel.isHidden = true
			checkboxButton.isHidden = true
			prefixContainer.isHidden = true
            prefixWidthConstraint?.constant = 0
        case .code:
            let mono = scaled(UIFont.monospacedSystemFont(ofSize: 17, weight: .regular), textStyle: .body)
            textView.font = mono
            textView.typingAttributes[.font] = mono
            if let attr = textView.attributedText, attr.length > 0 {
                let updated = NSMutableAttributedString(attributedString: attr)
                applyCodeAttributes(to: updated)
                textView.attributedText = updated
            }
            prefixLabel.text = ""
			prefixLabel.isHidden = true
			checkboxButton.isHidden = true
			prefixContainer.isHidden = true
            prefixWidthConstraint?.constant = 0
        case .listBullet:
            let font = scaled(UIFont.appDMSans(size: 17, weight: .regular), textStyle: .body)
            textView.font = font
            textView.typingAttributes[.font] = font
            prefixLabel.text = "•"
			prefixLabel.isHidden = false
			checkboxButton.isHidden = true
			prefixContainer.isHidden = false
            prefixWidthConstraint?.constant = 22
        case .toggle, .toggleHeader:
            let font = scaled(UIFont.appDMSans(size: 17, weight: .regular), textStyle: .body)
            textView.font = font
            textView.typingAttributes[.font] = font
            prefixLabel.text = "▸"
			prefixLabel.isHidden = false
			checkboxButton.isHidden = true
			prefixContainer.isHidden = false
            prefixWidthConstraint?.constant = 22
        case .text:
            let font = scaled(UIFont.appDMSans(size: 17, weight: .regular), textStyle: .body)
            textView.font = font
            textView.typingAttributes[.font] = font
            prefixLabel.text = ""
			prefixLabel.isHidden = true
			checkboxButton.isHidden = true
			prefixContainer.isHidden = true
            prefixWidthConstraint?.constant = 0
		case .checkbox:
			let font = scaled(UIFont.appDMSans(size: 17, weight: .regular), textStyle: .body)
			textView.font = font
			textView.typingAttributes[.font] = font
			prefixLabel.text = ""
			prefixLabel.isHidden = true
			checkboxButton.isHidden = false
			prefixContainer.isHidden = false
			prefixWidthConstraint?.constant = 26
			checkboxLineHeightConstraint?.constant = ceil(font.lineHeight)
			if let config = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold) as UIImage.SymbolConfiguration? {
				checkboxButton.setPreferredSymbolConfiguration(config, forImageIn: .normal)
			}
        }
        checkboxLineHeightConstraint?.isActive = (style == .checkbox)
        
        // Setting `textView.font` above drops `.foregroundColor` from typingAttributes; restore
        // it so freshly typed characters are already coloured and the base-attributes pass never
        // has to rewrite the string mid-keystroke (which would reset the input session).
        textView.typingAttributes[.foregroundColor] = baseTextColor()

        if style != .code {
            rebaseInlineFonts()
        }
        prefixLabel.font = textView.font
        placeholderLabel.font = textView.font
        if let font = textView.font {
            minTextViewHeightConstraint?.constant = ceil(font.lineHeight + 2)
			prefixHeightConstraint?.constant = ceil(font.lineHeight + 2)
        }
        updateKeyboardAccessoryState()
    }

    private func rebaseInlineFonts() {
        guard let current = textView.attributedText, current.length > 0 else { return }
        guard let baseFont = textView.font else { return }

        func boolAttr(_ attrs: [NSAttributedString.Key: Any], _ key: NSAttributedString.Key) -> Bool {
            if let b = attrs[key] as? Bool { return b }
            if let n = attrs[key] as? NSNumber { return n.boolValue }
            return false
        }

        func isMonospaced(_ font: UIFont) -> Bool {
            let traits = font.fontDescriptor.symbolicTraits
            if traits.contains(.traitMonoSpace) { return true }
            let name = (font.fontName + " " + font.familyName).lowercased()
            return name.contains("mono")
        }

		func weightValue(_ font: UIFont) -> CGFloat {
			let traits = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
			if let n = traits?[.weight] as? NSNumber { return CGFloat(truncating: n) }
			if let c = traits?[.weight] as? CGFloat { return c }
			return UIFont.Weight.regular.rawValue
		}

		func slantValue(_ font: UIFont) -> CGFloat {
			let traits = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
			if let n = traits?[.slant] as? NSNumber { return CGFloat(truncating: n) }
			if let c = traits?[.slant] as? CGFloat { return c }
			return 0
		}

        let fullRange = NSRange(location: 0, length: current.length)
        let updated = NSMutableAttributedString(attributedString: current)

        updated.enumerateAttributes(in: fullRange, options: []) { attrs, range, _ in
            let existing = (attrs[.font] as? UIFont) ?? baseFont

            let named = existing.fontName.lowercased()
            let traits = existing.fontDescriptor.symbolicTraits
			let weight = weightValue(existing)
			let slant = slantValue(existing)

            let inlineCode = boolAttr(attrs, .appInlineCode) || isMonospaced(existing)
            let inlineBold = boolAttr(attrs, .appInlineBold) || traits.contains(.traitBold) || named.contains("bold") || named.contains("semibold") || named.contains("demibold") || named.contains("heavy") || named.contains("black") || weight >= UIFont.Weight.semibold.rawValue
            let inlineItalic = boolAttr(attrs, .appInlineItalic) || traits.contains(.traitItalic) || named.contains("italic") || named.contains("oblique") || abs(slant) > 0.01

            if inlineCode {
                let mono = UIFont.monospacedSystemFont(ofSize: baseFont.pointSize, weight: .regular)
                updated.addAttribute(.font, value: mono, range: range)
                return
            }

            var desiredTraits: UIFontDescriptor.SymbolicTraits = []
            if inlineBold { desiredTraits.insert(.traitBold) }
            if inlineItalic { desiredTraits.insert(.traitItalic) }
            updated.addAttribute(.font, value: baseFont.withTraits(desiredTraits), range: range)
        }

        textView.attributedText = updated
    }

    private func updatePlaceholderVisibility() {
        let isEmpty = textView.attributedText.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		let documentAllows = delegate?.editorShowsPlaceholder ?? true
        placeholderLabel.isHidden = !isFirstBlock || !isEmpty || isSelectionMode || !documentAllows
    }

	/// Re-evaluates the placeholder after a structural change elsewhere in the note
	/// (a block added below, or the note shrinking back to one block).
	func refreshPlaceholderVisibility() {
		updatePlaceholderVisibility()
	}

	private func isDividerBlock() -> Bool {
		guard style == .text else { return false }
		let trimmed = textView.attributedText.string.trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed == "---" || trimmed == "----"
	}

	private func updateDividerVisibility() {
		let isDivider = isDividerBlock()
		dividerView.isHidden = !isDivider
		if isDivider {
			dividerView.backgroundColor = traitCollection.userInterfaceStyle == .dark
				? UIColor.white.withAlphaComponent(0.22)
				: UIColor.separator
		} else {
			dividerView.backgroundColor = .separator
		}
		textView.isHidden = false
		textView.alpha = isDivider ? 0.01 : 1
		textView.tintColor = isDivider ? .clear : .appAccent
		if isDivider {
			minTextViewHeightConstraint?.constant = 0
		} else if let font = textView.font {
			minTextViewHeightConstraint?.constant = ceil(font.lineHeight + 2)
		}
		stack.alignment = .top
		if isDivider {
			placeholderLabel.isHidden = true
		}

		textView.isEditable = !isSelectionMode
		textView.isUserInteractionEnabled = !isSelectionMode
	}

    private func boolAttr(_ attrs: [NSAttributedString.Key: Any], _ key: NSAttributedString.Key) -> Bool {
        if let b = attrs[key] as? Bool { return b }
        if let n = attrs[key] as? NSNumber { return n.boolValue }
        return false
    }

    private func isInlineTypingActive() -> Bool {
        if style == .code { return false }
        return transientBoldMode || transientItalicMode
    }

	func toggleBold() {
		guard style != .code else { return }
		let selection = textView.selectedRange
		if selection.length == 0 {
			toggleInlineTypingBold()
			return
		}
		toggleInlineMarkup(kind: .bold, selection: selection)
	}

	func toggleItalic() {
		guard style != .code else { return }
		let selection = textView.selectedRange
		if selection.length == 0 {
			toggleInlineTypingItalic()
			return
		}
		toggleInlineMarkup(kind: .italic, selection: selection)
	}

	// MARK: - Inline links

	/// Links are inline formatting: code blocks and dividers never carry them.
	var supportsInlineLinks: Bool {
		style != .code && isDividerBlock() == false
	}

	/// The link button / ⌘K: with a selection, ask for the URL and link the selected
	/// text; with a bare caret, drop the `[text](url)` markdown in with the label
	/// placeholder selected so typing replaces it. The markdown stays literal while the
	/// caret is inside it (see `applyInlineLinkAttributesIfNeeded`) and becomes a real
	/// link as soon as the caret leaves.
	func insertLinkAction() {
		guard isSelectionMode == false else { return }
		guard supportsInlineLinks else { return }
		let selection = textView.selectedRange
		if selection.length > 0 {
			presentLinkPrompt(for: selection)
			return
		}
		insertLinkPlaceholder(at: selection.location)
	}

	private func insertLinkPlaceholder(at location: Int) {
		let current = textView.attributedText ?? NSAttributedString(string: "")
		let insertAt = min(max(location, style == .checkbox ? min(4, current.length) : 0), current.length)
		let label = L.t("editor.link.placeholder.text")
		let placeholder = "[\(label)](url)"

		var typing = textView.typingAttributes
		typing[.font] = resolvedBaseFontForCurrentStyle()
		for key in [NSAttributedString.Key.link, .appInlineLinkUrl, .appInlineNoteLinkId, .appInlineAutoLink, .kern, .foregroundColor] {
			typing.removeValue(forKey: key)
		}

		let updated = NSMutableAttributedString(attributedString: current)
		updated.replaceCharacters(in: NSRange(location: insertAt, length: 0), with: NSAttributedString(string: placeholder, attributes: typing))
		let labelRange = NSRange(location: insertAt + 1, length: (label as NSString).length)

		isApplyingInlineLinkAttributes = true
		textView.attributedText = updated
		textView.selectedRange = labelRange
		isApplyingInlineLinkAttributes = false
		textView.typingAttributes = typing

		didExternallySetText(preservingSelection: labelRange)
		delegate?.blockCell(self, didChangeText: textView.attributedText)
	}

	/// Asks for a URL and links `range` with it. The field is prefilled when the
	/// selection already carries a link, so the same button also edits one.
	private func presentLinkPrompt(for range: NSRange) {
		guard let host = hostViewController() else { return }
		guard let current = textView.attributedText, current.length > 0 else { return }
		let bounded = NSIntersectionRange(range, NSRange(location: 0, length: current.length))
		guard bounded.length > 0 else { return }

		let existing: String? = {
			let attrs = current.attributes(at: bounded.location, effectiveRange: nil)
			if let s = attrs[.appInlineLinkUrl] as? String { return s }
			if let u = attrs[.appInlineLinkUrl] as? URL { return u.absoluteString }
			if let u = attrs[.link] as? URL { return u.absoluteString }
			if let s = attrs[.link] as? String { return s }
			return nil
		}()

		let alert = UIAlertController(title: L.t("editor.link.prompt.title"), message: nil, preferredStyle: .alert)
		alert.addTextField { field in
			field.placeholder = "https://example.com"
			field.keyboardType = .URL
			field.textContentType = .URL
			field.autocapitalizationType = .none
			field.autocorrectionType = .no
			field.clearButtonMode = .whileEditing
			field.returnKeyType = .done
			field.text = existing
		}

		let refocus: (NSRange) -> Void = { [weak self] selection in
			guard let self else { return }
			guard self.isSelectionMode == false else { return }
			self.textView.becomeFirstResponder()
			self.enforceSelection(selection)
			if selection.length > 0 { self.textView.selectedRange = selection }
		}

		alert.addAction(UIAlertAction(title: L.t("editor.cancel"), style: .cancel) { _ in
			refocus(bounded)
		})
		let apply = UIAlertAction(title: L.t("editor.link.prompt.apply"), style: .default) { [weak self, weak alert] _ in
			guard let self else { return }
			let raw = alert?.textFields?.first?.text ?? ""
			guard let url = BlockCell.normalizedURL(fromUserInput: raw) else {
				refocus(bounded)
				return
			}
			self.applyLink(url: url, to: bounded)
		}
		alert.addAction(apply)
		alert.preferredAction = apply

		var presenter = host
		while let presented = presenter.presentedViewController { presenter = presented }
		presenter.present(alert, animated: true)
	}

	/// Marks `range` as an external inline link to `url` and leaves the caret right
	/// after it, so what is typed next is plain text.
	func applyLink(url: URL, to range: NSRange) {
		guard supportsInlineLinks else { return }
		guard let current = textView.attributedText, current.length > 0 else { return }
		let bounded = NSIntersectionRange(range, NSRange(location: 0, length: current.length))
		guard bounded.length > 0 else { return }

		let updated = NSMutableAttributedString(attributedString: current)
		updated.removeAttribute(.appInlineAutoLink, range: bounded)
		updated.removeAttribute(.appInlineNoteLinkId, range: bounded)
		updated.removeAttribute(.appInlineLinkHidden, range: bounded)
		updated.addAttribute(.link, value: url, range: bounded)
		updated.addAttribute(.appInlineLinkUrl, value: url.absoluteString, range: bounded)

		let caret = NSRange(location: NSMaxRange(bounded), length: 0)
		isApplyingInlineLinkAttributes = true
		textView.attributedText = updated
		textView.selectedRange = caret
		isApplyingInlineLinkAttributes = false

		var typing = textView.typingAttributes
		typing.removeValue(forKey: .link)
		typing.removeValue(forKey: .appInlineLinkUrl)
		typing.removeValue(forKey: .appInlineNoteLinkId)
		typing.removeValue(forKey: .appInlineAutoLink)
		textView.typingAttributes = typing

		if textView.isFirstResponder == false {
			textView.becomeFirstResponder()
		}
		enforceSelection(caret)
		didExternallySetText(preservingSelection: caret)
		refreshTextRendering(around: bounded.location)
		delegate?.blockCell(self, didChangeText: textView.attributedText)
	}

	/// What the user typed into the link prompt, as a URL: trimmed, and given an
	/// `https://` scheme when none was written. Nil when it cannot be a link.
	static func normalizedURL(fromUserInput raw: String) -> URL? {
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard trimmed.isEmpty == false else { return nil }
		guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
		if trimmed.contains("://") || trimmed.lowercased().hasPrefix("mailto:") || trimmed.lowercased().hasPrefix("tel:") {
			return URL(string: trimmed)
		}
		if trimmed.contains("@"), trimmed.contains(".") {
			return URL(string: "mailto:\(trimmed)")
		}
		guard trimmed.contains(".") else { return nil }
		return URL(string: "https://\(trimmed)")
	}

	/// A pasted string that is exactly one URL (with or without a scheme), or nil.
	static func pastedURL(from string: String) -> URL? {
		let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
		guard trimmed.isEmpty == false else { return nil }
		guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
		if trimmed.contains("://") || trimmed.lowercased().hasPrefix("mailto:") {
			guard let url = URL(string: trimmed), url.scheme != nil else { return nil }
			let scheme = url.scheme?.lowercased() ?? ""
			guard scheme == "http" || scheme == "https" || scheme == "mailto" || scheme == "konuq" else { return nil }
			return url
		}
		let matches = autoLinkMatches(in: trimmed)
		guard matches.count == 1, let only = matches.first else { return nil }
		guard only.range.location == 0, only.range.length == (trimmed as NSString).length else { return nil }
		return only.url
	}

	private func hostViewController() -> UIViewController? {
		var responder: UIResponder? = self
		while let current = responder {
			if let controller = current as? UIViewController { return controller }
			responder = current.next
		}
		return nil
	}

	func setInlineTypingModes(bold: Bool, italic: Bool) {
		guard style != .code else { return }
		transientBoldMode = bold
		transientItalicMode = italic
		applyTransientTypingAttributes()
		delegate?.blockCell(self, didChangeInlineTypingModeBold: transientBoldMode, italic: transientItalicMode)
	}

	func inlineTypingModes() -> (bold: Bool, italic: Bool) {
		(transientBoldMode, transientItalicMode)
	}

	func applyBlockStyleCommand(_ style: TextStyle) {
		guard isSelectionMode == false else { return }
		let text = textView.attributedText ?? NSAttributedString(string: "")
		delegate?.blockCell(self, didTrigger: .markdownTurnInto(style: style, text: text))
	}

	func requestMoveFocusUp() {
		guard isSelectionMode == false else { return }
		delegate?.blockCell(self, didRequestMoveFocus: .up)
	}

	func requestMoveFocusDown() {
		guard isSelectionMode == false else { return }
		delegate?.blockCell(self, didRequestMoveFocus: .down)
	}

    private func toggleInlineTypingBold() {
        guard style != .code else { return }
        transientBoldMode.toggle()
        applyTransientTypingAttributes()
		delegate?.blockCell(self, didChangeInlineTypingModeBold: transientBoldMode, italic: transientItalicMode)
    }

    private func toggleInlineTypingItalic() {
        guard style != .code else { return }
        transientItalicMode.toggle()
        applyTransientTypingAttributes()
		delegate?.blockCell(self, didChangeInlineTypingModeBold: transientBoldMode, italic: transientItalicMode)
    }

	private func isMonospaced(_ font: UIFont) -> Bool {
		let traits = font.fontDescriptor.symbolicTraits
		if traits.contains(.traitMonoSpace) { return true }
		let name = (font.fontName + " " + font.familyName).lowercased()
		return name.contains("mono")
	}

	private func inlineIsCode(_ attrs: [NSAttributedString.Key: Any], font: UIFont) -> Bool {
		boolAttr(attrs, .appInlineCode) || isMonospaced(font)
	}

	private func inlineIsBold(_ attrs: [NSAttributedString.Key: Any], font: UIFont) -> Bool {
		if boolAttr(attrs, .appInlineBold) { return true }
		let traitsDict = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
		let weight: CGFloat = {
			if let n = traitsDict?[.weight] as? NSNumber { return CGFloat(truncating: n) }
			if let c = traitsDict?[.weight] as? CGFloat { return c }
			return UIFont.Weight.regular.rawValue
		}()
		if weight >= UIFont.Weight.semibold.rawValue { return true }
		let named = font.fontName.lowercased()
		let traits = font.fontDescriptor.symbolicTraits
		return traits.contains(.traitBold) || named.contains("bold") || named.contains("semibold") || named.contains("demibold") || named.contains("heavy") || named.contains("black")
	}

	private func inlineIsItalic(_ attrs: [NSAttributedString.Key: Any], font: UIFont) -> Bool {
		if boolAttr(attrs, .appInlineItalic) { return true }
		let traitsDict = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
		let slant: CGFloat = {
			if let n = traitsDict?[.slant] as? NSNumber { return CGFloat(truncating: n) }
			if let c = traitsDict?[.slant] as? CGFloat { return c }
			return 0
		}()
		if abs(slant) > 0.01 { return true }
		let named = font.fontName.lowercased()
		let traits = font.fontDescriptor.symbolicTraits
		return traits.contains(.traitItalic) || named.contains("italic") || named.contains("oblique")
	}

	private func toggleInlineMarkup(kind: InlineKind, selection: NSRange) {
		guard let current = textView.attributedText else { return }
		guard current.length > 0 else { return }
		guard selection.length > 0 else { return }

		let baseFont = resolvedBaseFontForCurrentStyle()
		let bounded = NSIntersectionRange(selection, NSRange(location: 0, length: current.length))
		guard bounded.length > 0 else { return }

		var hasAnyFormatting = false
		var allEnabled = true
		current.enumerateAttributes(in: bounded, options: []) { attrs, range, stop in
			let font = (attrs[.font] as? UIFont) ?? baseFont
			if inlineIsCode(attrs, font: font) { return }
			hasAnyFormatting = true
			switch kind {
			case .bold:
				if inlineIsBold(attrs, font: font) == false { allEnabled = false }
			case .italic:
				if inlineIsItalic(attrs, font: font) == false { allEnabled = false }
			default:
				break
			}
		}

		guard hasAnyFormatting else { return }
		let enable = !allEnabled
		let updated = NSMutableAttributedString(attributedString: current)
		updated.enumerateAttributes(in: bounded, options: []) { attrs, range, _ in
			let font = (attrs[.font] as? UIFont) ?? baseFont
			if inlineIsCode(attrs, font: font) { return }

			let currentBold = inlineIsBold(attrs, font: font)
			let currentItalic = inlineIsItalic(attrs, font: font)

			let nextBold: Bool
			let nextItalic: Bool
			switch kind {
			case .bold:
				nextBold = enable
				nextItalic = currentItalic
			case .italic:
				nextBold = currentBold
				nextItalic = enable
			default:
				return
			}

			var desiredTraits: UIFontDescriptor.SymbolicTraits = []
			if nextBold { desiredTraits.insert(.traitBold) }
			if nextItalic { desiredTraits.insert(.traitItalic) }

			let nextFont = baseFont.withTraits(desiredTraits)
			updated.addAttribute(.font, value: nextFont, range: range)

			if nextBold {
				updated.addAttribute(.appInlineBold, value: true, range: range)
			} else {
				updated.removeAttribute(.appInlineBold, range: range)
			}
			if nextItalic {
				updated.addAttribute(.appInlineItalic, value: true, range: range)
			} else {
				updated.removeAttribute(.appInlineItalic, range: range)
			}
		}

		textView.attributedText = updated
		textView.selectedRange = bounded
		lastTextWasEmpty = updated.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		updatePlaceholderVisibility()
		updateKeyboardAccessoryState()
		refreshTextRendering(around: bounded.location)
		delegate?.blockCell(self, didChangeText: updated)
	}

    private func applyTransientTypingAttributes() {
        var attrs = textView.typingAttributes
        attrs[.appInlineBold] = transientBoldMode ? true : nil
        attrs[.appInlineItalic] = transientItalicMode ? true : nil

		let baseFont = resolvedBaseFontForCurrentStyle()
		var desiredTraits: UIFontDescriptor.SymbolicTraits = []
		if transientBoldMode { desiredTraits.insert(.traitBold) }
		if transientItalicMode { desiredTraits.insert(.traitItalic) }
		attrs[.font] = desiredTraits.isEmpty ? baseFont : baseFont.withTraits(desiredTraits)

        textView.typingAttributes = attrs
        updateKeyboardAccessoryState()
    }

	/// Once a block is emptied the text view keeps the typing attributes of whatever
	/// was deleted last. If that was a link, the first character typed back inherits
	/// the link url and the link pass then re-derives a real link from it, so the
	/// word starts underlined. Strip every link-related key when there is no text.
	private func clearLinkTypingAttributesIfEmpty() {
		let visibleLength: Int = {
			let length = textView.attributedText?.length ?? 0
			return style == .checkbox ? max(0, length - 4) : length
		}()
		guard visibleLength == 0 else { return }
		var typing = textView.typingAttributes
		var changed = false
		for key in [NSAttributedString.Key.link, .appInlineLinkUrl, .appInlineNoteLinkId, .appInlineAutoLink, .appInlineLinkHidden, .underlineStyle, .underlineColor, .foregroundColor] {
			if typing.removeValue(forKey: key) != nil { changed = true }
		}
		if changed { textView.typingAttributes = typing }
	}

    private func enforcePlainTypingAfterWhitespaceIfNeeded() {
        guard style != .code else { return }
        guard transientBoldMode == false, transientItalicMode == false else { return }

        let pos = textView.selectedRange.location
        guard pos > 0 else { return }

        let full = textView.attributedText.string
        guard pos <= full.count else { return }

        let i = full.index(full.startIndex, offsetBy: pos - 1)
        let ch = full[i]
        guard ch.isWhitespace || ch.isNewline else { return }

        var attrs = textView.typingAttributes
        attrs[.appInlineBold] = nil
        attrs[.appInlineItalic] = nil
        attrs[.link] = nil
        attrs[.appInlineLinkUrl] = nil
        attrs[.appInlineNoteLinkId] = nil
        let baseFont = textView.font ?? UIFont.preferredFont(forTextStyle: .body)
        attrs[.font] = baseFont
        textView.typingAttributes = attrs
        refreshTextRendering(around: pos)
    }

	private func shouldExitLinkTypingOnWhitespace(range: NSRange, replacementText text: String) -> Bool {
		guard style != .code else { return false }
		guard range.length == 0 else { return false }
		guard text.isEmpty == false, text.allSatisfy({ $0.isWhitespace && !$0.isNewline }) else { return false }

		let current = textView.attributedText ?? NSAttributedString(string: "")
		guard current.length > 0, range.location > 0, range.location <= current.length else { return false }

		var effectiveRange = NSRange(location: NSNotFound, length: 0)
		let attrs = current.attributes(at: range.location - 1, effectiveRange: &effectiveRange)
		let hasLink = attrs[.link] != nil || attrs[.appInlineLinkUrl] != nil || attrs[.appInlineNoteLinkId] != nil
		guard hasLink, effectiveRange.location != NSNotFound else { return false }

		let upper = effectiveRange.location + effectiveRange.length
		return range.location == upper
	}

	private func clearLinkTypingAttributes() {
		var attrs = textView.typingAttributes
		attrs[.link] = nil
		attrs[.appInlineLinkUrl] = nil
		attrs[.appInlineNoteLinkId] = nil
		textView.typingAttributes = attrs
	}

    private func refreshTextRendering(around location: Int) {
        let length = textView.attributedText.length
        guard length > 0 else { return }
        let start = max(0, location - 4)
        let end = min(length, location + 4)
        let range = NSRange(location: start, length: max(0, end - start))
        textView.layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        textView.layoutManager.invalidateDisplay(forCharacterRange: range)
        textView.setNeedsDisplay()
    }

    private func updateKeyboardAccessoryState() {
        guard let keyboardAccessoryView else { return }
		keyboardAccessoryView.setTrailingMode(delegate?.keyboardTrailingButtonMode ?? .hidden)
		keyboardAccessoryView.setLocationButtonVisible(delegate?.keyboardLocationButtonEnabled ?? false)
		let isDivider = isDividerBlock()
        keyboardAccessoryView.setState(
            isBoldSelected: transientBoldMode,
            isItalicSelected: transientItalicMode,
            isFormattingEnabled: style != .code && !isDivider,
			isLinkEnabled: supportsInlineLinks,
			isPasteEnabled: UIPasteboard.general.hasStrings,
			isCodeBlockEnabled: style != .code && !isDivider,
			isCheckboxEnabled: style != .code && !isDivider,
			isDividerEnabled: true
        )
    }
    
    private func applyCodeAttributes(to text: NSMutableAttributedString) {
        let mono = UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont.monospacedSystemFont(ofSize: 17, weight: .regular))
        text.addAttribute(.font, value: mono, range: NSRange(location: 0, length: text.length))
    }
    
    private struct InlineChange {
        let text: NSAttributedString
        let focusRange: NSRange
    }
    
    private func inlineMarkdownChange(textView: UITextView, replacementText: String, range: NSRange) -> InlineChange? {
        if replacementText.count != 1 { return nil }
        guard replacementText == "`" || replacementText == "_" || replacementText == "*" || replacementText == "~" else {
            return nil
        }
        
        let replacedAttributedText = NSMutableAttributedString(attributedString: textView.attributedText)
        replacedAttributedText.replaceCharacters(in: range, with: replacementText)
        let replacedText = replacedAttributedText.string
        
        var best: (shortcutCount: Int, text: NSMutableAttributedString, focusRange: NSRange)?
        
        for pattern in InlinePattern.all {
            for shortcut in pattern.shortcuts {
                guard replacedText.count >= shortcut.count else { continue }
                guard let endRange = replacedText.findUniqueRangeFor(pattern: shortcut.end, endIndex: replacedText.endIndex) else { continue }
                guard let startRange = replacedText.findUniqueRangeFor(pattern: shortcut.start, endIndex: endRange.lowerBound) else { continue }
                
                let endNSRange = NSRange(endRange, in: replacedText)
                let startNSRange = NSRange(startRange, in: replacedText)
                
                let finalText = NSMutableAttributedString(attributedString: replacedAttributedText)
                finalText.replaceCharacters(in: endNSRange, with: "")
                finalText.replaceCharacters(in: startNSRange, with: "")
                
                let finalRange = NSRange(
                    location: startNSRange.location,
                    length: endNSRange.location - startNSRange.location - startNSRange.length
                )
                
                applyMarkup(pattern: pattern, to: finalText, range: finalRange, baseFont: textView.font)
                
                let focusRange = NSRange(location: finalRange.upperBound, length: 0)
                let candidate = (shortcutCount: shortcut.count, text: finalText, focusRange: focusRange)
                
                if let currentBest = best {
                    if shortcut.count < currentBest.shortcutCount {
                        best = candidate
                    }
                } else {
                    best = candidate
                }
            }
        }
        
        guard let best else { return nil }
        return InlineChange(text: best.text, focusRange: best.focusRange)
    }
    
    private func applyMarkup(pattern: InlinePattern, to text: NSMutableAttributedString, range: NSRange, baseFont: UIFont?) {
        let font = baseFont ?? UIFont.preferredFont(forTextStyle: .body)
        switch pattern.kind {
        case .keyboard:
            let mono = UIFont.monospacedSystemFont(ofSize: font.pointSize, weight: .regular)
            text.addAttribute(.font, value: mono, range: range)
            text.addAttribute(.appInlineCode, value: true, range: range)
        case .italic:
            text.addAttribute(.font, value: font.withTraits(.traitItalic), range: range)
            text.addAttribute(.appInlineItalic, value: true, range: range)
        case .bold:
            text.addAttribute(.font, value: font.withTraits(.traitBold), range: range)
            text.addAttribute(.appInlineBold, value: true, range: range)
        case .strikethrough:
            text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            text.addAttribute(.appInlineStrike, value: true, range: range)
        }
    }
    
    private struct InlineShortcut {
        let start: String
        let end: String
        var count: Int { start.count + end.count }
    }
    
    private enum InlineKind {
        case keyboard
        case italic
        case bold
        case strikethrough
    }
    
    private struct InlinePattern {
        let shortcuts: [InlineShortcut]
        let kind: InlineKind
        
        static let all: [InlinePattern] = [
            InlinePattern(shortcuts: [InlineShortcut(start: "`", end: "`")], kind: .keyboard),
            InlinePattern(shortcuts: [InlineShortcut(start: "_", end: "_"), InlineShortcut(start: "*", end: "*")], kind: .italic),
            InlinePattern(shortcuts: [InlineShortcut(start: "__", end: "__"), InlineShortcut(start: "**", end: "**")], kind: .bold),
            InlinePattern(shortcuts: [InlineShortcut(start: "~~", end: "~~")], kind: .strikethrough)
        ]
    }

	private static func tagColorIndex(for tag: String) -> Int {
		var hash: UInt32 = 2166136261
		for byte in tag.utf8 {
			hash ^= UInt32(byte)
			hash = hash &* 16777619
		}
		return Int(hash % 6) + 1
	}

	/// The host's own colors for the tag, or the theme's palette by a hash of its name.
	static func tagStyle(for tag: String) -> (background: UIColor, text: UIColor) {
		if let style = KonuqEditor.theme.tagStyle?(tag) { return style }
		let background = tagColor(for: tag)
		return (background, tagTextColor(for: background))
	}

	private static func tagColor(for tag: String) -> UIColor {
		let colors = KonuqEditor.theme.tagColors
		guard !colors.isEmpty else { return UIColor.secondarySystemBackground }
		let idx = (tagColorIndex(for: tag) - 1) % colors.count
		return colors[idx]
	}

	private static func tagTextColor(for backgroundColor: UIColor) -> UIColor {
		var r: CGFloat = 0
		var g: CGFloat = 0
		var b: CGFloat = 0
		var a: CGFloat = 0
		guard backgroundColor.getRed(&r, green: &g, blue: &b, alpha: &a) else {
			return KonuqEditor.theme.secondaryText
		}

		let luminance = (0.2126 * r) + (0.7152 * g) + (0.0722 * b)
		if luminance < 0.42 {
			return UIColor.white.withAlphaComponent(0.90)
		}
		return backgroundColor.darker(by: 55) ?? KonuqEditor.theme.secondaryText
	}

	private func baseTextColor() -> UIColor {
		KonuqEditor.theme.primaryText
	}

	private func applyBaseTextAttributesIfNeeded() {
		let baseColor = baseTextColor()
		if textView.textColor != baseColor {
			textView.textColor = baseColor
		}
		// Keep freshly typed characters coloured via typingAttributes so we never have to
		// rewrite the string while the user is typing.
		if (textView.typingAttributes[.foregroundColor] as? UIColor) != baseColor {
			textView.typingAttributes[.foregroundColor] = baseColor
		}

		let storage = textView.textStorage
		guard storage.length > 0 else { return }
		let full = NSRange(location: 0, length: storage.length)

		var missingRanges: [NSRange] = []
		storage.enumerateAttribute(.foregroundColor, in: full, options: []) { value, range, _ in
			if value == nil { missingRanges.append(range) }
		}
		guard !missingRanges.isEmpty else { return }

		// Colour only the uncoloured ranges, in place. Mutating text-storage attributes does not
		// move the caret or reset the text-input session the way reassigning `attributedText`
		// does — reassigning mid-keystroke is what broke autocapitalisation and let autocorrect
		// inject characters, most visibly in heading/title blocks.
		storage.beginEditing()
		for range in missingRanges {
			storage.addAttribute(.foregroundColor, value: baseColor, range: range)
		}
		storage.endEditing()
	}

	/// The text view's own autocapitalization, captured the first time a tag
	/// switches it off so it can be restored when the caret leaves the tag.
	private var autocapitalizationOutsideTags: UITextAutocapitalizationType?

	/// Tags are typed in lowercase: "#" at the start of a sentence would otherwise
	/// make the keyboard capitalize the tag's first letter. While the caret sits in
	/// a tag being typed, autocapitalization is off; Shift still works for a tag
	/// that really wants a capital.
	private func updateAutocapitalizationForTagContext() {
		let outside = autocapitalizationOutsideTags ?? textView.autocapitalizationType
		let wanted: UITextAutocapitalizationType = isCaretInTag() ? .none : outside
		guard textView.autocapitalizationType != wanted else { return }
		if autocapitalizationOutsideTags == nil {
			autocapitalizationOutsideTags = textView.autocapitalizationType
		}
		textView.autocapitalizationType = wanted
		// Traits are read when the keyboard attaches; reloading applies the change
		// to the keyboard already on screen. Deferred past the current edit: a
		// reload inside the delegate callback leaves Shift as the keyboard had
		// already computed it, so "#" from the accessory bar still capitalized.
		DispatchQueue.main.async { [weak self] in
			guard let self, self.textView.isFirstResponder else { return }
			self.textView.reloadInputViews()
			// The keyboard only recomputes Shift when told the text or selection
			// moved; without this nudge it keeps the capital it had chosen.
			self.textView.inputDelegate?.selectionWillChange(self.textView)
			self.textView.inputDelegate?.selectionDidChange(self.textView)
		}
	}

	/// True when the caret (no selection) follows "#" plus zero or more tag
	/// characters, with the "#" not glued to a preceding word. Matches the same
	/// tags as `tagRegex`, plus the bare "#" just typed.
	private func isCaretInTag() -> Bool {
		guard style != .code else { return false }
		let selection = textView.selectedRange
		guard selection.length == 0 else { return false }
		let ns = textView.attributedText.string as NSString
		var index = min(selection.location, ns.length)
		while index > 0 {
			let range = ns.rangeOfComposedCharacterSequence(at: index - 1)
			let character = ns.substring(with: range)
			if character == "#" {
				guard range.location > 0 else { return true }
				let previous = ns.substring(with: ns.rangeOfComposedCharacterSequence(at: range.location - 1))
				return !BlockCell.isTagWordCharacter(previous)
			}
			guard BlockCell.isTagBodyCharacter(character) else { return false }
			index = range.location
		}
		return false
	}

	// MARK: Tag suggestions

	/// Tags offered for the one being typed; empty when the caret is not in a tag.
	private(set) var tagSuggestions: [String] = []
	/// Mac: the suggestion Tab or Return completes.
	private var highlightedTagIndex = 0
	/// Where the "#" sits of a tag whose suggestions Esc closed: they stay closed
	/// until the caret leaves that tag.
	private var dismissedTagStart: Int?

	/// The tag at the caret: where its "#" is, and where its text ends (the caret,
	/// or further when the caret sits inside a word).
	private func tagAtCaret() -> (hash: Int, end: Int)? {
		guard isCaretInTag() else { return nil }
		let ns = textView.attributedText.string as NSString
		let caret = min(textView.selectedRange.location, ns.length)
		var hash = caret
		while hash > 0 {
			let range = ns.rangeOfComposedCharacterSequence(at: hash - 1)
			hash = range.location
			if ns.substring(with: range) == "#" { break }
		}
		var end = caret
		while end < ns.length {
			let range = ns.rangeOfComposedCharacterSequence(at: end)
			guard BlockCell.isTagBodyCharacter(ns.substring(with: range)) else { break }
			end = NSMaxRange(range)
		}
		return (hash, end)
	}

	func updateTagSuggestions() {
		var tags: [String] = []
		let tag = textView.isFirstResponder && textView.markedTextRange == nil && isSelectionMode == false
			? tagAtCaret() : nil
		if let tag {
			if dismissedTagStart != tag.hash {
				dismissedTagStart = nil
				let ns = textView.attributedText.string as NSString
				let caret = min(textView.selectedRange.location, ns.length)
				let query = ns.substring(with: NSRange(location: tag.hash + 1, length: max(0, caret - tag.hash - 1)))
				let local = TagSuggester.tags(in: ns as String, skipping: NSRange(location: tag.hash, length: 0))
				tags = delegate?.blockCell(self, tagSuggestionsFor: query, localTags: local) ?? []
			}
		} else {
			dismissedTagStart = nil
		}
		if tags != tagSuggestions { highlightedTagIndex = 0 }
		showTagSuggestions(tags)
	}

	private func showTagSuggestions(_ tags: [String]) {
		tagSuggestions = tags
		if isMacRuntimeHost() {
			var caret = CGRect.zero
			if let position = textView.selectedTextRange?.end {
				caret = textView.caretRect(for: position)
			}
			delegate?.blockCell(self, showTagSuggestions: tags, highlighted: highlightedTagIndex, caretRect: caret)
		} else {
			keyboardAccessoryView?.setTagSuggestions(tags)
		}
	}

	/// Mac: the table scrolled, so the list follows the caret.
	func refreshTagSuggestionsPosition() {
		guard tagSuggestions.isEmpty == false else { return }
		showTagSuggestions(tagSuggestions)
	}

	func moveTagHighlight(by step: Int) {
		guard tagSuggestions.isEmpty == false else { return }
		highlightedTagIndex = (highlightedTagIndex + step + tagSuggestions.count) % tagSuggestions.count
		showTagSuggestions(tagSuggestions)
	}

	func acceptHighlightedTag() {
		guard tagSuggestions.indices.contains(highlightedTagIndex) else { return }
		completeTag(tagSuggestions[highlightedTagIndex])
	}

	func dismissTagSuggestions() {
		dismissedTagStart = tagAtCaret()?.hash
		showTagSuggestions([])
	}

	/// Replaces the tag at the caret with `tag` and a space. It goes through
	/// `replace(_:withText:)`, the same path as typing: the block's fonts and
	/// inline styles, the undo stack and the note's save all see a normal edit.
	func completeTag(_ tag: String) {
		guard let current = tagAtCaret() else { return }
		let ns = textView.attributedText.string as NSString
		let replaced = NSRange(location: current.hash + 1, length: current.end - current.hash - 1)
		let followedBySpace: Bool = {
			guard current.end < ns.length else { return false }
			let next = ns.substring(with: ns.rangeOfComposedCharacterSequence(at: current.end))
			return next.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
		}()
		guard let start = textView.position(from: textView.beginningOfDocument, offset: replaced.location),
			  let end = textView.position(from: start, offset: replaced.length),
			  let range = textView.textRange(from: start, to: end) else { return }
		textView.replace(range, withText: followedBySpace ? tag : tag + " ")
		if followedBySpace {
			// Step over the space that was already there.
			let after = replaced.location + (tag as NSString).length + 1
			textView.selectedRange = NSRange(location: min(after, textView.attributedText.length), length: 0)
		}
		updateTagSuggestions()
	}

	private static func isTagWordCharacter(_ character: String) -> Bool {
		character.unicodeScalars.contains { scalar in
			scalar == "_" || CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar)
		}
	}

	private static func isTagBodyCharacter(_ character: String) -> Bool {
		let range = NSRange(location: 0, length: (character as NSString).length)
		return tagBodyCharacterRegex.firstMatch(in: character, options: [], range: range) != nil
	}

	private static let tagBodyCharacterRegex = try! NSRegularExpression(
		pattern: "^[\\p{L}\\p{N}_\\-\\p{So}\\p{Sk}\\p{Mn}\\p{Mc}\\p{Cf}]+$",
		options: []
	)

	private func applyInlineTagAttributesIfNeeded(preservingSelection selection: NSRange) {
		guard style != .code else { return }
		guard let current = textView.attributedText else { return }
		guard current.length > 0 else { return }

		let updated = NSMutableAttributedString(attributedString: current)
		let fullRange = NSRange(location: 0, length: updated.length)

		var rangesToClear: [NSRange] = []
		updated.enumerateAttribute(.appInlineTagName, in: fullRange, options: []) { value, range, _ in
			if value != nil {
				rangesToClear.append(range)
			}
		}
		for range in rangesToClear {
			updated.removeAttribute(.backgroundColor, range: range)
			updated.removeAttribute(.underlineStyle, range: range)
			updated.removeAttribute(.underlineColor, range: range)
			updated.removeAttribute(.foregroundColor, range: range)
			updated.removeAttribute(.appInlineTagName, range: range)
			updated.removeAttribute(.appInlineTagFinal, range: range)
		}

		let ns = updated.string as NSString
		let terminators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
		let matches = BlockCell.tagRegex.matches(in: updated.string, options: [], range: NSRange(location: 0, length: ns.length))
		for match in matches {
			guard match.numberOfRanges > 1 else { continue }
			let full = match.range(at: 0)
			let tag = ns.substring(with: match.range(at: 1))

			let end = full.location + full.length
			let isFinal: Bool = {
				if !textView.isFirstResponder { return true }
				if end < ns.length {
					let next = ns.substring(with: NSRange(location: end, length: 1))
					return next.unicodeScalars.allSatisfy { terminators.contains($0) }
				}
				let isCursorInsideTag = selection.location >= full.location && selection.location <= (full.location + full.length)
				return !isCursorInsideTag
			}()

			let (color, textColor) = BlockCell.tagStyle(for: tag)
			if isFinal {
				updated.addAttribute(.backgroundColor, value: color.withAlphaComponent(0.80), range: full)
			} else {
				updated.addAttribute(.backgroundColor, value: color.withAlphaComponent(0.36), range: full)
				updated.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: full)
				updated.addAttribute(.underlineColor, value: color.withAlphaComponent(0.85), range: full)
			}
			updated.addAttribute(.foregroundColor, value: textColor, range: full)
			updated.addAttribute(.appInlineTagName, value: tag, range: full)
			updated.addAttribute(.appInlineTagFinal, value: isFinal, range: full)
		}

		if updated.isEqual(current) { return }

		isApplyingInlineTagAttributes = true
		textView.attributedText = updated
		let clampedLocation = min(max(selection.location, 0), updated.length)
		let clampedLength = min(max(selection.length, 0), max(updated.length - clampedLocation, 0))
		let clamped = NSRange(location: clampedLocation, length: clampedLength)
		if textView.selectedRange != clamped {
			textView.selectedRange = clamped
		}
		isApplyingInlineTagAttributes = false
	}
}

final class KeyboardActionAccessoryView: UIInputView {
	private let onMedia: () -> Void
	private let onPaste: () -> Void
    private let onHash: () -> Void
    private let onBold: () -> Void
    private let onItalic: () -> Void
	private let onLink: () -> Void
	private let onCodeBlock: () -> Void
	private let onCheckbox: () -> Void
	private let onDivider: () -> Void
	private let onTrailingAction: () -> Void
	private let onLocation: () -> Void
	private let onDone: () -> Void

    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let scrollView = UIScrollView()
    private let stackView = UIStackView()
	/// While a tag is typed its suggestions take the place of the buttons.
	private let tagScrollView = UIScrollView()
	private let tagStackView = UIStackView()
	private var shownTags: [String] = []
	var onPickTag: ((String) -> Void)?

    private let hashButton = UIButton(type: .system)
    private let boldButton = UIButton(type: .system)
    private let italicButton = UIButton(type: .system)
	private let linkButton = UIButton(type: .system)
	private let codeButton = UIButton(type: .system)
	private let checkboxButton = UIButton(type: .system)
	private let dividerButton = UIButton(type: .system)
	private let trailingButton = UIButton(type: .system)
	private let locationButton = UIButton(type: .system)
	private let mediaButton = UIButton(type: .system)
	private let pasteButton = UIButton(type: .system)
	private let doneButton = UIButton(type: .system)

    init(
		onMedia: @escaping () -> Void,
		onPaste: @escaping () -> Void,
        onHash: @escaping () -> Void,
        onBold: @escaping () -> Void,
        onItalic: @escaping () -> Void,
		onLink: @escaping () -> Void,
		onCodeBlock: @escaping () -> Void,
		onCheckbox: @escaping () -> Void,
		onDivider: @escaping () -> Void,
		onTrailingAction: @escaping () -> Void,
		onLocation: @escaping () -> Void,
		onDone: @escaping () -> Void
    ) {
		self.onMedia = onMedia
		self.onPaste = onPaste
        self.onHash = onHash
        self.onBold = onBold
        self.onItalic = onItalic
		self.onLink = onLink
		self.onCodeBlock = onCodeBlock
		self.onCheckbox = onCheckbox
		self.onDivider = onDivider
		self.onTrailingAction = onTrailingAction
		self.onLocation = onLocation
		self.onDone = onDone
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 50), inputViewStyle: .keyboard)
        autoresizingMask = [.flexibleWidth]
        backgroundColor = .clear

        addSubview(blurView)
        blurView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

		// Mac: the bar is permanently docked in the pane — there is no keyboard to
		// dismiss, so the Done button is meaningless there.
		let showsDoneButton = isMacRuntimeHost() == false
		if showsDoneButton {
			blurView.contentView.addSubview(doneButton)
			doneButton.translatesAutoresizingMaskIntoConstraints = false
			NSLayoutConstraint.activate([
				doneButton.trailingAnchor.constraint(equalTo: blurView.contentView.trailingAnchor, constant: -12),
				doneButton.centerYAnchor.constraint(equalTo: blurView.contentView.centerYAnchor),
				doneButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 34)
			])
		}

        blurView.contentView.addSubview(scrollView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: blurView.contentView.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: blurView.contentView.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: blurView.contentView.leadingAnchor),
            showsDoneButton
                ? scrollView.trailingAnchor.constraint(equalTo: doneButton.leadingAnchor, constant: -8)
                : scrollView.trailingAnchor.constraint(equalTo: blurView.contentView.trailingAnchor, constant: -12)
        ])

        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.contentInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        scrollView.contentInsetAdjustmentBehavior = .never

        scrollView.addSubview(stackView)
        stackView.translatesAutoresizingMaskIntoConstraints = false
        let centerConstraint = stackView.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor)
        centerConstraint.priority = .defaultLow
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stackView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
            centerConstraint
        ])

        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 4

		blurView.contentView.addSubview(tagScrollView)
		tagScrollView.translatesAutoresizingMaskIntoConstraints = false
		NSLayoutConstraint.activate([
			tagScrollView.topAnchor.constraint(equalTo: scrollView.topAnchor),
			tagScrollView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
			tagScrollView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
			tagScrollView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor)
		])
		tagScrollView.showsHorizontalScrollIndicator = false
		tagScrollView.alwaysBounceHorizontal = true
		tagScrollView.contentInset = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
		tagScrollView.contentInsetAdjustmentBehavior = .never
		tagScrollView.isHidden = true
		tagScrollView.accessibilityIdentifier = "editor.tagSuggestions"
		tagScrollView.addSubview(tagStackView)
		tagStackView.translatesAutoresizingMaskIntoConstraints = false
		NSLayoutConstraint.activate([
			tagStackView.topAnchor.constraint(equalTo: tagScrollView.contentLayoutGuide.topAnchor),
			tagStackView.bottomAnchor.constraint(equalTo: tagScrollView.contentLayoutGuide.bottomAnchor),
			tagStackView.leadingAnchor.constraint(equalTo: tagScrollView.contentLayoutGuide.leadingAnchor),
			tagStackView.trailingAnchor.constraint(equalTo: tagScrollView.contentLayoutGuide.trailingAnchor),
			tagStackView.heightAnchor.constraint(equalTo: tagScrollView.frameLayoutGuide.heightAnchor)
		])
		tagStackView.axis = .horizontal
		tagStackView.alignment = .center
		tagStackView.spacing = 8

		configureButton(mediaButton, title: nil, systemImageName: "photo.on.rectangle", action: #selector(didTapMedia))
		configureButton(pasteButton, title: nil, systemImageName: "doc.on.clipboard", action: #selector(didTapPaste))
        configureButton(hashButton, title: "#", systemImageName: nil, action: #selector(didTapHash))
        configureButton(boldButton, title: "B", systemImageName: nil, action: #selector(didTapBold))
        configureButton(italicButton, title: "I", systemImageName: nil, action: #selector(didTapItalic))
		configureButton(linkButton, title: nil, systemImageName: "link", action: #selector(didTapLink))
		linkButton.accessibilityLabel = L.t("editor.link")
		configureButton(codeButton, title: nil, systemImageName: "chevron.left.forwardslash.chevron.right", action: #selector(didTapCodeBlock))
		configureButton(checkboxButton, title: nil, systemImageName: "checkmark.square", action: #selector(didTapCheckbox))
		configureButton(dividerButton, title: nil, systemImageName: "minus", action: #selector(didTapDivider))
		configureButton(trailingButton, title: nil, systemImageName: "drop", action: #selector(didTapTrailingAction))
		trailingButton.accessibilityIdentifier = "editor.linkToNote"
		configureButton(locationButton, title: nil, systemImageName: "mappin.and.ellipse", action: #selector(didTapLocation))

        let base = UIFont.appSpaceGrotesk(size: 20, weight: .semibold)
        let baseScaled = UIFontMetrics(forTextStyle: .headline).scaledFont(for: base)
        let boldBase = UIFont.appSpaceGrotesk(size: 20, weight: .bold)
        let boldScaled = UIFontMetrics(forTextStyle: .headline).scaledFont(for: boldBase)
        hashButton.titleLabel?.font = baseScaled
        boldButton.titleLabel?.font = baseScaled
        if let italicDescriptor = baseScaled.fontDescriptor.withSymbolicTraits([.traitItalic]) {
            italicButton.titleLabel?.font = UIFont(descriptor: italicDescriptor, size: baseScaled.pointSize)
        } else {
            italicButton.titleLabel?.font = baseScaled
        }
        hashButton.titleLabel?.adjustsFontForContentSizeCategory = true
        boldButton.titleLabel?.adjustsFontForContentSizeCategory = true
        italicButton.titleLabel?.adjustsFontForContentSizeCategory = true

		if let config = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold) as UIImage.SymbolConfiguration? {
			mediaButton.setPreferredSymbolConfiguration(config, forImageIn: .normal)
			pasteButton.setPreferredSymbolConfiguration(config, forImageIn: .normal)
			linkButton.setPreferredSymbolConfiguration(config, forImageIn: .normal)
			codeButton.setPreferredSymbolConfiguration(config, forImageIn: .normal)
			checkboxButton.setPreferredSymbolConfiguration(config, forImageIn: .normal)
			dividerButton.setPreferredSymbolConfiguration(config, forImageIn: .normal)
			trailingButton.setPreferredSymbolConfiguration(config, forImageIn: .normal)
			locationButton.setPreferredSymbolConfiguration(config, forImageIn: .normal)
		}

		doneButton.setTitle(L.t("editor.done"), for: .normal)
		doneButton.titleLabel?.font = UIFont.preferredFont(forTextStyle: .headline)
		doneButton.titleLabel?.adjustsFontForContentSizeCategory = true
		doneButton.setTitleColor(.appAccent, for: .normal)
		doneButton.tintColor = .appAccent
		doneButton.backgroundColor = UIColor.secondarySystemFill
		doneButton.layer.cornerRadius = 12
		doneButton.layer.masksToBounds = true
		doneButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
		doneButton.setContentCompressionResistancePriority(.required, for: .horizontal)
		doneButton.setContentHuggingPriority(.required, for: .horizontal)
		doneButton.addTarget(self, action: #selector(didTapDone), for: .touchUpInside)

		stackView.addArrangedSubview(mediaButton)
        stackView.addArrangedSubview(hashButton)
        stackView.addArrangedSubview(boldButton)
        stackView.addArrangedSubview(italicButton)
		stackView.addArrangedSubview(linkButton)
		stackView.addArrangedSubview(codeButton)
		stackView.addArrangedSubview(checkboxButton)
		stackView.addArrangedSubview(dividerButton)
		stackView.addArrangedSubview(trailingButton)
		stackView.addArrangedSubview(locationButton)
		stackView.addArrangedSubview(pasteButton)
		locationButton.isHidden = true

        setState(
			isBoldSelected: false,
			isItalicSelected: false,
			isFormattingEnabled: true,
			isLinkEnabled: true,
			isPasteEnabled: UIPasteboard.general.hasStrings,
			isCodeBlockEnabled: true,
			isCheckboxEnabled: true,
			isDividerEnabled: true
		)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

	/// The same bar with only its Done button, for fields that take no formatting
	/// (photo captions).
	convenience init(onDone: @escaping () -> Void) {
		self.init(
			onMedia: {}, onPaste: {}, onHash: {}, onBold: {}, onItalic: {}, onLink: {},
			onCodeBlock: {}, onCheckbox: {}, onDivider: {}, onTrailingAction: {}, onLocation: {},
			onDone: onDone
		)
		scrollView.isHidden = true
	}

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 50)
    }

    override func systemLayoutSizeFitting(
        _ targetSize: CGSize,
        withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority,
        verticalFittingPriority: UILayoutPriority
    ) -> CGSize {
        CGSize(width: targetSize.width, height: 50)
    }

	/// Shows `tags` as chips in place of the buttons; an empty list brings the
	/// buttons back.
	func setTagSuggestions(_ tags: [String]) {
		guard tags != shownTags else { return }
		let wasShowing = shownTags.isEmpty == false
		shownTags = tags
		tagStackView.arrangedSubviews.forEach { $0.removeFromSuperview() }
		for tag in tags {
			tagStackView.addArrangedSubview(TagSuggestionChip.make(tag: tag) { [weak self] picked in
				self?.onPickTag?(picked)
			})
		}
		let showing = tags.isEmpty == false
		tagScrollView.isHidden = !showing
		scrollView.isHidden = showing
		if showing, wasShowing == false {
			tagScrollView.contentOffset = CGPoint(x: -tagScrollView.contentInset.left, y: 0)
		}
	}

    func setState(isBoldSelected: Bool, isItalicSelected: Bool, isFormattingEnabled: Bool, isLinkEnabled: Bool, isPasteEnabled: Bool, isCodeBlockEnabled: Bool, isCheckboxEnabled: Bool, isDividerEnabled: Bool) {
        boldButton.isEnabled = isFormattingEnabled
        italicButton.isEnabled = isFormattingEnabled
		linkButton.isEnabled = isLinkEnabled
		codeButton.isEnabled = isCodeBlockEnabled
		checkboxButton.isEnabled = isCheckboxEnabled
		dividerButton.isEnabled = isDividerEnabled
		pasteButton.isEnabled = isPasteEnabled
        applySelectionStyle(to: boldButton, selected: isBoldSelected)
        applySelectionStyle(to: italicButton, selected: isItalicSelected)
		applySelectionStyle(to: linkButton, selected: false)
		applySelectionStyle(to: codeButton, selected: false)
		applySelectionStyle(to: checkboxButton, selected: false)
		applySelectionStyle(to: dividerButton, selected: false)
		applySelectionStyle(to: pasteButton, selected: false)
    }

	func setTrailingMode(_ mode: KeyboardTrailingButtonMode) {
		switch mode {
		case .linkToNote:
			trailingButton.isHidden = false
			trailingButton.setImage(UIImage(systemName: "drop"), for: .normal)
		case .hidden:
			trailingButton.isHidden = true
		}
	}

	/// Shows/hides the dedicated location button, independent of the trailing (link) button,
	/// so a host can offer both note-linking and location insertion at once.
	func setLocationButtonVisible(_ visible: Bool) {
		locationButton.isHidden = !visible
	}

    private func configureButton(_ button: UIButton, title: String?, systemImageName: String?, action: Selector) {
		if let title {
			button.setTitle(title, for: .normal)
		}
		if let systemImageName {
			button.setImage(UIImage(systemName: systemImageName), for: .normal)
		}
        button.addTarget(self, action: action, for: .touchUpInside)
		if systemImageName != nil, title == nil {
			button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
		} else {
			button.contentEdgeInsets = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
		}
        button.titleLabel?.textAlignment = .center
        button.contentHorizontalAlignment = .center
        button.contentVerticalAlignment = .center
        button.layer.cornerRadius = 12
        button.layer.masksToBounds = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        applySelectionStyle(to: button, selected: false)
    }

    private func applySelectionStyle(to button: UIButton, selected: Bool) {
        if selected {
            button.backgroundColor = UIColor.secondarySystemFill
            button.tintColor = UIColor.label
            button.setTitleColor(UIColor.label, for: .normal)
        } else {
            button.backgroundColor = UIColor.clear
            button.tintColor = UIColor.label
            button.setTitleColor(UIColor.label, for: .normal)
        }
        if !button.isEnabled {
            button.backgroundColor = UIColor.clear
            button.setTitleColor(UIColor.secondaryLabel, for: .normal)
        }
    }

    @objc
	private func didTapMedia() {
		onMedia()
	}

	@objc
	private func didTapPaste() {
		onPaste()
	}

	@objc
    private func didTapHash() {
        onHash()
    }

    @objc
    private func didTapBold() {
        onBold()
    }

    @objc
    private func didTapItalic() {
        onItalic()
    }

	@objc
	private func didTapLink() {
		onLink()
	}

	@objc
	private func didTapCodeBlock() {
		onCodeBlock()
	}

	@objc
	private func didTapCheckbox() {
		onCheckbox()
	}

	@objc
	private func didTapDivider() {
		onDivider()
	}

	@objc
	private func didTapLocation() {
		onLocation()
	}

	@objc
	private func didTapTrailingAction() {
		onTrailingAction()
	}

	@objc
	private func didTapDone() {
		onDone()
	}
}

private extension UIFont {
    func withTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        let newTraits = fontDescriptor.symbolicTraits.union(traits)
        guard let descriptor = fontDescriptor.withSymbolicTraits(newTraits) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

private extension StringProtocol {
    func findUniqueRangeFor(pattern: String, endIndex: String.Index) -> Range<String.Index>? {
        guard let firstRange = range(of: pattern, options: [.backwards], range: startIndex..<endIndex) else {
            return nil
        }
        
        guard let secondRange = range(of: pattern, options: [.backwards], range: startIndex..<firstRange.lowerBound) else {
            return firstRange
        }
        
        guard distance(from: secondRange.upperBound, to: firstRange.lowerBound) != 0 else {
            return nil
        }
        
        return firstRange
    }
}

private extension BlockCell {
	private static func spaceAdvance(for font: UIFont) -> CGFloat {
		(" " as NSString).size(withAttributes: [.font: font]).width
	}

	func applyInlineChecklistAttributesIfNeeded(preservingSelection selection: NSRange) {
		guard let current = textView.attributedText else { return }
		if current.length == 0 {
			guard style == .checkbox else { return }
			let baseFont = textView.font ?? UIFont.preferredFont(forTextStyle: .body)
			let seed = NSMutableAttributedString(string: "[ ] ", attributes: [.font: baseFont])
			let tinyFont = baseFont.withSize(0.1)
			let tinyCount = min(3, seed.length)
			if tinyCount > 0 {
				let r = NSRange(location: 0, length: tinyCount)
				seed.addAttribute(.font, value: tinyFont, range: r)
				seed.addAttribute(.foregroundColor, value: UIColor.clear, range: r)
				seed.addAttribute(.appInlineCheckboxHidden, value: true, range: r)
			}
			if seed.length >= 4 {
				let r = NSRange(location: 3, length: 1)
				seed.addAttribute(.font, value: baseFont, range: r)
				seed.addAttribute(.foregroundColor, value: UIColor.clear, range: r)
				seed.addAttribute(.appInlineCheckboxHidden, value: true, range: r)
				// The base-font space keeps the line height, but its advance would
				// indent the first line vs wrapped lines: cancel it with kerning.
				seed.addAttribute(.kern, value: -Self.spaceAdvance(for: baseFont), range: r)
			}
			isApplyingInlineChecklistAttributes = true
			textView.attributedText = seed
			textView.selectedRange = NSRange(location: 4, length: 0)
			var typing = textView.typingAttributes
			typing[.font] = baseFont
			typing.removeValue(forKey: .foregroundColor)
			// The hidden "[ ] " prefix carries a negative kern to cancel its width;
			// a typed character must never inherit it, or every glyph is pulled back
			// over the previous one.
			typing.removeValue(forKey: .kern)
			textView.typingAttributes = typing
			checkboxButton.setImage(UIImage(systemName: "square"), for: .normal)
			checkboxButton.tintColor = .appAccent
			isApplyingInlineChecklistAttributes = false
			return
		}

		let updated = NSMutableAttributedString(attributedString: current)
		let fullRange = NSRange(location: 0, length: updated.length)
		var newSelection = selection

		var rangesToClearHidden: [NSRange] = []
		updated.enumerateAttribute(.appInlineCheckboxHidden, in: fullRange, options: []) { value, range, _ in
			if value != nil {
				rangesToClearHidden.append(range)
			}
		}
		for range in rangesToClearHidden {
			updated.removeAttribute(.font, range: range)
			updated.removeAttribute(.foregroundColor, range: range)
			updated.removeAttribute(.appInlineCheckboxHidden, range: range)
			updated.removeAttribute(.kern, range: range)
		}

		var rangesToClearDimmed: [NSRange] = []
		updated.enumerateAttribute(.appInlineCheckboxDimmed, in: fullRange, options: []) { value, range, _ in
			if value != nil {
				rangesToClearDimmed.append(range)
			}
		}
		for range in rangesToClearDimmed {
			updated.removeAttribute(.foregroundColor, range: range)
			updated.removeAttribute(.appInlineCheckboxDimmed, range: range)
		}

		var rangesToClearAutoStrike: [NSRange] = []
		updated.enumerateAttribute(.appInlineCheckboxAutoStrike, in: fullRange, options: []) { value, range, _ in
			if value != nil {
				rangesToClearAutoStrike.append(range)
			}
		}
		for range in rangesToClearAutoStrike {
			updated.removeAttribute(.strikethroughStyle, range: range)
			updated.removeAttribute(.appInlineCheckboxAutoStrike, range: range)
		}

		guard style == .checkbox else {
			if updated.isEqual(current) { return }
			isApplyingInlineChecklistAttributes = true
			textView.attributedText = updated
			textView.selectedRange = selection
			isApplyingInlineChecklistAttributes = false
			return
		}

		if let baseFont = textView.font {
			var missingFontRanges: [NSRange] = []
			updated.enumerateAttribute(.font, in: NSRange(location: 0, length: updated.length), options: []) { value, range, _ in
				if value == nil {
					missingFontRanges.append(range)
				}
			}
			for range in missingFontRanges {
				updated.addAttribute(.font, value: baseFont, range: range)
			}
		}

		let ns = updated.string as NSString
		let prefixLen = 4

		if ns.length >= 6, (ns.hasPrefix("- ") || ns.hasPrefix("* ")) {
			let checkboxPrefix = ns.substring(with: NSRange(location: 2, length: 4)).lowercased()
			if checkboxPrefix == "[ ] " || checkboxPrefix == "[x] " {
				updated.deleteCharacters(in: NSRange(location: 0, length: 2))
				newSelection = NSRange(location: max(newSelection.location - 2, 0), length: 0)
			}
		}

		let hasCheckboxPrefix: Bool = {
			let ns2 = updated.string as NSString
			guard ns2.length >= prefixLen else { return false }
			let prefix = ns2.substring(with: NSRange(location: 0, length: prefixLen)).lowercased()
			return prefix == "[ ] " || prefix == "[x] "
		}()

		if hasCheckboxPrefix == false {
			updated.replaceCharacters(in: NSRange(location: 0, length: 0), with: "[ ] ")
			newSelection = NSRange(location: selection.location + prefixLen, length: 0)
		}

		let ns2 = updated.string as NSString
		let isChecked: Bool = {
			guard ns2.length >= 2 else { return false }
			return ns2.substring(with: NSRange(location: 1, length: 1)).lowercased() == "x"
		}()

		let prefixRange = NSRange(location: 0, length: min(prefixLen, updated.length))

		if prefixRange.length > 0 {
			// The prefix is inserted with `replaceCharacters`, so it inherits the
			// attributes of the first visible character. Formatting on the hidden
			// prefix would serialize as "**[ ] text**", which no checkbox parser
			// (web, previews) recognises: strip every inline flag before hiding it.
			let inlineKeys: [NSAttributedString.Key] = [
				.appInlineBold, .appInlineItalic, .appInlineStrike, .appInlineCode,
				.strikethroughStyle, .link, .appInlineLinkUrl, .appInlineNoteLinkId, .appInlineTagName
			]
			for key in inlineKeys {
				updated.removeAttribute(key, range: prefixRange)
			}
			let baseFont = textView.font ?? UIFont.systemFont(ofSize: 17)
			let tinyFont = baseFont.withSize(0.1)

			let tinyCount = min(3, prefixRange.length)
			if tinyCount > 0 {
				let r = NSRange(location: 0, length: tinyCount)
				updated.addAttribute(.font, value: tinyFont, range: r)
				updated.addAttribute(.foregroundColor, value: UIColor.clear, range: r)
				updated.addAttribute(.appInlineCheckboxHidden, value: true, range: r)
			}

			if prefixRange.length >= 4 {
				let r = NSRange(location: 3, length: 1)
				updated.addAttribute(.font, value: baseFont, range: r)
				updated.addAttribute(.foregroundColor, value: UIColor.clear, range: r)
				updated.addAttribute(.appInlineCheckboxHidden, value: true, range: r)
				// The base-font space keeps the line height, but its advance would
				// indent the first line vs wrapped lines: cancel it with kerning.
				updated.addAttribute(.kern, value: -Self.spaceAdvance(for: baseFont), range: r)
			}
		}

		if updated.length > prefixLen {
			let visibleRange = NSRange(location: prefixLen, length: updated.length - prefixLen)
			if isChecked {
				updated.enumerateAttributes(in: visibleRange, options: []) { attrs, range, _ in
					if attrs[.link] != nil { return }
					if attrs[.appInlineTagName] != nil { return }
					if attrs[.strikethroughStyle] == nil {
						updated.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
						updated.addAttribute(.appInlineCheckboxAutoStrike, value: true, range: range)
					}
				}
			}
		}

		let imageName = isChecked ? "checkmark.square.fill" : "square"
		checkboxButton.setImage(UIImage(systemName: imageName), for: .normal)
		checkboxButton.tintColor = .appAccent

		let clampedLoc = min(max(newSelection.location, prefixLen), updated.length)
		newSelection = NSRange(location: clampedLoc, length: 0)

		let baseFont = textView.font ?? UIFont.preferredFont(forTextStyle: .body)
		var typing = textView.typingAttributes
		typing[.font] = baseFont
		typing.removeValue(forKey: .foregroundColor)
		typing.removeValue(forKey: .kern)

		if updated.isEqual(current) {
			if textView.selectedRange != newSelection {
				textView.selectedRange = newSelection
			}
			textView.typingAttributes = typing
			return
		}

		isApplyingInlineChecklistAttributes = true
		textView.attributedText = updated
		textView.selectedRange = newSelection
		textView.typingAttributes = typing
		isApplyingInlineChecklistAttributes = false
	}

	/// Returns true when the text was rewritten (markdown consumed, link attributes changed).
	@discardableResult
	func applyInlineLinkAttributesIfNeeded(preservingSelection selection: NSRange) -> Bool {
		guard style != .code else { return false }
		// Never rewrite the string while the input system is composing (marked text
		// from predictive input, dictation or an IME): reassigning attributedText
		// there tears down the session and can duplicate characters. The pass runs
		// again as soon as composition commits.
		guard textView.markedTextRange == nil else { return false }
		guard let current = textView.attributedText else { return false }
		guard current.length > 0 else { return false }

		let updated = NSMutableAttributedString(attributedString: current)
		let fullRange = NSRange(location: 0, length: updated.length)
		var newSelection = selection

		func remapSelectionForReplacement(in replacedRange: NSRange, replacementLength: Int) {
			let replacedUpperBound = replacedRange.location + replacedRange.length
			let delta = replacementLength - replacedRange.length

			func remap(_ location: Int) -> Int {
				if location <= replacedRange.location { return location }
				if location >= replacedUpperBound { return location + delta }
				let offset = location - replacedRange.location
				return replacedRange.location + min(offset, replacementLength)
			}

			let start = remap(newSelection.location)
			let end = remap(newSelection.location + newSelection.length)
			newSelection = NSRange(location: start, length: max(0, end - start))
		}

		func noteId(from url: URL) -> String? {
			guard url.scheme?.lowercased() == "konuq" else { return nil }
			guard url.host?.lowercased() == "note" else { return nil }
			let parts = url.pathComponents.filter { $0 != "/" }
			guard let first = parts.first, !first.isEmpty else { return nil }
			return first
		}

		var rangesToClear: [NSRange] = []
		updated.enumerateAttribute(.appInlineLinkUrl, in: fullRange, options: []) { value, range, _ in
			if value != nil {
				rangesToClear.append(range)
			}
		}
		for range in rangesToClear {
			if updated.attribute(.appInlineLinkHidden, at: max(min(range.location, updated.length - 1), 0), effectiveRange: nil) != nil {
				updated.removeAttribute(.font, range: range)
				updated.removeAttribute(.appInlineLinkHidden, range: range)
			}
			updated.removeAttribute(.link, range: range)
			updated.removeAttribute(.foregroundColor, range: range)
			updated.removeAttribute(.underlineStyle, range: range)
			updated.removeAttribute(.underlineColor, range: range)
			// NOTE: `.appInlineLinkUrl` is deliberately kept — it is the persistent source of
			// truth for an external inline link (a map link has no note id and, once the
			// `[label](url)` text is consumed, no markdown left to re-parse). `.link` is
			// re-derived from it below so the link survives every later normalisation pass.
		}

		// Wipe previous auto-detected links entirely so detection below starts clean:
		// their url attribute must NOT persist like explicit links do, otherwise a
		// stale partial match (typed one keystroke earlier) keeps winning.
		var autoLinkRanges: [NSRange] = []
		updated.enumerateAttribute(.appInlineAutoLink, in: NSRange(location: 0, length: updated.length), options: []) { value, range, _ in
			if value != nil { autoLinkRanges.append(range) }
		}
		for range in autoLinkRanges {
			updated.removeAttribute(.appInlineAutoLink, range: range)
			updated.removeAttribute(.appInlineLinkUrl, range: range)
			updated.removeAttribute(.link, range: range)
		}

		updated.enumerateAttribute(.appInlineNoteLinkId, in: NSRange(location: 0, length: updated.length), options: []) { value, range, _ in
			guard let value else { return }
			let id: String? = {
				if let s = value as? String { return s }
				if let n = value as? NSNumber { return n.stringValue }
				return nil
			}()
			guard let id, !id.isEmpty else { return }
			guard let url = URL(string: "konuq://note/\(id)") else { return }
			updated.addAttribute(.link, value: url, range: range)
			updated.addAttribute(.appInlineLinkUrl, value: url.absoluteString, range: range)
		}

		// Re-derive `.link` for any range that still carries an `.appInlineLinkUrl` but lost its
		// `.link` in the clearing pass above (external links: map links, pasted URLs). Note links
		// already got theirs from the id pass, so the guard leaves them untouched.
		updated.enumerateAttribute(.appInlineLinkUrl, in: NSRange(location: 0, length: updated.length), options: []) { value, range, _ in
			let urlString: String? = {
				if let s = value as? String { return s }
				if let u = value as? URL { return u.absoluteString }
				return nil
			}()
			guard let urlString, let url = URL(string: urlString) else { return }
			if updated.attribute(.link, at: range.location, effectiveRange: nil) == nil {
				updated.addAttribute(.link, value: url, range: range)
			}
		}
		// Location chips keep their URL in `.appInlineLinkUrl` only (see the chip pass below).
		updated.enumerateAttribute(.appInlineLocationLabel, in: NSRange(location: 0, length: updated.length), options: []) { value, range, _ in
			if value != nil { updated.removeAttribute(.link, range: range) }
		}

		if let baseFont = textView.font {
			var missingFontRanges: [NSRange] = []
			updated.enumerateAttribute(.font, in: fullRange, options: []) { value, range, _ in
				if value == nil {
					missingFontRanges.append(range)
				}
			}
			for range in missingFontRanges {
				updated.addAttribute(.font, value: baseFont, range: range)
			}
		}

		let ns = updated.string as NSString
		let matches = BlockCell.markdownLinkRegex.matches(in: updated.string, options: [], range: NSRange(location: 0, length: ns.length))
		let isEditing = textView.isFirstResponder
		for match in matches.reversed() {
			guard match.numberOfRanges >= 3 else { continue }
			let full = match.range(at: 0)
			// While the caret (or a selection) sits INSIDE `[label](url)` the user is still
			// writing it — e.g. filling the placeholders the link button inserted — so
			// leave the markdown literal; it converts as soon as the caret moves out.
			if isEditing,
			   newSelection.location < NSMaxRange(full),
			   NSMaxRange(newSelection) > full.location {
				continue
			}
			let labelRange = match.range(at: 1)
			let urlRange = match.range(at: 2)
			guard labelRange.location != NSNotFound, labelRange.length > 0 else { continue }
			guard urlRange.location != NSNotFound, urlRange.length > 0 else { continue }

			let urlString = ns.substring(with: urlRange)
			// A bare host ("konuq.app") parses as a scheme-less URL nothing can open:
			// treat it as https like the auto-link detector does.
			let url: URL? = {
				if let parsed = URL(string: urlString), parsed.scheme != nil { return parsed }
				return URL(string: "https://\(urlString)")
			}()
			guard let url else { continue }

			let replacement = NSMutableAttributedString(attributedString: updated.attributedSubstring(from: labelRange))
			let replacementRange = NSRange(location: full.location, length: replacement.length)
			updated.replaceCharacters(in: full, with: replacement)
			updated.addAttribute(.link, value: url, range: replacementRange)
			updated.addAttribute(.appInlineLinkUrl, value: url.absoluteString, range: replacementRange)
			if let id = noteId(from: url) {
				updated.addAttribute(.appInlineNoteLinkId, value: id, range: replacementRange)
			}
			remapSelectionForReplacement(in: full, replacementLength: replacement.length)
		}

		// Location links become chips: one attachment character carrying the link and the
		// `📍 name` label (the serializer writes `[label](url)` back from it). Skip a link
		// the caret sits inside, so editing its text by hand stays possible.
		var locationRanges: [(range: NSRange, url: URL)] = []
		updated.enumerateAttribute(.appInlineLinkUrl, in: NSRange(location: 0, length: updated.length), options: []) { value, range, _ in
			guard updated.attribute(.attachment, at: range.location, effectiveRange: nil) == nil else { return }
			let urlString: String? = (value as? String) ?? (value as? URL)?.absoluteString
			guard let urlString, let url = URL(string: urlString) else { return }
			let label = (updated.string as NSString).substring(with: range)
			guard EditorLocationLink.isLocation(label: label, url: url) else { return }
			if isEditing, newSelection.location > range.location, newSelection.location < NSMaxRange(range) { return }
			locationRanges.append((range, url))
		}
		for entry in locationRanges.reversed() {
			guard let place = EditorLocationLink.place(from: entry.url) else { continue }
			let label = (updated.string as NSString).substring(with: entry.range)
			var attrs = updated.attributes(at: entry.range.location, effectiveRange: nil)
			let font = (attrs[.font] as? UIFont) ?? textView.font ?? UIFont.preferredFont(forTextStyle: .body)
			attrs[.attachment] = LocationChipAttachment(place: place, label: label, font: font)
			attrs[.appInlineLocationLabel] = label
			attrs[.appInlineLinkUrl] = entry.url.absoluteString
			// No `.link`: UITextView paints `linkTextAttributes` (accent colour, underline)
			// over every `.link` range, which drew a line under the chip. The chip has its
			// own design; taps reach it through `tappableURL(in:)` instead.
			attrs.removeValue(forKey: .link)
			attrs.removeValue(forKey: .underlineStyle)
			attrs.removeValue(forKey: .underlineColor)
			updated.replaceCharacters(in: entry.range, with: NSAttributedString(string: "\u{FFFC}", attributes: attrs))
			remapSelectionForReplacement(in: entry.range, replacementLength: 1)
		}

		for detected in BlockCell.autoLinkMatches(in: updated.string) {
			let range = detected.range
			guard range.location != NSNotFound, range.length > 0 else { continue }
			guard NSMaxRange(range) <= updated.length else { continue }
			// Skip only if an EXPLICIT link (markdown/map/note) overlaps anywhere in
			// the match — checking just the first character would miss partial overlaps.
			var overlapsExplicitLink = false
			updated.enumerateAttribute(.appInlineLinkUrl, in: range, options: []) { value, _, stop in
				if value != nil {
					overlapsExplicitLink = true
					stop.pointee = true
				}
			}
			if overlapsExplicitLink { continue }
			updated.addAttribute(.link, value: detected.url, range: range)
			updated.addAttribute(.appInlineLinkUrl, value: detected.url.absoluteString, range: range)
			updated.addAttribute(.appInlineAutoLink, value: true, range: range)
		}

		if updated.isEqual(current) { return false }

		isApplyingInlineLinkAttributes = true
		textView.attributedText = updated
		let clampedLocation = min(max(newSelection.location, 0), updated.length)
		let clampedLength = min(max(newSelection.length, 0), max(updated.length - clampedLocation, 0))
		let clamped = NSRange(location: clampedLocation, length: clampedLength)
		if textView.selectedRange != clamped {
			textView.selectedRange = clamped
		}
		isApplyingInlineLinkAttributes = false
		return true
	}
}

/// Whether we're running as an iOS app on macOS — where inputAccessoryView docks
/// to the whole window instead of the editor pane.
func isMacRuntimeHost() -> Bool {
	if #available(iOS 14.0, *) { return ProcessInfo.processInfo.isiOSAppOnMac }
	return false
}

/// Margins every row of the editor shares.
enum EditorRowMetrics {
	/// From the edge of the editor to a row's card. The Mac leaves room for the move
	/// handle, which sits in this margin and never over the card, its selection
	/// border or a code block's background.
	static let sideMargin: CGFloat = isMacRuntimeHost() ? 32 : 12
	/// From the card to its content.
	static let cardPadding: CGFloat = 12
	/// What a row takes from the editor's width before its content.
	static var horizontalInsets: CGFloat { 2 * (sideMargin + cardPadding) }
}
