import Foundation

enum MediaReferenceResolver {
	static let mediaScheme = "media:"
	static let defaultAppGroupIdentifier = "group.com.deruloop.Konuq"

	static func appGroupIdentifier() -> String {
		let raw = (Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String)?
			.trimmingCharacters(in: .whitespacesAndNewlines)
		if let raw, raw.isEmpty == false { return raw }
		return defaultAppGroupIdentifier
	}

	/// Asking the system for the shared folder is slow, and every photo needs it.
	private static let directory: URL = (FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier())
		?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!).appendingPathComponent("NoteMedia", isDirectory: true)

	/// The folder for media, made if it is not there.
	static func mediaDirectory() -> URL {
		try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		return directory
	}

	static func makeMediaReference(filename: String) -> String {
		mediaScheme + filename
	}

	static let assetScheme = "phasset:"
	private static let videoMark = "#video"
	private static let videoExtensions: Set<String> = ["mov", "mp4", "m4v", "avi", "3gp", "mpg", "mpeg"]

	/// A reference that says it is a video, for the ones whose name does not.
	static func videoReference(_ reference: String) -> String { isVideo(reference) ? reference : reference + videoMark }

	static func isVideo(_ reference: String) -> Bool {
		reference.hasSuffix(videoMark) || videoExtensions.contains((reference as NSString).pathExtension.lowercased())
	}

	/// The photo library's name for the item, when the reference points there.
	static func assetIdentifier(from reference: String) -> String? {
		guard reference.hasPrefix(assetScheme) else { return nil }
		let id = reference.dropFirst(assetScheme.count).components(separatedBy: "#")[0]
		return id.isEmpty ? nil : id
	}

	static func localFileURL(from reference: String) -> URL? {
		let reference = reference.hasSuffix(videoMark) ? String(reference.dropLast(videoMark.count)) : reference
		if reference.hasPrefix(mediaScheme) {
			let filename = String(reference.dropFirst(mediaScheme.count))
			guard filename.isEmpty == false else { return nil }
			return directory.appendingPathComponent(filename)
		}
		if let url = URL(string: reference), url.isFileURL {
			return url
		}
		if reference.hasPrefix("/") {
			return URL(fileURLWithPath: reference)
		}
		return nil
	}
}

