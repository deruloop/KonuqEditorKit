import UIKit

/// The colors of a tag, the same in the text and in the suggestions.
enum TagStyle {
	private static func index(for tag: String) -> Int {
		var hash: UInt32 = 2166136261
		for byte in tag.utf8 {
			hash ^= UInt32(byte)
			hash = hash &* 16777619
		}
		return Int(hash % 6) + 1
	}

	/// The host's own colors for the tag, or the theme's palette by a hash of its name.
	static func style(for tag: String) -> (background: UIColor, text: UIColor) {
		if let style = KonuqEditor.theme.tagStyle?(tag) { return style }
		let background = Self.background(for: tag)
		return (background, textColor(on: background))
	}

	private static func background(for tag: String) -> UIColor {
		let colors = KonuqEditor.theme.tagColors
		guard !colors.isEmpty else { return UIColor.secondarySystemBackground }
		let idx = (index(for: tag) - 1) % colors.count
		return colors[idx]
	}

	private static func textColor(on background: UIColor) -> UIColor {
		var r: CGFloat = 0
		var g: CGFloat = 0
		var b: CGFloat = 0
		var a: CGFloat = 0
		guard background.getRed(&r, green: &g, blue: &b, alpha: &a) else {
			return KonuqEditor.theme.secondaryText
		}

		let luminance = (0.2126 * r) + (0.7152 * g) + (0.0722 * b)
		if luminance < 0.42 {
			return UIColor.white.withAlphaComponent(0.90)
		}
		return background.darker(by: 55) ?? KonuqEditor.theme.secondaryText
	}
}
