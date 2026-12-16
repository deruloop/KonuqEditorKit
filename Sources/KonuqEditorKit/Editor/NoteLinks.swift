import UIKit

extension NoteTextView {
	/// The link the caret is in, whole.
	private var linkAtCaret: (range: NSRange, url: String)? {
		let range = paragraphRange(at: selectedRange.location)
		var found = NSRange()
		for location in [selectedRange.location, selectedRange.location - 1] where NSLocationInRange(location, range) {
			if let url = textStorage.attribute(.noteLink, at: location, longestEffectiveRange: &found, in: range) as? String,
			   textStorage.attribute(.attachment, at: location, effectiveRange: nil) == nil { return (found, url) }
		}
		return nil
	}

	/// Asks for an address: for the selected words, for the link the caret is in, or for a
	/// new link written at the caret.
	func askForLink() {
		let selection = editable(selectedRange)
		guard blocks == nil, !isOnObject, paragraph(at: selection.location).kind != .code, !string.substring(with: selection).contains("\n"), let presenter else { return }
		let old = linkAtCaret
		let range = selection.length > 0 ? selection : old?.range ?? selection
		let prompt = UIAlertController(title: L.t(old == nil ? "Add link" : "Edit link"), message: nil, preferredStyle: .alert)
		if range.length == 0 {
			prompt.addTextField {
				$0.placeholder = L.t("Text")
				$0.autocapitalizationType = .sentences
			}
		}
		prompt.addTextField {
			$0.placeholder = "https://"
			$0.text = old?.url
			$0.keyboardType = .URL
			$0.autocapitalizationType = .none
			$0.autocorrectionType = .no
			$0.accessibilityIdentifier = "note.link.address"
		}
		let fields = prompt.textFields ?? []
		prompt.addAction(UIAlertAction(title: L.t("editor.cancel"), style: .cancel) { [weak self] _ in _ = self?.becomeFirstResponder() })
		if old != nil {
			prompt.addAction(UIAlertAction(title: L.t("Remove link"), style: .destructive) { [weak self] _ in self?.setLink(nil, on: range) })
		}
		let save = UIAlertAction(title: L.t(old == nil ? "Add" : "Save"), style: .default) { [weak self] _ in
			guard let self else { return }
			guard let url = LinkDetector.url(typed: fields.last?.text ?? "") else { _ = self.becomeFirstResponder(); return }
			let words = fields.count > 1 ? (fields[0].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
			self.setLink(url.absoluteString, on: range, words: range.length > 0 ? nil : words.isEmpty ? url.absoluteString : words)
		}
		prompt.addAction(save)
		prompt.preferredAction = save
		presenter.present(prompt, animated: true)
	}

	func setLink(_ url: String?, on range: NSRange, words: String? = nil) {
		let text = NSMutableAttributedString(attributedString: words.map { attributed($0, paragraph(at: range.location)) } ?? textStorage.attributedSubstring(from: range))
		let full = NSRange(location: 0, length: text.length)
		// A parenthesis or a space would end the address early where it is saved.
		let address = url?.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29").replacingOccurrences(of: " ", with: "%20")
		if let address { text.addAttribute(.noteLink, value: address, range: full) } else { text.removeAttribute(.noteLink, range: full) }
		replace(range, with: text, caret: NSRange(location: range.location + text.length, length: 0))
		_ = becomeFirstResponder()
	}
}
