import UIKit
import QuartzCore
import AVKit
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

private extension NSAttributedString.Key {
	static let appInlineBold = NSAttributedString.Key("app.inline.bold")
	static let appInlineItalic = NSAttributedString.Key("app.inline.italic")
	static let appInlineCode = NSAttributedString.Key("app.inline.code")
	static let appInlineStrike = NSAttributedString.Key("app.inline.strike")
	static let appInlineLinkUrl = NSAttributedString.Key("app.inline.link.url")
	static let appInlineNoteLinkId = NSAttributedString.Key("app.inline.note.link.id")
	/// Presentation-only strike applied to a checked checkbox (mirrors BlockCell).
	static let appInlineCheckboxAutoStrike = NSAttributedString.Key("app.inline.checkbox.auto.strike")
}

final class BlocksEditorViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITableViewDragDelegate, UITableViewDropDelegate, UIGestureRecognizerDelegate, BlockCellDelegate, MediaBlockCellDelegate, PHPickerViewControllerDelegate {
    private let tableView = UITableView(frame: .zero, style: .plain)
    
    private let initialEmptyStyle: TextStyle
    private let document = Document()
    private lazy var service = BlockActionService(document: document)
    private let toggleStorage = ToggleStorage()
    private lazy var keyboardHandler = KeyboardActionHandler(document: document, service: service, toggleStorage: toggleStorage)
    
    private var pendingFocusBlockId: String?
	/// Last height each row was laid out at, by block id (see estimatedHeightForRowAt).
	private var measuredRowHeights: [String: CGFloat] = [:]
    /// Caret placement used when pendingFocusBlockId is focused. Enter/split sets
    /// .start so the caret sits before the carried text; everything else keeps .end.
    private var pendingFocusCursor: FocusCursorPlacement = .end
	private var pendingMediaInsertAfterBlockId: String?
	/// Set when the picker was opened from a carousel's own menu: results join that block.
	private var pendingMediaAppendToBlockId: String?
	/// The carousel to show full screen once the keyboard is gone, and which photo first.
	private var pendingFullScreenGallery: (items: [FullScreenGalleryItem], index: Int)?
	private var pendingFullScreenImageAttempts = 0
	private var pendingFullScreenVideoReference: String?
	private var pendingFullScreenVideoAttempts = 0
	private var keyboardObservers: [NSObjectProtocol] = []
    var autoFocusOnAppear: Bool = true
	/// When the note was created: the photo sheet's fallback day, and what relative
	/// words like "yesterday" count from.
	var noteDate: Date?
	/// The host's tags, offered while a `#tag` is typed, in the order to show them.
	var knownTags: [String] = []
	/// Mac: the suggestions for the tag being typed, under the caret.
	private lazy var tagPopover = TagSuggestionPopover()
	private weak var tagPopoverCell: BlockCell?
    private var isSelectionMode = false
    /// Anchor row of an in-progress "drag text selection beyond the row" gesture
    /// that auto-switched into multi-block selection.
    private var dragSelectionAnchorRow: Int?
	/// Mac only: the grip shown beside the block under the pointer, and the move
	/// it is driving. The system drag session there is slow and can stay stuck on
	/// screen, so blocks are moved by the editor itself.
	private lazy var reorderGrip = BlockReorderGrip()
	private var reorderGripRow: Int?
	private var pointerReorder: PointerReorder?
	private weak var reorderPan: UIPanGestureRecognizer?
	private var reorderGripHideWork: DispatchWorkItem?
	/// The pointer, in the editor's view, the last time it moved over the note.
	private var lastPointerLocation: CGPoint?
	/// Set while the grip stays away: the pointer has to leave this spot first.
	private var gripQuietLocation: CGPoint?
	private lazy var reorderIndicator: UIView = {
		let line = UIView()
		line.backgroundColor = KonuqEditor.theme.accent
		line.layer.cornerRadius = 1.5
		line.isUserInteractionEnabled = false
		line.isHidden = true
		return line
	}()
    /// True while dictation text is being applied programmatically, so the manual-edit
    /// interrupt logic in didChangeText doesn't fire (it would restart the recognizer
    /// on every partial result and kill the session).
    private var isApplyingDictationText = false

    /// Mac runtime: hosts the keyboard accessory bar docked at the bottom of the
    /// editor pane (inputAccessoryView would span the whole window there).
    private let accessoryDockContainer = UIView()
    private var isAccessoryDocked = false

    /// The note's one undo history: typing in any block, formatting, and everything
    /// that reshapes the note. Text views hand it out as their own.
    private let blockUndoManager: UndoManager = {
        let manager = UndoManager()
        manager.levelsOfUndo = 200
        return manager
    }()
    override var undoManager: UndoManager? { blockUndoManager }
    var editorUndoManager: UndoManager { blockUndoManager }
    /// The stretch of typing that the latest undo step covers, while it can still grow.
    private var typingRun: TypingRun?
    /// Whether there is something to undo and to redo, for the host's buttons.
    var onUndoStateChange: ((Bool, Bool) -> Void)?
    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        // Undo/redo must stay available OUTSIDE selection mode too: a structural
        // delete exits selection, and without these ⌘Z would reach nobody (a text
        // view that is first responder handles it first through its own command).
        let undo = UIKeyCommand(input: "z", modifierFlags: .command, action: #selector(handleUndoCommand))
        let redo = UIKeyCommand(input: "z", modifierFlags: [.command, .shift], action: #selector(handleRedoCommand))
        var commands = [undo, redo]

        if isSelectionMode {
            let copy = UIKeyCommand(input: "c", modifierFlags: .command, action: #selector(handleSelectionCopyCommand))
            let copyMarkdown = UIKeyCommand(input: "c", modifierFlags: [.command, .shift], action: #selector(handleSelectionCopyMarkdownCommand))
            copyMarkdown.discoverabilityTitle = L.t("editor.copy_markdown")
            let cut = UIKeyCommand(input: "x", modifierFlags: .command, action: #selector(handleSelectionCutCommand))
            // Plain backspace: in selection mode no text view is editing, so it can't
            // clash with typing.
            let del = UIKeyCommand(input: "\u{8}", modifierFlags: [], action: #selector(handleSelectionDeleteCommand))
            let selectAll = UIKeyCommand(input: "a", modifierFlags: .command, action: #selector(handleSelectionSelectAllCommand))
            commands.append(contentsOf: [copy, copyMarkdown, cut, del, selectAll])
        }

        for command in commands {
            if #available(iOS 15.0, *) { command.wantsPriorityOverSystemBehavior = true }
        }
        return commands
    }

    // The shortcuts mirror the selection-toolbar buttons exactly: act, exit
    // selection mode, then fire the same feedback the buttons trigger (toast).
    @objc private func handleSelectionCopyCommand() {
        copySelectedBlocksToPasteboard()
        setSelectionMode(false)
        onCopyShortcut?(.formatted)
    }
    @objc private func handleSelectionCopyMarkdownCommand() {
        copySelectedBlocksToPasteboard(format: .markdown)
        setSelectionMode(false)
        onCopyShortcut?(.markdown)
    }
    @objc private func handleSelectionCutCommand() {
        cutSelectedBlocksToPasteboard()
        setSelectionMode(false)
        onCutShortcut?()
    }
    @objc private func handleSelectionDeleteCommand() {
        deleteSelectedBlocks()
        if isSelectionMode { setSelectionMode(false) }
    }
    @objc private func handleSelectionSelectAllCommand() { selectAllBlocks() }
    @objc private func handleUndoCommand() { performDocumentUndo() }
    @objc private func handleRedoCommand() { performDocumentRedo() }
	private var blocksChangedWorkItem: DispatchWorkItem?
	private var keyboardHeight: CGFloat = 0
	private var dictationTargetBlockId: String?
	private var dictationPrefix: NSAttributedString?
	private var dictationRange: NSRange?
	private var persistentInlineBoldMode = false
	private var persistentInlineItalicMode = false
	/// Where the caret was when a host sheet (link to note, location search) took
	/// over. Its search field steals first responder, so by the time the host calls
	/// `insertText` nobody is editing any more; without this the text lands at the
	/// end of the note instead of where the user was.
	private var hostSheetCaret: (blockId: String, location: Int)?
    
    var onSelectionStateChange: ((Bool, Int) -> Void)?
    var onBlocksChanged: (([EditorBlockSnapshot]) -> Void)?
	var onLinkToNote: (() -> Void)?
	var onOpenURL: ((URL) -> Void)?
	var onInsertLocation: (() -> Void)?
	/// Fired when the user manually edits the dictation target block mid-recording,
	/// so the speech controller can reset its cumulative transcript.
	var onDictationInterrupted: (() -> Void)?
	/// Feedback hooks fired by the ⌘C/⌘⇧C/⌘X selection shortcuts, wired to the same
	/// closures as the selection-toolbar buttons (e.g. the "Copied" toast).
	var onCopyShortcut: ((EditorCopyFormat) -> Void)?
	var onCutShortcut: (() -> Void)?

	var keyboardTrailingButtonMode: KeyboardTrailingButtonMode {
		if onLinkToNote != nil { return .linkToNote }
		return .hidden
	}

	var keyboardLocationButtonEnabled: Bool { onInsertLocation != nil }

	var editorShowsPlaceholder: Bool { document.order.count <= 1 }

	/// The placeholder lives on the first cell but depends on the whole note (see
	/// `editorShowsPlaceholder`), so every structural change re-checks it there.
	private func refreshFirstBlockPlaceholder() {
		guard let cell = tableView.cellForRow(at: IndexPath(row: 0, section: 0)) as? BlockCell else { return }
		cell.refreshPlaceholderVisibility()
	}

    init(initialEmptyStyle: TextStyle = .text) {
        self.initialEmptyStyle = initialEmptyStyle
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

	deinit {
		let nc = NotificationCenter.default
		for token in keyboardObservers {
			nc.removeObserver(token)
		}
	}
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        view.backgroundColor = KonuqEditor.theme.background
        title = "Note"
        
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.separatorStyle = .none
        tableView.keyboardDismissMode = .interactive
        tableView.estimatedRowHeight = 44
        tableView.rowHeight = UITableView.automaticDimension
        tableView.register(BlockCell.self, forCellReuseIdentifier: BlockCell.reuseId)
		tableView.register(MediaBlockCell.self, forCellReuseIdentifier: MediaBlockCell.reuseId)
        tableView.allowsSelection = false
        tableView.allowsMultipleSelection = false
        // On the Mac the list's own drag can stay stuck on screen: blocks move
        // with their grip there, and photos drag out through mediaDragInteraction.
        tableView.dragInteractionEnabled = isMacRuntime() == false
        tableView.dragDelegate = self
        tableView.dropDelegate = self
		tableView.contentInsetAdjustmentBehavior = .automatic
        
        view.addSubview(tableView)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        accessoryDockContainer.translatesAutoresizingMaskIntoConstraints = false
        accessoryDockContainer.isHidden = true
        view.addSubview(accessoryDockContainer)
        NSLayoutConstraint.activate([
            accessoryDockContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            accessoryDockContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            accessoryDockContainer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
        
        if document.order.isEmpty {
			let initial = Block(content: .text(TextBlock(text: NSAttributedString(string: ""), style: initialEmptyStyle)))
			document.setBlock(initial)
			if autoFocusOnAppear {
				pendingFocusBlockId = initial.id
			} else {
				pendingFocusBlockId = nil
			}
        }
        
        if isMacRuntime() { setUpPointerReorder() }

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.delegate = self
        longPress.minimumPressDuration = 0.25
        longPress.allowableMovement = 8
        tableView.addGestureRecognizer(longPress)

        // Dragging a text selection past the row's bounds auto-switches into
        // multi-block selection (see handleSelectionEscapePan).
        let selectionPan = UIPanGestureRecognizer(target: self, action: #selector(handleSelectionEscapePan(_:)))
        selectionPan.delegate = self
        selectionPan.cancelsTouchesInView = false
        tableView.addGestureRecognizer(selectionPan)

        let backgroundTap = UITapGestureRecognizer(target: self, action: #selector(handleBackgroundTap(_:)))
        backgroundTap.delegate = self
        backgroundTap.cancelsTouchesInView = false
        tableView.addGestureRecognizer(backgroundTap)

		let nc = NotificationCenter.default
		keyboardObservers.append(
			nc.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] notification in
				guard let self else { return }
				let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0
				DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
					self?.attemptPresentPendingFullScreenImage()
					self?.attemptPresentPendingFullScreenVideo()
				}
			}
		)
		keyboardObservers.append(
			nc.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { [weak self] _ in
				self?.attemptPresentPendingFullScreenImage()
				self?.attemptPresentPendingFullScreenVideo()
			}
		)
		keyboardObservers.append(
			nc.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { [weak self] _ in
				self?.keepTitleInViewWhileEditingIt()
			}
		)
		keyboardObservers.append(
			nc.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] notification in
				guard let self else { return }
				guard let frame = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
				let endFrame = self.view.convert(frame, from: nil)
				let height = max(0, self.view.bounds.maxY - endFrame.minY)
				self.keyboardHeight = height
				self.updateEditorInsets()
			}
		)
        
        notifySelectionState()
    }

	private func isMacRuntime() -> Bool {
		if #available(iOS 14.0, *) { return ProcessInfo.processInfo.isiOSAppOnMac }
		return false
	}

	@objc private func handleCommandBold() {
		guard isSelectionMode == false else { return }
		let root: UIView = view.window ?? view
		guard let textView = findFirstResponder(in: root) as? UITextView else { return }
		guard let cell = enclosingBlockCell(for: textView) else { return }
		cell.toggleBold()
	}

	@objc private func handleCommandItalic() {
		guard isSelectionMode == false else { return }
		let root: UIView = view.window ?? view
		guard let textView = findFirstResponder(in: root) as? UITextView else { return }
		guard let cell = enclosingBlockCell(for: textView) else { return }
		cell.toggleItalic()
	}

	@objc private func handleCommandMakeTextBlock() { applyBlockStyle(.text) }
	@objc private func handleCommandMakeTitleBlock() { applyBlockStyle(.title) }
	@objc private func handleCommandMakeHeaderBlock() { applyBlockStyle(.description) }
	@objc private func handleCommandMakeParagraphBlock() { applyBlockStyle(.heading3) }

	private func applyBlockStyle(_ style: TextStyle) {
		guard isSelectionMode == false else { return }
		let root: UIView = view.window ?? view
		guard let textView = findFirstResponder(in: root) as? UITextView else { return }
		guard let cell = enclosingBlockCell(for: textView) else { return }
		let text = textView.attributedText ?? NSAttributedString(string: "")

		_ = keyboardHandler.handle(blockId: cell.blockId, action: .markdownTurnInto(style: style, text: text))

		if let row = document.order.firstIndex(of: cell.blockId),
		   let block = document.block(id: cell.blockId),
		   case .text(let textBlock) = block.content {
			cell.configure(
				blockId: cell.blockId,
				text: textBlock.text,
				style: textBlock.style,
				isFirstBlock: row == 0
			)
			tableView.beginUpdates()
			tableView.endUpdates()
		}

		scheduleBlocksChanged(immediate: true)
	}

	override func viewDidLayoutSubviews() {
		super.viewDidLayoutSubviews()
		updateEditorInsets()
	}

	/// The system scrolls just enough to show the caret, which leaves a title of two
	/// lines cut in half under the navigation bar. With the caret in the first block
	/// and room for all of it, the note stays at its top.
	private func keepTitleInViewWhileEditingIt() {
		guard let first = tableView.cellForRow(at: IndexPath(row: 0, section: 0)) as? BlockCell,
			  first.textView.isFirstResponder else { return }
		let top = -tableView.adjustedContentInset.top
		let visibleHeight = tableView.bounds.height - tableView.adjustedContentInset.top - keyboardHeight
		guard tableView.contentOffset.y > top, first.frame.maxY < visibleHeight else { return }
		tableView.setContentOffset(CGPoint(x: 0, y: top), animated: true)
	}

	private func updateEditorInsets() {
		let topInset: CGFloat = 14
		let extra = max(220, view.bounds.height * 0.35)
		let bottomInset = keyboardHeight + extra
		if tableView.contentInset.top != topInset {
			tableView.contentInset.top = topInset
		}
		if tableView.contentInset.bottom != bottomInset {
			tableView.contentInset.bottom = bottomInset
		}
		if tableView.scrollIndicatorInsets.top != topInset {
			tableView.scrollIndicatorInsets.top = topInset
		}
		if tableView.scrollIndicatorInsets.bottom != keyboardHeight {
			tableView.scrollIndicatorInsets.bottom = keyboardHeight
		}
	}
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
		// A reload still waiting for its layout pass would close the keyboard again.
		tableView.layoutIfNeeded()
		reapplyInlineAttributesForVisibleCells()
        if autoFocusOnAppear {
            focusIfNeeded()
        } else {
            pendingFocusBlockId = nil
        }
    }

	private func reapplyInlineAttributesForVisibleCells() {
		for cell in tableView.visibleCells {
			(cell as? BlockCell)?.didExternallySetText()
		}
	}
    
    func setSelectionMode(_ enabled: Bool) {
        isSelectionMode = enabled
        hideReorderGripUntilPointerMoves()
        tableView.allowsSelection = enabled
        tableView.allowsMultipleSelection = enabled
        tableView.dragInteractionEnabled = !enabled && isMacRuntime() == false
        if !enabled, let selected = tableView.indexPathsForSelectedRows {
            for ip in selected {
                tableView.deselectRow(at: ip, animated: false)
            }
        }
		for cell in tableView.visibleCells {
			(cell as? BlockSelectableCell)?.isSelectionMode = enabled
		}
        // Become first responder so ⌘C / ⌘⌫ / ⌘Z reach this controller in
        // selection mode (no text view is editing then). On exit we deliberately
        // KEEP it: otherwise nothing is first responder right after a delete and
        // ⌘Z would be delivered to nobody. A text view that gains focus takes over.
        if enabled {
            becomeFirstResponder()
        }
        // The docked editing bar (Mac/iPad) is meaningless without a caret and
        // would stack under the selection action bar: hide it while selecting.
        if enabled {
            accessoryDockContainer.isHidden = true
        } else {
            accessoryDockContainer.isHidden = accessoryDockContainer.subviews.isEmpty
        }
        notifySelectionState()
    }

	func selectAllBlocks() {
		guard isSelectionMode else { return }
		guard document.order.isEmpty == false else { return }
		tableView.endEditing(true)

		for row in 0..<document.order.count {
			tableView.selectRow(at: IndexPath(row: row, section: 0), animated: false, scrollPosition: .none)
		}
		notifySelectionState()
	}

	func focusLastTextBlock() {
		let id = document.order.reversed().first(where: { blockId in
			guard let block = document.block(id: blockId) else { return false }
			if case .text = block.content { return true }
			return false
		})
		guard let id else { return }
		pendingFocusBlockId = id
		focus(blockId: id)
	}

	private func enclosingBlockCell(for view: UIView) -> BlockCell? {
		var current: UIView? = view
		while let c = current {
			if let cell = c as? BlockCell { return cell }
			current = c.superview
		}
		return nil
	}

	private func lastTextBlockId() -> String? {
		document.order.reversed().first(where: { blockId in
			guard let block = document.block(id: blockId) else { return false }
			if case .text = block.content { return true }
			return false
		})
	}

	private func dictationFont(for style: TextStyle) -> UIFont {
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
			return scaled(UIFont.monospacedSystemFont(ofSize: 17, weight: .regular), textStyle: .body)
		case .listBullet, .toggle, .toggleHeader, .checkbox, .text:
			return scaled(UIFont.appDMSans(size: 17, weight: .regular), textStyle: .body)
		}
	}

	private func updateTextBlockUI(blockId: String) {
		guard let row = document.order.firstIndex(of: blockId) else { return }
		guard let block = document.block(id: blockId) else { return }
		guard case .text(let textBlock) = block.content else { return }

		let indexPath = IndexPath(row: row, section: 0)
		if let cell = tableView.cellForRow(at: indexPath) as? BlockCell {
			cell.configure(
				blockId: blockId,
				text: textBlock.text,
				style: textBlock.style,
				isFirstBlock: row == 0
			)
		}
		tableView.beginUpdates()
		tableView.endUpdates()
	}

	func insertNewBlockAtCursor() {
		guard isSelectionMode == false else { return }
		let root: UIView = view.window ?? view

		guard let textView = findFirstResponder(in: root) as? UITextView else {
			let afterId = dictationTargetBlockId ?? lastTextBlockId()
			let new = Block(content: .text(TextBlock(text: NSAttributedString(string: ""), style: initialEmptyStyle)))
			let newId = document.insert(new, after: afterId)
			if let row = document.order.firstIndex(of: newId) {
				tableView.beginUpdates()
				tableView.insertRows(at: [IndexPath(row: row, section: 0)], with: .none)
				tableView.endUpdates()
			} else {
				tableView.reloadData()
			}
			scheduleBlocksChanged(immediate: true)
			dictationTargetBlockId = newId
			dictationPrefix = NSAttributedString(string: "")
			dictationRange = nil
			return
		}

		guard let cell = enclosingBlockCell(for: textView) else {
			textView.insertText("\n")
			resetDictationState()
			return
		}

		let range = textView.selectedRange
		if let action = KeyboardAction.build(attributedText: textView.attributedText, range: range, replacement: "\n") {
			blockCell(cell, didTrigger: action)
		} else {
			textView.insertText("\n")
		}
		resetDictationState()
	}

	/// Inserts the given snapshots as ordinary editor rows after the block that currently
	/// holds the cursor (or at the end when nothing is focused).
	func insertBlocksAtCursor(_ snapshots: [EditorBlockSnapshot]) {
		guard isSelectionMode == false, !snapshots.isEmpty else { return }
		registerStructuralUndo(actionName: L.t("editor.undo.paste"))

		let root: UIView = view.window ?? view
		var afterId: String? = lastTextBlockId()
		if let textView = findFirstResponder(in: root) as? UITextView,
		   let cell = enclosingBlockCell(for: textView) {
			afterId = cell.blockId
			textView.resignFirstResponder()
		} else if let caret = hostSheetCaret, document.block(id: caret.blockId) != nil {
			afterId = caret.blockId
		}
		hostSheetCaret = nil

		let newBlocks: [Block] = blocks(fromSnapshots: snapshots)

		var previousId = afterId
		var lastInsertedTextId: String?
		for block in newBlocks {
			document.insert(block, after: previousId)
			previousId = block.id
			if case .text = block.content { lastInsertedTextId = block.id }
		}

		tableView.reloadData()
		scheduleBlocksChanged(immediate: true)

		if let focusId = lastInsertedTextId ?? previousId, let row = document.order.firstIndex(of: focusId) {
			tableView.scrollToRow(at: IndexPath(row: row, section: 0), at: .middle, animated: true)
		}
		// Refocus the editor: we resigned the first responder above, and without this
		// the keyboard stays dismissed after a paste. Caret at the end of the last
		// pasted text block.
		if let focusId = lastInsertedTextId {
			pendingFocusBlockId = focusId
			pendingFocusCursor = .end
			tableView.layoutIfNeeded()
			focusIfNeeded()
		}
	}

	/// Snapshots become editor blocks. Image rows that follow each other with nothing
	/// in between fold into one carousel block: the first row lends the block its id
	/// and style, every row keeps its own id and caption as an item, so the note
	/// expands back to the same rows when it is saved.
	private func blocks(fromSnapshots snapshots: [EditorBlockSnapshot]) -> [Block] {
		let sorted = snapshots.sorted { a, b in
			if a.position != b.position { return a.position < b.position }
			return a.id < b.id
		}
		var result: [Block] = []
		for snapshot in sorted {
			switch snapshot.kind {
			case let .text(text, style):
				let attributed = style == .code ? NSAttributedString(string: text) : parseInlineMarkdown(text)
				result.append(Block(id: snapshot.id, content: .text(TextBlock(text: attributed, style: style)), parentId: nil, children: []))
			case let .image(reference, displayStyle, caption):
				let item = MediaItem(id: snapshot.id, reference: reference, caption: caption)
				if var last = result.last, case .media(var media) = last.content, media.kind == .image {
					media.items.append(item)
					last.content = .media(media)
					result[result.count - 1] = last
				} else {
					result.append(Block(id: snapshot.id, content: .media(MediaBlock(kind: .image, items: [item], displayStyle: displayStyle)), parentId: nil, children: []))
				}
			case let .video(reference, displayStyle):
				result.append(Block(id: snapshot.id, content: .media(MediaBlock(kind: .video, reference: reference, displayStyle: displayStyle, itemId: snapshot.id)), parentId: nil, children: []))
			}
		}
		return result
	}

	/// The rows a block saves as: one per text or video block, one per photo of a
	/// carousel. `position` runs across the whole note.
	private func snapshots(for block: Block, position: inout Int) -> [EditorBlockSnapshot] {
		switch block.content {
		case let .text(textBlock):
			let kind = EditorBlockKind.text(
				text: serializeInlineMarkdown(from: textBlock.text, style: textBlock.style),
				style: textBlock.style
			)
			defer { position += 1 }
			return [EditorBlockSnapshot(id: block.id, kind: kind, parentId: nil, position: position)]
		case let .media(media):
			switch media.kind {
			case .image:
				return media.items.enumerated().map { index, item in
					defer { position += 1 }
					return EditorBlockSnapshot(
						id: index == 0 ? block.id : item.id,
						kind: .image(reference: item.reference, displayStyle: media.displayStyle, caption: item.caption),
						parentId: nil,
						position: position
					)
				}
			case .video:
				defer { position += 1 }
				return [EditorBlockSnapshot(id: block.id, kind: .video(reference: media.reference, displayStyle: media.displayStyle), parentId: nil, position: position)]
			}
		}
	}

	func replaceDictationText(_ text: String) {
		guard isSelectionMode == false else { return }
		let root: UIView = view.window ?? view

		guard let textView = findFirstResponder(in: root) as? UITextView else {
			guard let targetId = dictationTargetBlockId ?? lastTextBlockId() else { return }
			guard let block = document.block(id: targetId) else { return }
			guard case .text(let textBlock) = block.content else { return }

			if dictationTargetBlockId != targetId {
				dictationTargetBlockId = targetId
				dictationPrefix = textBlock.text
				dictationRange = nil
			}

			let prefix = dictationPrefix ?? textBlock.text
			let updated = NSMutableAttributedString(attributedString: prefix)
			let prefixString = prefix.string
			let needsSpace: Bool = {
				guard prefixString.isEmpty == false else { return false }
				guard let last = prefixString.last, last.isWhitespace == false else { return false }
				guard text.isEmpty == false else { return false }
				guard let first = text.first, first.isWhitespace == false else { return false }
				return true
			}()

			let baseFont = dictationFont(for: textBlock.style)
			let dictationColor = UIColor.label
			var attrs: [NSAttributedString.Key: Any] = [
				.font: baseFont,
				.foregroundColor: dictationColor
			]
			if prefix.length > 0, let paragraph = prefix.attribute(.paragraphStyle, at: max(prefix.length - 1, 0), effectiveRange: nil) as? NSParagraphStyle {
				attrs[.paragraphStyle] = paragraph
			}

			if needsSpace {
				updated.append(NSAttributedString(string: " ", attributes: attrs))
			}
			let dictationStart = updated.length
			updated.append(NSAttributedString(string: text, attributes: attrs))
			dictationRange = NSRange(location: dictationStart, length: max(0, updated.length - dictationStart))

			recordTextEdit(key: "dictation:\(targetId)", old: textBlock.text.string, new: updated.string, caret: updated.length, isOneGesture: true)
			document.updateText(blockId: targetId, text: updated)
			updateTextBlockUI(blockId: targetId)
			scheduleBlocksChanged()
			return
		}

		guard let cell = enclosingBlockCell(for: textView) else {
			textView.text = text
			return
		}

		if dictationTargetBlockId == nil {
			dictationTargetBlockId = cell.blockId
			dictationPrefix = textView.attributedText
			dictationRange = nil
		} else if dictationTargetBlockId != cell.blockId {
			// Focus moved to a different block mid-dictation (e.g. the user pressed
			// return or tapped elsewhere). Drop this stale cumulative result and reset
			// the transcript so speech resumes cleanly on the new block.
			dictationTargetBlockId = cell.blockId
			dictationPrefix = textView.attributedText
			dictationRange = nil
			onDictationInterrupted?()
			return
		}

		let prefix = dictationPrefix ?? NSAttributedString(string: "")
		let updated = NSMutableAttributedString(attributedString: prefix)
		let prefixString = prefix.string
		let needsSpace: Bool = {
			guard prefixString.isEmpty == false else { return false }
			guard let last = prefixString.last, last.isWhitespace == false else { return false }
			guard text.isEmpty == false else { return false }
			guard let first = text.first, first.isWhitespace == false else { return false }
			return true
		}()
		let typing = textView.typingAttributes
		let baseFont = (typing[.font] as? UIFont) ?? textView.font ?? UIFont.preferredFont(forTextStyle: .body)
		let paragraph = typing[.paragraphStyle] as? NSParagraphStyle
		let dictationColor = UIColor.label
		var attrs: [NSAttributedString.Key: Any] = [
			.font: baseFont,
			.foregroundColor: dictationColor
		]
		if let paragraph {
			attrs[.paragraphStyle] = paragraph
		}

		if needsSpace {
			updated.append(NSAttributedString(string: " ", attributes: attrs))
		}
		let dictationStart = updated.length
		updated.append(NSAttributedString(string: text, attributes: attrs))
		dictationRange = NSRange(location: dictationStart, length: max(0, updated.length - dictationStart))

		isApplyingDictationText = true
		textView.attributedText = updated
		let selection = NSRange(location: updated.length, length: 0)
		textView.selectedRange = selection
		cell.didExternallySetText(preservingSelection: selection)
		blockCell(cell, didChangeText: updated)
		isApplyingDictationText = false
	}

	func endDictation() {
		resetDictationState()
	}

	private func resetDictationState() {
		dictationTargetBlockId = nil
		dictationPrefix = nil
		dictationRange = nil
	}

	func insertText(_ text: String) {
		guard isSelectionMode == false else { return }
		guard text.isEmpty == false else { return }
		let root: UIView = view.window ?? view
		if let textView = findFirstResponder(in: root) as? UITextView {
			hostSheetCaret = nil
			textView.insertText(text)
			return
		}
		// Nobody is editing: go back to where the user was when the host sheet opened,
		// falling back to the end of the note only when that block is gone.
		if let caret = hostSheetCaret, document.block(id: caret.blockId) != nil {
			hostSheetCaret = nil
			pendingFocusBlockId = caret.blockId
			pendingFocusCursor = .position(caret.location)
			focusIfNeeded()
		} else {
			hostSheetCaret = nil
			focusLastTextBlock()
		}
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
			guard let self else { return }
			let root: UIView = self.view.window ?? self.view
			if let textView = self.findFirstResponder(in: root) as? UITextView {
				// The focus above enforces the caret for a short window; lift it so the
				// insertion can move the caret past the new text.
				self.enclosingBlockCell(for: textView)?.clearEnforcedSelection()
				textView.insertText(text)
			}
		}
	}
    
    func deleteSelectedBlocks() {
        guard let indexPaths = tableView.indexPathsForSelectedRows, !indexPaths.isEmpty else { return }
        let ids = indexPaths
            .map { $0.row }
            .sorted()
            .compactMap { row -> String? in
                guard row >= 0, row < document.order.count else { return nil }
                return document.order[row]
            }
        registerStructuralUndo(actionName: L.t("editor.undo.delete"))
        document.remove(blockIds: ids)

        if document.order.isEmpty {
			let initial = Block(content: .text(TextBlock(text: NSAttributedString(string: ""), style: initialEmptyStyle)))
            document.setBlock(initial)
            pendingFocusBlockId = initial.id
            setSelectionMode(false)
            tableView.reloadData()
			scheduleBlocksChanged(immediate: true)
            focusIfNeeded()
            return
        }
        
        tableView.reloadData()
		scheduleBlocksChanged(immediate: true)
        notifySelectionState()
    }

	/// Full document state: undo works by restoring the whole block graph plus the
	/// caret position. Structural edits (merge, split, demote, delete, paste, media
	/// insert, reorder) can't be expressed as text edits, and the text views' own
	/// history does not survive the styling passes. Blocks are shared, not copied, so
	/// a step costs little more than the block that changed.
	private struct DocumentSnapshot {
		let blocks: [String: Block]
		let order: [String]
		let focusedBlockId: String?
		let caretLocation: Int?
	}

	/// Consecutive edits that undo together.
	struct TypingRun {
		enum Kind { case insert, delete }
		var key: String
		var kind: Kind
		/// Where the caret was left, so typing somewhere else starts a new step.
		var caret: Int
		var characters: Int
		var lastEdit: CFTimeInterval

		static let pause: CFTimeInterval = 1.5
		static let longRun = 40

		/// Whether an edit continues this run: same place, same direction, no pause,
		/// and not a new word once the run is already long.
		func continues(key: String, kind: Kind, caretBefore: Int, startsWord: Bool, now: CFTimeInterval) -> Bool {
			self.key == key && self.kind == kind && caret == caretBefore
				&& now - lastEdit < Self.pause
				&& (startsWord && characters >= Self.longRun) == false
		}

		/// Whether an edit is the keyboard correcting the word just typed. It can come
		/// long after the last key, on the tap that asks to undo: as a step of its own,
		/// that undo would only take the correction back.
		func isCorrected(key: String, old: NSString, new: NSString, caretBefore: Int, caret newCaret: Int) -> Bool {
			guard self.key == key, kind == .insert, caret == caretBefore, newCaret <= new.length else { return false }
			let before = old.substring(to: caretBefore) as NSString
			let after = new.substring(to: newCaret) as NSString
			let same = before.commonPrefix(with: after as String, options: .literal) as NSString
			// Adding or removing at the caret leaves the rest alone: that is plain typing.
			guard same.length < before.length, after.length > same.length else { return false }
			let replaced = before.substring(from: same.length)
			return replaced.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
		}
	}

	/// Call BEFORE the document takes the new text of a block. Keystrokes join the
	/// current run; anything else opens a new undo step.
	private func recordTextEdit(key: String, old: String, new: String, caret: Int, isOneGesture: Bool) {
		let oldText = old as NSString, newText = new as NSString
		let delta = newText.length - oldText.length
		let caretBefore = min(max(0, caret - delta), oldText.length)
		let isCorrection = typingRun?.isCorrected(key: key, old: oldText, new: newText, caretBefore: caretBefore, caret: caret) ?? false
		let kind: TypingRun.Kind = delta < 0 && isCorrection == false ? .delete : .insert
		let now = CACurrentMediaTime()
		let startsWord: Bool = {
			guard kind == .insert, caret >= 2, caret <= newText.length else { return false }
			let typed = newText.substring(with: NSRange(location: caret - 1, length: 1))
			let before = newText.substring(with: NSRange(location: caret - 2, length: 1))
			return before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
				&& typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
		}()
		let joins: Bool = {
			guard let run = typingRun else { return false }
			if isOneGesture { return run.key == key }
			if isCorrection { return true }
			return run.continues(key: key, kind: kind, caretBefore: caretBefore, startsWord: startsWord, now: now)
		}()
		if joins == false {
			registerStructuralUndo(actionName: L.t("editor.undo.typing"), caret: caretBefore)
		}
		typingRun = TypingRun(
			key: key,
			kind: kind,
			caret: caret,
			characters: (joins ? typingRun?.characters ?? 0 : 0) + abs(delta),
			lastEdit: now
		)
	}

	func blockCellWillPaste() {
		typingRun = nil
	}

	private func publishUndoState() {
		onUndoStateChange?(blockUndoManager.canUndo, blockUndoManager.canRedo)
	}

	private func captureDocumentSnapshot(caret knownCaret: Int? = nil) -> DocumentSnapshot {
		let root: UIView = view.window ?? view
		var focusedId: String?
		var caret: Int?
		if let textView = findFirstResponder(in: root) as? UITextView,
		   let cell = enclosingBlockCell(for: textView) {
			focusedId = cell.blockId
			caret = knownCaret ?? textView.selectedRange.location
		}
		return DocumentSnapshot(
			blocks: document.blocks,
			order: document.order,
			focusedBlockId: focusedId,
			caretLocation: caret
		)
	}

	/// Call BEFORE a structural mutation.
	func registerStructuralUndo(actionName: String, caret: Int? = nil) {
		typingRun = nil
		let snapshot = captureDocumentSnapshot(caret: caret)
		blockUndoManager.registerUndo(withTarget: self) { target in
			target.restoreDocumentSnapshot(snapshot)
		}
		blockUndoManager.setActionName(actionName)
		publishUndoState()
	}

	private func restoreDocumentSnapshot(_ snapshot: DocumentSnapshot) {
		typingRun = nil
		hideReorderGrip()
		// Registering the current state as the inverse makes redo work for free.
		let inverse = captureDocumentSnapshot()
		let actionName = blockUndoManager.isUndoing ? blockUndoManager.undoActionName : blockUndoManager.redoActionName
		blockUndoManager.registerUndo(withTarget: self) { target in
			target.restoreDocumentSnapshot(inverse)
		}
		if actionName.isEmpty == false { blockUndoManager.setActionName(actionName) }

		let oldOrder = document.order
		let oldBlocks = document.blocks
		document.replaceAll(blocks: Array(snapshot.blocks.values), order: snapshot.order)
		if isSelectionMode { setSelectionMode(false) }

		// Rows are updated in place: reloading the table would drop the keyboard and
		// flash the note on every ⌘Z.
		var staleMediaIds: [String] = []
		for cell in tableView.visibleCells {
			guard let id = (cell as? BlockSelectableCell)?.blockId, let block = document.block(id: id) else { continue }
			switch block.content {
			case .text(let textBlock):
				guard let blockCell = cell as? BlockCell else { continue }
				let isFirst = document.order.first == id
				guard oldBlocks[id] != block || isFirst != (oldOrder.first == id) else { continue }
				blockCell.clearEnforcedSelection()
				blockCell.configure(blockId: id, text: textBlock.text, style: textBlock.style, isFirstBlock: isFirst)
			case .media(let media):
				guard oldBlocks[id] != block else { continue }
				if (cell as? MediaBlockCell)?.update(items: media.items, displayStyle: media.displayStyle) != true {
					staleMediaIds.append(id)
				}
			}
		}

		// On a phone with the keyboard closed, undoing must not open it.
		let isEditing = tableView.visibleCells.contains { ($0 as? BlockCell)?.textView.isFirstResponder == true }
		let focusId: String? = {
			guard isEditing || isMacRuntime() else { return nil }
			guard let id = snapshot.focusedBlockId, case .text? = document.block(id: id)?.content else { return nil }
			return id
		}()
		if let focusId {
			// Take the keyboard before the row that has it goes away.
			let target = tableView.visibleCells.first { ($0 as? BlockCell)?.blockId == focusId } as? BlockCell
			target?.textView.becomeFirstResponder()
			pendingFocusBlockId = focusId
			pendingFocusCursor = snapshot.caretLocation.map { .position($0) } ?? .end
		}

		let firstTouched = document.order.first { oldBlocks[$0] != document.block(id: $0) }
		applyOrderChange(oldOrder: oldOrder) { [weak self] in
			guard let self else { return }
			let staleRows = staleMediaIds.compactMap { self.document.order.firstIndex(of: $0) }.map { IndexPath(row: $0, section: 0) }
			if staleRows.isEmpty {
				self.tableView.beginUpdates()
				self.tableView.endUpdates()
			} else {
				self.tableView.reloadRows(at: staleRows, with: .none)
			}
			if focusId != nil {
				self.focusIfNeeded()
			} else if let firstTouched, let row = self.document.order.firstIndex(of: firstTouched) {
				self.tableView.scrollToRow(at: IndexPath(row: row, section: 0), at: .none, animated: true)
			}
			self.refreshFirstBlockPlaceholder()
		}
		scheduleBlocksChanged(immediate: true)
	}

	func performDocumentUndo() {
		guard blockUndoManager.canUndo else { return }
		blockUndoManager.undo()
		publishUndoState()
	}

	func performDocumentRedo() {
		guard blockUndoManager.canRedo else { return }
		blockUndoManager.redo()
		publishUndoState()
	}

	func selectedBlockSnapshots() -> [EditorBlockSnapshot] {
		guard let indexPaths = tableView.indexPathsForSelectedRows, !indexPaths.isEmpty else { return [] }
		let sorted = indexPaths.sorted { a, b in
			if a.section != b.section { return a.section < b.section }
			return a.row < b.row
		}
		var position = 0
		return sorted.flatMap { indexPath -> [EditorBlockSnapshot] in
			guard indexPath.row >= 0, indexPath.row < document.order.count else { return [] }
			let blockId = document.order[indexPath.row]
			guard let block = document.block(id: blockId) else { return [] }
			return snapshots(for: block, position: &position)
		}
	}

	func copySelectedBlocksToPasteboard(format: EditorCopyFormat = .formatted) {
		let snapshots = selectedBlockSnapshots()
		guard !snapshots.isEmpty else { return }
		writeSnapshotsToPasteboard(snapshots, format: format)
	}

	/// Always writes the structured (lossless) block representation, which internal
	/// paste uses to rebuild blocks exactly (checkbox state, inline bold/italic/strike).
	/// What external apps see depends on the format: rich text (RTF + HTML + a plain
	/// string with no markup) or the markdown source as plain text.
	private func writeSnapshotsToPasteboard(_ snapshots: [EditorBlockSnapshot], format: EditorCopyFormat) {
		var blocksPayload: [String: Any] = [:]
		if let data = try? JSONEncoder().encode(snapshots) {
			blocksPayload[EditorClipboard.blocksType] = data
		}
		let item: [String: Any]
		switch format {
		case .markdown:
			var markdownItem = blocksPayload
			markdownItem[EditorClipboard.plainText] = makeMarkdown(from: snapshots)
			item = markdownItem
		case .formatted:
			let paragraphs = snapshots
				.sorted { a, b in a.position != b.position ? a.position < b.position : a.id < b.id }
				.compactMap { snapshot -> ClipboardExport.Paragraph? in
					guard case let .text(text, style) = snapshot.kind else { return nil }
					let attributed = style == .code ? NSAttributedString(string: text) : parseInlineMarkdown(text)
					return ClipboardExport.Paragraph(style: style, text: attributed)
				}
			item = ClipboardExport.richContent(paragraphs: paragraphs).pasteboardItem(extra: blocksPayload)
		}
		UIPasteboard.general.setItems([item], options: [:])
	}

	func cutSelectedBlocksToPasteboard() {
		copySelectedBlocksToPasteboard()
		deleteSelectedBlocks()
	}
    
    func setBlocks(_ snapshots: [EditorBlockSnapshot]) {
        blockUndoManager.removeAllActions()
        typingRun = nil
        publishUndoState()
        let blocks = self.blocks(fromSnapshots: snapshots)
        let orderIds = blocks.map { $0.id }
        // The host reloads the note it already shows when its view comes back (after
        // a full-screen cover, or a pop from a linked note). That is a refresh of the
        // same document, so it must leave the keyboard as it is: only a document
        // with no block in common with the current one counts as opening a note.
        let isReloadOfCurrentDocument = Set(document.order).isDisjoint(with: orderIds) == false
        let shouldFocus = autoFocusOnAppear && isReloadOfCurrentDocument == false
        document.replaceAll(blocks: blocks, order: orderIds)
        // Notes whose last block is media (dropped image, share extension) get a
        // trailing text row so there is always somewhere to write.
        if ensureTrailingTextBlock() {
            scheduleBlocksChanged(immediate: true)
        }

		if shouldFocus {
			if document.order.isEmpty {
				let initial = Block(content: .text(TextBlock(text: NSAttributedString(string: ""), style: initialEmptyStyle)))
				document.setBlock(initial)
				pendingFocusBlockId = initial.id
			} else {
				pendingFocusBlockId = document.order.first(where: { id in
					guard let block = document.block(id: id) else { return false }
					if case .text = block.content { return true }
					return false
				}) ?? document.order.first
			}
		} else {
			pendingFocusBlockId = nil
		}

        if isSelectionMode {
            setSelectionMode(false)
        }

        tableView.reloadData()
		scheduleBlocksChanged(immediate: true)
		// Blocks set before the editor is on screen wait for viewDidAppear to focus.
		if shouldFocus, viewIfLoaded?.window != nil {
			focusIfNeeded()
		}
    }

    func snapshotBlocks() -> [EditorBlockSnapshot] {
        var position = 0
        return document.order.flatMap { blockId -> [EditorBlockSnapshot] in
            guard let block = document.block(id: blockId) else { return [] }
            return snapshots(for: block, position: &position)
        }
    }

	private func scheduleBlocksChanged(immediate: Bool = false) {
		refreshFirstBlockPlaceholder()
		blocksChangedWorkItem?.cancel()
		if immediate {
			onBlocksChanged?(snapshotBlocks())
			return
		}
		let workItem = DispatchWorkItem { [weak self] in
			guard let self else { return }
			self.onBlocksChanged?(self.snapshotBlocks())
		}
		blocksChangedWorkItem = workItem
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: workItem)
	}

	private func makeMarkdown(from snapshots: [EditorBlockSnapshot]) -> String {
		let sorted = snapshots.sorted { a, b in
			if a.position != b.position { return a.position < b.position }
			return a.id < b.id
		}

		var parts: [String] = []
		parts.reserveCapacity(sorted.count)

		for block in sorted {
			switch block.kind {
			case let .text(text, style):
				let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
				guard !trimmed.isEmpty else { continue }
				switch style {
				case .title:
					parts.append("# \(trimmed)")
				case .description:
					parts.append("## \(trimmed)")
				case .heading3:
					parts.append("### \(trimmed)")
				case .heading4:
					parts.append("#### \(trimmed)")
				case .heading5:
					parts.append("##### \(trimmed)")
				case .heading6:
					parts.append("###### \(trimmed)")
				case .code:
					parts.append("```\n\(trimmed)\n```")
				case .listBullet:
					parts.append("- \(trimmed)")
				case .checkbox:
					if trimmed.hasPrefix("[") {
						parts.append("- \(trimmed)")
					} else {
						parts.append("- [ ] \(trimmed)")
					}
				default:
					parts.append(trimmed)
				}
			case let .image(reference, _, caption):
				let ref = reference.trimmingCharacters(in: .whitespacesAndNewlines)
				guard !ref.isEmpty else { continue }
				let alt = caption.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "]", with: "\\]")
				parts.append("![\(alt)](\(ref))")
			case let .video(reference, _):
				let ref = reference.trimmingCharacters(in: .whitespacesAndNewlines)
				guard !ref.isEmpty else { continue }
				parts.append("[](\(ref))")
			}
		}

		return parts.joined(separator: "\n\n")
	}

    private enum InlineKind {
        case bold
        case italic
        case strike
        case code
    }

    private struct InlineToken {
        let literal: String
        let kind: InlineKind
    }

    private struct OpenMarker {
        let token: InlineToken
        let startUtf16: Int
    }

	private struct ParsedMarkdownBlock {
		let style: TextStyle
		let text: NSAttributedString
	}

	/// Parses pasted text as markdown: block markers (headings, bullets, checkboxes,
	/// dividers, code fences) become real blocks and inline markers (**bold**,
	/// *italic*, ~~strike~~, `code`) become real formatting. Plain text is just the
	/// degenerate case: one text block per line.
	private func parseMarkdownBlocks(_ raw: String) -> [ParsedMarkdownBlock] {
		let normalized = raw
			.replacingOccurrences(of: "\r\n", with: "\n")
			.replacingOccurrences(of: "\r", with: "\n")
		let lines = normalized.components(separatedBy: "\n")
		var result: [ParsedMarkdownBlock] = []
		var i = 0
		while i < lines.count {
			let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
			if trimmed.isEmpty { i += 1; continue }

			if trimmed.hasPrefix("```") {
				var codeLines: [String] = []
				i += 1
				while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") == false {
					codeLines.append(lines[i])
					i += 1
				}
				if i < lines.count { i += 1 } // consume the closing fence
				let code = codeLines.joined(separator: "\n")
				if code.isEmpty == false {
					result.append(ParsedMarkdownBlock(style: .code, text: NSAttributedString(string: code)))
				}
				continue
			}
			i += 1

			if trimmed == "---" || trimmed == "----" || trimmed == "***" || trimmed == "___" {
				result.append(ParsedMarkdownBlock(style: .text, text: NSAttributedString(string: "----")))
				continue
			}

			func stripped(_ prefix: String) -> String? {
				trimmed.hasPrefix(prefix) ? String(trimmed.dropFirst(prefix.count)) : nil
			}

			if let rest = stripped("###### ") { result.append(ParsedMarkdownBlock(style: .heading6, text: parseInlineMarkdown(rest))); continue }
			if let rest = stripped("##### ") { result.append(ParsedMarkdownBlock(style: .heading5, text: parseInlineMarkdown(rest))); continue }
			if let rest = stripped("#### ") { result.append(ParsedMarkdownBlock(style: .heading4, text: parseInlineMarkdown(rest))); continue }
			if let rest = stripped("### ") { result.append(ParsedMarkdownBlock(style: .heading3, text: parseInlineMarkdown(rest))); continue }
			if let rest = stripped("## ") { result.append(ParsedMarkdownBlock(style: .description, text: parseInlineMarkdown(rest))); continue }
			if let rest = stripped("# ") { result.append(ParsedMarkdownBlock(style: .title, text: parseInlineMarkdown(rest))); continue }

			var checkboxRest: String?
			var checked = false
			for p in ["- [ ] ", "* [ ] ", "[ ] "] where trimmed.hasPrefix(p) {
				checkboxRest = String(trimmed.dropFirst(p.count))
				checked = false
			}
			for p in ["- [x] ", "- [X] ", "* [x] ", "* [X] ", "[x] ", "[X] "] where trimmed.hasPrefix(p) {
				checkboxRest = String(trimmed.dropFirst(p.count))
				checked = true
			}
			if let rest = checkboxRest {
				let combined = NSMutableAttributedString(string: checked ? "[x] " : "[ ] ")
				combined.append(parseInlineMarkdown(rest))
				result.append(ParsedMarkdownBlock(style: .checkbox, text: combined))
				continue
			}

			if let rest = stripped("- ") { result.append(ParsedMarkdownBlock(style: .listBullet, text: parseInlineMarkdown(rest))); continue }
			if let rest = stripped("* ") { result.append(ParsedMarkdownBlock(style: .listBullet, text: parseInlineMarkdown(rest))); continue }
			if let rest = stripped("> ") { result.append(ParsedMarkdownBlock(style: .toggle, text: parseInlineMarkdown(rest))); continue }

			result.append(ParsedMarkdownBlock(style: .text, text: parseInlineMarkdown(trimmed)))
		}
		return result
	}

	private func handleMarkdownPaste(text: String, cell: BlockCell) {
		let parsed = parseMarkdownBlocks(text)
		guard parsed.isEmpty == false else { return }

		let currentText = cell.textView.attributedText ?? NSAttributedString(string: "")
		document.updateText(blockId: cell.blockId, text: currentText)
		let oldOrder = document.order
		let range = cell.textView.selectedRange

		var afterId = cell.blockId
		var startIndex = 0
		var focusTargetId: String?

		if let current = document.block(id: cell.blockId), case .text(let currentBlock) = current.content {
			let ns = currentBlock.text.string as NSString
			let isCurrentEmpty: Bool = {
				if currentBlock.style == .checkbox { return ns.length <= 4 }
				return currentBlock.text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			}()
			let first = parsed[0]
			if isCurrentEmpty {
				// Replace the empty block with the first parsed block.
				var updated = current
				updated.content = .text(TextBlock(text: first.text, style: first.style))
				document.setBlock(updated)
				startIndex = 1
				focusTargetId = current.id
			} else if first.style == .text, currentBlock.style != .code {
				// Splice a plain first line at the caret, like a regular paste.
				let location = max(0, min(range.location, ns.length))
				let length = max(0, min(range.length, ns.length - location))
				let updatedText = NSMutableAttributedString(attributedString: currentBlock.text)
				updatedText.replaceCharacters(in: NSRange(location: location, length: length), with: first.text)
				var updated = current
				updated.content = .text(TextBlock(text: updatedText, style: currentBlock.style))
				document.setBlock(updated)
				startIndex = 1
				focusTargetId = current.id
			}
		}

		for parsedBlock in parsed[startIndex...] {
			let block = Block(content: .text(TextBlock(text: parsedBlock.text, style: parsedBlock.style)))
			_ = document.insert(block, after: afterId)
			afterId = block.id
			focusTargetId = block.id
		}

		pendingFocusBlockId = focusTargetId
		pendingFocusCursor = .end

		if let updated = document.block(id: cell.blockId),
		   case .text(let updatedBlock) = updated.content,
		   let row = document.order.firstIndex(of: cell.blockId) {
			cell.configure(blockId: cell.blockId, text: updatedBlock.text, style: updatedBlock.style, isFirstBlock: row == 0)
		}

		applyOrderChange(oldOrder: oldOrder) { [weak self] in
			guard let self else { return }
			self.scheduleBlocksChanged(immediate: true)
			self.focusIfNeeded()
		}
	}

    private func parseInlineMarkdown(_ markdown: String) -> NSAttributedString {
        let tokens: [InlineToken] = [
            InlineToken(literal: "~~", kind: .strike),
            InlineToken(literal: "**", kind: .bold),
            InlineToken(literal: "__", kind: .bold),
            InlineToken(literal: "`", kind: .code),
            InlineToken(literal: "*", kind: .italic),
            InlineToken(literal: "_", kind: .italic)
        ]

        let chars = Array(markdown)
        func matches(_ token: InlineToken, at i: Int) -> Bool {
            let t = Array(token.literal)
            guard i + t.count <= chars.count else { return false }
            for j in 0..<t.count where chars[i + j] != t[j] { return false }
            return true
        }

        func hasClosing(_ token: InlineToken, after i: Int) -> Bool {
            let t = Array(token.literal)
            guard i < chars.count else { return false }
            if t.isEmpty { return false }
            var k = i
            while k + t.count <= chars.count {
                var ok = true
                for j in 0..<t.count where chars[k + j] != t[j] { ok = false; break }
                if ok { return true }
                k += 1
            }
            return false
        }

        var output = ""
        var outputUtf16 = 0
        var stack: [OpenMarker] = []
        var closed: [(kind: InlineKind, range: NSRange)] = []

        func appendLiteral(_ s: String) {
            output.append(contentsOf: s)
            outputUtf16 += s.utf16.count
        }

        var i = 0
        while i < chars.count {
            if let token = tokens.first(where: { matches($0, at: i) }) {
                if let openIndex = stack.lastIndex(where: { $0.token.literal == token.literal }) {
                    let open = stack.remove(at: openIndex)
                    let range = NSRange(location: open.startUtf16, length: outputUtf16 - open.startUtf16)
                    if range.length > 0 {
                        closed.append((kind: token.kind, range: range))
                    }
                    i += token.literal.count
                    continue
                } else if hasClosing(token, after: i + token.literal.count) {
                    stack.append(OpenMarker(token: token, startUtf16: outputUtf16))
                    i += token.literal.count
                    continue
                } else {
                    appendLiteral(token.literal)
                    i += token.literal.count
                    continue
                }
            }

            let c = chars[i]
            let s = String(c)
            appendLiteral(s)
            i += 1
        }

        let attributed = NSMutableAttributedString(string: output)
        let base = UIFont.preferredFont(forTextStyle: .body)
        let mono = UIFont.monospacedSystemFont(ofSize: base.pointSize, weight: .regular)

        func applyTraits(_ traits: UIFontDescriptor.SymbolicTraits, to range: NSRange) {
            let current = attributed.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont ?? base
            attributed.addAttribute(.font, value: current.withTraits(traits), range: range)
        }

        for change in closed {
            switch change.kind {
            case .bold:
                applyTraits(.traitBold, to: change.range)
                attributed.addAttribute(.appInlineBold, value: true, range: change.range)
            case .italic:
                applyTraits(.traitItalic, to: change.range)
                attributed.addAttribute(.appInlineItalic, value: true, range: change.range)
            case .strike:
                attributed.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: change.range)
                attributed.addAttribute(.appInlineStrike, value: true, range: change.range)
            case .code:
                attributed.addAttribute(.font, value: mono, range: change.range)
                attributed.addAttribute(.appInlineCode, value: true, range: change.range)
            }
        }

        return attributed
    }

    private func serializeInlineMarkdown(
        from attributed: NSAttributedString,
        style: TextStyle,
        splitCheckboxPrefix: Bool = true
    ) -> String {
        if style == .code { return attributed.string }

        // The "[ ] " / "[x] " prefix of a checkbox is markup, not content. Emit it
        // verbatim so inline formatting on the first word never wraps it
        // ("**[ ] text**" is not a checkbox line for the web or the previews).
        if splitCheckboxPrefix, style == .checkbox, attributed.length >= 4 {
            let prefix = (attributed.string as NSString).substring(to: 4)
            if prefix == "[ ] " || prefix.lowercased() == "[x] " {
                let rest = attributed.attributedSubstring(from: NSRange(location: 4, length: attributed.length - 4))
                return prefix + serializeInlineMarkdown(from: rest, style: style, splitCheckboxPrefix: false)
            }
        }

        struct Key: Equatable {
            let isMono: Bool
            let isBold: Bool
            let isItalic: Bool
            let isStrike: Bool
        }

        func boolAttr(_ attrs: [NSAttributedString.Key: Any], _ key: NSAttributedString.Key) -> Bool {
            if let b = attrs[key] as? Bool { return b }
            if let n = attrs[key] as? NSNumber { return n.boolValue }
            return false
        }

        func baseFont(for style: TextStyle) -> UIFont {
            switch style {
            case .title:
                return UIFont.appSpaceGrotesk(size: 32, weight: .bold)
            case .description:
                return UIFont.appSpaceGrotesk(size: 26, weight: .bold)
            case .heading3:
                return UIFont.appSpaceGrotesk(size: 22, weight: .semibold)
            case .heading4:
                return UIFont.appSpaceGrotesk(size: 19, weight: .semibold)
            case .heading5:
                return UIFont.appSpaceGrotesk(size: 17, weight: .medium)
            case .heading6:
                return UIFont.appSpaceGrotesk(size: 15, weight: .medium)
            case .code:
                return UIFont.monospacedSystemFont(ofSize: 17, weight: .regular)
            case .listBullet, .toggle, .toggleHeader, .checkbox, .text:
                return UIFont.appDMSans(size: 17, weight: .regular)
            }
        }

        let base = baseFont(for: style)
        let baseTraits = base.fontDescriptor.symbolicTraits
        let baseName = base.fontName.lowercased()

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

        func isNamedBold(_ fontName: String) -> Bool {
            let n = fontName.lowercased()
            return n.contains("bold") || n.contains("semibold") || n.contains("demibold") || n.contains("heavy") || n.contains("black")
        }

        func isNamedItalic(_ fontName: String) -> Bool {
            let n = fontName.lowercased()
            return n.contains("italic") || n.contains("oblique")
        }

        func wrap(_ text: String, key: Key) -> String {
            guard !text.isEmpty else { return text }

            var start = text.startIndex
            var end = text.endIndex
            while start < end, text[start].isWhitespace {
                start = text.index(after: start)
            }
            while end > start, text[text.index(before: end)].isWhitespace {
                end = text.index(before: end)
            }

            let leading = String(text[..<start])
            let core = String(text[start..<end])
            let trailing = String(text[end...])

            if core.isEmpty { return text }

            if key.isMono {
                return leading + "`" + core + "`" + trailing
            }

            var prefix = ""
            var suffix = ""

            if key.isBold && key.isItalic {
                prefix += "***"
                suffix = "***" + suffix
            } else {
                if key.isBold {
                    prefix += "**"
                    suffix = "**" + suffix
                }
                if key.isItalic {
                    prefix += "*"
                    suffix = "*" + suffix
                }
            }

            if key.isStrike {
                prefix = "~~" + prefix
                suffix += "~~"
            }

            return leading + prefix + core + suffix + trailing
        }

        var result = ""
        var buffer = ""
        var lastKey: Key?

		func flushBufferedText() {
			guard let currentKey = lastKey else { return }
			result += wrap(buffer, key: currentKey)
			buffer = ""
			lastKey = nil
		}

		func escapedLinkLabel(_ text: String) -> String {
			text
				.replacingOccurrences(of: "[", with: "\\[")
				.replacingOccurrences(of: "]", with: "\\]")
		}

		let ns = attributed.string as NSString
		let markdownLinkRegex = try! NSRegularExpression(
			pattern: "\\[([^\\]]+)\\]\\(([^\\s\\)]+)\\)",
			options: []
		)
		let markdownLinkRanges: [NSRange] = markdownLinkRegex
			.matches(in: attributed.string, options: [], range: NSRange(location: 0, length: ns.length))
			.map { $0.range(at: 0) }

        attributed.enumerateAttributes(in: NSRange(location: 0, length: attributed.length), options: []) { attrs, range, _ in
            // A location chip is one attachment character; its text is the `📍 name` label.
            let substring = (attrs[.appInlineLocationLabel] as? String) ?? attributed.attributedSubstring(from: range).string
			let intersectsMarkdownLink = markdownLinkRanges.contains(where: { NSIntersectionRange($0, range).length > 0 })

			let linkURL: URL? = {
				if let u = attrs[.link] as? URL { return u }
				if let s = attrs[.link] as? String { return URL(string: s) }
				if let s = attrs[.appInlineLinkUrl] as? String { return URL(string: s) }
				return nil
			}()
			if !intersectsMarkdownLink, let linkURL {
				flushBufferedText()
				result += "[\(escapedLinkLabel(substring))](\(linkURL.absoluteString))"
				return
			}

			if !intersectsMarkdownLink,
			   let noteLinkIdValue = attrs[.appInlineNoteLinkId] {
				let noteId: String? = {
					if let s = noteLinkIdValue as? String { return s }
					if let n = noteLinkIdValue as? NSNumber { return n.stringValue }
					return nil
				}()
				if let noteId, !noteId.isEmpty {
					flushBufferedText()
					result += "[\(escapedLinkLabel(substring))](konuq://note/\(noteId))"
					return
				}
			}

			let storedBold = boolAttr(attrs, .appInlineBold)
			let storedItalic = boolAttr(attrs, .appInlineItalic)
			let storedCode = boolAttr(attrs, .appInlineCode)
			let storedStrike = boolAttr(attrs, .appInlineStrike)
            let font = (attrs[.font] as? UIFont) ?? base
            let traits = font.fontDescriptor.symbolicTraits
            let name = font.fontName.lowercased()
			let weight = weightValue(font)
			let baseWeight = weightValue(base)
			let slant = slantValue(font)
			let baseSlant = slantValue(base)

            let key = Key(
                isMono: storedCode || isMonospaced(font),
                isBold: storedBold || ((weight - baseWeight) > 0.12) || (baseWeight < UIFont.Weight.semibold.rawValue && weight >= UIFont.Weight.semibold.rawValue) || ((traits.contains(.traitBold) && !baseTraits.contains(.traitBold)) || (isNamedBold(name) && !isNamedBold(baseName))),
                isItalic: storedItalic || (abs(slant) > 0.01 && abs(baseSlant) <= 0.01) || ((traits.contains(.traitItalic) && !baseTraits.contains(.traitItalic)) || (isNamedItalic(name) && !isNamedItalic(baseName))),
                // A checked checkbox strikes its text for presentation only: never
                // serialize that as ~~…~~, or the strike becomes real content and
                // unchecking the box can no longer remove it.
                isStrike: boolAttr(attrs, .appInlineCheckboxAutoStrike)
                    ? false
                    : (storedStrike || (attrs[.strikethroughStyle] != nil))
            )

            if let lastKey, lastKey == key {
                buffer += substring
                return
            }

			flushBufferedText()

            lastKey = key
            buffer = substring
        }

		flushBufferedText()
		if result.isEmpty {
            result = attributed.string
        }

        return Self.mergeAdjacentMarkdownLinks(result)
    }

	/// `enumerateAttributes` walks attribute RUNS, so one link whose range is split
	/// by an unrelated attribute boundary is emitted as two adjacent
	/// `[a](url)[b](url)` segments — which renders as two separate anchors on the
	/// web (two hover highlights). Fold neighbours that share the same URL.
	private static func mergeAdjacentMarkdownLinks(_ markdown: String) -> String {
		guard markdown.contains("](") else { return markdown }
		let pattern = "\\[([^\\]]*)\\]\\(([^)\\s]+)\\)\\[([^\\]]*)\\]\\(\\2\\)"
		guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return markdown }
		var current = markdown
		// Each pass merges one neighbour per link; repeat until stable (a link split
		// into N runs needs N-1 merges).
		while true {
			let range = NSRange(location: 0, length: (current as NSString).length)
			let merged = regex.stringByReplacingMatches(in: current, options: [], range: range, withTemplate: "[$1$3]($2)")
			if merged == current { return current }
			current = merged
		}
	}
    
    @objc
    private func moveSelectedUp() {
        guard let indexPaths = tableView.indexPathsForSelectedRows else { return }
        let indices = indexPaths.map { $0.row }.sorted()
        for i in indices {
            document.move(from: i, to: max(i-1, 0))
        }
        tableView.reloadData()
        reselect(indices.map { IndexPath(row: max($0-1, 0), section: 0) })
    }
    
    @objc
    private func moveSelectedDown() {
        guard let indexPaths = tableView.indexPathsForSelectedRows else { return }
        let indices = indexPaths.map { $0.row }.sorted(by: >)
        for i in indices {
            document.move(from: i, to: min(i+1, document.order.count-1))
        }
        tableView.reloadData()
        reselect(indices.map { IndexPath(row: min($0+1, document.order.count-1), section: 0) })
    }
    
    private func reselect(_ indexPaths: [IndexPath]) {
        for ip in indexPaths {
            tableView.selectRow(at: ip, animated: false, scrollPosition: .none)
			(tableView.cellForRow(at: ip) as? BlockSelectableCell)?.isSelectionMode = true
        }
        notifySelectionState()
    }
    
    private func focusIfNeeded() {
        guard let id = pendingFocusBlockId else { return }
        let cursor = pendingFocusCursor
		if focusVisibleTextCell(blockId: id, cursor: cursor) {
			pendingFocusBlockId = nil
			pendingFocusCursor = .end
			return
		}

		guard let row = document.order.firstIndex(of: id) else {
			pendingFocusBlockId = nil
			pendingFocusCursor = .end
			return
		}
		let indexPath = IndexPath(row: row, section: 0)
		// Only as far as it takes to show the row: centring it made the text jump
		// on every Return near the edge of the screen.
		tableView.scrollToRow(at: indexPath, at: .none, animated: false)
		tableView.layoutIfNeeded()

		if focusVisibleTextCell(blockId: id, cursor: cursor) {
			pendingFocusBlockId = nil
			pendingFocusCursor = .end
		}
    }

	private enum FocusCursorPlacement {
		case start
		case end
		case position(Int)
	}

	private func focusVisibleTextCell(blockId: String, cursor: FocusCursorPlacement = .end) -> Bool {
		guard let row = document.order.firstIndex(of: blockId) else { return false }
		let indexPath = IndexPath(row: row, section: 0)
		guard let cell = tableView.cellForRow(at: indexPath) as? BlockCell else { return false }
		guard let block = document.block(id: blockId) else { return false }
		guard case .text(let textBlock) = block.content else { return false }

		cell.configure(
			blockId: blockId,
			text: textBlock.text,
			style: textBlock.style,
			isFirstBlock: row == 0
		)
		cell.textView.becomeFirstResponder()
		// Enforced for a short window: anything that tries to push the caret back to
		// the end (UIKit focus restoration, inline-attribute passes) gets corrected.
		placeCaret(cursor, in: cell)
		if textBlock.text.length == 0 {
			cell.setInlineTypingModes(bold: persistentInlineBoldMode, italic: persistentInlineItalicMode)
		}
		return true
	}

	private func applyOrderChange(oldOrder: [String], completion: @escaping () -> Void) {
		let newOrder = document.order
		guard oldOrder != newOrder else {
			completion()
			return
		}

		let oldSet = Set(oldOrder)
		let newSet = Set(newOrder)
		let removedIds = oldOrder.filter { !newSet.contains($0) }
		let insertedIds = newOrder.filter { !oldSet.contains($0) }

		let commonOld = oldOrder.filter { newSet.contains($0) }
		let commonNew = newOrder.filter { oldSet.contains($0) }
		let isInsertDeleteOnly = (commonOld == commonNew)

		guard isInsertDeleteOnly else {
			tableView.reloadData()
			completion()
			return
		}

		let deleteIndexPaths = removedIds.compactMap { id -> IndexPath? in
			guard let idx = oldOrder.firstIndex(of: id) else { return nil }
			return IndexPath(row: idx, section: 0)
		}
		let insertIndexPaths = insertedIds.compactMap { id -> IndexPath? in
			guard let idx = newOrder.firstIndex(of: id) else { return nil }
			return IndexPath(row: idx, section: 0)
		}

		tableView.performBatchUpdates {
			if !deleteIndexPaths.isEmpty {
				tableView.deleteRows(at: deleteIndexPaths, with: .none)
			}
			if !insertIndexPaths.isEmpty {
				tableView.insertRows(at: insertIndexPaths, with: .none)
			}
		} completion: { _ in
			completion()
		}
	}
    
    private func focus(blockId: String) {
        guard let row = document.order.firstIndex(of: blockId) else { return }
		let idToFocus: String? = {
			guard let block = document.block(id: blockId) else { return nil }
			if case .text = block.content { return blockId }
			let nextText = document.order.dropFirst(row + 1).first(where: { id in
				guard let b = document.block(id: id) else { return false }
				if case .text = b.content { return true }
				return false
			})
			if let nextText { return nextText }
			let newText = Block(content: .text(TextBlock(text: NSAttributedString(string: ""), style: .text)))
			_ = document.insert(newText, after: blockId)
			tableView.reloadData()
			scheduleBlocksChanged(immediate: true)
			return newText.id
		}()

		guard let idToFocus else { return }
		pendingFocusBlockId = idToFocus
		focusIfNeeded()
    }

    private func focusLastBlock() {
        guard let lastId = document.order.last else { return }
        focus(blockId: lastId)
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        document.order.count
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let blockId = document.order[indexPath.row]
		guard let block = document.block(id: blockId) else {
			return tableView.dequeueReusableCell(withIdentifier: BlockCell.reuseId, for: indexPath)
		}

		switch block.content {
		case let .text(textBlock):
			let cell = tableView.dequeueReusableCell(withIdentifier: BlockCell.reuseId, for: indexPath)
			guard let blockCell = cell as? BlockCell else { return cell }
			// Delegate first: configure() consults it (placeholder, accessory state).
			blockCell.delegate = self
			blockCell.configure(blockId: blockId, text: textBlock.text, style: textBlock.style, isFirstBlock: indexPath.row == 0)
			blockCell.isSelectionMode = isSelectionMode
			return blockCell
		case let .media(media):
			let cell = tableView.dequeueReusableCell(withIdentifier: MediaBlockCell.reuseId, for: indexPath)
			guard let mediaCell = cell as? MediaBlockCell else { return cell }
			mediaCell.configure(blockId: blockId, kind: media.kind, items: media.items, displayStyle: media.displayStyle)
			mediaCell.delegate = self
			mediaCell.isSelectionMode = isSelectionMode
			return mediaCell
		}
    }

	/// Rows off screen are sized from this instead of one flat guess. A photo row is
	/// several times taller than a line of text, and with a flat estimate every
	/// insert, delete or height update moved the scroll position by the difference.
	func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
		guard indexPath.row >= 0, indexPath.row < document.order.count else { return 44 }
		let blockId = document.order[indexPath.row]
		if let measured = measuredRowHeights[blockId] { return measured }
		guard let block = document.block(id: blockId), case .media(let media) = block.content else { return 44 }
		return MediaBlockCell.estimatedHeight(displayStyle: media.displayStyle, itemCount: media.items.count)
	}

	func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
		rememberHeight(of: cell)
	}

	private func rememberHeight(of cell: UITableViewCell) {
		guard cell.bounds.height > 0, let blockId = (cell as? BlockSelectableCell)?.blockId, blockId.isEmpty == false else { return }
		measuredRowHeights[blockId] = cell.bounds.height
	}

	func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
		rememberHeight(of: cell)
		// A reused cell must not keep the faded look of the block being moved.
		let isMoving = pointerReorder.map { indexPath.row < document.order.count && document.order[indexPath.row] == $0.blockId } ?? false
		cell.alpha = isMoving ? 0.3 : 1
		guard isSelectionMode == false, view.window != nil else { return }
		guard let targetId = pendingFocusBlockId else { return }
		guard indexPath.row >= 0, indexPath.row < document.order.count else { return }
		guard document.order[indexPath.row] == targetId else { return }
		guard let blockCell = cell as? BlockCell else { return }
		guard let block = document.block(id: targetId), case .text(let textBlock) = block.content else { return }

		pendingFocusBlockId = nil
		// Consume the pending cursor too: this path races focusIfNeeded (it fires
		// during the batch insert) and used to hardcode the caret to the end,
		// overriding the split's caret placement.
		let cursor = pendingFocusCursor
		pendingFocusCursor = .end
		blockCell.configure(
			blockId: targetId,
			text: textBlock.text,
			style: textBlock.style,
			isFirstBlock: indexPath.row == 0
		)
		guard blockCell.textView.becomeFirstResponder() else {
			// The row is not on screen yet: viewDidAppear asks again.
			pendingFocusBlockId = targetId
			pendingFocusCursor = cursor
			return
		}
		placeCaret(cursor, in: blockCell)
	}

	private func placeCaret(_ cursor: FocusCursorPlacement, in cell: BlockCell) {
		let length = cell.textView.attributedText.length
		let target: NSRange = {
			switch cursor {
			case .start:
				return NSRange(location: 0, length: 0)
			case .end:
				return NSRange(location: length, length: 0)
			case .position(let location):
				return NSRange(location: min(max(location, 0), length), length: 0)
			}
		}()
		cell.enforceSelection(target)
	}
    
    func blockCell(_ cell: BlockCell, didChangeText text: NSAttributedString) {
        recordUndo(for: cell, newText: text)
        document.updateText(blockId: cell.blockId, text: text)
        if isApplyingDictationText == false { hideReorderGripUntilPointerMoves() }
		// The table only has to re-measure when the text wraps onto another line or
		// loses one, not on every character.
		let textView = cell.textView
		let fitting = textView.sizeThatFits(CGSize(width: textView.bounds.width, height: .greatestFiniteMagnitude)).height
		if abs(fitting - textView.bounds.height) > 0.5 {
			tableView.beginUpdates()
			tableView.endUpdates()
			rememberHeight(of: cell)
		}
		scheduleBlocksChanged()
		// When this fires on the dictation target while we are NOT programmatically
		// applying a recognition result, the user edited by hand: re-baseline the
		// prefix and reset the transcript so old speech isn't re-inserted. (The
		// isApplyingDictationText guard is critical — without it every partial
		// result would restart the recognizer and kill the session.)
		if isApplyingDictationText == false, cell.blockId == dictationTargetBlockId {
			dictationPrefix = text
			dictationRange = nil
			onDictationInterrupted?()
		}
    }

	private func recordUndo(for cell: BlockCell, newText: NSAttributedString) {
		guard case .text(let current)? = document.block(id: cell.blockId)?.content else { return }
		let textView = cell.textView
		if current.text.string == newText.string {
			// Same words: bold, a link or another inline style may still have changed.
			let before = serializeInlineMarkdown(from: current.text, style: current.style)
			let after = serializeInlineMarkdown(from: newText, style: current.style)
			if before != after { registerStructuralUndo(actionName: L.t("editor.undo.typing")) }
			return
		}
		// A typed link turns into its title when the cursor leaves it: same content,
		// drawn another way, and nothing to undo.
		if current.text.string.contains("](") || newText.string.contains("]("),
		   serializeInlineMarkdown(from: current.text, style: current.style) == serializeInlineMarkdown(from: newText, style: current.style) {
			return
		}
		// A dictation session and a word being composed (Japanese, Chinese, Korean)
		// rewrite the same stretch over and over: each is one step.
		let isComposing = textView.markedTextRange != nil
		let key = isApplyingDictationText ? "dictation:\(cell.blockId)" : cell.blockId
		recordTextEdit(
			key: key,
			old: current.text.string,
			new: newText.string,
			caret: textView.selectedRange.location + textView.selectedRange.length,
			isOneGesture: isApplyingDictationText || isComposing
		)
	}

	func blockCell(_ cell: BlockCell, didTapURL url: URL) {
		onOpenURL?(url)
	}

	func blockCell(_ cell: BlockCell, tagSuggestionsFor query: String, localTags: [String]) -> [String] {
		var pool = knownTags
		for id in document.order where id != cell.blockId {
			guard case .text(let block)? = document.block(id: id)?.content, block.style != .code else { continue }
			let text = block.text.string
			guard text.contains("#") else { continue }
			pool.append(contentsOf: TagSuggester.tags(in: text))
		}
		pool.append(contentsOf: localTags)
		return TagSuggester.suggestions(for: query, in: pool, limit: isMacRuntimeHost() ? 8 : 20)
	}

	func blockCell(_ cell: BlockCell, showTagSuggestions tags: [String], highlighted: Int, caretRect: CGRect) {
		guard tags.isEmpty == false, isSelectionMode == false else {
			if tagPopoverCell == nil || tagPopoverCell === cell {
				tagPopover.removeFromSuperview()
				tagPopoverCell = nil
			}
			return
		}
		tagPopoverCell = cell
		tagPopover.onPick = { [weak cell] tag in cell?.completeTag(tag) }
		tagPopover.setTags(tags, highlighted: highlighted)
		if tagPopover.superview == nil { view.addSubview(tagPopover) }
		view.bringSubviewToFront(tagPopover)

		// Under the caret's line, or above it when that would run past the pane.
		let caret = cell.textView.convert(caretRect, to: view)
		let size = tagPopover.bounds.size
		let visibleBottom = view.bounds.height - (isAccessoryDocked ? 58 : 0) - 8
		var origin = CGPoint(x: caret.minX - 10, y: caret.maxY + 6)
		if origin.y + size.height > visibleBottom {
			origin.y = caret.minY - 6 - size.height
		}
		origin.x = min(max(8, origin.x), max(8, view.bounds.width - size.width - 8))
		tagPopover.frame = CGRect(origin: origin, size: size)
	}

	func scrollViewDidScroll(_ scrollView: UIScrollView) {
		guard scrollView === tableView else { return }
		tagPopoverCell?.refreshTagSuggestionsPosition()
		// The rows move under a pointer that stays put: the grip would end up beside
		// a block the pointer is no longer on.
		if pointerReorder == nil { hideReorderGripUntilPointerMoves() }
	}

	func blockCell(_ cell: BlockCell, dockAccessory accessory: UIView) {
		guard isSelectionMode == false else { return }
		if accessory.superview === accessoryDockContainer {
			accessoryDockContainer.isHidden = false
			return
		}
		accessoryDockContainer.subviews.forEach { $0.removeFromSuperview() }
		accessory.translatesAutoresizingMaskIntoConstraints = false
		accessoryDockContainer.addSubview(accessory)
		NSLayoutConstraint.activate([
			accessory.topAnchor.constraint(equalTo: accessoryDockContainer.topAnchor),
			accessory.bottomAnchor.constraint(equalTo: accessoryDockContainer.bottomAnchor),
			accessory.leadingAnchor.constraint(equalTo: accessoryDockContainer.leadingAnchor),
			accessory.trailingAnchor.constraint(equalTo: accessoryDockContainer.trailingAnchor)
		])
		accessoryDockContainer.isHidden = false
		if isAccessoryDocked == false {
			isAccessoryDocked = true
			// Keep the last blocks reachable above the docked bar.
			tableView.contentInset.bottom += 58
			tableView.verticalScrollIndicatorInsets.bottom = tableView.contentInset.bottom
		}
	}

	func blockCellRequestsDocumentUndo(_ cell: BlockCell) {
		performDocumentUndo()
	}

	func blockCellRequestsDocumentRedo(_ cell: BlockCell) {
		performDocumentRedo()
	}

	func blockCell(_ cell: BlockCell, markdownFor text: NSAttributedString) -> String {
		serializeInlineMarkdown(from: text, style: cell.blockStyle)
	}

	func blockCell(_ cell: BlockCell, didPasteBlocks snapshots: [EditorBlockSnapshot]) {
		guard isSelectionMode == false, !snapshots.isEmpty else { return }
		// Fresh ids so pasting within the same note can't collide with existing blocks.
		let reIded = snapshots
			.sorted { $0.position < $1.position }
			.enumerated()
			.map { index, snapshot in
				EditorBlockSnapshot(id: UUID().uuidString, kind: snapshot.kind, parentId: nil, position: index)
			}
		insertBlocksAtCursor(reIded)
	}

	func blockCell(_ cell: BlockCell, didChangeInlineTypingModeBold isBold: Bool, italic isItalic: Bool) {
		persistentInlineBoldMode = isBold
		persistentInlineItalicMode = isItalic
	}

	func blockCell(_ cell: BlockCell, didRequestMoveFocus direction: BlockFocusMoveDirection) {
		guard isSelectionMode == false else { return }
		guard let currentIndex = document.order.firstIndex(of: cell.blockId) else { return }

		let candidateIndices: AnySequence<Int> = {
			switch direction {
			case .up:
				return AnySequence(stride(from: currentIndex - 1, through: 0, by: -1))
			case .down:
				return AnySequence(stride(from: currentIndex + 1, through: max(document.order.count - 1, 0), by: 1))
			}
		}()

		for idx in candidateIndices {
			guard idx >= 0, idx < document.order.count else { continue }
			let targetId = document.order[idx]
			guard let block = document.block(id: targetId) else { continue }
			guard case .text = block.content else { continue }

			let cursor: FocusCursorPlacement = (direction == .up) ? .end : .start
			let indexPath = IndexPath(row: idx, section: 0)
			tableView.scrollToRow(at: indexPath, at: .none, animated: false)
			tableView.layoutIfNeeded()
			_ = focusVisibleTextCell(blockId: targetId, cursor: cursor)
			return
		}
	}
    
    func blockCell(_ cell: BlockCell, didTrigger action: KeyboardAction) {
        if isSelectionMode { return }
		if action == .pickMedia {
			presentMediaPicker(insertAfterBlockId: cell.blockId)
			return
		}
		if action == .presentLinkToNoteSheet {
			hostSheetCaret = (cell.blockId, cell.textView.selectedRange.location)
			onLinkToNote?()
			return
		}
		if action == .insertLocation {
			hostSheetCaret = (cell.blockId, cell.textView.selectedRange.location)
			onInsertLocation?()
			return
		}
        if case let .pasteMultiline(text, _) = action {
            registerStructuralUndo(actionName: L.t("editor.undo.paste"))
            handleMarkdownPaste(text: text, cell: cell)
            return
        }
        if case .markdownTurnInto = action {
            // Style changes (checkbox toggle/demote, headings, code) are structural.
            registerStructuralUndo(actionName: L.t("editor.undo.change"))
			_ = keyboardHandler.handle(blockId: cell.blockId, action: action)
			if let row = document.order.firstIndex(of: cell.blockId),
			   let block = document.block(id: cell.blockId),
			   case .text(let textBlock) = block.content {
				cell.configure(
					blockId: cell.blockId,
					text: textBlock.text,
					style: textBlock.style,
					isFirstBlock: row == 0
				)
				tableView.beginUpdates()
				tableView.endUpdates()
			}
			scheduleBlocksChanged(immediate: true)
            return
        }
        
        // Enter/split, backspace-merge and divider inserts all reshape the block
        // graph — snapshot before they run so ⌘Z can bring the structure back.
        registerStructuralUndo(actionName: L.t("editor.undo.typing"))
        hideReorderGripUntilPointerMoves()
        let currentText = cell.textView.attributedText ?? NSAttributedString(string: "")
        document.updateText(blockId: cell.blockId, text: currentText)
		let oldOrder = document.order
        
        let currentRange = cell.textView.selectedRange
        let textLength = currentText.length
        // For enter actions keep the range the keypress reported (clamped): it is
        // authoritative for where the split must happen. Re-reading selectedRange
        // here could pick up a caret silently moved by the checkbox/inline-attribute
        // machinery, splitting at the wrong spot (e.g. at the end — dropping the
        // text that should carry into the new block).
        func clamped(_ range: NSRange) -> NSRange {
            let location = max(0, min(range.location, textLength))
            let length = max(0, min(range.length, textLength - location))
            return NSRange(location: location, length: length)
        }
        let normalizedAction: KeyboardAction
        switch action {
        case .enterInside(let string, let range):
            normalizedAction = .enterInside(string: string, range: clamped(range))
        case .enterAtTheEnd(let string, let range):
            normalizedAction = .enterAtTheEnd(string: string, range: clamped(range))
		case .pasteMultiline(let text, _):
			normalizedAction = .pasteMultiline(text: text, range: currentRange)
        default:
            normalizedAction = action
        }
        
        // For a backspace-merge, the caret belongs at the junction point (end of the
        // previous block's ORIGINAL text), not at the end of the merged text.
        var mergeJunction: Int?
        var mergePreviousId: String?
        if normalizedAction == .delete,
           currentText.length > 0,
           let index = document.index(of: cell.blockId), index > 0 {
            let previousId = document.order[index - 1]
            if let previous = document.block(id: previousId),
               case .text(let previousTextBlock) = previous.content {
                mergePreviousId = previousId
                mergeJunction = previousTextBlock.text.length
            }
        }

        let newId = keyboardHandler.handle(blockId: cell.blockId, action: normalizedAction)
        pendingFocusBlockId = newId ?? cell.blockId
        // The caret stays where the interaction happened: at the START of the new
        // block after an enter/split, at the junction after a merge.
        switch normalizedAction {
        case .enterInside, .enterAtTheEnd, .enterForEmpty, .enterAtTheBegining:
            pendingFocusCursor = .start
        case .delete:
            if let mergeJunction, let mergePreviousId, newId == mergePreviousId {
                pendingFocusCursor = .position(mergeJunction)
            } else {
                pendingFocusCursor = .end
            }
        default:
            pendingFocusCursor = .end
        }

		if let updated = document.block(id: cell.blockId), case .text(let updatedTextBlock) = updated.content {
			if let row = document.order.firstIndex(of: cell.blockId) {
				cell.configure(
					blockId: cell.blockId,
					text: updatedTextBlock.text,
					style: updatedTextBlock.style,
					isFirstBlock: row == 0
				)
			}
		}

		if normalizedAction == .delete, let id = pendingFocusBlockId, focusVisibleTextCell(blockId: id, cursor: pendingFocusCursor) {
			pendingFocusBlockId = nil
			pendingFocusCursor = .end
		}

		applyOrderChange(oldOrder: oldOrder) { [weak self] in
			guard let self else { return }
			self.scheduleBlocksChanged(immediate: true)
			self.focusIfNeeded()
		}
    }

	func mediaBlockCell(_ cell: MediaBlockCell, didChangeDisplayStyle displayStyle: MediaBlockDisplayStyle) {
		guard var block = document.block(id: cell.blockId) else { return }
		guard case .media(var media) = block.content else { return }
		guard media.displayStyle != displayStyle else { return }
		registerStructuralUndo(actionName: L.t("editor.undo.change"))
		media.displayStyle = displayStyle
		block.content = .media(media)
		document.setBlock(block)
		tableView.beginUpdates()
		tableView.endUpdates()
		scheduleBlocksChanged()
	}

	func mediaBlockCell(_ cell: MediaBlockCell, didTapMediaAt itemIndex: Int) {
		guard isSelectionMode == false else { return }
		guard let block = document.block(id: cell.blockId) else { return }
		guard case .media(let media) = block.content else { return }
		guard itemIndex >= 0, itemIndex < media.items.count else { return }
		switch media.kind {
		case .image:
			// The whole carousel opens, starting on the tapped photo, captions as plain text.
			let items = media.items.map {
				FullScreenGalleryItem(reference: $0.reference, caption: parseInlineMarkdown($0.caption).string)
			}
			presentFullScreenGallery(items: items, index: itemIndex)
		case .video:
			presentFullScreenVideo(reference: media.items[itemIndex].reference)
		}
	}

	func mediaBlockCell(_ cell: MediaBlockCell, didChangeCaption caption: String, forItemId itemId: String) {
		guard var block = document.block(id: cell.blockId) else { return }
		guard case .media(var media) = block.content else { return }
		guard let index = media.items.firstIndex(where: { $0.id == itemId }) else { return }
		guard media.items[index].caption != caption else { return }
		recordTextEdit(key: "caption:\(itemId)", old: media.items[index].caption, new: caption, caret: cell.captionCaret ?? (caption as NSString).length, isOneGesture: false)
		media.items[index].caption = caption
		block.content = .media(media)
		document.setBlock(block)
		scheduleBlocksChanged()
	}

	func mediaBlockCellDidChangeHeight(_ cell: MediaBlockCell) {
		UIView.performWithoutAnimation {
			tableView.beginUpdates()
			tableView.endUpdates()
		}
	}

	func mediaBlockCellDidRequestAddPhotos(_ cell: MediaBlockCell) {
		guard isSelectionMode == false else { return }
		guard document.block(id: cell.blockId) != nil else { return }
		pendingMediaAppendToBlockId = cell.blockId
		presentMediaPicker(insertAfterBlockId: cell.blockId, imagesOnly: true)
	}

	/// Removing the last photo removes the block itself; the note never ends up empty.
	func mediaBlockCell(_ cell: MediaBlockCell, didRemoveItemId itemId: String) {
		guard var block = document.block(id: cell.blockId) else { return }
		guard case .media(var media) = block.content, media.kind == .image else { return }
		guard let index = media.items.firstIndex(where: { $0.id == itemId }) else { return }
		registerStructuralUndo(actionName: L.t("editor.undo.delete"))
		if media.items.count == 1 {
			document.remove(blockId: block.id)
			if document.order.isEmpty {
				let initial = Block(content: .text(TextBlock(text: NSAttributedString(string: ""), style: initialEmptyStyle)))
				document.setBlock(initial)
				pendingFocusBlockId = initial.id
			}
			tableView.reloadData()
			scheduleBlocksChanged(immediate: true)
			return
		}
		media.items.remove(at: index)
		block.content = .media(media)
		document.setBlock(block)
		if let row = document.order.firstIndex(of: block.id) {
			tableView.reloadRows(at: [IndexPath(row: row, section: 0)], with: .fade)
		} else {
			tableView.reloadData()
		}
		scheduleBlocksChanged(immediate: true)
	}

	/// Photos appended to an existing carousel: the block picked from its own menu.
	private func appendPhotos(_ references: [String], toBlockId blockId: String) {
		guard !references.isEmpty, var block = document.block(id: blockId) else { return }
		guard case .media(var media) = block.content, media.kind == .image else { return }
		registerStructuralUndo(actionName: L.t("editor.undo.insert"))
		media.items.append(contentsOf: references.map { MediaItem(id: UUID().uuidString, reference: $0, caption: "") })
		block.content = .media(media)
		document.setBlock(block)
		if let row = document.order.firstIndex(of: blockId) {
			tableView.reloadRows(at: [IndexPath(row: row, section: 0)], with: .none)
		} else {
			tableView.reloadData()
		}
		scheduleBlocksChanged(immediate: true)
	}

	private func presentFullScreenGallery(items: [FullScreenGalleryItem], index: Int) {
		pendingFullScreenGallery = (items, index)
		pendingFullScreenImageAttempts = 0
		forceDismissKeyboard()
		attemptPresentPendingFullScreenImage()
	}

	private func presentFullScreenVideo(reference: String) {
		pendingFullScreenVideoReference = reference
		pendingFullScreenVideoAttempts = 0
		forceDismissKeyboard()
		attemptPresentPendingFullScreenVideo()
	}

	private func findFirstResponder(in view: UIView) -> UIView? {
		if view.isFirstResponder { return view }
		for subview in view.subviews {
			if let found = findFirstResponder(in: subview) {
				return found
			}
		}
		return nil
	}

	private func forceDismissKeyboard() {
		tableView.endEditing(true)
		view.endEditing(true)
		view.window?.endEditing(true)
		UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
	}

	private func attemptPresentPendingFullScreenImage() {
		guard let pending = pendingFullScreenGallery else { return }
		let root: UIView? = view.window ?? view
		if let root, findFirstResponder(in: root) == nil {
			pendingFullScreenGallery = nil
			pendingFullScreenImageAttempts = 0
			presentFullScreenGalleryNow(items: pending.items, index: pending.index)
			return
		}

		pendingFullScreenImageAttempts += 1
		if pendingFullScreenImageAttempts >= 12 {
			pendingFullScreenGallery = nil
			pendingFullScreenImageAttempts = 0
			presentFullScreenGalleryNow(items: pending.items, index: pending.index)
			return
		}

		DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
			self?.attemptPresentPendingFullScreenImage()
		}
	}

	private func attemptPresentPendingFullScreenVideo() {
		guard let reference = pendingFullScreenVideoReference else { return }
		let root: UIView? = view.window ?? view
		if let root, findFirstResponder(in: root) == nil {
			pendingFullScreenVideoReference = nil
			pendingFullScreenVideoAttempts = 0
			presentFullScreenVideoNow(reference: reference)
			return
		}

		pendingFullScreenVideoAttempts += 1
		if pendingFullScreenVideoAttempts >= 12 {
			pendingFullScreenVideoReference = nil
			pendingFullScreenVideoAttempts = 0
			presentFullScreenVideoNow(reference: reference)
			return
		}

		DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
			self?.attemptPresentPendingFullScreenVideo()
		}
	}

	private func presentFullScreenGalleryNow(items: [FullScreenGalleryItem], index: Int) {
		let viewer = FullScreenGalleryViewController(items: items, startIndex: index) { [weak self] reference, completion in
			guard let self else { completion(nil); return }
			self.loadImage(reference: reference, completion: completion)
		}
		// Over the editor rather than replacing it: the note stays in the hierarchy,
		// so closing the gallery does not make the host view appear again and reload
		// the note (which used to bring the keyboard back).
		viewer.modalPresentationStyle = .overFullScreen
		viewer.modalPresentationCapturesStatusBarAppearance = true
		present(viewer, animated: true)
	}

	private func presentFullScreenVideoNow(reference: String) {
		let playerVC = AVPlayerViewController()
		playerVC.modalPresentationStyle = .fullScreen
		present(playerVC, animated: true)

		loadVideoPlayer(reference: reference) { player in
			playerVC.player = player
			player?.play()
		}
	}

	private func loadVideoPlayer(reference: String, completion: @escaping (AVPlayer?) -> Void) {
		if reference.hasPrefix("phasset:") {
			let id = String(reference.dropFirst("phasset:".count))
			let assets = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
			guard let asset = assets.firstObject else {
				completion(nil)
				return
			}

			let options = PHVideoRequestOptions()
			options.isNetworkAccessAllowed = true
			options.deliveryMode = .highQualityFormat

			PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in
				DispatchQueue.main.async {
					guard let item else {
						completion(nil)
						return
					}
					completion(AVPlayer(playerItem: item))
				}
			}
			return
		}

		if let url = MediaReferenceResolver.localFileURL(from: reference) {
			completion(AVPlayer(url: url))
			return
		}

		completion(nil)
	}

	private func loadImage(reference: String, completion: @escaping (UIImage?) -> Void) {
		if reference.hasPrefix("phasset:") {
			let id = String(reference.dropFirst("phasset:".count))
			let assets = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
			guard let asset = assets.firstObject else {
				completion(nil)
				return
			}

			let options = PHImageRequestOptions()
			options.isNetworkAccessAllowed = true
			options.deliveryMode = .highQualityFormat
			options.resizeMode = .none

			PHImageManager.default().requestImage(
				for: asset,
				targetSize: PHImageManagerMaximumSize,
				contentMode: .aspectFit,
				options: options
			) { image, _ in
				DispatchQueue.main.async {
					completion(image)
				}
			}
			return
		}

		if let url = MediaReferenceResolver.localFileURL(from: reference) {
			DispatchQueue.global(qos: .userInitiated).async {
				let image: UIImage? = {
					guard let data = try? Data(contentsOf: url) else { return nil }
					return UIImage(data: data)
				}()
				DispatchQueue.main.async {
					completion(image)
				}
			}
			return
		}

		completion(nil)
	}

	/// Opens "Photos from this day" when the library can be read, the system picker
	/// otherwise. The first time, this is where access to the library is asked.
	private func presentMediaPicker(insertAfterBlockId: String, imagesOnly: Bool = false) {
		pendingMediaInsertAfterBlockId = insertAfterBlockId
		let usageKey = Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") as? String
		guard KonuqEditor.suggestsPhotosByDay, usageKey?.isEmpty == false else {
			presentSystemMediaPicker(imagesOnly: imagesOnly)
			return
		}
		switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
		case .authorized, .limited:
			presentDayPhotos(imagesOnly: imagesOnly)
		case .notDetermined:
			forceDismissKeyboard()
			PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] status in
				DispatchQueue.main.async {
					guard let self else { return }
					if status == .authorized || status == .limited {
						self.presentDayPhotos(imagesOnly: imagesOnly)
					} else {
						self.presentSystemMediaPicker(imagesOnly: imagesOnly)
					}
				}
			}
		default:
			presentSystemMediaPicker(imagesOnly: imagesOnly)
		}
	}

	private func presentDayPhotos(imagesOnly: Bool) {
		guard let afterId = pendingMediaInsertAfterBlockId else { return }
		let guess = photoDayGuess(afterBlockId: afterId, appendTo: pendingMediaAppendToBlockId)
		let model = DayPhotosModel(guess: guess, imagesOnly: imagesOnly)
		var host: UIViewController?
		let view = DayPhotosView(
			model: model,
			onCancel: { [weak self] in
				self?.pendingMediaInsertAfterBlockId = nil
				self?.pendingMediaAppendToBlockId = nil
				host?.dismiss(animated: true)
			},
			onAdd: { [weak self] assets in
				host?.dismiss(animated: true)
				self?.insertPickedAssets(assets)
			},
			onAllPhotos: { [weak self] in
				host?.dismiss(animated: true) {
					self?.presentSystemMediaPicker(imagesOnly: imagesOnly)
				}
			},
			onManageLimited: {
				guard let host else { return }
				PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: host)
			}
		)
		let controller = UIHostingController(rootView: view)
		host = controller
		controller.modalPresentationStyle = .pageSheet
		if let sheet = controller.sheetPresentationController {
			sheet.detents = [.large()]
			sheet.prefersGrabberVisible = false
		}
		// Swiping the sheet away is a cancel.
		controller.presentationController?.delegate = dayPhotosDismissal
		dayPhotosDismissal.onDismiss = { [weak self] in
			self?.pendingMediaInsertAfterBlockId = nil
			self?.pendingMediaAppendToBlockId = nil
		}
		forceDismissKeyboard()
		present(controller, animated: true)
	}

	private let dayPhotosDismissal = SheetDismissalObserver()

	/// Which day the photos about to be added belong to, read from the note around them.
	private func photoDayGuess(afterBlockId: String, appendTo: String?) -> PhotoDayGuess {
		var carouselDates: [Date] = []
		if let appendTo, let block = document.block(id: appendTo), case .media(let media) = block.content {
			carouselDates = media.items.compactMap { MediaCaptureDate.date(forReference: $0.reference) }
		}
		let order = document.order
		guard let index = order.firstIndex(of: afterBlockId) else {
			return PhotoDateFinder().guess(carouselDates: carouselDates, current: nil, above: [], noteDate: noteDate)
		}
		var current: PhotoDateFinder.Line?
		var above: [PhotoDateFinder.Line] = []
		if let block = document.block(id: afterBlockId) {
			switch block.content {
			case .text(let text):
				current = .text(text.text.string, isSectionStart: Self.isSectionStart(text))
			case .media(let media):
				// Adding next to a carousel rather than into it: its photos still count.
				if appendTo == nil, media.kind == .image {
					above.append(.photos(media.items.compactMap { MediaCaptureDate.date(forReference: $0.reference) }))
				}
			}
		}
		// The whole note is read upward, but only so far: a few hundred rows is plenty.
		for id in order[..<index].reversed().prefix(400) {
			guard let block = document.block(id: id) else { continue }
			switch block.content {
			case .text(let text):
				let string = text.text.string
				guard string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { continue }
				above.append(.text(string, isSectionStart: Self.isSectionStart(text)))
			case .media(let media):
				guard media.kind == .image else { continue }
				let dates = media.items.compactMap { MediaCaptureDate.date(forReference: $0.reference) }
				if dates.isEmpty == false { above.append(.photos(dates)) }
			}
		}
		return PhotoDateFinder().guess(carouselDates: carouselDates, current: current, above: above, noteDate: noteDate)
	}

	/// Headings, toggle headers and lines that are bold from end to end.
	private static func isSectionStart(_ block: TextBlock) -> Bool {
		switch block.style {
		case .title, .description, .heading3, .heading4, .heading5, .heading6, .toggleHeader:
			return true
		case .text, .listBullet, .checkbox, .toggle:
			break
		case .code:
			return false
		}
		let text = block.text
		guard text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { return false }
		var allBold = true
		text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, range, stop in
			let piece = (text.string as NSString).substring(with: range)
			guard piece.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { return }
			if (attrs[.appInlineBold] as? Bool) == true { return }
			if let font = attrs[.font] as? UIFont {
				let traits = font.fontDescriptor.symbolicTraits
				let weight = (font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any])?[.weight] as? CGFloat ?? 0
				if traits.contains(.traitBold) || weight >= UIFont.Weight.semibold.rawValue { return }
			}
			allBold = false
			stop.pointee = true
		}
		return allBold
	}

	/// Assets picked in "Photos from this day", copied into the note like picker results.
	private func insertPickedAssets(_ assets: [PHAsset]) {
		let loaders: [(@escaping (PickedMedia?) -> Void) -> Void] = assets.map { asset in
			{ [weak self] completion in
				guard let self else { completion(nil); return }
				if asset.mediaType == .video {
					self.persistVideoAsset(localIdentifier: asset.localIdentifier) { completion($0.map { .video($0) }) }
				} else {
					self.persistImageAsset(localIdentifier: asset.localIdentifier) { completion($0.map { .image($0) }) }
				}
			}
		}
		loadAndInsertPickedMedia(loaders)
	}

	private func presentSystemMediaPicker(imagesOnly: Bool) {
		var configuration = PHPickerConfiguration(photoLibrary: .shared())
		// Several photos at once: they land as one carousel block.
		configuration.selectionLimit = 0
		configuration.selection = .ordered
		configuration.filter = imagesOnly ? .images : .any(of: [.images, .videos])
		let picker = PHPickerViewController(configuration: configuration)
		picker.delegate = self
		present(picker, animated: true)
	}

	private enum PickedMedia {
		case image(String)
		case video(String)
	}

	func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
		dismiss(animated: true)
		loadAndInsertPickedMedia(results.map { result in
			{ [weak self] completion in
				guard let self else { completion(nil); return }
				self.loadPickedMedia(result, completion: completion)
			}
		})
	}

	/// Copies picked media into the note, in the order picked: into the carousel the
	/// picker was opened from, or as new blocks after the row it was opened on.
	private func loadAndInsertPickedMedia(_ loaders: [(@escaping (PickedMedia?) -> Void) -> Void]) {
		let appendTo = pendingMediaAppendToBlockId
		pendingMediaAppendToBlockId = nil
		guard !loaders.isEmpty, let afterId = pendingMediaInsertAfterBlockId else {
			pendingMediaInsertAfterBlockId = nil
			return
		}
		pendingMediaInsertAfterBlockId = nil

		// Every item loads on its own; the slots keep the order the person picked.
		var picked = [PickedMedia?](repeating: nil, count: loaders.count)
		let lock = NSLock()
		let group = DispatchGroup()
		for (index, load) in loaders.enumerated() {
			group.enter()
			load { media in
				lock.lock(); picked[index] = media; lock.unlock()
				group.leave()
			}
		}
		group.notify(queue: .main) { [weak self] in
			guard let self else { return }
			let loaded = picked.compactMap { $0 }
			if let appendTo {
				let references = loaded.compactMap { media -> String? in
					if case let .image(reference) = media { return reference }
					return nil
				}
				self.appendPhotos(references, toBlockId: appendTo)
				return
			}
			self.insertPickedMedia(loaded, afterBlockId: afterId)
		}
	}

	private func loadPickedMedia(_ result: PHPickerResult, completion: @escaping (PickedMedia?) -> Void) {
		let provider = result.itemProvider
		let assetIdentifier = result.assetIdentifier
		if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
			provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { [weak self] url, _ in
				guard let self else { completion(nil); return }
				if let url {
					completion(.video(self.persistPickedFile(sourceUrl: url, defaultExtension: "mov")))
					return
				}
				guard let assetIdentifier else { completion(nil); return }
				self.persistVideoAsset(localIdentifier: assetIdentifier) { persisted in
					completion(persisted.map { .video($0) })
				}
			}
			return
		}
		provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
			guard let self else { completion(nil); return }
			if let data, let persisted = self.persistPickedImageData(data: data) {
				completion(.image(persisted))
				return
			}
			guard let assetIdentifier else { completion(nil); return }
			self.persistImageAsset(localIdentifier: assetIdentifier) { persisted in
				completion(persisted.map { .image($0) })
			}
		}
	}

	/// Picked media become blocks after `afterBlockId`: a run of photos is one
	/// carousel, each video its own block, and an empty text row closes the run.
	private func insertPickedMedia(_ picked: [PickedMedia], afterBlockId: String) {
		guard !picked.isEmpty else { return }
		registerStructuralUndo(actionName: L.t("editor.undo.insert"))
		var previousId = afterBlockId
		var photos: [MediaItem] = []
		func flushPhotos() {
			guard !photos.isEmpty else { return }
			let block = Block(content: .media(MediaBlock(kind: .image, items: photos, displayStyle: .medium)))
			previousId = document.insert(block, after: previousId)
			photos = []
		}
		for media in picked {
			switch media {
			case let .image(reference):
				photos.append(MediaItem(id: UUID().uuidString, reference: reference, caption: ""))
			case let .video(reference):
				flushPhotos()
				let block = Block(content: .media(MediaBlock(kind: .video, reference: reference, displayStyle: .medium)))
				previousId = document.insert(block, after: previousId)
			}
		}
		flushPhotos()
		let trailingText = Block(content: .text(TextBlock(text: NSAttributedString(string: ""), style: .text)))
		_ = document.insert(trailingText, after: previousId)
		pendingFocusBlockId = trailingText.id
		tableView.reloadData()
		scheduleBlocksChanged(immediate: true)
		focusIfNeeded()
	}

	/// External image drop (Finder / Photos / another app): persist each image into
	/// the media directory and insert it as an image block at the drop position —
	/// the same storage the media picker uses, so sync/publish just work.
	private func performExternalImageDrop(coordinator: UITableViewDropCoordinator) {
		let destinationRow = coordinator.destinationIndexPath?.row ?? document.order.count
		var offset = 0
		for item in coordinator.items {
			let provider = item.dragItem.itemProvider
			let isImage = provider.hasItemConformingToTypeIdentifier(UTType.image.identifier)
				|| provider.canLoadObject(ofClass: UIImage.self)
			guard isImage else { continue }
			let insertRow = destinationRow + offset
			offset += 1
			provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] url, _ in
				// Read within the callback: the temp file dies when it returns.
				if let url, let data = try? Data(contentsOf: url) {
					DispatchQueue.main.async { self?.insertDroppedImageData(data, at: insertRow) }
					return
				}
				// Sources that vend a UIImage object instead of a file (e.g. Photos).
				guard provider.canLoadObject(ofClass: UIImage.self) else { return }
				provider.loadObject(ofClass: UIImage.self) { object, _ in
					guard let image = object as? UIImage,
						  let jpeg = image.jpegData(compressionQuality: 0.92) else { return }
					DispatchQueue.main.async { self?.insertDroppedImageData(jpeg, at: insertRow) }
				}
			}
		}
	}

	/// A note must never END on a media block: there would be no row to tap and no
	/// way to keep writing under it. The picker already appends one; drops, pastes
	/// and notes arriving from the share extension did not.
	@discardableResult
	private func ensureTrailingTextBlock() -> Bool {
		guard let lastId = document.order.last, let last = document.block(id: lastId) else { return false }
		guard case .media = last.content else { return false }
		let trailing = Block(content: .text(TextBlock(text: NSAttributedString(string: ""), style: .text)))
		_ = document.insert(trailing, after: lastId)
		return true
	}

	private func insertDroppedImageData(_ data: Data, at row: Int) {
		guard let reference = persistPickedImageData(data: data) else { return }
		registerStructuralUndo(actionName: L.t("editor.undo.insert"))
		let media = Block(content: .media(MediaBlock(kind: .image, reference: reference, displayStyle: .medium)))
		let clamped = max(0, min(row, document.order.count))
		_ = document.insert(media, at: clamped)
		ensureTrailingTextBlock()
		tableView.reloadData()
		scheduleBlocksChanged(immediate: true)
	}

	private func persistPickedFile(sourceUrl: URL, defaultExtension: String) -> String {
		let mediaDir = MediaReferenceResolver.mediaDirectory()
		let ext = sourceUrl.pathExtension.isEmpty ? defaultExtension : sourceUrl.pathExtension
		let filename = "\(UUID().uuidString).\(ext)"
		let destination = mediaDir.appendingPathComponent(filename)
		try? FileManager.default.removeItem(at: destination)
		try? FileManager.default.copyItem(at: sourceUrl, to: destination)
		return MediaReferenceResolver.makeMediaReference(filename: filename)
	}

	/// Saves picked image bytes as a JPEG in the media folder. Re-encoding drops the
	/// metadata; the capture date alone is written back, so the photo sheet can later
	/// open on the day of the photos already in a note.
	private func persistPickedImageData(data: Data, captureDate: Date? = nil) -> String? {
		let mediaDir = MediaReferenceResolver.mediaDirectory()
		let filename = "\(UUID().uuidString).jpg"
		let destination = mediaDir.appendingPathComponent(filename)
		if let image = UIImage(data: data), var jpeg = image.jpegData(compressionQuality: 0.92) {
			if let date = MediaCaptureDate.date(inImageData: data) ?? captureDate {
				jpeg = MediaCaptureDate.stamp(jpeg: jpeg, with: date)
			}
			try? jpeg.write(to: destination, options: [.atomic])
			return MediaReferenceResolver.makeMediaReference(filename: filename)
		}
		try? data.write(to: destination, options: [.atomic])
		return MediaReferenceResolver.makeMediaReference(filename: filename)
	}

	private func persistImageAsset(localIdentifier: String, completion: @escaping (String?) -> Void) {
		let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
		guard let asset = assets.firstObject else {
			completion(nil)
			return
		}
		let options = PHImageRequestOptions()
		options.isNetworkAccessAllowed = true
		options.deliveryMode = .highQualityFormat
		options.version = .current
		let captureDate = asset.creationDate
		PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { [weak self] data, _, _, _ in
			guard let self, let data else {
				completion(nil)
				return
			}
			completion(self.persistPickedImageData(data: data, captureDate: captureDate))
		}
	}

	private func persistVideoAsset(localIdentifier: String, completion: @escaping (String?) -> Void) {
		let assets = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
		guard let asset = assets.firstObject else {
			completion(nil)
			return
		}
		let options = PHVideoRequestOptions()
		options.isNetworkAccessAllowed = true
		options.deliveryMode = .highQualityFormat
		PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { [weak self] avAsset, _, _ in
			guard let self, let urlAsset = avAsset as? AVURLAsset else {
				completion(nil)
				return
			}
			let persisted = self.persistPickedFile(sourceUrl: urlAsset.url, defaultExtension: "mov")
			completion(persisted)
		}
	}
    
    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        true
    }
    
    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let delete = UIContextualAction(style: .destructive, title: L.t("editor.delete")) { [weak self] _, _, completion in
            guard let self else { return }
            let id = self.document.order[indexPath.row]
            self.document.remove(blockId: id)
            self.tableView.deleteRows(at: [indexPath], with: .automatic)
			self.scheduleBlocksChanged(immediate: true)
            completion(true)
        }
        return UISwipeActionsConfiguration(actions: [delete])
    }
    
    func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        true
    }
    
    func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {
        document.move(from: sourceIndexPath.row, to: destinationIndexPath.row)
		scheduleBlocksChanged(immediate: true)
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard isSelectionMode else { return }
        notifySelectionState()
    }
    
    func tableView(_ tableView: UITableView, didDeselectRowAt indexPath: IndexPath) {
        guard isSelectionMode else { return }
        if tableView.indexPathsForSelectedRows?.isEmpty ?? true {
            setSelectionMode(false)
            return
        }
        notifySelectionState()
    }
    
    func tableView(_ tableView: UITableView, itemsForBeginning session: UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
        dragItems(forRow: indexPath.row)
    }

    fileprivate func dragItems(forRow row: Int) -> [UIDragItem] {
        let blockId = document.order[row]
        // Internal reorder works through localObject; the provider is what EXTERNAL
        // drop targets (Finder, other apps) receive — so vend real content, not the
        // block id: the media file for media blocks, the text for text blocks.
        let provider: NSItemProvider
        if let block = document.block(id: blockId) {
            switch block.content {
            case .media(let media):
                if let url = MediaReferenceResolver.localFileURL(from: media.reference),
                   FileManager.default.fileExists(atPath: url.path) {
                    let fileProvider = NSItemProvider()
                    let fallback: UTType = media.kind == .image ? .jpeg : .mpeg4Movie
                    let typeId = UTType(filenameExtension: url.pathExtension)?.identifier ?? fallback.identifier
                    fileProvider.suggestedName = url.lastPathComponent
                    // Concrete file URL (public.file-url): what Electron/Chromium-based
                    // targets (chat inputs, browsers) read from a drag — they ignore
                    // file promises and raw data. Registered both as an object and as
                    // the classic raw payload (URL bytes) for maximum compatibility.
                    fileProvider.registerObject(url as NSURL, visibility: .all)
                    fileProvider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
                        completion(url.dataRepresentation, nil)
                        return nil
                    }
                    // File representation: Finder & file-based targets.
                    fileProvider.registerFileRepresentation(forTypeIdentifier: typeId, fileOptions: [], visibility: .all) { completion in
                        completion(url, false, nil)
                        return nil
                    }
                    // Data representations: chat inputs / web-based apps that take
                    // image bytes rather than file promises. Lazy — read only when
                    // a target actually asks for them.
                    if media.kind == .image {
                        let dataTypeIds = typeId == UTType.image.identifier
                            ? [typeId]
                            : [typeId, UTType.image.identifier]
                        for dataTypeId in dataTypeIds {
                            fileProvider.registerDataRepresentation(forTypeIdentifier: dataTypeId, visibility: .all) { completion in
                                DispatchQueue.global(qos: .userInitiated).async {
                                    completion(try? Data(contentsOf: url), nil)
                                }
                                return nil
                            }
                        }
                    }
                    provider = fileProvider
                } else {
                    provider = NSItemProvider(object: blockId as NSString)
                }
            case .text(let textBlock):
                let text = textBlock.text.string
                provider = NSItemProvider(object: (text.isEmpty ? blockId : text) as NSString)
            }
        } else {
            provider = NSItemProvider(object: blockId as NSString)
        }
        let item = UIDragItem(itemProvider: provider)
        item.localObject = blockId
        return [item]
    }
    
    func tableView(_ tableView: UITableView, dropSessionDidUpdate session: UIDropSession, withDestinationIndexPath destinationIndexPath: IndexPath?) -> UITableViewDropProposal {
        // External drags (Finder, Photos, another app): accept images as a copy —
        // they become image blocks at the drop position.
        if session.localDragSession == nil {
            guard session.canLoadObjects(ofClass: UIImage.self) else {
                return UITableViewDropProposal(operation: .cancel)
            }
            return UITableViewDropProposal(operation: .copy, intent: .insertAtDestinationIndexPath)
        }
        // On the Mac blocks move with their grip, not with a system drag.
        if isMacRuntime() {
            return UITableViewDropProposal(operation: .cancel)
        }
        guard let indexPath = destinationIndexPath,
              let cell = tableView.cellForRow(at: indexPath) else {
            return UITableViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
        }
        let location = session.location(in: tableView)
        let rect = tableView.rectForRow(at: indexPath)
        let relativeY = (location.y - rect.minY) / max(rect.height, 1)
        if relativeY > 0.3 && relativeY < 0.7 && cell.frame.contains(location) {
            return UITableViewDropProposal(operation: .move, intent: .insertIntoDestinationIndexPath)
        }
        return UITableViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
    }
    
    func tableView(_ tableView: UITableView, performDropWith coordinator: UITableViewDropCoordinator) {
        if coordinator.proposal.operation == .copy {
            performExternalImageDrop(coordinator: coordinator)
            return
        }
        guard coordinator.proposal.operation == .move else { return }
        guard !document.order.isEmpty else { return }
        let destinationIndexPath = coordinator.destinationIndexPath ?? IndexPath(row: document.order.count - 1, section: 0)
        
        guard let item = coordinator.items.first,
              let sourceIndexPath = item.sourceIndexPath,
              let blockId = item.dragItem.localObject as? String
        else {
            return
        }
        
        if coordinator.proposal.intent == .insertIntoDestinationIndexPath {
            let targetRow = destinationIndexPath.row
            guard targetRow >= 0, targetRow < document.order.count else { return }
            let targetId = document.order[targetRow]
			if targetId != blockId {
				let canMerge: Bool = {
					guard let first = document.block(id: targetId), let second = document.block(id: blockId) else { return false }
					if case .text = first.content, case .text = second.content { return true }
					return false
				}()
				if canMerge {
					registerStructuralUndo(actionName: L.t("editor.undo.move"))
					service.merge(firstBlockId: targetId, secondBlockId: blockId)
					tableView.reloadData()
					scheduleBlocksChanged(immediate: true)
					coordinator.drop(item.dragItem, toRowAt: destinationIndexPath)
					return
				}
			}
        }
        
        let adjustedDestinationRow: Int = {
            if destinationIndexPath.row > sourceIndexPath.row {
                return max(destinationIndexPath.row - 1, 0)
            }
            return destinationIndexPath.row
        }()
        
        let adjustedDestinationIndexPath = IndexPath(row: adjustedDestinationRow, section: destinationIndexPath.section)
        
        if adjustedDestinationRow != sourceIndexPath.row {
            registerStructuralUndo(actionName: L.t("editor.undo.move"))
        }
        tableView.performBatchUpdates {
            document.move(blockId: blockId, to: adjustedDestinationRow)
            tableView.moveRow(at: sourceIndexPath, to: adjustedDestinationIndexPath)
        }
        
        coordinator.drop(item.dragItem, toRowAt: adjustedDestinationIndexPath)
		scheduleBlocksChanged(immediate: true)
    }
    
    @objc
    private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .ended else { return }
        if tableView.hasActiveDrag { return }
        let location = gesture.location(in: tableView)
        guard let indexPath = tableView.indexPathForRow(at: location) else { return }
        
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        setSelectionMode(true)
        reselect([indexPath])
    }

    /// While a text selection is active inside a block, dragging past the row's
    /// vertical bounds switches into multi-block selection and rubber-bands rows
    /// between the anchor row and the pointer — no long-press needed.
    @objc
    private func handleSelectionEscapePan(_ gesture: UIPanGestureRecognizer) {
        let location = gesture.location(in: tableView)

        switch gesture.state {
        case .changed:
            if isSelectionMode {
                guard dragSelectionAnchorRow != nil else { return }
                updateDragSelection(to: location)
                return
            }
            guard tableView.hasActiveDrag == false else { return }
            let root: UIView = view.window ?? view
            guard let textView = findFirstResponder(in: root) as? UITextView,
                  let cell = enclosingBlockCell(for: textView) else { return }
            guard textView.selectedRange.length > 0 else { return }
            let cellFrame = tableView.convert(cell.bounds, from: cell)
            // Vertical escape only: horizontal overshoot is still text selection.
            guard location.y < cellFrame.minY || location.y > cellFrame.maxY else { return }
            guard let anchorRow = document.order.firstIndex(of: cell.blockId) else { return }

            textView.resignFirstResponder()
            setSelectionMode(true)
            dragSelectionAnchorRow = anchorRow
            updateDragSelection(to: location)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .ended, .cancelled, .failed:
            dragSelectionAnchorRow = nil
        default:
            break
        }
    }

    private func updateDragSelection(to location: CGPoint) {
        guard let anchor = dragSelectionAnchorRow else { return }
        guard document.order.isEmpty == false else { return }
        let lastRow = document.order.count - 1
        let targetRow: Int = {
            if let ip = tableView.indexPathForRow(at: location) { return min(max(ip.row, 0), lastRow) }
            return location.y <= 0 ? 0 : lastRow
        }()

        let lower = min(anchor, targetRow)
        let upper = max(anchor, targetRow)
        let desired = Set(lower...upper)
        let current = Set((tableView.indexPathsForSelectedRows ?? []).map { $0.row })
        for row in current.subtracting(desired) {
            tableView.deselectRow(at: IndexPath(row: row, section: 0), animated: false)
        }
        for row in desired.subtracting(current) {
            let indexPath = IndexPath(row: row, section: 0)
            tableView.selectRow(at: indexPath, animated: false, scrollPosition: .none)
            (tableView.cellForRow(at: indexPath) as? BlockSelectableCell)?.isSelectionMode = true
        }
        notifySelectionState()
    }

    @objc
    private func handleBackgroundTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        if isSelectionMode { return }
        if tableView.hasActiveDrag { return }

        let location = gesture.location(in: tableView)
        let hitView = tableView.hitTest(location, with: nil)
        if shouldIgnoreCanvasTap(on: hitView) { return }

        // Canvas feel: a tap that misses the text itself (row padding, the gap
        // between rows, side margins) lands on the nearest text block with the
        // caret at the tapped position — instead of doing nothing or jumping to
        // the end of the note.
        if let indexPath = nearestRowIndexPath(to: location) {
            let blockId = document.order[indexPath.row]
            guard let block = document.block(id: blockId) else { return }
            if case .media = block.content {
                // A tap ON the media itself belongs to the media cell. A tap in the
                // gap around it means "write here": focus() moves to the next text
                // block, creating one when the media is the last row — otherwise
                // there is no way to start writing under a trailing image.
                let rowFrame = tableView.rectForRow(at: indexPath)
                if rowFrame.insetBy(dx: 0, dy: 2).contains(location) { return }
                focus(blockId: blockId)
                return
            }
            focusTextCell(at: indexPath, blockId: blockId, tapLocation: location)
            return
        }

        // Far below the content: keep the "continue writing at the end" behaviour.
        focusLastBlock()
    }

    /// Taps on the text itself or on in-cell controls (checkbox button, media
    /// actions) must keep their native behaviour.
    private func shouldIgnoreCanvasTap(on view: UIView?) -> Bool {
        var current = view
        while let v = current {
            if v is UITextView { return true }
            if v is UIControl { return true }
            current = v.superview
        }
        return false
    }

    /// The row containing the point, or the vertically nearest row when the point
    /// is in a gap. Returns nil for points well below the last row (the "empty
    /// canvas" area at the end of the note).
    private func nearestRowIndexPath(to location: CGPoint) -> IndexPath? {
        if let ip = tableView.indexPathForRow(at: location), ip.row < document.order.count { return ip }
        let count = document.order.count
        guard count > 0 else { return nil }

        let lastFrame = tableView.rectForRow(at: IndexPath(row: count - 1, section: 0))
        if location.y > lastFrame.maxY + 60 { return nil }

        var best: (indexPath: IndexPath, distance: CGFloat)?
        for row in 0..<count {
            let frame = tableView.rectForRow(at: IndexPath(row: row, section: 0))
            let distance: CGFloat
            if location.y < frame.minY {
                distance = frame.minY - location.y
            } else if location.y > frame.maxY {
                distance = location.y - frame.maxY
            } else {
                distance = 0
            }
            if best == nil || distance < best!.distance {
                best = (IndexPath(row: row, section: 0), distance)
            }
        }
        return best?.indexPath
    }

    private func focusTextCell(at indexPath: IndexPath, blockId: String, tapLocation: CGPoint) {
        guard let cell = tableView.cellForRow(at: indexPath) as? BlockCell else {
            focus(blockId: blockId)
            return
        }
        let textView = cell.textView
        let pointInTextView = tableView.convert(tapLocation, to: textView)
        let clamped = CGPoint(
            x: min(max(pointInTextView.x, 0), max(textView.bounds.width - 1, 0)),
            y: min(max(pointInTextView.y, 0), max(textView.bounds.height - 1, 0))
        )
        textView.becomeFirstResponder()
        if let position = textView.closestPosition(to: clamped) {
            textView.selectedTextRange = textView.textRange(from: position, to: position)
        } else {
            textView.selectedRange = NSRange(location: textView.attributedText.length, length: 0)
        }
    }

    private func notifySelectionState() {
        let count = tableView.indexPathsForSelectedRows?.count ?? 0
        onSelectionStateChange?(isSelectionMode, count)
    }
    
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // The list's scrolling waits for the grip instead (see setUpPointerReorder).
        if gestureRecognizer === reorderPan, otherGestureRecognizer === tableView.panGestureRecognizer { return false }
        if otherGestureRecognizer === reorderPan, gestureRecognizer === tableView.panGestureRecognizer { return false }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === reorderPan {
            // Only a press that starts on the visible grip moves a block.
            guard reorderGrip.isHidden == false, reorderGripRow != nil else { return false }
            let location = gestureRecognizer.location(in: tableView)
            let translation = (gestureRecognizer as? UIPanGestureRecognizer)?.translation(in: tableView) ?? .zero
            let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
            return reorderGripHitArea.contains(start)
        }
        if pointerReorder != nil { return false }
        // Holding the grip is the start of a move, not of a selection.
        if gestureRecognizer is UILongPressGestureRecognizer, reorderGripRow != nil,
           reorderGripHitArea.contains(gestureRecognizer.location(in: tableView)) { return false }
        return true
    }
}

// MARK: - Moving blocks with the pointer (Mac)

extension BlocksEditorViewController {
	fileprivate struct PointerReorder {
		let blockId: String
		let sourceRow: Int
		let snapshot: UIView
		let grabOffsetY: CGFloat
		/// The pointer in the editor's own view, so the list can scroll under it.
		var pointerInView: CGPoint
		var destinationRow: Int?
		var displayLink: CADisplayLink?
	}

	fileprivate func setUpPointerReorder() {
		let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleReorderHover(_:)))
		tableView.addGestureRecognizer(hover)
		reorderGrip.isHidden = true
		reorderGrip.isUserInteractionEnabled = false
		// On the list, not on the grip: the grip moves and fades while dragging,
		// and a view that moves away from the pointer loses the drag.
		let pan = UIPanGestureRecognizer(target: self, action: #selector(handleReorderPan(_:)))
		pan.maximumNumberOfTouches = 1
		pan.delegate = self
		tableView.addGestureRecognizer(pan)
		// Scrolling waits for it, which fails at once unless the press is on the grip.
		tableView.panGestureRecognizer.require(toFail: pan)
		reorderPan = pan
		tableView.addSubview(reorderGrip)
		tableView.addSubview(reorderIndicator)
		// Photos and videos still drag out to Finder and other apps.
		tableView.addInteraction(UIDragInteraction(delegate: self))
	}

	@objc fileprivate func handleReorderHover(_ gesture: UIHoverGestureRecognizer) {
		guard pointerReorder == nil else { return }
		switch gesture.state {
		case .began, .changed:
			let location = gesture.location(in: tableView)
			let pointer = gesture.location(in: view)
			lastPointerLocation = pointer
			if let quiet = gripQuietLocation {
				guard hypot(pointer.x - quiet.x, pointer.y - quiet.y) > 6 else { return }
				gripQuietLocation = nil
			}
			// On the grip it stays on its block, so pressing it and starting to move
			// can't hand it to the block above or below.
			if reorderGrip.isHidden == false, reorderGripHitArea.contains(location) {
				reorderGripHideWork?.cancel()
				return
			}
			guard isSelectionMode == false,
				  let indexPath = tableView.indexPathForRow(at: location),
				  indexPath.row < document.order.count else {
				hideReorderGrip()
				return
			}
			showReorderGrip(at: indexPath.row)
		default:
			// Pressing the mouse button ends hovering too: leave the grip up long
			// enough for that press to pick it up.
			let onGrip = lastPointerLocation.map { reorderGripHitArea.contains(view.convert($0, to: tableView)) } ?? false
			scheduleReorderGripHide(after: onGrip ? 3 : 0.4)
		}
	}

	private func scheduleReorderGripHide(after delay: TimeInterval) {
		reorderGripHideWork?.cancel()
		let work = DispatchWorkItem { [weak self] in
			guard let self, self.pointerReorder == nil else { return }
			self.hideReorderGrip()
		}
		reorderGripHideWork = work
		DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
	}

	fileprivate var reorderGripHitArea: CGRect {
		reorderGrip.frame.insetBy(dx: -6, dy: -6)
	}

	/// Typing, selecting and scrolling put the grip away, and a pointer resting on the
	/// note does not bring it back: only moving it does.
	fileprivate func hideReorderGripUntilPointerMoves() {
		guard pointerReorder == nil else { return }
		gripQuietLocation = lastPointerLocation
		if reorderGripRow != nil { hideReorderGrip() }
	}

	fileprivate func showReorderGrip(at row: Int) {
		let rect = tableView.rectForRow(at: IndexPath(row: row, section: 0))
		let isMedia: Bool = {
			if case .media? = document.block(id: document.order[row])?.content { return true }
			return false
		}()
		// Beside the first line of text, or near the top of a photo, in the margin
		// left of the row's card.
		let firstLine = (tableView.cellForRow(at: IndexPath(row: row, section: 0)) as? BlockCell)?.firstLineCenterY ?? 18
		let centerY = rect.minY + (isMedia ? 22 : min(rect.height / 2, firstLine))
		let width: CGFloat = 20
		let frame = CGRect(x: EditorRowMetrics.sideMargin - 5 - width, y: centerY - 12, width: width, height: 24)
		let appears = reorderGrip.isHidden
		UIView.performWithoutAnimation { reorderGrip.frame = frame }
		reorderGripRow = row
		tableView.bringSubviewToFront(reorderGrip)
		reorderGrip.isHidden = false
		if appears {
			reorderGrip.alpha = 0
			UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
				self.reorderGrip.alpha = 1
			}
		}
		// A pointer left resting on the text is not about to move a block.
		scheduleReorderGripHide(after: 1.5)
	}

	fileprivate func hideReorderGrip() {
		reorderGripHideWork?.cancel()
		reorderGrip.isHidden = true
		reorderGripRow = nil
	}

	@objc fileprivate func handleReorderPan(_ gesture: UIPanGestureRecognizer) {
		switch gesture.state {
		case .began:
			beginPointerReorder(at: gesture.location(in: view))
		case .changed:
			guard pointerReorder != nil else { return }
			pointerReorder?.pointerInView = gesture.location(in: view)
			updatePointerReorder()
		case .ended:
			endPointerReorder(commit: true)
		default:
			endPointerReorder(commit: false)
		}
	}

	private func beginPointerReorder(at pointerInView: CGPoint) {
		guard let row = reorderGripRow, row < document.order.count else { return }
		view.endEditing(true)
		let indexPath = IndexPath(row: row, section: 0)
		tableView.layoutIfNeeded()
		guard let cell = tableView.cellForRow(at: indexPath),
			  let snapshot = cell.snapshotView(afterScreenUpdates: false) else { return }
		snapshot.frame = cell.frame
		// The snapshot is see-through: give it the page behind it, so it reads as
		// a card lifted above the text it passes over.
		snapshot.backgroundColor = KonuqEditor.theme.background
		snapshot.layer.cornerRadius = 10
		snapshot.layer.shadowColor = UIColor.black.cgColor
		snapshot.layer.shadowOpacity = 0.18
		snapshot.layer.shadowRadius = 10
		snapshot.layer.shadowOffset = CGSize(width: 0, height: 4)
		snapshot.isUserInteractionEnabled = false
		tableView.addSubview(snapshot)
		cell.alpha = 0.3
		reorderGrip.alpha = 0
		reorderGripHideWork?.cancel()
		tableView.isScrollEnabled = false

		let pointerInTable = view.convert(pointerInView, to: tableView)
		var reorder = PointerReorder(
			blockId: document.order[row],
			sourceRow: row,
			snapshot: snapshot,
			grabOffsetY: pointerInTable.y - cell.frame.minY,
			pointerInView: pointerInView,
			destinationRow: nil,
			displayLink: nil
		)
		let link = CADisplayLink(target: self, selector: #selector(handleReorderAutoscroll))
		link.add(to: .main, forMode: .common)
		reorder.displayLink = link
		pointerReorder = reorder
		UIView.animate(withDuration: 0.15) { snapshot.transform = CGAffineTransform(scaleX: 1.01, y: 1.01) }
	}

	private func updatePointerReorder() {
		guard var reorder = pointerReorder else { return }
		let pointer = view.convert(reorder.pointerInView, to: tableView)
		reorder.snapshot.center.y = pointer.y - reorder.grabOffsetY + reorder.snapshot.bounds.height / 2
		reorder.destinationRow = reorderDestination(for: pointer, source: reorder.sourceRow)
		pointerReorder = reorder

		guard let destination = reorder.destinationRow else {
			reorderIndicator.isHidden = true
			return
		}
		let count = document.order.count
		let y: CGFloat = destination < count
			? tableView.rectForRow(at: IndexPath(row: destination, section: 0)).minY
			: tableView.rectForRow(at: IndexPath(row: count - 1, section: 0)).maxY
		let inset = EditorRowMetrics.sideMargin + EditorRowMetrics.cardPadding
		reorderIndicator.frame = CGRect(x: inset, y: y - 1.5, width: tableView.bounds.width - 2 * inset, height: 3)
		tableView.bringSubviewToFront(reorderIndicator)
		tableView.bringSubviewToFront(reorder.snapshot)
		reorderIndicator.isHidden = false
	}

	/// Where the block would go: before the returned row, or at the end when it
	/// equals the block count. `nil` when it would land where it already is.
	private func reorderDestination(for pointer: CGPoint, source: Int) -> Int? {
		let count = document.order.count
		guard count > 0 else { return nil }
		let destination: Int
		if let indexPath = tableView.indexPathForRow(at: pointer) {
			let rect = tableView.rectForRow(at: indexPath)
			destination = pointer.y < rect.midY ? indexPath.row : indexPath.row + 1
		} else {
			let first = tableView.rectForRow(at: IndexPath(row: 0, section: 0))
			destination = pointer.y < first.minY ? 0 : count
		}
		if destination == source || destination == source + 1 { return nil }
		return destination
	}

	/// Scrolls the list while the pointer is near its top or bottom edge.
	@objc fileprivate func handleReorderAutoscroll() {
		guard let reorder = pointerReorder else { return }
		let pointer = view.convert(reorder.pointerInView, to: tableView)
		let visibleTop = tableView.contentOffset.y + tableView.adjustedContentInset.top
		let visibleBottom = tableView.contentOffset.y + tableView.bounds.height - tableView.adjustedContentInset.bottom
		let edge: CGFloat = 60
		var step: CGFloat = 0
		if pointer.y < visibleTop + edge {
			step = -max(2, (visibleTop + edge - pointer.y) / 4)
		} else if pointer.y > visibleBottom - edge {
			step = max(2, (pointer.y - (visibleBottom - edge)) / 4)
		}
		guard step != 0 else { return }
		let minOffset = -tableView.adjustedContentInset.top
		let maxOffset = max(minOffset, tableView.contentSize.height + tableView.adjustedContentInset.bottom - tableView.bounds.height)
		let next = min(max(tableView.contentOffset.y + step, minOffset), maxOffset)
		guard next != tableView.contentOffset.y else { return }
		tableView.contentOffset.y = next
		updatePointerReorder()
	}

	private func endPointerReorder(commit: Bool) {
		guard let reorder = pointerReorder else { return }
		pointerReorder = nil
		reorder.displayLink?.invalidate()
		reorderIndicator.isHidden = true
		hideReorderGrip()
		reorderGrip.alpha = 1
		tableView.isScrollEnabled = true

		var finalRow = reorder.sourceRow
		if commit, let destination = reorder.destinationRow,
		   let source = document.order.firstIndex(of: reorder.blockId) {
			let target = destination > source ? destination - 1 : destination
			if target != source {
				registerStructuralUndo(actionName: L.t("editor.undo.move"))
				tableView.performBatchUpdates {
					document.move(blockId: reorder.blockId, to: target)
					tableView.moveRow(at: IndexPath(row: source, section: 0), to: IndexPath(row: target, section: 0))
				}
				scheduleBlocksChanged(immediate: true)
				finalRow = target
			}
		}

		tableView.layoutIfNeeded()
		let finalIndexPath = IndexPath(row: finalRow, section: 0)
		let finalFrame = tableView.rectForRow(at: finalIndexPath)
		UIView.animate(withDuration: 0.2, animations: {
			reorder.snapshot.transform = .identity
			reorder.snapshot.frame.origin.y = finalFrame.minY
		}, completion: { [weak self] _ in
			reorder.snapshot.removeFromSuperview()
			guard let self else { return }
			for cell in self.tableView.visibleCells { cell.alpha = 1 }
		})
	}
}

extension BlocksEditorViewController: UIDragInteractionDelegate {
	func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: UIDragSession) -> [UIDragItem] {
		guard isSelectionMode == false, pointerReorder == nil else { return [] }
		let location = session.location(in: tableView)
		guard let indexPath = tableView.indexPathForRow(at: location),
			  indexPath.row < document.order.count,
			  case .media? = document.block(id: document.order[indexPath.row])?.content else { return [] }
		return dragItems(forRow: indexPath.row)
	}

	func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: UIDragSession) -> UITargetedDragPreview? {
		guard let blockId = item.localObject as? String,
			  let row = document.order.firstIndex(of: blockId),
			  let cell = tableView.cellForRow(at: IndexPath(row: row, section: 0)) else { return nil }
		return UITargetedDragPreview(view: cell)
	}
}

/// The handle beside a block that moves it when dragged.
final class BlockReorderGrip: UIView {
	private let imageView = UIImageView()

	override init(frame: CGRect) {
		super.init(frame: frame)
		let config = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
		imageView.image = UIImage(systemName: "line.3.horizontal", withConfiguration: config)
		imageView.tintColor = KonuqEditor.theme.secondaryText
		imageView.contentMode = .center
		imageView.translatesAutoresizingMaskIntoConstraints = false
		addSubview(imageView)
		NSLayoutConstraint.activate([
			imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
			imageView.centerYAnchor.constraint(equalTo: centerYAnchor)
		])
		layer.cornerRadius = 5
		isAccessibilityElement = false
		addInteraction(UIPointerInteraction(delegate: nil))
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

private extension UIFont {
    func withTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        let newTraits = fontDescriptor.symbolicTraits.union(traits)
        guard let descriptor = fontDescriptor.withSymbolicTraits(newTraits) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}


/// Tells the editor when a sheet it presented is swiped away.
final class SheetDismissalObserver: NSObject, UIAdaptivePresentationControllerDelegate {
	var onDismiss: (() -> Void)?

	func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
		onDismiss?()
	}
}
