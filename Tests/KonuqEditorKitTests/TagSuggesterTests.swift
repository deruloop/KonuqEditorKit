import XCTest
@testable import KonuqEditorKit

final class TagSuggesterTests: XCTestCase {
	private let pool = ["idea", "ideas", "Inspiration", "london-trip", "trips", "città", "guide", "idea"]

	func testPrefixMatchesKeepPoolOrder() {
		XCTAssertEqual(TagSuggester.suggestions(for: "i", in: pool, limit: 10), ["idea", "ideas", "Inspiration"])
	}

	func testExactMatchIsLeftOut() {
		XCTAssertEqual(TagSuggester.suggestions(for: "idea", in: pool, limit: 10), ["ideas"])
	}

	func testCaseAndAccentsIgnored() {
		XCTAssertEqual(TagSuggester.suggestions(for: "INS", in: pool, limit: 10), ["Inspiration"])
		XCTAssertEqual(TagSuggester.suggestions(for: "citta", in: pool, limit: 10), [])
		XCTAssertEqual(TagSuggester.suggestions(for: "cit", in: pool, limit: 10), ["città"])
	}

	func testInnerWordsComeAfterPrefixes() {
		XCTAssertEqual(TagSuggester.suggestions(for: "trip", in: pool, limit: 10), ["trips", "london-trip"])
	}

	func testEmptyQueryOffersEverythingOnceUpToTheLimit() {
		XCTAssertEqual(TagSuggester.suggestions(for: "", in: pool, limit: 3), ["idea", "ideas", "Inspiration"])
		XCTAssertEqual(TagSuggester.suggestions(for: "", in: pool, limit: 20).count, 7)
	}

	func testNoMatch() {
		XCTAssertEqual(TagSuggester.suggestions(for: "zzz", in: pool, limit: 10), [])
	}

	func testTagsInTextSkipTheOneBeingTyped() {
		let text = "Oggi #idea e #lond"
		let typing = (text as NSString).range(of: "#lond")
		XCTAssertEqual(TagSuggester.tags(in: text), ["idea", "lond"])
		XCTAssertEqual(TagSuggester.tags(in: text, skipping: NSRange(location: typing.location + typing.length, length: 0)), ["idea"])
	}
}
