import UIKit

extension NSTextLayoutFragment {
	/// The last line with text. At the end of the note the system adds an empty one after it.
	var lastWrittenLine: NSTextLineFragment? { textLineFragments.last { $0.characterRange.length > 0 } ?? textLineFragments.last }
}

/// Draws a paragraph and what belongs to its kind: the bullet, number or checkbox in the
/// margin, the bar of a quote, the card behind code, the line of a divider.
final class NoteLayoutFragment: NSTextLayoutFragment {
	private var attributes: [NSAttributedString.Key: Any] {
		guard let text = (textElement as? NSTextParagraph)?.attributedString, text.length > 0 else { return [:] }
		return text.attributes(at: 0, effectiveRange: nil)
	}

	private var containerWidth: CGFloat { textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width }

	override var renderingSurfaceBounds: CGRect {
		let frame = layoutFragmentFrame
		// The first paragraph has no space above it inside its own frame.
		let top = (attributes[.noteParagraph] as? NoteParagraph)?.kind == .code ? NoteStyler.codeTop : 0
		return super.renderingSurfaceBounds.union(CGRect(x: -frame.minX, y: -top, width: containerWidth, height: frame.height + top))
	}

	override func draw(at point: CGPoint, in context: CGContext) {
		let attributes = attributes
		guard let paragraph = attributes[.noteParagraph] as? NoteParagraph, let line = textLineFragments.first else {
			super.draw(at: point, in: context)
			return
		}
		let left = point.x - layoutFragmentFrame.minX
		let text = line.typographicBounds.offsetBy(dx: point.x, dy: point.y)
		let theme = KonuqEditor.theme
		let font = attributes[.font] as? UIFont ?? NoteStyler.bodyFont
		let baseline = text.minY + line.glyphOrigin.y

		UIGraphicsPushContext(context)
		switch paragraph.kind {
		case .bullet:
			let marks = ["•", "◦", "▪"]
			draw(marks[paragraph.level % marks.count], font: font, color: theme.secondaryText, rightEdge: text.minX - 10, baseline: baseline)
		case .numbered:
			draw("\(attributes[.noteNumber] as? Int ?? 1).", font: font, color: theme.secondaryText, rightEdge: text.minX - 6, baseline: baseline)
		case .checkbox(let on):
			let side = Self.checkboxSide(font)
			let rect = CGRect(x: text.minX - side - 7, y: baseline - font.capHeight / 2 - side / 2, width: side, height: side)
			let image = UIImage(systemName: on ? "checkmark.square.fill" : "square", withConfiguration: UIImage.SymbolConfiguration(pointSize: side, weight: .medium))
			image?.withTintColor(on ? theme.accent : theme.secondaryText, renderingMode: .alwaysOriginal).draw(in: rect)
		case .quote:
			theme.accent.withAlphaComponent(0.6).setFill()
			UIBezierPath(roundedRect: CGRect(x: left, y: text.minY, width: 3, height: lastLineBottom(point) - text.minY), cornerRadius: 1.5).fill()
		case .code:
			theme.secondaryText.withAlphaComponent(0.1).setFill()
			let top = text.minY - NoteStyler.codeTop
			UIBezierPath(roundedRect: CGRect(x: left, y: top, width: containerWidth, height: lastLineBottom(point) + NoteStyler.codePadding - top), cornerRadius: 10).fill()
		case .divider:
			theme.secondaryText.withAlphaComponent(0.35).setFill()
			UIRectFill(CGRect(x: left, y: text.midY.rounded(), width: containerWidth, height: 1))
		default: break
		}
		UIGraphicsPopContext()
		super.draw(at: point, in: context)
	}

	static func checkboxSide(_ font: UIFont) -> CGFloat { (font.pointSize * 1.12).rounded() }

	private func lastLineBottom(_ point: CGPoint) -> CGFloat {
		(lastWrittenLine?.typographicBounds.maxY ?? layoutFragmentFrame.height) + point.y
	}

	private func draw(_ mark: String, font: UIFont, color: UIColor, rightEdge: CGFloat, baseline: CGFloat) {
		let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
		let width = (mark as NSString).size(withAttributes: attributes).width
		(mark as NSString).draw(at: CGPoint(x: rightEdge - width, y: baseline - font.ascender), withAttributes: attributes)
	}
}
