import XCTest
@testable import KonuqEditorKit

final class PhotoDateFinderTests: XCTestCase {
	private var calendar: Calendar = {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = .current
		return calendar
	}()

	private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
		calendar.date(from: DateComponents(year: y, month: m, day: d))!
	}

	private var finder: PhotoDateFinder {
		PhotoDateFinder(calendar: calendar, now: Date())
	}

	private typealias Line = PhotoDateFinder.Line

	// A trip written in October 2026: Tuesday 13 October.
	private lazy var noteDate = day(2026, 10, 20)

	func testHeadingAboveWins() {
		let guess = finder.guess(
			carouselDates: [],
			current: .text("I did bla bla bla", isSectionStart: false),
			above: [.text("12 october", isSectionStart: true), .text("Manchester-London trip 2026", isSectionStart: true)],
			noteDate: noteDate
		)
		XCTAssertEqual(guess.start, day(2026, 10, 12))
		XCTAssertEqual(guess.dayCount, 1)
		XCTAssertEqual(guess.source, .line("12 october"))
	}

	func testSubheadingWithoutDateKeepsClimbing() {
		let guess = finder.guess(
			carouselDates: [],
			current: .text("Colazione al bar", isSectionStart: false),
			above: [.text("Mattina", isSectionStart: true), .text("Sabato 10 ottobre", isSectionStart: true)],
			noteDate: noteDate
		)
		XCTAssertEqual(guess.start, day(2026, 10, 10))
	}

	func testDateInCurrentLine() {
		let guess = finder.guess(
			carouselDates: [],
			current: .text("Oggi, 14 ottobre, siamo andati al mare", isSectionStart: false),
			above: [.text("12 ottobre", isSectionStart: true)],
			noteDate: noteDate
		)
		XCTAssertEqual(guess.start, day(2026, 10, 14))
	}

	func testPlainParagraphAboveIsNotRead() {
		let guess = finder.guess(
			carouselDates: [],
			current: .text("", isSectionStart: false),
			above: [.text("Ho conosciuto Luca il 3 marzo 2019 a una festa e da allora siamo amici", isSectionStart: false)],
			noteDate: noteDate
		)
		XCTAssertEqual(guess.source, .noteDate)
		XCTAssertEqual(guess.start, day(2026, 10, 20))
	}

	func testPlainDateLineAboveIsRead() {
		let guess = finder.guess(
			carouselDates: [],
			current: .text("", isSectionStart: false),
			above: [.text("Siamo arrivati tardi.", isSectionStart: false), .text("12 ottobre", isSectionStart: false)],
			noteDate: noteDate
		)
		XCTAssertEqual(guess.start, day(2026, 10, 12))
	}

	func testMissingYearIsTheLatestBeforeTheNote() {
		let guess = finder.guess(carouselDates: [], current: .text("3 marzo", isSectionStart: false), above: [], noteDate: noteDate)
		XCTAssertEqual(guess.start, day(2026, 3, 3))
	}

	func testMissingYearTakesTheYearAbove() {
		let guess = finder.guess(
			carouselDates: [],
			current: .text("", isSectionStart: false),
			above: [.text("3 marzo", isSectionStart: true), .text("Viaggio 2024", isSectionStart: true)],
			noteDate: noteDate
		)
		XCTAssertEqual(guess.start, day(2024, 3, 3))
	}

	func testRelativeWordsCountFromTheNote() {
		let yesterday = finder.guess(carouselDates: [], current: .text("Ieri siamo andati al mare", isSectionStart: false), above: [], noteDate: noteDate)
		XCTAssertEqual(yesterday.start, day(2026, 10, 19))
		let english = finder.guess(carouselDates: [], current: .text("yesterday", isSectionStart: false), above: [], noteDate: noteDate)
		XCTAssertEqual(english.start, day(2026, 10, 19))
	}

	func testBareWeekdayIsTheLastOne() {
		// 20 October 2026 is a Tuesday: the Saturday before is the 17th.
		let guess = finder.guess(carouselDates: [], current: .text("sabato scorso", isSectionStart: false), above: [], noteDate: noteDate)
		XCTAssertEqual(guess.start, day(2026, 10, 17))
	}

	func testEnglishWeekdayAndTomorrow() {
		// 20 October 2026 is a Tuesday.
		let saturday = finder.guess(carouselDates: [], current: .text("Last Saturday we went hiking", isSectionStart: false), above: [], noteDate: noteDate)
		XCTAssertEqual(saturday.start, day(2026, 10, 17))
		let tomorrow = finder.guess(carouselDates: [], current: .text("domani si parte", isSectionStart: false), above: [], noteDate: noteDate)
		XCTAssertEqual(tomorrow.start, day(2026, 10, 21))
	}

	func testRangeInTitle() {
		let guess = finder.guess(
			carouselDates: [],
			current: .text("Tutto bellissimo", isSectionStart: false),
			above: [.text("Londra, dal 12 al 18 ottobre 2026", isSectionStart: true)],
			noteDate: noteDate
		)
		XCTAssertEqual(guess.start, day(2026, 10, 12))
		XCTAssertEqual(guess.dayCount, 7)
	}

	func testTimeAloneIsNotADate() {
		let guess = finder.guess(
			carouselDates: [],
			current: .text("alle 15 siamo partiti", isSectionStart: false),
			above: [.text("12 ottobre", isSectionStart: true)],
			noteDate: noteDate
		)
		XCTAssertEqual(guess.start, day(2026, 10, 12))
	}

	func testFutureDatesAreSkipped() {
		let guess = finder.guess(
			carouselDates: [],
			current: .text("Devo rinnovarlo entro il 30 dicembre 2099", isSectionStart: false),
			above: [.text("12 ottobre", isSectionStart: true)],
			noteDate: noteDate
		)
		XCTAssertEqual(guess.start, day(2026, 10, 12))
	}

	func testCarouselPhotosWin() {
		let taken = [day(2026, 10, 13).addingTimeInterval(3600 * 9), day(2026, 10, 14).addingTimeInterval(3600 * 20)]
		let guess = finder.guess(carouselDates: taken, current: nil, above: [.text("12 ottobre", isSectionStart: true)], noteDate: noteDate)
		XCTAssertEqual(guess.start, day(2026, 10, 13))
		XCTAssertEqual(guess.dayCount, 2)
		XCTAssertEqual(guess.source, .carousel)
	}

	func testPhotosAboveCountBeforeOlderHeadings() {
		let guess = finder.guess(
			carouselDates: [],
			current: .text("", isSectionStart: false),
			above: [.photos([day(2026, 10, 15).addingTimeInterval(3600 * 12)]), .text("12 ottobre", isSectionStart: true)],
			noteDate: noteDate
		)
		XCTAssertEqual(guess.start, day(2026, 10, 15))
		XCTAssertEqual(guess.source, .photosAbove)
	}

	func testNoDatesFallsBackToTheNote() {
		let guess = finder.guess(carouselDates: [], current: .text("Pensieri sparsi", isSectionStart: false), above: [.text("Idee", isSectionStart: true)], noteDate: noteDate)
		XCTAssertEqual(guess.source, .noteDate)
		XCTAssertEqual(guess.start, day(2026, 10, 20))
	}
}
