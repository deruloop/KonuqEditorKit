import UIKit

/// The cells of a table, first row as header. Every row has the same number of cells.
struct NoteTable: Equatable {
	var rows: [[String]]

	var columns: Int { rows.first?.count ?? 0 }

	static func empty(rows: Int = 3, columns: Int = 3) -> NoteTable {
		NoteTable(rows: Array(repeating: Array(repeating: "", count: columns), count: rows))
	}

	init(rows: [[String]]) { self.rows = rows }

	/// Reads a table from the first lines given, nil when they are not one.
	init?(markdownLines lines: [String]) {
		// A backslash at the end joins two lines of text.
		guard lines.count > 1, lines[0].contains("|"), lines[0].reversed().prefix(while: { $0 == "\\" }).count % 2 == 0 else { return nil }
		let header = Self.cells(lines[0])
		guard Self.isRule(lines[1], columns: header.count) else { return nil }
		var rows = [header]
		for (index, line) in lines.enumerated().dropFirst(2) {
			guard line.hasPrefix("|") else { break }
			// The line under this one is the rule of a table of its own, right below.
			if index + 1 < lines.count, Self.isRule(lines[index + 1], columns: Self.cells(line).count) { break }
			var row = Array(Self.cells(line).prefix(header.count))
			row += Array(repeating: "", count: header.count - row.count)
			rows.append(row)
		}
		self.rows = rows
	}

	/// The line of dashes under the first row.
	private static func isRule(_ line: String, columns: Int) -> Bool {
		guard columns > 0, line.contains("|"), line.allSatisfy({ "-:| \t".contains($0) }) else { return false }
		let cells = cells(line)
		return cells.count == columns && cells.allSatisfy { $0.filter { $0 == "-" }.count > 1 && !$0.contains(" ") }
	}

	private static func cells(_ line: String) -> [String] {
		var out: [String] = []
		var cell = ""
		var escaping = false
		for ch in line.trimmingCharacters(in: .whitespaces) {
			if escaping { cell += ch == "|" || ch == "-" ? String(ch) : "\\\(ch)"; escaping = false; continue }
			if ch == "\\" { escaping = true; continue }
			if ch == "|" { out.append(cell); cell = "" } else { cell.append(ch) }
		}
		if escaping { cell.append("\\") }
		if !cell.isEmpty { out.append(cell) }
		if line.trimmingCharacters(in: .whitespaces).hasPrefix("|"), !out.isEmpty { out.removeFirst() }
		return out.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "<br>", with: "\n") }
	}

	// MARK: Whole rows and columns

	enum Line: Equatable {
		case row(Int), column(Int)

		var index: Int { switch self { case .row(let i), .column(let i): i } }
		var isRow: Bool { if case .row = self { true } else { false } }
		func at(_ index: Int) -> Line { isRow ? .row(index) : .column(index) }
	}

	/// How many lines run the same way as this one.
	func count(like line: Line) -> Int { line.isRow ? rows.count : columns }

	/// Columns are changed as the rows of the table turned on its side.
	private mutating func change(_ line: Line, _ body: (inout [[String]]) -> Void) {
		func turned(_ rows: [[String]]) -> [[String]] { (rows.first ?? []).indices.map { c in rows.map { $0[c] } } }
		if line.isRow { body(&rows); return }
		var turnedRows = turned(rows)
		body(&turnedRows)
		rows = turned(turnedRows)
	}

	/// An empty line that takes this place.
	mutating func insert(_ line: Line) { change(line) { $0.insert(Array(repeating: "", count: $0[0].count), at: line.index) } }
	mutating func duplicate(_ line: Line) { change(line) { $0.insert($0[line.index], at: line.index + 1) } }
	mutating func clear(_ line: Line) { change(line) { $0[line.index] = Array(repeating: "", count: $0[0].count) } }
	mutating func move(_ line: Line, to index: Int) { change(line) { $0.insert($0.remove(at: line.index), at: index) } }

	/// The last line stays: a table without rows or columns is not one.
	mutating func remove(_ line: Line) {
		guard count(like: line) > 1 else { return }
		change(line) { $0.remove(at: line.index) }
	}

	var markdown: String {
		func line(_ cells: [String]) -> String {
			"| " + cells.map { $0.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: "<br>") }.joined(separator: " | ") + " |"
		}
		var lines = rows.map(line)
		// A row of dashes is not a rule.
		for i in lines.indices where i > 0 && Self.isRule(lines[i], columns: columns) {
			if let dash = lines[i].firstIndex(of: "-") { lines[i].insert("\\", at: dash) }
		}
		lines.insert("|" + String(repeating: " --- |", count: columns), at: 1)
		return lines.joined(separator: "\n")
	}
}

final class TableAttachment: NoteObjectAttachment {
	var table: NoteTable { didSet { known = nil } }
	/// The sizes last worked out: a table is laid out far more often than it changes.
	private var known: (metrics: TableMetrics, width: CGFloat, font: UIFont)?

	init(table: NoteTable) {
		self.table = table
		super.init()
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func makeView() -> NoteObjectView { TableView(self) }

	override var snapshot: Any {
		get { table }
		set { if let table = newValue as? NoteTable { self.table = table } }
	}

	override func size(forWidth width: CGFloat) -> CGSize {
		CGSize(width: width, height: metrics(width: width).height)
	}

	func metrics(width: CGFloat) -> TableMetrics {
		let font = TableMetrics.font(header: false)
		if let known, known.width == width, known.font === font { return known.metrics }
		let metrics = TableMetrics(table, width: width)
		known = (metrics, width, font)
		return metrics
	}
}

/// Column widths and row heights, worked out from the text alone so a table off screen
/// takes its real height without having a view.
struct TableMetrics {
	static let inset = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
	/// Room right of and below the grid for the buttons that add a column or a row.
	static let edge: CGFloat = 26
	static let minimumColumn: CGFloat = 104

	let columnWidth: CGFloat
	let rowHeights: [CGFloat]

	var gridHeight: CGFloat { rowHeights.reduce(0, +) }
	var height: CGFloat { gridHeight + Self.edge }

	init(_ table: NoteTable, width: CGFloat) {
		let column = max(Self.minimumColumn, ((width - Self.edge) / CGFloat(max(table.columns, 1))).rounded(.down))
		columnWidth = column
		rowHeights = table.rows.enumerated().map { index, row in
			let font = Self.font(header: index == 0)
			let line = font.lineHeight
			let tallest = row.map { text -> CGFloat in
				guard !text.isEmpty else { return line }
				// A trailing line break has a line of its own in the cell.
				let measured = text.hasSuffix("\n") ? text + " " : text
				return (measured as NSString).boundingRect(
					with: CGSize(width: column - Self.inset.left - Self.inset.right, height: .greatestFiniteMagnitude),
					options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil
				).height
			}.max() ?? line
			return (max(tallest, line) + Self.inset.top + Self.inset.bottom).rounded(.up)
		}
	}

	private struct FontKey: Hashable { let header: Bool; let category: UIContentSizeCategory }
	private static var fonts: [FontKey: UIFont] = [:]

	static func font(header: Bool) -> UIFont {
		let key = FontKey(header: header, category: UIApplication.shared.preferredContentSizeCategory)
		if let known = fonts[key] { return known }
		let font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .appDMSans(size: 16, weight: header ? .semibold : .regular))
		fonts[key] = font
		return font
	}
}

final class TableView: NoteObjectView, UITextViewDelegate {
	let attachment: TableAttachment
	private let scroll = UIScrollView()
	private let grid = TableGridView()
	private var cells: [[TableCellView]] = []
	private let addRow = UIButton(type: .system)
	private let addColumn = UIButton(type: .system)
	private let handles = TableHandles()

	init(_ attachment: TableAttachment) {
		self.attachment = attachment
		super.init(frame: .zero)
		accessibilityIdentifier = "note.table"
		scroll.showsHorizontalScrollIndicator = false
		scroll.alwaysBounceHorizontal = false
		addSubview(scroll)
		scroll.addSubview(grid)
		for (button, label, id) in [(addRow, "Add row", "note.table.addRow"), (addColumn, "Add column", "note.table.addColumn")] {
			button.setImage(UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)), for: .normal)
			button.tintColor = KonuqEditor.theme.secondaryText
			button.backgroundColor = KonuqEditor.theme.secondaryText.withAlphaComponent(0.12)
			button.layer.cornerRadius = 6
			button.accessibilityLabel = L.t(label)
			button.accessibilityIdentifier = id
			addSubview(button)
		}
		addRow.addAction(UIAction { [weak self] _ in self?.insertRow(at: nil) }, for: .touchUpInside)
		addColumn.addAction(UIAction { [weak self] _ in self?.insertColumn(at: nil) }, for: .touchUpInside)
		handles.attach(to: self, scroll: scroll, grid: grid)
		show(focus: nil)
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	/// Shows the table as it now is. The keyboard goes from cell to cell without leaving.
	private func show(focus: (row: Int, column: Int)?) {
		let table = attachment.table
		if cells.count == table.rows.count, cells.first?.count == table.columns {
			for cell in cells.flatMap({ $0 }) where cell.text != table.rows[cell.row][cell.column] { cell.text = table.rows[cell.row][cell.column] }
			setNeedsLayout()
			if let focus { self.focus(row: focus.row, column: focus.column) }
			return
		}
		let old = cells.flatMap { $0 }
		cells = table.rows.enumerated().map { r, row in
			row.enumerated().map { c, text in
				let cell = TableCellView(row: r, column: c)
				cell.text = text
				cell.font = TableMetrics.font(header: r == 0)
				cell.textColor = KonuqEditor.theme.primaryText
				cell.tintColor = KonuqEditor.theme.accent
				cell.delegate = self
				cell.inputAccessoryView = accessory
				cell.history = { [weak self] in self?.history }
				cell.move = { [weak self] in self?.move(from: cell, $0) }
				cell.hasMenu = { [weak self] in self?.openedMenu != nil }
				grid.addSubview(cell)
				return cell
			}
		}
		setNeedsLayout()
		if let focus, bounds.width > 0 {
			layoutIfNeeded()
			self.focus(row: max(focus.row, 0), column: focus.column)
		}
		old.forEach { $0.removeFromSuperview() }
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		let metrics = attachment.metrics(width: bounds.width)
		let gridSize = CGSize(width: metrics.columnWidth * CGFloat(attachment.table.columns), height: metrics.gridHeight)
		scroll.frame = CGRect(x: 0, y: 0, width: min(gridSize.width, bounds.width - TableMetrics.edge), height: gridSize.height)
		scroll.contentSize = gridSize
		grid.frame = CGRect(origin: .zero, size: gridSize)
		grid.metrics = metrics
		grid.columns = attachment.table.columns
		var y: CGFloat = 0
		for (r, row) in cells.enumerated() {
			for (c, cell) in row.enumerated() {
				cell.frame = CGRect(x: CGFloat(c) * metrics.columnWidth, y: y, width: metrics.columnWidth, height: metrics.rowHeights[r])
			}
			y += metrics.rowHeights[r]
		}
		addRow.frame = CGRect(x: 0, y: gridSize.height + 6, width: scroll.frame.width, height: 16)
		addColumn.frame = CGRect(x: scroll.frame.maxX + 6, y: 0, width: 16, height: gridSize.height)
		handles.update()
	}

	// MARK: Editing

	private var focusedCell: TableCellView? { cells.lazy.flatMap { $0 }.first(where: \.isFirstResponder) }
	override var focusedField: UITextView? { focusedCell }
	override var accessory: UIView? { didSet { cells.forEach { $0.forEach { $0.inputAccessoryView = accessory } } } }

	override func reload() { show(focus: focusedCell.map { ($0.row, $0.column) }) }

	var focusedPlace: (row: Int, column: Int)? { focusedCell.map { ($0.row, $0.column) } }

	func focus(row: Int, column: Int) {
		let r = min(max(row < 0 ? cells.count - 1 : row, 0), cells.count - 1)
		let c = min(max(column, 0), attachment.table.columns - 1)
		cells[r][c].becomeFirstResponder()
	}

	func textViewDidChange(_ textView: UITextView) {
		guard let cell = textView as? TableCellView else { return }
		guard attachment.table.rows[cell.row][cell.column] != cell.text else { return }
		onWillEdit?("cell \(cell.row) \(cell.column)")
		let before = attachment.metrics(width: bounds.width).height
		attachment.table.rows[cell.row][cell.column] = cell.text
		if attachment.metrics(width: bounds.width).height != before { onSizeChange?() }
		setNeedsLayout()
		onEdit?()
	}

	func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
		guard let cell = textView as? TableCellView else { return true }
		if let openedMenu {
			if text == "\n" { openedMenu.pickHighlighted(); return false }
			onCloseMenu?()
		}
		if text == "\t" { move(from: cell, .next); return false }
		// Return goes down a row, as in a spreadsheet; shift-return breaks the line.
		if text == "\n", !cell.isBreakingLine { move(from: cell, .down); return false }
		return true
	}

	func textViewDidBeginEditing(_ textView: UITextView) {
		scroll.scrollRectToVisible(textView.frame, animated: true)
		handles.update()
	}

	func textViewDidEndEditing(_ textView: UITextView) {
		// The next cell takes the keyboard first.
		DispatchQueue.main.async { [weak self] in self?.handles.update() }
	}

	func scrollViewDidScroll(_ scrollView: UIScrollView) {
		if scrollView === scroll { handles.update() }
	}

	private func move(from cell: TableCellView, _ step: TableCellView.Step) {
		if let openedMenu {
			switch step {
			case .up: openedMenu.move(by: -1); return
			case .down: openedMenu.move(by: 1); return
			case .out: onCloseMenu?(); return
			case .next, .previous: onCloseMenu?()
			}
		}
		let columns = attachment.table.columns
		switch step {
		case .next:
			if cell.column + 1 < columns { focus(row: cell.row, column: cell.column + 1) }
			else {
				if cell.row + 1 == cells.count { insertRow(at: nil) }
				focus(row: cell.row + 1, column: 0)
			}
		case .previous:
			if cell.column > 0 { focus(row: cell.row, column: cell.column - 1) }
			else if cell.row > 0 { focus(row: cell.row - 1, column: columns - 1) }
			else { onLeave?(-1) }
		case .down: cell.row + 1 < cells.count ? focus(row: cell.row + 1, column: cell.column) : onLeave?(1)
		case .out: onSelect?()
		case .up: cell.row > 0 ? focus(row: cell.row - 1, column: cell.column) : onLeave?(-1)
		}
	}

	// MARK: Rows and columns

	/// One step of undo. The caret goes to `focus` when it was in the table.
	func change(focus: (row: Int, column: Int)?, _ body: (inout NoteTable) -> Void) {
		let focus = focusedCell == nil ? nil : focus
		onWillEdit?(nil)
		body(&attachment.table)
		show(focus: focus)
		onSizeChange?()
		onEdit?()
	}

	private func insertRow(at index: Int?) {
		let row = index ?? cells.count
		change(focus: (row, 0)) { $0.insert(.row(row)) }
	}

	private func insertColumn(at index: Int?) {
		let column = index ?? attachment.table.columns
		change(focus: (0, column)) { $0.insert(.column(column)) }
	}

	// MARK: Handles

	override var menuAnchor: CGRect { handles.anchor }
	override func menuDidClose() { handles.menuDidClose() }

	/// The handles stand on the border, half of each outside the table.
	override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
		bounds.contains(point) || handles.handle(at: point) != nil
	}

	override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
		guard !isHidden, isUserInteractionEnabled else { return nil }
		return handles.handle(at: point) ?? super.hitTest(point, with: event)
	}
}

final class TableCellView: UITextView {
	enum Step { case next, previous, up, down, out }

	let row: Int
	let column: Int
	var move: ((Step) -> Void)?
	var hasMenu: (() -> Bool)?
	var history: (() -> UndoManager?)?
	override var undoManager: UndoManager? { history?() ?? super.undoManager }
	private(set) var isBreakingLine = false

	init(row: Int, column: Int) {
		self.row = row
		self.column = column
		super.init(frame: .zero, textContainer: nil)
		isScrollEnabled = false
		backgroundColor = .clear
		textContainerInset = TableMetrics.inset
		textContainer.lineFragmentPadding = 0
		accessibilityIdentifier = "note.table.cell.\(row).\(column)"
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override var keyCommands: [UIKeyCommand]? {
		func command(_ input: String, _ flags: UIKeyModifierFlags, _ action: Selector) -> UIKeyCommand {
			let command = UIKeyCommand(input: input, modifierFlags: flags, action: action)
			command.wantsPriorityOverSystemBehavior = true
			return command
		}
		var commands = [command("\t", [], #selector(next_)), command("\t", .shift, #selector(previous_)), command("\r", .shift, #selector(breakLine)), command(UIKeyCommand.inputEscape, [], #selector(out_))]
		if hasMenu?() == true {
			commands += [command(UIKeyCommand.inputUpArrow, [], #selector(up_)), command(UIKeyCommand.inputDownArrow, [], #selector(down_))]
		} else if let caret = selectedTextRange?.start, markedTextRange == nil {
			let line = caretRect(for: caret)
			if line.minY < textContainerInset.top + line.height / 2 { commands.append(command(UIKeyCommand.inputUpArrow, [], #selector(up_))) }
			if line.maxY > caretRect(for: endOfDocument).maxY - line.height / 2 { commands.append(command(UIKeyCommand.inputDownArrow, [], #selector(down_))) }
		}
		return commands
	}

	@objc private func next_() { move?(.next) }
	@objc private func previous_() { move?(.previous) }
	@objc private func up_() { move?(.up) }
	@objc private func down_() { move?(.down) }
	@objc private func out_() { move?(.out) }
	@objc func breakLine() { isBreakingLine = true; insertText("\n"); isBreakingLine = false }
}

/// The lines and the header's background.
final class TableGridView: UIView {
	var metrics: TableMetrics? { didSet { setNeedsDisplay() } }
	var columns = 0 { didSet { setNeedsDisplay() } }

	override init(frame: CGRect) {
		super.init(frame: frame)
		backgroundColor = .clear
		contentMode = .redraw
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func draw(_ rect: CGRect) {
		guard let metrics else { return }
		let outline = UIBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 10)
		outline.addClip()
		let color = KonuqEditor.theme.secondaryText
		color.withAlphaComponent(0.1).setFill()
		UIRectFill(CGRect(x: 0, y: 0, width: bounds.width, height: metrics.rowHeights.first ?? 0))
		color.withAlphaComponent(0.3).setStroke()
		let lines = UIBezierPath()
		var y: CGFloat = 0
		for height in metrics.rowHeights.dropLast() {
			y += height
			lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: bounds.width, y: y))
		}
		for column in 1..<max(columns, 2) where column < columns {
			let x = CGFloat(column) * metrics.columnWidth
			lines.move(to: CGPoint(x: x, y: 0)); lines.addLine(to: CGPoint(x: x, y: bounds.height))
		}
		lines.stroke()
		outline.stroke()
	}
}
