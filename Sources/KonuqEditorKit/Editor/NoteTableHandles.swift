import UIKit

/// The two handles of a table, on the edges of the row and the column in use: the cell
/// under the pointer, or the one being written. A tap opens what can be done to the line,
/// a drag moves it.
final class TableHandles: NSObject {
	typealias Line = NoteTable.Line

	private weak var table: TableView?
	private weak var scroll: UIScrollView?
	private weak var grid: TableGridView?
	private let row = TableHandle(isRow: true)
	private let column = TableHandle(isRow: false)
	/// Over the line whose menu is open or that is being dragged.
	private let mark = UIView()
	private let dropLine = UIView()
	private var hovered: (row: Int, column: Int)?
	private var opened: Line?
	private var drag: Drag?

	private struct Drag {
		let line: Line
		let ghost: UIView
		/// From the finger to the middle of the line.
		let grab: CGSize
		/// In the window, which stays still while the table scrolls.
		var point: CGPoint
		var gap: Int?
		var link: CADisplayLink?
	}

	func attach(to table: TableView, scroll: UIScrollView, grid: TableGridView) {
		self.table = table
		self.scroll = scroll
		self.grid = grid
		scroll.delegate = table
		mark.backgroundColor = KonuqEditor.theme.accent.withAlphaComponent(0.14)
		mark.layer.borderColor = KonuqEditor.theme.accent.cgColor
		mark.layer.borderWidth = 1.5
		mark.layer.cornerRadius = 4
		dropLine.backgroundColor = KonuqEditor.theme.accent
		dropLine.layer.cornerRadius = 1.5
		for view in [mark, dropLine] {
			view.isUserInteractionEnabled = false
			view.isHidden = true
			view.layer.zPosition = 1
			grid.addSubview(view)
		}
		for handle in [row, column] {
			handle.isHidden = true
			handle.addAction(UIAction { [weak self, weak handle] _ in handle.map { self?.openMenu($0.line) } }, for: .touchUpInside)
			let pan = HandlePan(target: self, action: #selector(dragLine))
			pan.maximumNumberOfTouches = 1
			handle.addGestureRecognizer(pan)
			table.addSubview(handle)
		}
		table.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hover)))
	}

	// MARK: Where they are

	/// In the grid's coordinates.
	private func rect(of line: Line) -> CGRect? {
		guard let metrics = grid?.metrics, let table, line.index < table.attachment.table.count(like: line) else { return nil }
		let width = metrics.columnWidth
		if !line.isRow { return CGRect(x: CGFloat(line.index) * width, y: 0, width: width, height: metrics.gridHeight) }
		guard line.index < metrics.rowHeights.count else { return nil }
		return CGRect(x: 0, y: metrics.rowHeights.prefix(line.index).reduce(0, +), width: width * CGFloat(table.attachment.table.columns), height: metrics.rowHeights[line.index])
	}

	func update() {
		guard let table, let scroll, let grid else { return }
		UIView.performWithoutAnimation {
			let active = drag?.line ?? opened
			let place = hovered ?? table.focusedPlace
			for handle in [row, column] {
				let index = active.map { $0.isRow == handle.isRow ? $0.index : nil } ?? place.map { handle.isRow ? $0.row : $0.column }
				guard let index, let rect = rect(of: handle.isRow ? .row(index) : .column(index)) else { handle.isHidden = true; continue }
				handle.line = handle.isRow ? .row(index) : .column(index)
				handle.isLit = active != nil
				let shown = table.convert(rect, from: grid)
				let center = handle.isRow ? CGPoint(x: 0, y: shown.midY) : CGPoint(x: shown.midX, y: 0)
				handle.frame = CGRect(x: center.x - handle.size.width / 2, y: center.y - handle.size.height / 2, width: handle.size.width, height: handle.size.height)
				// A column scrolled out of sight takes its handle along.
				handle.isHidden = !handle.isRow && !(scroll.frame.minX...scroll.frame.maxX).contains(center.x)
				table.bringSubviewToFront(handle)
			}
			mark.isHidden = true
			if let active, let rect = rect(of: active) {
				mark.frame = rect.insetBy(dx: 0.5, dy: 0.5)
				mark.isHidden = false
			}
		}
	}

	/// A finger is wider than a handle. The first row's has the block's own grip beside it.
	func handle(at point: CGPoint) -> UIView? {
		for handle in [row, column] where !handle.isHidden {
			let area = handle.isRow
				? CGRect(x: handle.line.index == 0 ? -9 : -24, y: handle.frame.midY - 20, width: handle.line.index == 0 ? 18 : 33, height: 40)
				: CGRect(x: handle.frame.midX - 24, y: -18, width: 48, height: 26)
			if area.contains(point) { return handle }
		}
		return nil
	}

	@objc private func hover(_ recognizer: UIHoverGestureRecognizer) {
		guard let table, let scroll, let grid, let metrics = grid.metrics, drag == nil, opened == nil else { return }
		hovered = nil
		if recognizer.state == .began || recognizer.state == .changed {
			let point = recognizer.location(in: table)
			if point.x < scroll.frame.maxX, point.y < scroll.frame.maxY {
				let inner = grid.convert(point, from: table)
				var bottom: CGFloat = 0
				let r = metrics.rowHeights.firstIndex { bottom += $0; return inner.y < bottom } ?? metrics.rowHeights.count - 1
				hovered = (r, min(max(Int(inner.x / metrics.columnWidth), 0), table.attachment.table.columns - 1))
			}
		}
		update()
	}

	// MARK: Menu

	var anchor: CGRect { (opened?.isRow == false ? column : row).frame }

	func openMenu(_ line: Line) {
		guard let table else { return }
		// The keys of the menu come through a cell of the line.
		let place = table.focusedPlace
		if (line.isRow ? place?.row : place?.column) != line.index {
			table.focus(row: line.isRow ? line.index : place?.row ?? 0, column: line.isRow ? place?.column ?? 0 : line.index)
		}
		opened = line
		table.onMenu?(commands(for: line))
		opened = table.openedMenu == nil ? nil : line
		update()
	}

	func menuDidClose() {
		opened = nil
		hovered = nil
		update()
	}

	func commands(for line: Line) -> [NoteCommand] {
		guard let table else { return [] }
		let i = line.index, last = table.attachment.table.count(like: line) - 1, name = line.isRow ? "row" : "column"
		func command(_ title: String, _ image: String, words: String = "", destructive: Bool = false, focus: Int, _ body: @escaping (inout NoteTable) -> Void) -> NoteCommand {
			NoteCommand(title: title, image: image, words: words, isDestructive: destructive) { [weak table] _ in
				guard let table else { return }
				let place = table.focusedPlace ?? (0, 0)
				table.change(focus: line.isRow ? (focus, place.column) : (place.row, focus), body)
			}
		}
		var commands = [
			command("Insert \(line.isRow ? "above" : "left")", line.isRow ? "arrow.up.to.line" : "arrow.left.to.line", words: "add \(name)", focus: i) { $0.insert(line) },
			command("Insert \(line.isRow ? "below" : "right")", line.isRow ? "arrow.down.to.line" : "arrow.right.to.line", words: "add \(name)", focus: i + 1) { $0.insert(line.at(i + 1)) }
		]
		// Above the fold of a short menu: moving is also a drag away.
		if last > 0 { commands.append(command("Delete \(name)", "trash", words: "remove", destructive: true, focus: i) { $0.remove(line) }) }
		commands.append(command("Duplicate", "plus.square.on.square", words: "copy", focus: i + 1) { $0.duplicate(line) })
		if i > 0 { commands.append(command("Move \(line.isRow ? "up" : "line left")", line.isRow ? "arrow.up" : "arrow.left", focus: i - 1) { $0.move(line, to: i - 1) }) }
		if i < last { commands.append(command("Move \(line.isRow ? "down" : "line right")", line.isRow ? "arrow.down" : "arrow.right", focus: i + 1) { $0.move(line, to: i + 1) }) }
		commands.append(command("Clear contents", "xmark.circle", words: "empty", focus: i) { $0.clear(line) })
		return commands
	}

	// MARK: Dragging

	@objc private func dragLine(_ recognizer: UIPanGestureRecognizer) {
		let point = recognizer.location(in: nil)
		switch recognizer.state {
		case .began: if let handle = recognizer.view as? TableHandle { begin(handle.line, at: point) }
		case .changed: follow(point)
		case .ended: end(drops: true)
		default: end(drops: false)
		}
	}

	private func begin(_ line: Line, at point: CGPoint) {
		guard let table, let grid, let scroll, let rect = rect(of: line) else { return }
		table.onCloseMenu?()
		let shown = table.convert(rect, from: grid).intersection(scroll.frame)
		guard !shown.isEmpty else { return }
		let ghost = UIView(frame: shown)
		if let shot = table.resizableSnapshotView(from: shown, afterScreenUpdates: false, withCapInsets: .zero) {
			shot.frame = ghost.bounds
			ghost.addSubview(shot)
		}
		ghost.backgroundColor = KonuqEditor.theme.background
		ghost.alpha = 0.85
		ghost.layer.shadowOpacity = 0.22
		ghost.layer.shadowRadius = 10
		ghost.layer.shadowOffset = CGSize(width: 0, height: 4)
		ghost.isUserInteractionEnabled = false
		table.addSubview(ghost)
		let finger = table.convert(point, from: nil)
		let link = CADisplayLink(target: self, selector: #selector(autoscroll))
		link.add(to: .main, forMode: .common)
		drag = Drag(line: line, ghost: ghost, grab: CGSize(width: ghost.center.x - finger.x, height: ghost.center.y - finger.y), point: point, gap: nil, link: link)
		UISelectionFeedbackGenerator().selectionChanged()
		update()
	}

	/// The gap between lines nearest to a point in the grid, nil where the line already is.
	func gap(for line: Line, at point: CGPoint) -> Int? {
		guard let table else { return nil }
		let value = line.isRow ? point.y : point.x
		var edges: [CGFloat] = [0]
		for i in 0..<table.attachment.table.count(like: line) { if let rect = rect(of: line.at(i)) { edges.append(line.isRow ? rect.maxY : rect.maxX) } }
		let nearest = edges.indices.min { abs(edges[$0] - value) < abs(edges[$1] - value) } ?? 0
		return nearest == line.index || nearest == line.index + 1 ? nil : nearest
	}

	private func follow(_ point: CGPoint) {
		guard var current = drag, let table, let grid else { return }
		current.point = point
		let finger = table.convert(point, from: nil)
		if current.line.isRow { current.ghost.center.y = finger.y + current.grab.height } else { current.ghost.center.x = finger.x + current.grab.width }
		let gap = gap(for: current.line, at: grid.convert(point, from: nil))
		if gap != current.gap { UISelectionFeedbackGenerator().selectionChanged() }
		current.gap = gap
		dropLine.isHidden = gap == nil
		if let gap, let edge = gap == 0 ? CGFloat(0) : rect(of: current.line.at(gap - 1)).map({ current.line.isRow ? $0.maxY : $0.maxX }) {
			let size = grid.bounds.size
			dropLine.frame = current.line.isRow
				? CGRect(x: 0, y: min(max(edge - 1.5, 0), size.height - 3), width: size.width, height: 3)
				: CGRect(x: min(max(edge - 1.5, 0), size.width - 3), y: 0, width: 3, height: size.height)
		}
		drag = current
	}

	/// Near an edge the table scrolls sideways for a column, the note up or down for a row,
	/// as long as there is more of the table that way.
	@objc private func autoscroll() {
		guard let drag, let table else { return }
		func step(_ value: CGFloat, from low: CGFloat, to high: CGFloat) -> CGFloat {
			let near: CGFloat = 44
			if value < low + near { return max((value - low - near) / 6, -10) }
			if value > high - near { return min((value - high + near) / 6, 10) }
			return 0
		}
		if drag.line.isRow {
			guard let note = table.superview as? UIScrollView else { return }
			let visible = note.bounds.inset(by: note.adjustedContentInset)
			let by = step(note.convert(drag.point, from: nil).y, from: visible.minY, to: visible.maxY)
			guard by < 0 ? table.frame.minY - 20 < visible.minY : by > 0 && table.frame.maxY > visible.maxY else { return }
			note.contentOffset.y += by
		} else {
			guard let scroll else { return }
			let by = step(table.convert(drag.point, from: nil).x, from: scroll.frame.minX, to: scroll.frame.maxX)
			let x = min(max(scroll.contentOffset.x + by, 0), max(scroll.contentSize.width - scroll.bounds.width, 0))
			guard x != scroll.contentOffset.x else { return }
			scroll.contentOffset.x = x
		}
		follow(drag.point)
	}

	private func end(drops: Bool) {
		guard let current = drag, let table else { return }
		current.link?.invalidate()
		drag = nil
		hovered = nil
		dropLine.isHidden = true
		if drops, let gap = current.gap {
			let to = gap > current.line.index ? gap - 1 : gap
			let place = table.focusedPlace ?? (0, 0)
			table.change(focus: current.line.isRow ? (to, place.column) : (place.row, to)) { $0.move(current.line, to: to) }
		}
		update()
		UIView.animate(withDuration: 0.16) { current.ghost.alpha = 0 } completion: { _ in current.ghost.removeFromSuperview() }
	}
}

/// A small pill with three dots, lying along the edge it stands on.
final class TableHandle: UIButton {
	let isRow: Bool
	let size: CGSize
	var line: NoteTable.Line
	var isLit = false { didSet { refresh() } }

	init(isRow: Bool) {
		self.isRow = isRow
		size = isRow ? CGSize(width: 11, height: 26) : CGSize(width: 26, height: 11)
		line = isRow ? .row(0) : .column(0)
		super.init(frame: CGRect(origin: .zero, size: size))
		setImage(UIGraphicsImageRenderer(size: isRow ? CGSize(width: 3, height: 13) : CGSize(width: 13, height: 3)).image { _ in
			for i in 0..<3 { UIBezierPath(ovalIn: CGRect(x: isRow ? 0 : CGFloat(i) * 5, y: isRow ? CGFloat(i) * 5 : 0, width: 3, height: 3)).fill() }
		}.withRenderingMode(.alwaysTemplate), for: .normal)
		layer.cornerRadius = 5.5
		layer.borderWidth = 1
		isPointerInteractionEnabled = true
		accessibilityLabel = L.t(isRow ? "Row" : "Column")
		accessibilityIdentifier = isRow ? "note.table.rowHandle" : "note.table.columnHandle"
		refresh()
		registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (handle: TableHandle, _) in handle.refresh() }
	}

	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	private func refresh() {
		let theme = KonuqEditor.theme
		backgroundColor = isLit ? theme.accent : theme.background
		tintColor = isLit ? theme.background : theme.secondaryText
		layer.borderColor = (isLit ? theme.accent : theme.secondaryText.withAlphaComponent(0.35)).resolvedColor(with: traitCollection).cgColor
	}
}

/// The note and the table scroll only if the handle is not what is being dragged.
private final class HandlePan: UIPanGestureRecognizer {
	override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { other is UIPanGestureRecognizer }
	override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}
