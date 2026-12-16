import XCTest
import UIKit
@testable import KonuqEditorKit

final class MediaCaptureDateTests: XCTestCase {
	func testStampedDateReadsBack() throws {
		let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image { context in
			UIColor.systemGreen.setFill()
			context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
		}
		let jpeg = try XCTUnwrap(image.jpegData(compressionQuality: 0.9))
		XCTAssertNil(MediaCaptureDate.date(inImageData: jpeg))
		let taken = Date(timeIntervalSince1970: 1_791_800_100) // 12 Oct 2026, local time varies
		let stamped = MediaCaptureDate.stamp(jpeg: jpeg, with: taken)
		XCTAssertNotEqual(stamped, jpeg)
		let read = try XCTUnwrap(MediaCaptureDate.date(inImageData: stamped))
		XCTAssertEqual(read.timeIntervalSince1970, taken.timeIntervalSince1970, accuracy: 1)
		XCTAssertNotNil(UIImage(data: stamped))
	}
}
