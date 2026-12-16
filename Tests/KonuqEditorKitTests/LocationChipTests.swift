import XCTest
import UIKit
@testable import KonuqEditorKit

@MainActor
final class LocationChipTests: XCTestCase {
	private let place = EditorLocationLink.Place(
		name: "Saiho-ji", latitude: 34.9922, longitude: 135.6839, area: "Kyoto", tintHex: "#3b82f6"
	)

	func test_linkCarriesAreaAndTint_andParsesBack() throws {
		let markdown = EditorLocationLink.markdown(for: place)
		XCTAssertTrue(markdown.hasPrefix("[📍 Saiho-ji](https://maps.apple.com/?"))
		let url = try XCTUnwrap(URL(string: String(markdown.split(separator: "(", maxSplits: 1)[1].dropLast())))
		let parsed = try XCTUnwrap(EditorLocationLink.place(from: url))
		XCTAssertEqual(parsed.name, "Saiho-ji")
		XCTAssertEqual(parsed.area, "Kyoto")
		XCTAssertEqual(parsed.tintHex, "3B82F6")
		XCTAssertEqual(parsed.latitude ?? 0, 34.9922, accuracy: 0.0001)
	}

	func test_oldLinkWithoutAreaOrTintStillParses() throws {
		let url = try XCTUnwrap(URL(string: "https://maps.apple.com/?q=Pantheon&ll=41.8986,12.4768"))
		let parsed = try XCTUnwrap(EditorLocationLink.place(from: url))
		XCTAssertEqual(parsed.name, "Pantheon")
		XCTAssertNil(parsed.area)
		XCTAssertNil(parsed.tintHex)
	}

	func test_parenthesesInNamesDoNotBreakTheMarkdown() {
		let markdown = EditorLocationLink.markdown(name: "Bakery (yuum?)", area: "London")
		XCTAssertFalse(markdown.dropFirst().contains("[") && markdown.filter { $0 == ")" }.count > 1,
					   "a ')' inside the URL would end the markdown link early: \(markdown)")
	}

	func test_noteShowsTheLinkAsOneChip_andSavesTheSameMarkdown() throws {
		let markdown = "Start at \(EditorLocationLink.markdown(for: place)) before the crowds"
		let shown = NoteMarkdown.attributed(from: markdown)
		XCTAssertEqual(shown.string, "Start at \u{FFFC} before the crowds\n")
		let chip = try XCTUnwrap(shown.attribute(.attachment, at: 9, effectiveRange: nil) as? LocationChipAttachment)
		XCTAssertEqual(chip.place.area, "Kyoto")
		let image = chip.image(forBounds: .zero, textContainer: NSTextContainer(size: CGSize(width: 300, height: 100)), characterIndex: 9)
		XCTAssertGreaterThan(image?.size.width ?? 0, 60)
		XCTAssertEqual(NoteMarkdown.markdown(from: shown), markdown)
	}

	func test_hexRoundTrip() {
		let color = EditorLocationLink.color(fromHex: "EC4899")!
		XCTAssertEqual(EditorLocationLink.hex(from: color), "EC4899")
		XCTAssertNil(EditorLocationLink.color(fromHex: "nothex"))
	}
}
