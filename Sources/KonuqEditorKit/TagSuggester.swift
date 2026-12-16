import Foundation

/// Picks the tags to offer while a `#tag` is being typed.
enum TagSuggester {
	/// Tags matching `query` (what follows the "#"), in the pool's order: tags that
	/// start with the query first, then tags with a later word starting with it
	/// ("trip" finds "london-trip"). Case and accents are ignored. A tag equal to
	/// the query is left out, since there is nothing left to complete.
	static func suggestions(for query: String, in pool: [String], limit: Int) -> [String] {
		let needle = key(query)
		var seen: Set<String> = []
		var prefix: [String] = []
		var inner: [String] = []
		for tag in pool {
			let tagKey = key(tag)
			guard tagKey.isEmpty == false, seen.insert(tagKey).inserted else { continue }
			guard tagKey != needle else { continue }
			if needle.isEmpty || tagKey.hasPrefix(needle) {
				prefix.append(tag)
			} else if hasInnerWord(startingWith: needle, in: tagKey) {
				inner.append(tag)
			}
		}
		return Array((prefix + inner).prefix(limit))
	}

	/// Every `#tag` in `text`, in order of appearance, without the "#".
	static func tags(in text: String, skipping excluded: NSRange? = nil) -> [String] {
		let ns = text as NSString
		return tagRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
			if let excluded, excluded.location >= match.range.location, excluded.location <= NSMaxRange(match.range) {
				return nil
			}
			return ns.substring(with: match.range(at: 1))
		}
	}

	/// The same tags the editor colors inline.
	static let tagRegex = try! NSRegularExpression(
		pattern: "(?<![\\p{L}\\p{N}_])#([\\p{L}\\p{N}_\\-\\p{So}\\p{Sk}\\p{Mn}\\p{Mc}\\p{Cf}]+)",
		options: []
	)

	private static func key(_ tag: String) -> String {
		tag.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
	}

	private static func hasInnerWord(startingWith needle: String, in tagKey: String) -> Bool {
		guard needle.isEmpty == false else { return false }
		var previousIsSeparator = false
		var index = tagKey.startIndex
		while index < tagKey.endIndex {
			let character = tagKey[index]
			let isSeparator = character == "-" || character == "_"
			if previousIsSeparator, isSeparator == false, tagKey[index...].hasPrefix(needle) {
				return true
			}
			previousIsSeparator = isSeparator
			index = tagKey.index(after: index)
		}
		return false
	}
}
