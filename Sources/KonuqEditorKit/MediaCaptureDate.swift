import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

/// When a note's photos were taken, so the photo sheet can open on the same day.
///
/// Picked photos are re-encoded as JPEG, which drops all metadata. `stamp` writes back
/// the capture date alone (never the location or the camera), without re-encoding.
enum MediaCaptureDate {
	private static let exifFormatter: DateFormatter = {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
		return formatter
	}()

	private static var cache: [String: Date] = [:]
	private static let lock = NSLock()

	/// The capture date written in an image file's EXIF, if any.
	static func date(inImageData data: Data) -> Date? {
		guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
		return date(in: source)
	}

	private static func date(in source: CGImageSource) -> Date? {
		guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
		let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
		let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
		let raw = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String)
			?? (exif?[kCGImagePropertyExifDateTimeDigitized] as? String)
			?? (tiff?[kCGImagePropertyTIFFDateTime] as? String)
		return raw.flatMap { exifFormatter.date(from: $0) }
	}

	/// `jpeg` with `date` written as its capture date. Returns the input unchanged when
	/// the date cannot be added.
	static func stamp(jpeg: Data, with date: Date) -> Data {
		guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return jpeg }
		let output = NSMutableData()
		guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return jpeg }
		let value = exifFormatter.string(from: date)
		let metadata = CGImageMetadataCreateMutable()
		for (path, text) in [("exif:DateTimeOriginal", value), ("exif:DateTimeDigitized", value)] {
			CGImageMetadataSetValueWithPath(metadata, nil, path as CFString, text as CFString)
		}
		let options: [CFString: Any] = [
			kCGImageDestinationMetadata: metadata,
			kCGImageDestinationMergeMetadata: true
		]
		var error: Unmanaged<CFError>?
		guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &error) else { return jpeg }
		return output as Data
	}

	/// The capture date of one of the editor's media references, cached.
	static func date(forReference reference: String) -> Date? {
		lock.lock()
		if let cached = cache[reference] { lock.unlock(); return cached }
		lock.unlock()
		let found: Date? = {
			if reference.hasPrefix("phasset:") {
				let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
				guard status == .authorized || status == .limited else { return nil }
				let id = String(reference.dropFirst("phasset:".count))
				return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject?.creationDate
			}
			guard let url = MediaReferenceResolver.localFileURL(from: reference),
				  let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
			return date(in: source)
		}()
		if let found {
			lock.lock(); cache[reference] = found; lock.unlock()
		}
		return found
	}
}
