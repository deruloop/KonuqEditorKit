import UIKit

/// The system takes two taps up to 60 points apart for a double tap, and a line is half that
/// high: a click on one line and then on the next selected a word on the first, and the next
/// letter replaced it. A tap that comes soon after one somewhere else is taken over here, with
/// the ones that follow it on the spot: the caret, then the word, then the paragraph.
/// It never gets in the way of other gestures, nor waits for them.
final class NoteTaps: UIGestureRecognizer {
	enum Step {
		case tap(count: Int, at: CGPoint, isPointer: Bool), drag(from: CGPoint, to: CGPoint)
		/// A tap that is the system's to handle, before and after it did.
		case down, up(at: CGPoint, isPointer: Bool)
	}

	/// False where a tap means something else, such as a checkbox.
	var accepts: (CGPoint) -> Bool = { _ in true }
	var onStep: ((Step) -> Void)?

	private var last: (point: CGPoint, time: TimeInterval)?
	private var down: (point: CGPoint, inText: CGPoint, time: TimeInterval)?
	private var count = 0
	private var isDragging = false
	private static let interval: TimeInterval = 0.5

	/// On a Mac a click comes as the touch of a finger.
	private func isPointer(_ touch: UITouch) -> Bool { touch.type == .indirectPointer || ProcessInfo.processInfo.isiOSAppOnMac }

	override init(target: Any?, action: Selector?) {
		super.init(target: target, action: action)
		cancelsTouchesInView = false
		delaysTouchesBegan = false
		delaysTouchesEnded = false
	}

	override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
	override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

	override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
		guard let touch = touches.first, let view, (event.allTouches?.count ?? 1) == 1, touch.tapCount > 0 || isPointer(touch) else { forget(); return }
		// On the screen: the note may have scrolled in between.
		let point = touch.location(in: nil)
		let inText = touch.location(in: view)
		defer {
			last = (point, touch.timestamp)
			if count == 0, accepts(inText) {
				down = (point, inText, touch.timestamp)
				onStep?(.down)
			}
		}
		down = nil
		isDragging = false
		guard let last, touch.timestamp - last.time < Self.interval else { count = 0; return }
		let away = CGSize(width: abs(point.x - last.point.x), height: abs(point.y - last.point.y))
		let isApart = isPointer(touch) ? max(away.width, away.height) > 8 : away.height > 18 || away.width > 40
		guard isApart || count > 0 else { return }
		// What the system began with the tap before ends there.
		for recognizer in view.gestureRecognizers ?? [] where recognizer.isEnabled && ["UITextInteractionNameSingleTap", "UITextInteractionNameTapAndAHalf"].contains(recognizer.name) {
			recognizer.isEnabled = false
			recognizer.isEnabled = true
		}
		guard accepts(inText) else { count = 0; return }
		count = isApart ? 1 : count + 1
		down = (point, inText, touch.timestamp)
		// A click counts from the moment it goes down, as everywhere on a Mac.
		if isPointer(touch) { onStep?(.tap(count: count, at: inText, isPointer: true)) }
	}

	override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
		guard let touch = touches.first, let down else { return }
		let point = touch.location(in: nil)
		guard isDragging || hypot(point.x - down.point.x, point.y - down.point.y) > (isPointer(touch) ? 4 : 12) else { return }
		isDragging = true
		if isPointer(touch), count == 1 { onStep?(.drag(from: down.inText, to: touch.location(in: view))) }
	}

	override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
		if let touch = touches.first, let down, !isDragging, touch.timestamp - down.time < Self.interval {
			if count == 0 { onStep?(.up(at: down.inText, isPointer: isPointer(touch))) } else if !isPointer(touch) { onStep?(.tap(count: count, at: down.inText, isPointer: false)) }
		}
		if isDragging { forget() }
		// Done as soon as the finger lifts: the next tap is counted from what is remembered here.
		// Waiting for it held the note's own gestures back, so a scroll that came soon after
		// reached only this one and the note did not move.
		state = .failed
	}

	override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { forget(); state = .failed }

	private func forget() { count = 0; last = nil; down = nil; isDragging = false }

	override func reset() {
		super.reset()
		down = nil
		isDragging = false
	}
}

extension NoteTextView {
	func take(_ step: NoteTaps.Step) {
		switch step {
		case .down:
			caretBeforeTap = isFirstResponder && blocks == nil && menu == nil ? selectedRange : nil
			return
		case .up(let point, let isPointer):
			// Touched near the caret, the system thinks the caret is being dragged and puts it
			// back, also when the tap was on another word or on the line above or below.
			guard let before = caretBeforeTap, before.length == 0 else { return }
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
				guard let self, selectedRange == before, isFirstResponder, markedTextRange == nil, let caret = selectedTextRange.map({ self.caretRect(for: $0.start) }),
					  abs(point.y - caret.midY) > caret.height / 2 + 3 || abs(point.x - caret.midX) > (isPointer ? 5 : 14) else { return }
				take(.tap(count: 1, at: point, isPointer: isPointer))
			}
			return
		default: break
		}
		closeMenu()
		leaveBlocks()
		if !isFirstResponder { becomeFirstResponder() }
		switch step {
		case .tap(let count, let point, let isPointer):
			guard let position = closestPosition(to: point) else { return }
			let word = tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .layout(.right)) ?? tokenizer.rangeEnclosingPosition(position, with: .word, inDirection: .layout(.left))
			if count == 2, let word { selectedTextRange = word; return }
			if count > 2 {
				let range = paragraphRange(at: offset(from: beginningOfDocument, to: position))
				selectedRange = NSRange(location: range.location, length: range.length - 1)
				return
			}
			// A finger means the nearer end of the word, a pointer the very letter.
			var caret = position
			if !isPointer, let word {
				let middle = (caretRect(for: word.start).minX + caretRect(for: word.end).minX) / 2
				caret = point.x < middle ? word.start : word.end
			}
			selectedTextRange = textRange(from: caret, to: caret)
		case .drag(let from, let to):
			guard let start = closestPosition(to: from), let end = closestPosition(to: to) else { return }
			let isForward = compare(start, to: end) != .orderedDescending
			selectedTextRange = textRange(from: isForward ? start : end, to: isForward ? end : start)
		default: break
		}
	}
}
