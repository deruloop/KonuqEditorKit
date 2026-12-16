import UIKit

/// The tags offered while a `#tag` is typed: in the bar over the keyboard, or in a list
/// under the caret where there is a pointer.
extension NoteTextView {
	private static let body = try! NSRegularExpression(pattern: "[\\p{L}\\p{N}_\\-\\p{So}\\p{Sk}\\p{Mn}\\p{Mc}\\p{Cf}]+")

	/// The tag the caret is in: from its # to the end of the word.
	private var tagAtCaret: (range: NSRange, query: String)? {
		let caret = selectedRange
		guard caret.length == 0, markedTextRange == nil, blocks == nil, isFirstResponder, textStorage.length > 0 else { return nil }
		let range = paragraphRange(at: caret.location)
		guard paragraph(at: caret.location).kind != .code, caret.location > range.location else { return nil }
		let before = string.substring(with: NSRange(location: range.location, length: caret.location - range.location)) as NSString
		let mark = before.range(of: "#", options: .backwards).location
		guard mark != NSNotFound, textStorage.attribute(.noteLink, at: range.location + mark, effectiveRange: nil) == nil else { return nil }
		// Not glued to the word before it, and nothing but a tag's characters since.
		if mark > 0, before.substring(with: before.rangeOfComposedCharacterSequence(at: mark - 1)).contains(where: { $0.isLetter || $0.isNumber || $0 == "_" }) { return nil }
		let query = before.substring(from: mark + 1), length = (query as NSString).length
		guard length == 0 || Self.body.firstMatch(in: query, options: .anchored, range: NSRange(location: 0, length: length))?.range.length == length else { return nil }
		let start = range.location + mark
		let rest = NSRange(location: caret.location, length: NSMaxRange(range) - caret.location)
		let after = Self.body.firstMatch(in: string as String, options: .anchored, range: rest)?.range.length ?? 0
		return (NSRange(location: start, length: caret.location + after - start), query)
	}

	func updateTags() {
		let current = tagAtCaret
		if closedTag != nil, closedTag != current?.range.location { closedTag = nil }
		var found: [String] = []
		if let current, closedTag == nil, menu == nil {
			found = TagSuggester.suggestions(for: current.query, in: knownTags + TagSuggester.tags(in: string as String, skipping: NSRange(location: current.range.location, length: 0)), limit: usesPointer ? 8 : 20)
		}
		if found != tagSuggestions { tagHighlight = 0 }
		tagSuggestions = found
		showTags()
		// A tag starts with what is typed, not with a capital.
		let capitals: UITextAutocapitalizationType = current == nil ? .sentences : .none
		guard capitals != autocapitalizationType else { return }
		autocapitalizationType = capitals
		// After this edit, or the keyboard keeps the capital it had already chosen.
		DispatchQueue.main.async { [self] in
			guard isFirstResponder else { return }
			reloadInputViews()
			inputDelegate?.selectionWillChange(self)
			inputDelegate?.selectionDidChange(self)
		}
	}

	private func showTags() {
		guard usesPointer, let host = superview else { bar.show(tagSuggestions); return }
		guard !tagSuggestions.isEmpty, let caret = selectedTextRange?.end else { tagList?.removeFromSuperview(); return }
		let list = tagList ?? TagSuggestionPopover()
		tagList = list
		list.onPick = { [weak self] in self?.completeTag($0) }
		if list.superview == nil { host.addSubview(list) }
		list.setTags(tagSuggestions, highlighted: tagHighlight)
		placeTags(at: convert(caretRect(for: caret), to: host))
	}

	private func placeTags(at caret: CGRect) {
		guard let list = tagList, let host = list.superview else { return }
		let size = list.bounds.size, visible = visibleArea
		let y = caret.maxY + 6 + size.height < visible.maxY ? caret.maxY + 6 : caret.minY - 6 - size.height
		list.frame.origin = CGPoint(x: min(max(caret.minX - 12, 8), max(host.bounds.width - size.width - 8, 8)), y: y)
	}

	/// The list stays under the caret while the text scrolls.
	func followTags() {
		guard usesPointer, let list = tagList, list.superview != nil, let caret = selectedTextRange?.end else { return }
		placeTags(at: convert(caretRect(for: caret), to: list.superview))
	}

	func moveTag(by step: Int) {
		tagHighlight = (tagHighlight + step + tagSuggestions.count) % max(tagSuggestions.count, 1)
		showTags()
	}

	func completeHighlightedTag() {
		if tagSuggestions.indices.contains(tagHighlight) { completeTag(tagSuggestions[tagHighlight]) }
	}

	func closeTags() {
		closedTag = tagAtCaret?.range.location
		updateTags()
	}

	func completeTag(_ tag: String) {
		guard let current = tagAtCaret else { return }
		let end = NSMaxRange(current.range)
		let isFollowedBySpace = end < string.length && string.character(at: end) == 32
		let text = attributed("#\(tag)" + (isFollowedBySpace ? "" : " "), paragraph(at: current.range.location))
		replace(current.range, with: text, caret: NSRange(location: current.range.location + text.length + (isFollowedBySpace ? 1 : 0), length: 0))
	}

	/// The bar's button: a # ready for the name, away from the word before it.
	func startTag() {
		let caret = editable(selectedRange)
		guard !isOnObject, paragraph(at: caret.location).kind != .code, !string.substring(with: caret).contains("\n") else { return }
		let start = paragraphRange(at: caret.location).location
		let isGlued = caret.location > start && !string.substring(with: NSRange(location: caret.location - 1, length: 1)).trimmingCharacters(in: .whitespaces).isEmpty
		let text = attributed(isGlued ? " #" : "#", paragraph(at: caret.location))
		replace(caret, with: text, caret: NSRange(location: caret.location + text.length, length: 0))
	}
}
