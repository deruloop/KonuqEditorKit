import Foundation

/// The days a set of photos most likely belongs to, and where that guess came from.
struct PhotoDayGuess: Equatable {
	enum Source: Equatable {
		/// A line of the note: the one being written, or a heading above it.
		case line(String)
		/// The photos already in the carousel being added to.
		case carousel
		/// A carousel further up the note.
		case photosAbove
		/// The note's own date, when the text names none.
		case noteDate
		/// Nothing to go on: today.
		case today
	}

	/// First day, at the start of that day.
	var start: Date
	/// Number of days, at least 1.
	var dayCount: Int
	var source: Source
}

/// Works out which day the photos about to be added belong to, from the note around
/// them. Reads the text only when asked, so nothing is detected or marked while typing.
///
/// In order, the first that gives a usable date wins:
/// 1. the photos already in the carousel being added to;
/// 2. the line being written;
/// 3. going up the note, nearest first: section starts (headings, toggle headers,
///    lines that are all bold, short lines that are just a date) and carousels. A
///    section start without a date (a "### Morning" under "## 12 October") does not
///    stop the search;
/// 4. the note's date; 5. today.
///
/// Dates in the future are skipped (there are no photos of them yet). A date written
/// without a year takes the nearest year written above it, otherwise the latest one
/// that is not after the note's date. Relative words ("yesterday", "Saturday") count
/// from the note's date rather than from today.
struct PhotoDateFinder {
	struct Line {
		var text: String
		/// A heading, toggle header or all-bold line.
		var isSectionStart: Bool
		/// Capture dates of a carousel's photos; empty for text.
		var photoDates: [Date]

		static func text(_ text: String, isSectionStart: Bool) -> Line {
			Line(text: text, isSectionStart: isSectionStart, photoDates: [])
		}

		static func photos(_ dates: [Date]) -> Line {
			Line(text: "", isSectionStart: false, photoDates: dates)
		}
	}

	var calendar: Calendar = .current
	/// The moment "today" means; only tests change it.
	var now: Date = Date()

	/// - Parameters:
	///   - carouselDates: capture dates of the photos in the carousel being added to.
	///   - current: the line the photos go after, when it is text.
	///   - above: everything above it, nearest first.
	///   - noteDate: when the note was created.
	func guess(carouselDates: [Date], current: Line?, above: [Line], noteDate: Date?) -> PhotoDayGuess {
		if let span = span(of: carouselDates) {
			return PhotoDayGuess(start: span.start, dayCount: span.days, source: .carousel)
		}
		let anchor = min(noteDate ?? now, now)
		let year = contextYear(current: current, above: above)

		if let current, current.photoDates.isEmpty,
		   let found = firstDate(in: current.text, anchor: anchor, contextYear: year, onlyIfWholeLine: false) {
			return PhotoDayGuess(start: found.start, dayCount: found.days, source: .line(display(current.text)))
		}
		for line in above {
			if let span = span(of: line.photoDates) {
				return PhotoDayGuess(start: span.start, dayCount: span.days, source: .photosAbove)
			}
			// Plain paragraphs above are not read: a date in passing ("I met Luca in
			// 2019") says nothing about the day of the photos further down.
			if let found = firstDate(in: line.text, anchor: anchor, contextYear: year, onlyIfWholeLine: !line.isSectionStart) {
				return PhotoDayGuess(start: found.start, dayCount: found.days, source: .line(display(line.text)))
			}
		}
		if let noteDate, noteDate <= now {
			return PhotoDayGuess(start: calendar.startOfDay(for: noteDate), dayCount: 1, source: .noteDate)
		}
		return PhotoDayGuess(start: calendar.startOfDay(for: now), dayCount: 1, source: .today)
	}

	// MARK: - Reading dates

	private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)

	/// "Tomorrow" and "yesterday" in the editor's languages. Every other relative date
	/// the detector finds away from today is a weekday ("Saturday", "last Saturday").
	private static let tomorrowWords = [
		"tomorrow", "domani", "morgen", "mañana", "demain", "amanhã", "jutro",
		"завтра", "明日", "明天", "내일", "غدا", "غدًا", "غداً"
	]
	private static let yesterdayWords = [
		"yesterday", "ieri", "gestern", "ayer", "hier", "ontem", "gisteren", "wczoraj",
		"вчера", "昨日", "昨天", "어제", "أمس"
	]

	/// The first usable date in `text`, as whole days.
	/// - Parameter onlyIfWholeLine: accept it only when the line is little more than the
	///   date ("12 October", "Saturday 12/10"), as plain lines above are read this way.
	func firstDate(in text: String, anchor: Date, contextYear: Int?, onlyIfWholeLine: Bool) -> (start: Date, days: Int)? {
		let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
		guard trimmed.isEmpty == false, let detector = Self.detector else { return nil }
		let ns = trimmed as NSString
		// Written dates before relative words: in "Today, 14 October, …" the 14th is meant.
		let matches = detector.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
			.sorted { lhs, rhs in
				let lhsRelative = Self.isRelative(ns.substring(with: lhs.range))
				let rhsRelative = Self.isRelative(ns.substring(with: rhs.range))
				if lhsRelative != rhsRelative { return rhsRelative }
				return lhs.range.location < rhs.range.location
			}
		for match in matches {
			guard let detected = match.date else { continue }
			let matched = ns.substring(with: match.range)
			if Self.isTimeOnly(matched) { continue }
			if onlyIfWholeLine, Self.isWholeLine(matched: matched, line: trimmed) == false { continue }
			guard var start = resolve(detected, matched: matched, anchor: anchor, contextYear: contextYear) else { continue }
			start = calendar.startOfDay(for: start)
			var days = 1
			if match.duration > 0 {
				let end = calendar.startOfDay(for: detected.addingTimeInterval(match.duration))
				let endDay = calendar.dateComponents([.day], from: calendar.startOfDay(for: detected), to: end).day ?? 0
				days = max(1, min(endDay + 1, 62))
			}
			if start > now { continue }
			return (start, days)
		}
		return nil
	}

	/// Fixes what the system detector gets wrong for a journal: it reads missing years
	/// and bare weekdays forward, and relative words from today.
	private func resolve(_ detected: Date, matched: String, anchor: Date, contextYear: Int?) -> Date? {
		let anchorDay = calendar.startOfDay(for: anchor)
		if Self.isRelative(matched) {
			let word = matched.lowercased()
			let realToday = calendar.startOfDay(for: Date())
			let detectedDay = calendar.startOfDay(for: detected)
			if Self.tomorrowWords.contains(where: word.contains) {
				return calendar.date(byAdding: .day, value: 1, to: anchorDay)
			}
			if Self.yesterdayWords.contains(where: word.contains) {
				return calendar.date(byAdding: .day, value: -1, to: anchorDay)
			}
			// The detector counts relative words from the real today, whatever `now` is.
			if detectedDay == realToday { return anchorDay }
			// A weekday, which the detector reads as the next one: in a journal it is
			// the latest one up to the note's date.
			let weekday = calendar.component(.weekday, from: detectedDay)
			let back = (calendar.component(.weekday, from: anchorDay) - weekday + 7) % 7
			return calendar.date(byAdding: .day, value: -back, to: anchorDay)
		}
		guard Self.hasExplicitYear(matched) == false else { return detected }
		var parts = calendar.dateComponents([.year, .month, .day], from: detected)
		if let contextYear {
			parts.year = contextYear
			return calendar.date(from: parts)
		}
		parts.year = calendar.component(.year, from: anchorDay)
		guard let thisYear = calendar.date(from: parts) else { return nil }
		if thisYear > anchorDay {
			parts.year = (parts.year ?? 0) - 1
			return calendar.date(from: parts)
		}
		return thisYear
	}

	/// The nearest year written in the line being written or in a section start above
	/// it, for dates written without one ("## 12 October" under "# Trip 2026").
	private func contextYear(current: Line?, above: [Line]) -> Int? {
		let candidates = ([current].compactMap { $0 } + above.filter(\.isSectionStart)).map(\.text)
		let thisYear = calendar.component(.year, from: now)
		for text in candidates {
			// A deadline years ahead ("renew by 2030") is not the year of the trip.
			if let year = Self.firstYear(in: text), year <= thisYear { return year }
		}
		return nil
	}

	private func span(of dates: [Date]) -> (start: Date, days: Int)? {
		guard let first = dates.min(), let last = dates.max() else { return nil }
		let start = calendar.startOfDay(for: first)
		let days = (calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: last)).day ?? 0) + 1
		return (start, max(1, min(days, 62)))
	}

	private func display(_ text: String) -> String {
		let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
			.components(separatedBy: .newlines).first ?? ""
		guard line.count > 40 else { return line }
		return String(line.prefix(39)).trimmingCharacters(in: .whitespaces) + "…"
	}

	// MARK: - Text checks

	private static func regex(_ pattern: String) -> NSRegularExpression {
		// swiftlint:disable:next force_try
		try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
	}

	private static let timeOnly = regex(#"^\d{1,2}([:.]\d{2})?\s*(am|pm|a\.m\.|p\.m\.|h)?$"#)
	private static let timeParts = regex(#"\d{1,2}[:.]\d{2}|\d{1,2}\s*(am|pm|a\.m\.|p\.m\.)|(alle|at|ore|um|à|a las|às|о|в)\s+\d{1,2}"#)
	private static let fourDigitYear = regex(#"(?<!\d)(19|20)\d{2}(?!\d)"#)
	private static let numericDateWithYear = regex(#"\d{1,2}[./-]\d{1,2}[./-]\d{2,4}"#)

	private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
		regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
	}

	/// "15", "15:30", "3pm": a time without a day.
	static func isTimeOnly(_ matched: String) -> Bool {
		matches(timeOnly, matched.trimmingCharacters(in: .whitespacesAndNewlines))
	}

	/// No day number once times are taken out: "yesterday", "Saturday", "tonight at 8".
	static func isRelative(_ matched: String) -> Bool {
		let ns = matched as NSString
		let withoutTimes = timeParts.stringByReplacingMatches(in: matched, range: NSRange(location: 0, length: ns.length), withTemplate: "")
		return withoutTimes.rangeOfCharacter(from: .decimalDigits) == nil
	}

	static func hasExplicitYear(_ matched: String) -> Bool {
		matches(fourDigitYear, matched) || matches(numericDateWithYear, matched)
	}

	static func firstYear(in text: String) -> Int? {
		let ns = text as NSString
		guard let match = fourDigitYear.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
		return Int(ns.substring(with: match.range))
	}

	/// The date takes up most of the line, leaving at most a word or two around it.
	static func isWholeLine(matched: String, line: String) -> Bool {
		let rest = line.replacingOccurrences(of: matched, with: "")
		let leftover = rest.unicodeScalars.filter { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) }.count
		return line.count <= 40 && leftover <= 12
	}
}
