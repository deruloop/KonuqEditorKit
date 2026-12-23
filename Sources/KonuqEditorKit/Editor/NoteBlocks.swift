import UIKit

/// Blocks, as a way to act on the text rather than a way to store it. A block is a
/// paragraph, a list item takes the items nested under it along, and all of this only
/// ever changes one string: nothing here owns a frame the text has to fit in.
extension NoteTextView {

	// MARK: - Which block

	/// The paragraph at `location`, with the list items nested under it.
	func blockRange(at location: Int) -> NSRange {
		var range = paragraphRange(at: location)
		let first = paragraph(at: location)
		guard first.isList else { return range }
		while NSMaxRange(range) < string.length {
			let next = paragraph(at: NSMaxRange(range))
			guard next.isList, next.level > first.level else { break }
			range.length += paragraphRange(at: NSMaxRange(range)).length
		}
		return range
	}

	/// Where a paragraph is drawn, in the text view's coordinates.
	func paragraphFrame(at location: Int) -> (block: CGRect, firstLine: CGRect)? {
		guard let manager = textLayoutManager, textStorage.length > 0 else { return nil }
		let range = paragraphRange(at: location)
		guard let start = manager.location(manager.documentRange.location, offsetBy: range.location) else { return nil }
		manager.ensureLayout(for: NSTextRange(location: start))
		guard let fragment = manager.textLayoutFragment(for: start), let first = fragment.textLineFragments.first, let last = fragment.lastWrittenLine else { return nil }
		let origin = CGPoint(x: textContainerInset.left, y: textContainerInset.top + fragment.layoutFragmentFrame.minY)
		let width = bounds.width - textContainerInset.left - textContainerInset.right
		let isCode = paragraph(at: location).kind == .code
		let top = isCode ? NoteStyler.codeTop : 0, bottom = isCode ? NoteStyler.codePadding : 0
		let block = CGRect(x: origin.x, y: origin.y + first.typographicBounds.minY - top, width: width, height: last.typographicBounds.maxY - first.typographicBounds.minY + top + bottom)
		return (block, first.typographicBounds.offsetBy(dx: origin.x + fragment.layoutFragmentFrame.minX, dy: origin.y))
	}

	func frame(of range: NSRange) -> CGRect? {
		guard let first = paragraphFrame(at: range.location)?.block else { return nil }
		let last = paragraphFrame(at: max(NSMaxRange(range) - 1, range.location))?.block ?? first
		return first.union(last)
	}

	/// What a command acts on: the selected blocks, or what the selection touches.
	var target: NSRange { blocks.map { NSRange(location: $0.location, length: $0.length - 1) } ?? selectedRange }

	// MARK: - Selecting blocks

	/// Selects whole blocks: no caret, the arrows go from block to block.
	func selectBlocks(_ range: NSRange, anchor: Int? = nil, head: Int? = nil) {
		blocks = range
		blockAnchor = anchor ?? range.location
		blockHead = head ?? range.location
		hidesCaret = true
		selectedRange = NSRange(location: range.location, length: 0)
		updateChrome()
		onSelection?()
	}

	func leaveBlocks() {
		guard blocks != nil else { return }
		blocks = nil
		hidesCaret = false
		updateChrome()
	}

	func selectCurrentBlock() {
		closeMenu()
		let location: Int
		if let field = focusedObject { location = self.location(of: field.attachment) ?? 0; becomeFirstResponder() } else { location = selectedRange.location }
		selectBlocks(blockRange(at: location))
	}

	/// Return on a selected block writes in it.
	private func editBlock() {
		guard let range = blocks else { return }
		leaveBlocks()
		let first = paragraphRange(at: range.location)
		if let table = object(in: first)?.view as? TableView { table.focus(row: 0, column: 0); return }
		selectedRange = NSRange(location: NSMaxRange(first) - 1, length: 0)
	}

	private func stepBlock(_ direction: Int, extending: Bool) {
		guard let blocks else { return }
		let next: Int
		if direction < 0 {
			guard blockHead > 0 else { return }
			next = paragraphRange(at: blockHead - 1).location
		} else {
			next = NSMaxRange(paragraphRange(at: blockHead))
			guard next < string.length else { return }
		}
		if extending {
			selectBlocks(NSUnionRange(blockRange(at: blockAnchor), blockRange(at: next)), anchor: blockAnchor, head: next)
		} else {
			_ = blocks
			selectBlocks(blockRange(at: next))
		}
		if let frame = paragraphFrame(at: next)?.block { reveal(frame.insetBy(dx: 0, dy: -24), animated: false) }
	}

	/// Typing while blocks are selected. Nothing typed ends up in the text.
	func typeOnBlocks(_ text: String) {
		if let menu, slash == nil {
			if text == "\n" { menu.pickHighlighted(); return }
			if menu.filter(menu.query + text) { menu.query += text; placeMenu() }
			return
		}
		if text == "\n" { editBlock() }
		if text == "/" { openBlockMenu(at: blocks?.location ?? selectedRange.location) }
	}

	func deleteOnBlocks() {
		if let menu, slash == nil {
			menu.query = String(menu.query.dropLast())
			menu.filter(menu.query)
			placeMenu()
			return
		}
		deleteBlocks()
	}

	// MARK: - Changing blocks

	/// Unlike `setKind` this never toggles: picking Heading on a heading leaves it one.
	func convert(to kind: NoteParagraph.Kind) {
		let ranges = paragraphRanges(in: target).filter { !paragraph(at: $0.location).isObject }
		guard !ranges.isEmpty else { return }
		setParagraphs(ranges.map { range in
			let old = paragraph(at: range.location)
			let new = kind == .code && old.kind == .code ? old : NoteParagraph(kind: kind)
			return (range, new.isList && old.isList ? NoteParagraph(kind: kind, level: old.level) : new)
		})
	}

	private var actedOn: NSRange { blocks ?? blockRange(at: selectedRange.location) }

	func deleteBlocks() {
		let range = actedOn
		leaveBlocks()
		let isAll = range.length == string.length
		let caret = range.location > 0 ? range.location - 1 : 0
		replace(range, with: isAll ? attributed("\n", .text) : NSAttributedString(), caret: NSRange(location: caret, length: 0))
	}

	func duplicateBlocks() {
		let range = actedOn
		// Read back from markdown, so a photo or table is a new one and not the same twice.
		let copy = NoteMarkdown.attributed(from: NoteMarkdown.markdown(from: textStorage.attributedSubstring(from: range)))
		NoteStyler.style(copy, in: NSRange(location: 0, length: copy.length))
		leaveBlocks()
		replace(NSRange(location: NSMaxRange(range), length: 0), with: copy, caret: NSRange(location: NSMaxRange(range), length: 0))
		selectBlocks(NSRange(location: NSMaxRange(range), length: copy.length))
	}

	/// Puts whole paragraphs at another paragraph boundary, as one step of undo.
	@discardableResult
	func move(_ range: NSRange, to destination: Int) -> NSRange {
		guard destination < range.location || destination > NSMaxRange(range) else { return range }
		let moving = NSMutableAttributedString(attributedString: textStorage.attributedSubstring(from: range))
		fitLevels(moving, after: destination)
		let span: NSRange, text = NSMutableAttributedString(), start: Int
		if destination < range.location {
			span = NSRange(location: destination, length: NSMaxRange(range) - destination)
			text.append(moving)
			text.append(textStorage.attributedSubstring(from: NSRange(location: destination, length: range.location - destination)))
			start = destination
		} else {
			span = NSRange(location: range.location, length: destination - range.location)
			text.append(textStorage.attributedSubstring(from: NSRange(location: NSMaxRange(range), length: destination - NSMaxRange(range))))
			text.append(moving)
			start = destination - range.length
		}
		let offset = min(max(selectedRange.location - range.location, 0), range.length - 1)
		replace(span, with: text, caret: NSRange(location: start + offset, length: 0))
		return NSRange(location: start, length: range.length)
	}

	/// A list item lands at most one level under the one above it.
	private func fitLevels(_ text: NSMutableAttributedString, after destination: Int) {
		guard let first = text.attribute(.noteParagraph, at: 0, effectiveRange: nil) as? NoteParagraph, first.isList else { return }
		let above = destination > 0 ? paragraph(at: destination - 1) : .text
		let excess = first.level - (above.isList ? above.level + 1 : 0)
		guard excess > 0 else { return }
		text.enumerateAttribute(.noteParagraph, in: NSRange(location: 0, length: text.length)) { value, run, _ in
			guard var paragraph = value as? NoteParagraph, paragraph.isList else { return }
			paragraph.level = max(paragraph.level - excess, 0)
			text.addAttribute(.noteParagraph, value: paragraph, range: run)
		}
		NoteStyler.style(text, in: NSRange(location: 0, length: text.length))
	}

	/// The blocks a move takes: the selected ones, or every block the text selection touches.
	private var movedRange: NSRange {
		if let blocks { return blocks }
		let selection = selectedRange
		let first = blockRange(at: selection.location)
		guard selection.length > 0 else { return first }
		return NSUnionRange(first, blockRange(at: max(selection.location, NSMaxRange(selection) - 1)))
	}

	func moveBlocks(by direction: Int) {
		let range = movedRange
		let selection = selectedRange
		let destination: Int
		if direction < 0 {
			guard range.location > 0 else { return }
			var above = paragraphRange(at: range.location - 1)
			let own = paragraph(at: range.location)
			while own.isList, above.location > 0, paragraph(at: above.location).isList, paragraph(at: above.location).level > own.level {
				above = paragraphRange(at: above.location - 1)
			}
			destination = above.location
		} else {
			guard NSMaxRange(range) < string.length else { return }
			destination = NSMaxRange(blockRange(at: NSMaxRange(range)))
		}
		let wasSelected = blocks != nil
		leaveBlocks()
		let moved = move(range, to: destination)
		if wasSelected { selectBlocks(moved) } else if moved.location != range.location {
			// The text that was selected stays selected where it went.
			selectedRange = NSRange(location: selection.location + moved.location - range.location, length: selection.length)
		}
		layoutIfNeeded()
		if let frame = frame(of: moved) { reveal(frame.insetBy(dx: 0, dy: -24), animated: true) }
	}

	/// The plus: an empty line under the block, with the menu open on it.
	func addBlock(below location: Int) {
		closeMenu()
		leaveBlocks()
		becomeFirstResponder()
		let range = blockRange(at: location)
		if range.length == 1, paragraph(at: location).kind == .text {
			selectedRange = NSRange(location: range.location, length: 0)
		} else {
			replace(NSRange(location: NSMaxRange(range), length: 0), with: attributed("\n", .text), caret: NSRange(location: NSMaxRange(range), length: 0))
		}
		layoutIfNeeded()
		slash = (selectedRange.location, false)
		openMenu(insertCommands)
	}

	// MARK: - Menus

	/// Everything a line can become, for the slash menu and the plus.
	var insertCommands: [NoteCommand] {
		var commands = NoteCommand.kinds()
		commands.append(NoteCommand(title: "Photos", image: "photo.on.rectangle", words: "image picture carousel gallery video") { $0.addPhotos() })
		commands.append(NoteCommand(title: "Table", image: "tablecells", words: "grid rows columns", hint: "|") { $0.insertTable() })
		commands.append(NoteCommand(title: "Place", image: "mappin.and.ellipse", words: "location map address") { $0.addPlace() })
		commands.append(NoteCommand(title: "Link", image: "link", words: "url web address", hint: "⌘K") { $0.askForLink() })
		if onLinkToNote != nil { commands.append(NoteCommand(title: "Link to note", image: "drop", words: "page mention") { $0.onLinkToNote?() }) }
		commands.append(NoteCommand(title: "Divider", image: "minus", words: "line hr separator ---", hint: "---") { $0.insertDivider() })
		return commands
	}

	func addPhotos() { askForPhotos { [weak self] in self?.insertPhotos($0) } }
	func addPlace() { askForPlace { [weak self] in self?.insertLocation($0) } }

	func insertPhotos(from providers: [NSItemProvider]) {
		NoteMedia.collect(providers.map { provider in { NoteMedia.save(provider, $0) } }) { [weak self] in self?.insertPhotos($0) }
	}

	func toggleCheckbox() {
		if case .checkbox = paragraph(at: selectedRange.location).kind { convert(to: .text) } else { convert(to: .checkbox(false)) }
	}

	/// The bar's plus: the slash menu without the slash.
	func openInsertMenu() {
		if menu != nil { closeMenu(); return }
		leaveBlocks()
		slash = (editable(selectedRange).location, false)
		openMenu(insertCommands)
	}

	private func blockCommands(for range: NSRange) -> [NoteCommand] {
		var commands: [NoteCommand] = []
		if let photos = object(in: paragraphRange(at: range.location))?.view as? PhotoView, range.length == 2 {
			let index = photos.pressed ?? photos.front, count = photos.attachment.items.count
			if photos.attachment.items.indices.contains(index) {
				let item = photos.attachment.items[index]
				commands.append(NoteCommand(title: NoteMediaExport.saveTitle(item), image: "square.and.arrow.down", words: "download export") { note in note.presenter.map { NoteMediaExport.save(item, from: $0) } })
				commands.append(NoteCommand(title: NoteMediaExport.copyTitle(item), image: "photo.on.rectangle", words: "clipboard") { note in note.presenter.map { NoteMediaExport.copy(item, from: $0) } })
			}
			commands.append(NoteCommand(title: "Add photos", image: "photo.badge.plus", words: "image") { _ in photos.onAdd?() })
			if count > 1 {
				if index > 0 { commands.append(NoteCommand(title: "Move photo left", image: "arrow.left") { _ in photos.move(index, by: -1) }) }
				if index < count - 1 { commands.append(NoteCommand(title: "Move photo right", image: "arrow.right") { _ in photos.move(index, by: 1) }) }
				commands.append(NoteCommand(title: "Remove this photo", image: "xmark", isDestructive: true) { _ in photos.remove(index) })
			}
		}
		commands += [
			NoteCommand(title: "Duplicate", image: "plus.square.on.square", words: "copy", hint: "⌘D") { $0.duplicateBlocks() },
			NoteCommand(title: "Copy", image: "doc.on.doc", hint: "⌘C") { $0.copy(nil) },
			NoteCommand(title: "Copy as Markdown", image: "number", words: "source", hint: "⇧⌘C") { $0.copy(as: .markdown) },
			NoteCommand(title: "Move up", image: "arrow.up", hint: "⌥⌘↑") { $0.moveBlocks(by: -1) },
			NoteCommand(title: "Move down", image: "arrow.down", hint: "⌥⌘↓") { $0.moveBlocks(by: 1) },
			NoteCommand(title: "Delete", image: "trash", words: "remove", hint: "⌫", isDestructive: true) { $0.deleteBlocks() }
		]
		if onSendBlocks != nil {
			commands.insert(NoteCommand(title: "Send to another note", image: "arrowshape.turn.up.right", words: "move") { $0.onSendBlocks?($0.copied($0.target)) }, at: commands.count - 1)
		}
		if paragraphRanges(in: target).contains(where: { !paragraph(at: $0.location).isObject }) { commands += NoteCommand.kinds(section: "Turn into") }
		return commands
	}

	func openBlockMenu(at location: Int) {
		closeMenu()
		// With a pointer the keyboard comes along, so the menu can be typed into.
		if usesPointer { becomeFirstResponder() }
		if blocks.map({ NSLocationInRange(location, $0) }) != true { selectBlocks(blockRange(at: location)) }
		openMenu(blockCommands(for: blocks ?? blockRange(at: location)))
	}

	/// The same commands as a system menu, for a right click on one of the photos.
	func contextMenu(for photos: PhotoView, at index: Int) -> UIMenu? {
		guard let location = location(of: photos.attachment) else { return nil }
		closeMenu()
		leaveBlocks()
		let range = blockRange(at: location)
		photos.pressed = index
		defer { photos.pressed = nil }
		return UIMenu(children: blockCommands(for: range).map { command in
			UIAction(title: command.label, image: UIImage(systemName: command.image), attributes: command.isDestructive ? .destructive : []) { [weak self, weak photos] _ in
				// The commands act on the block that is selected, wherever it is by now.
				guard let self, let photos, let location = self.location(of: photos.attachment) else { return }
				selectBlocks(blockRange(at: location))
				run(command)
			}
		})
	}

	/// The languages of a code block, from its name at the top of the block.
	func openLanguageMenu(at location: Int, from label: UIView) {
		guard location < string.length, paragraph(at: location).kind == .code else { return }
		closeMenu()
		leaveBlocks()
		let range = paragraphRange(at: location)
		if usesPointer { becomeFirstResponder() }
		if isFirstResponder, !NSLocationInRange(selectedRange.location, range) { selectedRange = NSRange(location: NSMaxRange(range) - 1, length: 0) }
		let current = paragraph(at: location).language
		let known = CodeLanguage.named(current)?.id
		func command(_ title: String, _ id: String, words: String = "") -> NoteCommand {
			NoteCommand(title: title, image: "", words: words, isOn: id == (known ?? current)) { $0.setLanguage(id, at: range.location) }
		}
		openMenu([command("Plain text", "", words: "none")] + CodeLanguage.all.map { command($0.name, $0.id, words: ([$0.id] + $0.aliases).joined(separator: " ")) }, at: label)
	}

	func setLanguage(_ language: String, at location: Int) {
		var paragraph = paragraph(at: location)
		guard paragraph.kind == .code, paragraph.language != language else { return }
		paragraph.language = language
		setParagraphs([(paragraphRange(at: location), paragraph)])
	}

	func openTurnIntoMenu() {
		if menu != nil { closeMenu(); return }
		openMenu(NoteCommand.kinds(section: "Turn into"))
	}

	/// `object` is whose part the commands are about, when it is not a block or a slash.
	func openMenu(_ commands: [NoteCommand], for object: NoteObjectView? = nil, at label: UIView? = nil) {
		guard let host = superview else { return }
		if object != nil { closeMenu() }
		let menu = NoteMenuView(commands, showsHints: usesPointer) { [weak self] in self?.run($0) }
		self.menu = menu
		menuObject = object
		menuLabel = label
		object?.openedMenu = menu
		host.addSubview(menu)
		placeMenu()
		updateChrome()
	}

	private func run(_ command: NoteCommand) {
		let typed = slash
		closeMenu()
		if let typed, selectedRange.location > typed.start {
			replace(NSRange(location: typed.start, length: selectedRange.location - typed.start), with: NSAttributedString(), caret: NSRange(location: typed.start, length: 0))
		}
		command.run(self)
		updateChrome()
	}

	func closeMenu() {
		slash = nil
		guard let menu else { return }
		menu.removeFromSuperview()
		self.menu = nil
		let object = menuObject
		menuObject = nil
		menuLabel = nil
		object?.openedMenu = nil
		object?.menuDidClose()
		updateChrome()
	}

	/// The text between the slash and the caret filters the menu; leaving it closes it.
	func followSlash() {
		guard let slash, let menu else { return }
		let start = slash.start + (slash.typed ? 1 : 0)
		let caret = selectedRange
		guard caret.length == 0, caret.location >= start, caret.location < NSMaxRange(paragraphRange(at: slash.start)) else { closeMenu(); return }
		let query = string.substring(with: NSRange(location: start, length: caret.location - start))
		if query.hasPrefix(" ") || !menu.filter(query) { closeMenu(); return }
		placeMenu()
	}

	/// Under the line it belongs to, or over it when there is more room there.
	func placeMenu() {
		guard let menu, let host = superview else { return }
		var anchor: CGRect
		if let menuObject {
			anchor = convert(menuObject.menuAnchor, from: menuObject)
		} else if let menuLabel {
			anchor = convert(menuLabel.bounds, from: menuLabel)
		} else if let blocks, let frame = paragraphFrame(at: blocks.location) {
			anchor = frame.firstLine
			anchor.size.height = min(anchor.height, 44)
			anchor.origin.x = textContainerInset.left
		} else {
			anchor = caretRect(for: selectedTextRange?.start ?? beginningOfDocument)
		}
		anchor = convert(anchor, to: host)
		let visible = visibleArea
		let below = visible.maxY - anchor.maxY - 14, above = anchor.minY - visible.minY - 14
		let wanted = min(menu.contentHeight, 340)
		let goesBelow = below >= wanted || below >= above
		var height = min(wanted, max(goesBelow ? below : above, 96))
		if height < menu.contentHeight { height = menu.heightCuttingARow(within: height) }
		let x = min(max(anchor.minX - 8, 8), max(host.bounds.width - NoteMenuView.width - 8, 8))
		menu.frame = CGRect(x: x, y: goesBelow ? anchor.maxY + 6 : anchor.minY - 6 - height, width: NoteMenuView.width, height: height)
	}

	/// The part of the host not under bars or the keyboard.
	var visibleArea: CGRect { frame.inset(by: adjustedContentInset) }

	// MARK: - What floats over the text

	func attachChrome(to host: UIView) {
		gutter.plus.addAction(UIAction { [weak self] _ in self.map { note in note.gutterLocation.map { note.addBlock(below: $0) } } }, for: .touchUpInside)
		gutter.grip.addAction(UIAction { [weak self] _ in self.map { note in note.gutterLocation.map { note.openBlockMenu(at: $0) } } }, for: .touchUpInside)
		let pan = UIPanGestureRecognizer(target: self, action: #selector(dragFromGrip))
		pan.maximumNumberOfTouches = 1
		gutter.grip.addGestureRecognizer(pan)
		gutter.isHidden = true
		host.addSubview(gutter)
		dropLine.backgroundColor = KonuqEditor.theme.accent
		dropLine.layer.cornerRadius = 1.5
		dropLine.isHidden = true
		host.addSubview(dropLine)
		highlight.backgroundColor = KonuqEditor.theme.accent.withAlphaComponent(0.18)
		highlight.layer.cornerRadius = 8
		highlight.layer.cornerCurve = .continuous
		highlight.isUserInteractionEnabled = false
		highlight.isHidden = true
		addSubview(highlight)
		placeholder.isUserInteractionEnabled = false
		placeholder.textColor = KonuqEditor.theme.secondaryText.withAlphaComponent(0.45)
		addSubview(placeholder)
	}

	func hover(at point: CGPoint?) {
		usesPointer = true
		guard drag == nil, menu == nil else { return }
		var found: Int?
		if let point, let position = closestPosition(to: CGPoint(x: textContainerInset.left + 1, y: point.y)) {
			let location = offset(from: beginningOfDocument, to: position)
			if let frame = paragraphFrame(at: location)?.block, frame.insetBy(dx: 0, dy: -8).minY < point.y, frame.insetBy(dx: 0, dy: -8).maxY > point.y {
				found = paragraphRange(at: location).location
			}
		}
		if found != hovered { hovered = found; updateChrome() }
	}

	/// The object whose cell or caption is being written in.
	var focusedObject: (attachment: NoteObjectAttachment, view: NoteObjectView)? {
		objectViews.values.first { $0.view.focusedField != nil }
	}

	/// The block the grip stands beside: the one under the pointer, or without one the
	/// block being written.
	var gutterLocation: Int? {
		guard textStorage.length > 0 else { return nil }
		if let blocks, menu != nil || !usesPointer { return blocks.location }
		if usesPointer { return hovered.flatMap { $0 < string.length ? $0 : nil } }
		if let focused = focusedObject { return location(of: focused.attachment) }
		return isFirstResponder && selectedRange.length == 0 ? paragraphRange(at: selectedRange.location).location : nil
	}

	/// Puts the grip, the highlight and the placeholder where the text now is.
	func updateChrome() {
		guard let host = superview, gutter.superview != nil, !isLoading else { return }
		UIView.performWithoutAnimation {
			if drag == nil, let location = gutterLocation, let frame = paragraphFrame(at: location) {
				let width = usesPointer ? NoteGutterView.pointerWidth : NoteGutterView.touchWidth
				let isObject = paragraph(at: location).kind == .photo || paragraph(at: location).kind == .table
				let middle = isObject ? frame.block.minY + 18 : frame.firstLine.midY
				gutter.showsPlus = usesPointer
				gutter.leavesEdge = paragraph(at: location).kind == .table
				gutter.frame = convert(CGRect(x: textContainerInset.left - width, y: middle - 16, width: width, height: 32), to: host)
				gutter.isHidden = !visibleArea.insetBy(dx: 0, dy: -8).contains(CGPoint(x: gutter.frame.midX, y: gutter.frame.midY))
			} else {
				gutter.isHidden = true
			}
			if let blocks, NSMaxRange(blocks) <= string.length, let frame = frame(of: blocks) {
				highlight.frame = frame.insetBy(dx: -6, dy: -3)
				highlight.isHidden = false
				bringSubviewToFront(highlight)
			} else {
				highlight.isHidden = true
			}
			updatePlaceholder()
		}
	}

	private func updatePlaceholder() {
		let range = textStorage.length > 0 ? paragraphRange(at: selectedRange.location) : NSRange(location: 0, length: 0)
		let isEmptyNote = string.length <= 1
		placeholder.isHidden = true
		guard range.length == 1, blocks == nil, selectedRange.length == 0, drag == nil, markedTextRange == nil, isFirstResponder || isEmptyNote,
			  let start = position(from: beginningOfDocument, offset: range.location) else { return }
		let paragraph = paragraph(at: range.location)
		let text: String
		switch paragraph.kind {
		case .text: text = L.t(menu != nil ? "Type to filter" : "Write, or press / for blocks")
		case .heading(1): text = L.t("Title")
		case .heading(2): text = L.t("Heading")
		case .heading: text = L.t("Subheading")
		case .bullet, .numbered: text = L.t("List")
		case .checkbox: text = L.t("To do")
		case .quote: text = L.t("Quote")
		default: return
		}
		let caret = caretRect(for: start)
		placeholder.text = text
		placeholder.font = NoteStyler.font(paragraph.kind, bold: false, italic: false, code: false)
		placeholder.sizeToFit()
		placeholder.frame.origin = CGPoint(x: caret.minX + 2, y: caret.midY - placeholder.bounds.height / 2)
		placeholder.isHidden = false
	}

	/// The bar over selected words, once the selection has stopped changing.
	func scheduleFormatBar() {
		formatBar?.isHidden = true
		formatTimer?.invalidate()
		guard usesPointer, selectedRange.length > 0, blocks == nil, menu == nil else { return }
		formatTimer = .scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in self?.showFormatBar() }
	}

	private func showFormatBar() {
		let range = editable(selectedRange)
		guard let host = superview, range.length > 0, isFirstResponder, drag == nil, menu == nil,
			  !string.substring(with: range).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FFFC}"))).isEmpty,
			  let selection = selectedTextRange else { return }
		let bar = formatBar ?? NoteFormatBar(turnInto: { [weak self] in self?.formatBar?.isHidden = true; self?.openTurnIntoMenu() }, toggle: { [weak self] in self?.toggle($0) })
		formatBar = bar
		bar.refresh { isOn($0, in: range) }
		let first = convert(firstRect(for: selection), to: host)
		guard first.minY.isFinite else { return }
		let visible = visibleArea
		var y = first.minY - bar.bounds.height - 8
		if y < visible.minY + 4 { y = min(convert(caretRect(for: selection.end), to: host).maxY + 8, visible.maxY - bar.bounds.height - 8) }
		bar.frame.origin = CGPoint(x: min(max(first.minX, 8), max(host.bounds.width - bar.bounds.width - 8, 8)), y: max(y, visible.minY + 4))
		host.addSubview(bar)
		bar.isHidden = false
	}

	// MARK: - Dragging

	struct Drag {
		enum Drop { case between(Int), merge(PhotoAttachment) }
		let range: NSRange
		let ghost: UIView
		let grab: CGSize
		var point: CGPoint
		var drop: Drop?
		var link: CADisplayLink?
	}

	@objc func dragFromGrip(_ recognizer: UIPanGestureRecognizer) {
		guard let host = superview else { return }
		let point = recognizer.location(in: host)
		switch recognizer.state {
		case .began:
			guard let location = gutterLocation else { return }
			beginDrag(blocks.flatMap { NSLocationInRange(location, $0) ? $0 : nil } ?? blockRange(at: location), at: point)
		case .changed: updateDrag(to: point)
		case .ended: endDrag(drops: true)
		default: endDrag(drops: false)
		}
	}

	/// Holding a photo lifts it. Letting go without moving opens its menu.
	@objc func liftObject(_ recognizer: UILongPressGestureRecognizer) {
		guard let host = superview, let view = recognizer.view as? NoteObjectView,
			  let entry = objectViews.values.first(where: { $0.view === view }), let location = location(of: entry.attachment) else { return }
		let point = recognizer.location(in: host)
		switch recognizer.state {
		case .began:
			UIImpactFeedbackGenerator(style: .medium).impactOccurred()
			liftStart = point
			beginDrag(paragraphRange(at: location), at: point)
		case .changed: updateDrag(to: point)
		case .ended:
			let moved = hypot(point.x - liftStart.x, point.y - liftStart.y) > 12
			endDrag(drops: moved)
			if !moved {
				leaveBlocks()
				let photos = view as? PhotoView
				photos?.pressed = photos?.photo(at: recognizer.location(in: view))
				openBlockMenu(at: location)
				photos?.pressed = nil
			}
		default: endDrag(drops: false)
		}
	}

	func beginDrag(_ range: NSRange, at point: CGPoint) {
		guard let host = superview, var frame = frame(of: range) else { return }
		closeMenu()
		formatBar?.isHidden = true
		highlight.isHidden = true
		frame = frame.intersection(bounds).insetBy(dx: -4, dy: -2)
		frame.size.height = min(frame.height, 260)
		let shot = resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero) ?? UIView()
		let ghost = UIView(frame: convert(frame, to: host))
		shot.frame = ghost.bounds
		shot.layer.cornerRadius = 10
		shot.clipsToBounds = true
		ghost.addSubview(shot)
		ghost.layer.shadowOpacity = 0.22
		ghost.layer.shadowRadius = 14
		ghost.layer.shadowOffset = CGSize(width: 0, height: 6)
		host.addSubview(ghost)
		selectBlocks(range)
		let link = CADisplayLink(target: self, selector: #selector(autoscroll))
		link.add(to: .main, forMode: .common)
		drag = Drag(range: range, ghost: ghost, grab: CGSize(width: point.x - ghost.center.x, height: point.y - ghost.center.y), point: point, drop: nil, link: link)
		UIView.animate(withDuration: 0.18) { ghost.alpha = 0.82; ghost.transform = CGAffineTransform(scaleX: 0.97, y: 0.97) }
		updateChrome()
	}

	func updateDrag(to point: CGPoint) {
		guard var current = drag, let host = superview else { return }
		current.point = point
		current.ghost.center = CGPoint(x: point.x - current.grab.width, y: point.y - current.grab.height)
		let before = current.drop
		current.drop = drop(at: host.convert(point, to: self), moving: current.range)
		dropLine.isHidden = true
		switch current.drop {
		case .between(let location):
			let isEnd = location >= string.length
			if let frame = paragraphFrame(at: isEnd ? string.length - 1 : location)?.block {
				var y = isEnd ? frame.maxY + 4 : frame.minY - 5
				if !isEnd, location > 0, let above = paragraphFrame(at: location - 1)?.block { y = (above.maxY + frame.minY) / 2 }
				dropLine.frame = convert(CGRect(x: frame.minX, y: y - 1.5, width: frame.width, height: 3), to: host)
				dropLine.layer.cornerRadius = 1.5
				dropLine.alpha = 1
				dropLine.isHidden = false
			}
		case .merge(let photos):
			if let view = objectViews[ObjectIdentifier(photos)]?.view {
				dropLine.frame = convert(view.frame, to: host).insetBy(dx: -3, dy: -3)
				dropLine.layer.cornerRadius = 14
				dropLine.alpha = 0.35
				dropLine.isHidden = false
			}
		case nil: break
		}
		switch (before, current.drop) {
		case (.between(let a)?, .between(let b)?) where a == b: break
		case (.merge?, .merge?), (nil, nil): break
		default: UISelectionFeedbackGenerator().selectionChanged()
		}
		drag = current
	}

	/// The gap between blocks nearest to a point, or the photos a photo would join.
	private func drop(at point: CGPoint, moving: NSRange) -> Drag.Drop? {
		guard let position = closestPosition(to: CGPoint(x: textContainerInset.left + 1, y: point.y)) else { return nil }
		let location = offset(from: beginningOfDocument, to: position)
		let range = paragraphRange(at: location)
		guard let frame = paragraphFrame(at: location)?.block else { return nil }
		if moving.length == 2, range.location != moving.location, let own = object(in: moving)?.attachment as? PhotoAttachment,
		   let photos = object(in: range)?.attachment as? PhotoAttachment, photos !== own, abs(point.y - frame.midY) < frame.height / 4 { return .merge(photos) }
		let gap = point.y < frame.midY ? range.location : NSMaxRange(range)
		return gap >= moving.location && gap <= NSMaxRange(moving) ? nil : .between(gap)
	}

	@objc private func autoscroll() {
		guard let drag else { return }
		let visible = visibleArea
		let near: CGFloat = 70
		var speed: CGFloat = 0
		if drag.point.y < visible.minY + near { speed = -(visible.minY + near - drag.point.y) / 7 }
		if drag.point.y > visible.maxY - near { speed = (drag.point.y - visible.maxY + near) / 7 }
		let limit = max(contentSize.height - bounds.height + adjustedContentInset.bottom, -adjustedContentInset.top)
		let y = min(max(contentOffset.y + min(max(speed, -14), 14), -adjustedContentInset.top), limit)
		guard speed != 0, y != contentOffset.y else { return }
		contentOffset.y = y
		updateDrag(to: drag.point)
	}

	func endDrag(drops: Bool) {
		guard let current = drag else { return }
		current.link?.invalidate()
		drag = nil
		dropLine.isHidden = true
		leaveBlocks()
		var landed = current.range
		if drops {
			switch current.drop {
			case .between(let location): landed = move(current.range, to: location)
			case .merge(let photos):
				if let own = object(in: current.range)?.attachment as? PhotoAttachment {
					objectWillChange(photos, key: nil)
					photos.items += own.items
					replace(current.range, with: NSAttributedString(), caret: NSRange(location: max(current.range.location - 1, 0), length: 0))
					let view = self.view(for: photos) as? PhotoView
					view?.reload()
					relayout(photos)
					view?.show(photos.items.count - 1, animated: true)
					landed = location(of: photos).map { paragraphRange(at: $0) } ?? landed
				}
			case nil: break
			}
		}
		layoutIfNeeded()
		if usesPointer || isFirstResponder { selectBlocks(landed) }
		let target = frame(of: landed).flatMap { frame in superview.map { convert(frame, to: $0) } }
		UIView.animate(withDuration: 0.22, delay: 0, options: .curveEaseOut) {
			if let target { current.ghost.center = CGPoint(x: target.midX, y: target.minY + current.ghost.bounds.height / 2) }
			current.ghost.alpha = 0
		} completion: { _ in current.ghost.removeFromSuperview() }
		updateChrome()
	}

	// MARK: - Keys

	var blockKeyCommands: [UIKeyCommand] {
		func command(_ input: String, _ flags: UIKeyModifierFlags, _ action: Selector) -> UIKeyCommand {
			let command = UIKeyCommand(input: input, modifierFlags: flags, action: action)
			command.wantsPriorityOverSystemBehavior = true
			return command
		}
		var commands = [
			command(UIKeyCommand.inputEscape, [], #selector(escape_)), command("d", .command, #selector(duplicate_)),
			command("/", .command, #selector(blockMenu_)), command("\r", .shift, #selector(breakLine_)),
			command(UIKeyCommand.inputUpArrow, [.command, .alternate], #selector(moveUp_)), command(UIKeyCommand.inputDownArrow, [.command, .alternate], #selector(moveDown_)),
			command(UIKeyCommand.inputUpArrow, [.command, .shift], #selector(moveUp_)), command(UIKeyCommand.inputDownArrow, [.command, .shift], #selector(moveDown_))
		]
		if menu != nil || blocks != nil {
			commands += [command(UIKeyCommand.inputUpArrow, [], #selector(up_)), command(UIKeyCommand.inputDownArrow, [], #selector(down_))]
		}
		return commands
	}

	@objc private func breakLine_() {
		// The same press can arrive as a key and as a command.
		let now = CACurrentMediaTime()
		guard now - lastBreak > 0.03 else { return }
		lastBreak = now
		breakLine()
	}

	/// ⇧Return and ⇧arrows: the text system can take these before it looks at commands.
	func handlesPress(_ key: UIKey) -> Bool {
		// ⌥⌘arrows move the lines, before the text system moves the caret to the start or the end.
		if key.modifierFlags.intersection([.shift, .command, .alternate, .control]) == [.command, .alternate], markedTextRange == nil, menu == nil {
			switch key.keyCode {
			case .keyboardUpArrow: moveUp_(); return true
			case .keyboardDownArrow: moveDown_(); return true
			default: break
			}
		}
		guard key.modifierFlags.intersection([.shift, .command, .alternate, .control]) == .shift, markedTextRange == nil else { return false }
		switch key.keyCode {
		case .keyboardReturnOrEnter, .keypadEnter:
			guard blocks == nil, menu == nil else { return false }
			breakLine_()
		case .keyboardUpArrow where blocks != nil && menu == nil: extendUp_()
		case .keyboardDownArrow where blocks != nil && menu == nil: extendDown_()
		default: return false
		}
		return true
	}

	@objc func escape_() {
		if menu != nil { closeMenu(); return }
		if blocks != nil { editBlock(); return }
		selectCurrentBlock()
	}

	@objc private func duplicate_() { duplicateBlocks() }
	@objc private func blockMenu_() { openBlockMenu(at: blocks?.location ?? selectedRange.location) }
	@objc private func moveUp_() { moveBlocks(by: -1) }
	@objc private func moveDown_() { moveBlocks(by: 1) }
	@objc func up_() { if let menu { menu.move(by: -1) } else { stepBlock(-1, extending: false) } }
	@objc func down_() { if let menu { menu.move(by: 1) } else { stepBlock(1, extending: false) } }
	func extendUp_() { stepBlock(-1, extending: true) }
	func extendDown_() { stepBlock(1, extending: true) }
}
