import ImageIO
import Photos
import UIKit
import UniformTypeIdentifiers

/// Resolves the editor's media references (`media:<file>` package/app-group files, or
/// `phasset:<localIdentifier>` Photos assets) into image bytes a host app can hand off.
public enum KonuqEditorMedia {

	/// Loads a media reference as JPEG data no larger than `maxDimension` pixels on its longest
	/// side, without where and when it was taken. Nil if the reference can't be resolved. The
	/// work is done off the main thread, so several can load at once.
	public static func loadJPEGData(for reference: String, maxDimension: CGFloat = 2048, quality: CGFloat = 0.9) async -> Data? {
		if let id = MediaReferenceResolver.assetIdentifier(from: reference) {
			guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
			let data: Data? = await withCheckedContinuation { continuation in
				let options = PHImageRequestOptions()
				options.isNetworkAccessAllowed = true
				options.deliveryMode = .highQualityFormat
				PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
					continuation.resume(returning: data)
				}
			}
			return data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { jpeg($0, maxDimension, quality) }
		}
		return MediaReferenceResolver.localFileURL(from: reference)
			.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }.flatMap { jpeg($0, maxDimension, quality) }
	}

	private static func jpeg(_ source: CGImageSource, _ maxDimension: CGFloat, _ quality: CGFloat) -> Data? {
		guard let image = NotePicture.thumbnail(source, maxPixels: maxDimension) else { return nil }
		let data = NSMutableData()
		guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
		CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
		return CGImageDestinationFinalize(destination) ? data as Data : nil
	}
}
