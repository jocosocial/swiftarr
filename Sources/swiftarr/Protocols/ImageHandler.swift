import Vapor
import FileType

/// The type of model for which an `ImageHandler` is processing. This defines the size of the thumbnail produced.
enum ImageUsage: String {
	/// The image is for a `ForumPost`.
	case forumPost
	/// The image is for a `Twarrt`
	case twarrt
	/// The image is for a `FezPost`
	case fezPost
	/// The image is for a `User`'s profile.
	case userProfile
	/// The image is for a `DailyTheme`.
	case dailyTheme
	/// The image is for a `StreamPhoto`.
	case photostream
	/// The image is for a `QuartermasterItem`.
	case quartermasterItem
	/// The image is for a `ClientApp`.
	case clientApp
	/// The images is for a `Hunt`.
	case hunt
}

/// Internally, the Image Handler stores images at multiple sizes upon image upload. The exact sizes stored for each sizeGroup
/// may vary based on `ImageUsage`. Request images at roughly the size you need.
enum ImageSizeGroup: String {
	case thumbnail = "thumb"
//	case medium
	case full = "full"

	case archive = "archive"
}

/// The error reason shown when an uploaded image exceeds the size limit.
func imageTooLargeReason(maxBytes: Int) -> String {
	"Image too large. Size limit is \(maxBytes / (1024 * 1024)) MiB."
}

/// The extensions image files are stored with. `getImagePath` stores any other extension as "jpg".
let storedImageExtensions: Set<String> = ["bmp", "gif", "jpg", "png", "tiff", "webp"]

/// The extension an image with extension `ext` is stored with.
func storedImageExtension(_ ext: String) -> String {
	storedImageExtensions.contains(ext) ? ext : "jpg"
}

/// Whether `filename` has the form of a name the server generates for an uploaded image: a UUID plus an extension
/// images are stored with. Use this before building a file path from a filename that came from outside
/// the database, such as an import file.
func isServerImageFilename(_ filename: String) -> Bool {
	let parts = filename.split(separator: ".", omittingEmptySubsequences: false)
	guard parts.count == 2, UUID(uuidString: String(parts[0])) != nil else {
		return false
	}
	return storedImageExtension(String(parts[1])) == parts[1]
}

/// Returns the file system path for the given image filename. Makes sure all image directories in the path exist.
///
/// Currently, this fn returns paths in the form:
///		<WorkingDir>/images/<full/thumb>/<xx>/<filename>.jpg
/// where "xx" is the first 2 characters of the filename.
func getImagePath(for image: String, format: String? = nil, usage: ImageUsage, size: ImageSizeGroup) throws -> URL {
	let baseImagesDirectory = Settings.shared.userImagesRootPath
	// Determine format extension to use. Caller can force a format with the 'format' parameter.
	let imageFormat = storedImageExtension(format ?? URL(fileURLWithPath: image).pathExtension)

	// Strip extension and any other gunk off the filename. Eject if two extensions detected (.php.jpg, for example).
	let noFiletype = URL(fileURLWithPath: image).deletingPathExtension()
	if noFiletype.pathExtension.count > 0 {
		throw Abort(.badRequest, reason: "Malformed image filename.")
	}
	let filename = noFiletype.lastPathComponent

	if let _ = UUID(filename) {
		let subDirName = String(image.prefix(2))
		let subDir = baseImagesDirectory.appendingPathComponent(size.rawValue)
				.appendingPathComponent(subDirName)
		if !FileManager().fileExists(atPath: subDir.path) {
			try FileManager().createDirectory(atPath: subDir.path, withIntermediateDirectories: true)
		}
		let fileURL = subDir.appendingPathComponent(filename + "." + imageFormat)
		return fileURL
	}
	let staticBase = baseImagesDirectory.appendingPathComponent("staticImages")
	if !FileManager().fileExists(atPath: staticBase.path) {
		try FileManager().createDirectory(atPath: staticBase.path, withIntermediateDirectories: true)
	}
	let fileURL = staticBase.appendingPathComponent(filename + "." + imageFormat)
	return fileURL
}

/// Returns true when the image data is a format that can carry animation (GIF or WebP).
func isAnimatableFormat(_ data: Data) -> Bool {
	switch FileType.detect(in: data, matching: .image)?.type {
	case .gif, .webp: return true
	default: return false
	}
}

/// Returns true when the data is a PNG whose animation control chunk declares more than one frame.
func isMultiFrameAPNG(_ data: Data) -> Bool {
	data.withUnsafeBytes { bytes in
		guard bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else {
			return false
		}
		func readUInt32(at offset: Int) -> Int {
			bytes[offset..<(offset + 4)].reduce(0) { $0 << 8 | Int($1) }
		}
		// Each chunk is a 4-byte length, a 4-byte type, the contents, and a 4-byte CRC.
		var offset = 8
		while offset + 12 <= bytes.count {
			let type = bytes[(offset + 4)..<(offset + 8)]
			if type.elementsEqual("acTL".utf8) {
				return readUInt32(at: offset + 8) > 1
			}
			// The animation control chunk is only valid before the image data.
			if type.elementsEqual("IDAT".utf8) {
				return false
			}
			offset += readUInt32(at: offset) + 12
		}
		return false
	}
}

/// Returns true when the data is an AVIF or HEIC image sequence, going by the major brand in its file header.
func isHEIFSequence(_ data: Data) -> Bool {
	let header = data.prefix(12)
	guard header.count == 12, header.dropFirst(4).prefix(4).elementsEqual("ftyp".utf8) else {
		return false
	}
	return ["avis", "hevc", "hevx", "msf1"].contains { header.suffix(4).elementsEqual($0.utf8) }
}

/// Detects the file extension for image data. Returns "jpg" for unrecognized formats.
func detectExtension(_ data: Data) -> String {
	FileType.detect(in: data, matching: .image)?.ext ?? "jpg"
}

/// Loads an image from data, auto-detecting format and applying EXIF rotation.
/// Alpha is preserved — flattening only happens at JPEG export sites, since PNG/GIF/WebP
/// outputs can carry transparency.
/// - Parameter data: The image data to load
/// - Returns: The loaded image, ready for processing
func loadImageFromData(_ data: Data) throws -> SwiftarrImage {
	return try SwiftarrImage(data: data)
}

/// Resizes an image to thumbnail size and encodes it in the requested format.
/// Returns nil if resize fails. JPEG output flattens any alpha onto a white background;
/// PNG/GIF/WebP outputs preserve transparency.
func thumbnailData(from image: SwiftarrImage, format: String) throws -> Data? {
	guard let thumbnail = image.resizedTo(height: Settings.shared.imageThumbnailSize) else {
		return nil
	}
	switch format {
	case "png": return try thumbnail.exportAsPNG()
	case "gif": return try thumbnail.exportAsGIF()
	case "webp": return try thumbnail.exportAsWebP(quality: 90)
	default:
		let opaque = thumbnail.flattened() ?? thumbnail
		return try opaque.exportAsJPEG(quality: 90)
	}
}

/// Creates a thumbnail from an image and writes it to disk in the specified format.
/// Silently skips thumbnail creation if resize fails, matching the original behavior.
/// - Parameters:
///   - image: The source image to create a thumbnail from
///   - thumbPath: The file path where the thumbnail should be saved
///   - format: The output format extension ("jpg", "png", etc.)
///   - logger: Used to report a failed resize
/// - Throws: Errors from export or file write operations
func createThumbnail(from image: SwiftarrImage, to thumbPath: URL, format: String, logger: Logger) throws {
	guard let data = try thumbnailData(from: image, format: format) else {
		logger.error("Failed to generate thumbnail: image.resizedTo returned nil for path \(thumbPath.path)")
		return
	}
	try data.write(to: thumbPath)
}

/// Validates, processes and stores one image: full-size and thumbnail versions, in the image store. Returns the stored filename.
///
/// This is the single place image processing happens, shared by uploads (`processImage`) and anything that needs to store an image
/// without a `Request`, such as migrations that seed records with images. The format is detected from the data's contents, not any
/// filename. PNG/GIF/WebP are kept in their own format when unmodified; everything else (JPEG, HEIC, AVIF, ...) and anything we had
/// to resize or crop is re-encoded as a JPEG, so the stored bytes always match the stored filename's extension.
///
/// This is synchronous and does blocking file and image work, so request handlers should call it from a thread pool.
func processImageData(_ data: Data, usage: ImageUsage, logger: Logger) throws -> String {
	guard data.count < Settings.shared.maxImageSize else {
		throw Abort(.badRequest, reason: imageTooLargeReason(maxBytes: Settings.shared.maxImageSize))
	}
	// Photostream photos must be stills. libvips can't report animation for image sequences (which it may fail to load at all)
	// or APNGs, so those are detected from the file's bytes, before loading.
	let animatedPhotostreamReason = "Photostream photos cannot be animated."
	if usage == .photostream && (isHEIFSequence(data) || isMultiFrameAPNG(data)) {
		throw Abort(.badRequest, reason: animatedPhotostreamReason)
	}
	var image = try loadImageFromData(data)
	if usage == .photostream && image.isAnimated {
		throw Abort(.badRequest, reason: animatedPhotostreamReason)
	}
	var imageWasModified = false

	// Disallow images with an aspect ratio > 10:1, as they're too often malicious (even if by 'malicious' it means
	// "ha ha you have to scroll past this"). Also disallow extremely large widths and heights.
	let sourceSize = image.size
	if sourceSize.width > 10000 || sourceSize.height > 10000 {
		throw ImageError.invalidImage(reason: "Image dimensions too large")
	}
	let aspectRatio = Double(sourceSize.width) / Double(sourceSize.height)
	if aspectRatio < 0.1 || aspectRatio > 10.0 {
		throw ImageError.invalidImage(reason: "Invalid image aspect ratio. ")
	}

	// Photostream photos must be square. Reject rather than crop, so the client decides what gets cut off.
	if usage == .photostream && sourceSize.width != sourceSize.height {
		throw Abort(.badRequest, reason: "Photostream photos must be square (1:1 aspect ratio).")
	}

	// attempt to crop to square if profile image
	if usage == .userProfile {
		imageWasModified = true
		if image.size.height != image.size.width {
			let size = min(image.size.height, image.size.width)
			var cropOrigin: Point
			if image.size.height > image.size.width {
				cropOrigin = Point(x: 0, y: (image.size.height - size) / 2)
			} else {
				cropOrigin = Point(x: (image.size.width - size) / 2, y: 0)
			}
			let square = Rectangle(point: cropOrigin, size: Size(width: size, height: size))
			if let croppedImage = image.cropped(to: square) {
				image = croppedImage
			}
		}
	}

	// Resize if the image is over our size limit. Iphone 11 Pro Max has a scren size of 1242x2688 pixels.
	// A 4:3 portrait photo at 1536x2048 would downscale slightly to 1242x1656. 2K should therefore
	// be a reasonable size limit.
	if image.size.height > 2048 || image.size.width > 2048 {
		imageWasModified = true
		let resizeAmt: Double = 2048.0 / Double(max(image.size.height, image.size.width))
		if let resizedImage = image.resizedTo(width: Int(Double(image.size.width) * resizeAmt),
				height: Int(Double(image.size.height) * resizeAmt)) {
			image = resizedImage
		}
	}

	// If animated images are disabled, GIF/WebP must be re-encoded as JPEG
	let isAnimatable = isAnimatableFormat(data)
	if isAnimatable && !Settings.shared.allowAnimatedImages {
		imageWasModified = true
	}

	// Always re-encode JPEGs — autorot already applied the EXIF orientation to
	// the in-memory image, but the original bytes still carry the old tag.
	// Saving original JPEG bytes would cause sideways display in some viewers.
	// Also re-encode HEIC/AVIF/JXL — these aren't web-native formats and can't
	// be served directly to browsers or the app.
	let detectedExt = detectExtension(data)
	let needsReencode = !["png", "gif", "webp"].contains(detectedExt)
	if needsReencode {
		imageWasModified = true
	}

	// Determine output format. If the image wasn't modified, preserve the original
	// format (PNG stays PNG, GIF stays GIF, etc). Modified images become JPEG.
	let outputFormat = imageWasModified ? "jpg" : detectedExt

	// ensure directories exist
	let name = UUID().uuidString
	// Thumbnail must use the same extension as the full image because the UI
	// looks up thumbnails by the stored filename (UUID.ext).
	let fullPath = try getImagePath(for: name, format: outputFormat, usage: usage, size: .full)
	let thumbPath = try getImagePath(for: name, format: outputFormat, usage: usage, size: .thumbnail)

	// save full image — preserve original bytes if unmodified, re-encode as JPEG otherwise.
	// JPEG can't carry alpha; flatten any transparency onto white so transparent regions
	// don't composite onto JPEG's default black.
	if imageWasModified {
		let opaque = image.flattened() ?? image
		let imageData = try opaque.exportAsJPEG(quality: 90)
		try imageData.write(to: fullPath)
	} else {
		try data.write(to: fullPath)
	}

	// save thumbnail — animated formats get resized with all frames preserved
	if isAnimatable && !imageWasModified && Settings.shared.allowAnimatedImages {
		let isGIF = outputFormat == "gif"
		let thumbData = try SwiftarrImage.animatedThumbnail(
			from: data, height: Settings.shared.imageThumbnailSize, isGIF: isGIF)
		try thumbData.write(to: thumbPath)
	} else {
		try createThumbnail(from: image, to: thumbPath, format: outputFormat, logger: logger)
	}
	return fullPath.lastPathComponent
}
extension APIRouteCollection {
	/// Takes an an array of `ImageUploadData` as input. Some of the input elements may be new image Data that needs procssing;
	/// some of the input elements may refer to already-processed images in our image store. Once all the ImageUploadData elements are processed,
	/// returns a `[String]` containing the filenames where al the images are stored. The use case here is for editing existing content with
	/// image attachments in a way that prevents re-uploading of photos that are already on the server.
	///
	/// - Parameters:
	///   - images: The  images in `ImageUploadData` format.
	///   - usage: The type of model using the image content.
	///   - maxImages: Maximum number of images allowed. Defaults to 4 for backward compatibility.
	///	- req: The incoming `Request`, on which this processing must run.
	/// - Returns: The generated names of the stored files.
	func processImages(_ images: [ImageUploadData], usage: ImageUsage, maxImages: Int = 4, existing: [String] = [],
			on req: Request) async throws -> [String] {
		return try await processImagesTracked(images, usage: usage, maxImages: maxImages, existing: existing, on: req).filenames
	}

	/// Like `processImages`, but also reports which of the returned filenames were newly written by this call, as opposed to being
	/// existing filenames that were passed through. Callers that go on to write the filenames to the database use this to know which
	/// files to delete if that write fails. If processing fails partway through, files already written by this call are deleted before the error is rethrown.
	func processImagesTracked(_ images: [ImageUploadData], usage: ImageUsage, maxImages: Int = 4, existing: [String] = [],
			on req: Request) async throws -> (filenames: [String], created: [String])
	{
		guard images.count <= maxImages else {
			throw Abort(.badRequest, reason: "Too many image attachments")
		}
		var savedImageNames = [String]()
		var createdImageNames = [String]()
		do {
			for image in images {
				// An empty value on either half means the slot holds nothing, not that it holds something
				// empty. A zero-byte image especially must not count as present, or it shadows the filename
				// beside it and the caller loses a photo the content already had.
				if let imageData = image.image, !imageData.isEmpty {
					if let name = try await processImage(data: imageData, usage: usage, on: req) {
						savedImageNames.append(name)
						createdImageNames.append(name)
					}
				}
				else if let filename = image.filename, !filename.isEmpty {
					try guardExistingImage(filename, in: existing)
					savedImageNames.append(filename)
				}
			}
		}
		catch {
			deleteImageFiles(createdImageNames, on: req)
			throw error
		}
		return (savedImageNames, createdImageNames)
	}

	/// Processes the images, then runs `body` with the resulting filenames. `body` should contain the database transaction that stores
	/// the filenames and nothing that must not be undone--if it throws, the image files this call newly wrote are deleted so a failed
	/// request leaves nothing on disk. Run side effects that can't be rolled back (notifications, sockets) after this returns.
	func withProcessedImages<T>(_ images: [ImageUploadData], usage: ImageUsage, maxImages: Int = 4, existing: [String] = [],
			on req: Request, _ body: ([String]) async throws -> T) async throws -> T {
		let processed = try await processImagesTracked(images, usage: usage, maxImages: maxImages, existing: existing, on: req)
		do {
			return try await body(processed.filenames)
		}
		catch {
			deleteImageFiles(processed.created, on: req)
			throw error
		}
	}

	/// Deletes the full-size and thumbnail files for images that were written but never referenced by committed data.
	/// Failures are logged and otherwise ignored; an orphaned file is no worse than before this call.
	func deleteImageFiles(_ filenames: [String], on req: Request) {
		for filename in filenames {
			for size in [ImageSizeGroup.full, ImageSizeGroup.thumbnail] {
				do {
					try FileManager().removeItem(at: getImagePath(for: filename, usage: .twarrt, size: size))
				}
				catch {
					req.logger.debug("could not delete orphaned image \(filename): \(error)")
				}
			}
		}
	}

	/// Throws unless `filename` is one of `existing`, the images already on the content being created or edited.
	///
	/// Uploads may name an existing image instead of sending image data, so that edits can keep a photo the content
	/// already has. Any other filename is refused: stored names are later used to build file paths (replacing an image
	/// archives the old file) and are written into pages, so they must only ever be names the server generated for this content.
	func guardExistingImage(_ filename: String, in existing: [String?]) throws {
		guard existing.contains(filename) else {
			throw Abort(.badRequest, reason: "Image filename doesn't match an image already on this content.")
		}
	}

	/// Takes an optional image in Data form as input, produces full and thumbnail JPEG vrsions,
	/// places both the thumbnail and full image in their respective directories, and returns the
	/// generated name of the file on success, an empty string otherwise.
	///
	/// - Parameters:
	///   - data: The uploaded image in `Data` format.
	///   - usage: The type of model using the image content.
	///	- req: The incoming `Request`, on which this processing must run.
	/// - Returns: The generated name of the stored file, or nil.
	func processImage(data: Data?, usage: ImageUsage, on req: Request) async throws -> String? {
		guard let data = data, !data.isEmpty else {
			// Not an error, just nothing to do.
			return nil
		}

		// For debugging. Saves the uploaded image to the /images directory. Useful when you need to
		// see the image as it gets uploaded, which may not be the same as the image on the client device,
		// nor is it the same as the image we save. Replace the test with whatever criteria needed to catch
		// the file you're looking for.
//			if false {
//				let p = URL(fileURLWithPath: DirectoryConfiguration.detect().workingDirectory)
//						.appendingPathComponent("images").appendingPathComponent("testfile.jpg")
//				try? data.write(to: p)
//			}

		let logger = req.logger
		return try await req.application.threadPool.runIfActive(eventLoop: req.eventLoop) {
			try processImageData(data, usage: usage, logger: logger)
		}.get()
	}

	// Generate a thumbnail for the given image (by full path). Currently used in `copyImage`
	// as part of the bulk user import process. Now uses shared helper functions with `processImage`.
	func regenerateThumbnail(for imageSource: URL, on req: Request) async throws {
		let imageName = imageSource.lastPathComponent
		let logger = req.logger
		return try await req.application.threadPool.runIfActive(eventLoop: req.eventLoop) {
			let data = try Data(contentsOf: imageSource)
			let image = try loadImageFromData(data)

			let destinationDir = Settings.shared.userImagesRootPath
					.appendingPathComponent(ImageSizeGroup.thumbnail.rawValue)
					.appendingPathComponent(String(imageName.prefix(2)))
			// Testing this requires wiping out the thumbnail directory.
			if (!FileManager.default.fileExists(atPath: destinationDir.path)) {
				try FileManager.default.createDirectory(at: destinationDir, withIntermediateDirectories: true)
			}
			let thumbPath = destinationDir.appendingPathComponent(imageName)

			let format = URL(fileURLWithPath: imageName).pathExtension.lowercased()
			try createThumbnail(from: image, to: thumbPath, format: format, logger: logger)
		}.get()
	}

	/// Archives an image that is no longer needed other than for accountability tracking, by
	/// removing the full-sized image and moving the thumbnail into the `archive/` subdirectory
	/// of the provided base image directory.
	///
	/// This is a synchronous operation, until such time as we can use SwiftNIO 2's asynchronous
	/// file I/O.
	///
	/// - Parameters:
	///   - image: The filename of the image.
	///   - imageDir: The base image directory path for the image's context.
	func archiveImage(_ image: String, on req: Request) {
		do {
			// remove existing full image
			let fullURL = try getImagePath(for: image, usage: .twarrt , size: .full)
			try FileManager().removeItem(at: fullURL)

			// move thumbnail
			let thumbnailURL = try getImagePath(for: image, usage: .twarrt , size: .thumbnail)
			let archiveURL = try getImagePath(for: image, usage: .twarrt , size: .archive)
			try FileManager().moveItem(at: thumbnailURL, to: archiveURL)

		} catch let error {
			req.logger.debug("could not archive image: \(error)")
		}
	}
}
