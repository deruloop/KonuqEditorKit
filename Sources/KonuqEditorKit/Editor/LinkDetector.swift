import Foundation

/// Web and mail addresses written in text, and what a person means when they type one.
enum LinkDetector {
	/// Explicit auto-link recognition, in priority order: email, URL with an
	/// explicit scheme, bare domain (optionally www / port / path).
	///
	/// NSDataDetector was used before but it validates the TLD against a built-in
	/// list, so "deruloop.dev/packd" matched only "deruloop.de" (a known TLD) and
	/// left the rest dangling — and emails fell into the same domain heuristics
	/// instead of becoming mailto links.
	private static let regex: NSRegularExpression = {
		let label = "[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?"
		let domain = "\(label)(?:\\.\(label))*\\.[A-Za-z]{2,}"
		let email = "[A-Za-z0-9._%+-]+@\(domain)"
		let schemeUrl = "[A-Za-z][A-Za-z0-9+.-]*://[^\\s<>\"]+"
		let bareUrl = "(?:www\\.)?\(domain)(?::\\d{2,5})?(?:/[^\\s<>\"]*)?"
		return try! NSRegularExpression(pattern: "(?:\(email))|(?:\(schemeUrl))|(?:\(bareUrl))", options: [])
	}()

	/// Extensions that are far more likely to be filenames than domains in a note
	/// ("README.md", "shot.png"). Only consulted for bare tokens — an explicit
	/// scheme ("https://foo.zip") always wins. Real TLDs we care about (app, dev,
	/// io, co, me) are deliberately absent.
	private static let nonDomainFileExtensions: Set<String> = [
		"txt", "md", "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers",
		"png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "bmp", "tiff",
		"zip", "rar", "tar", "gz", "dmg", "pkg", "exe",
		"mp3", "mp4", "mov", "avi", "wav", "m4a",
		"csv", "json", "xml", "yml", "yaml", "log", "env",
		"swift", "kt", "java", "py", "rb", "php", "html", "css", "js", "ts"
	]

	static func matches(in text: String) -> [(range: NSRange, url: URL)] {
		let ns = text as NSString
		var results: [(range: NSRange, url: URL)] = []
		let fullRange = NSRange(location: 0, length: ns.length)
		for match in regex.matches(in: text, options: [], range: fullRange) {
			var range = match.range
			guard range.length > 0 else { continue }

			// Never start mid-token (e.g. the domain part of an address already matched).
			if range.location > 0 {
				let previous = ns.substring(with: NSRange(location: range.location - 1, length: 1))
				let midToken = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "@"))
				if previous.rangeOfCharacter(from: midToken) != nil { continue }
			}

			// Trailing sentence punctuation is not part of the link.
			var token = ns.substring(with: range)
			while let last = token.last, ".,;:!?\"'".contains(last) {
				token.removeLast()
				range.length -= 1
			}
			if token.hasSuffix(")"), token.contains("(") == false {
				token.removeLast()
				range.length -= 1
			}
			guard token.isEmpty == false else { continue }

			let urlString: String
			if token.contains("://") {
				urlString = token
			} else if token.contains("@") {
				urlString = "mailto:\(token)"
			} else {
				// Bare token: skip things that are plainly filenames.
				let host = token.split(separator: "/").first.map(String.init) ?? token
				let ext = host.split(separator: ".").last.map { $0.lowercased() } ?? ""
				if nonDomainFileExtensions.contains(ext) { continue }
				urlString = "https://\(token)"
			}
			guard let url = URL(string: urlString) else { continue }
			results.append((range, url))
		}
		return results
	}

	/// What the user typed into the link prompt, as a URL: trimmed, and given an
	/// `https://` scheme when none was written. Nil when it cannot be a link.
	static func url(typed raw: String) -> URL? {
		let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
		guard trimmed.isEmpty == false else { return nil }
		guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
		if trimmed.contains("://") || trimmed.lowercased().hasPrefix("mailto:") || trimmed.lowercased().hasPrefix("tel:") {
			return URL(string: trimmed)
		}
		if trimmed.contains("@"), trimmed.contains(".") {
			return URL(string: "mailto:\(trimmed)")
		}
		guard trimmed.contains(".") else { return nil }
		return URL(string: "https://\(trimmed)")
	}

	/// A pasted string that is exactly one URL (with or without a scheme), or nil.
	static func url(pasted string: String) -> URL? {
		let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
		guard trimmed.isEmpty == false else { return nil }
		guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
		if trimmed.contains("://") || trimmed.lowercased().hasPrefix("mailto:") {
			guard let url = URL(string: trimmed), url.scheme != nil else { return nil }
			let scheme = url.scheme?.lowercased() ?? ""
			guard scheme == "http" || scheme == "https" || scheme == "mailto" || scheme == "konuq" else { return nil }
			return url
		}
		let matches = Self.matches(in: trimmed)
		guard matches.count == 1, let only = matches.first else { return nil }
		guard only.range.location == 0, only.range.length == (trimmed as NSString).length else { return nil }
		return only.url
	}
}
