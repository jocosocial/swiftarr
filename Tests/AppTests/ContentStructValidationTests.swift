import XCTVapor
@testable import swiftarr

// Tests for content-creation request validation and lightweight Content response encoding.
class ContentStructValidationTests: XCTestCase {

	private let decoder = ValidatingJSONDecoder()

	private func validationErrors<T: Decodable>(_ type: T.Type, _ json: String) throws -> [String] {
		let data = json.data(using: .utf8)!
		let result = try decoder.validate(type, from: data)
		return result?.validationFailures.map { $0.errorString } ?? []
	}

	private let validFirstPost = #"{"text":"hello","images":[],"postAsModerator":false,"postAsTwitarrTeam":false}"#

	// MARK: - PostReactionData

	func testPostReaction_AcceptsUnicodeAndCustomEmoji() throws {
		XCTAssertEqual(try PostReactionData(reaction: "👍").validatedReaction(), "👍")
		XCTAssertThrowsError(try PostReactionData(reaction: " 👍 ").validatedReaction())
		XCTAssertEqual(try PostReactionData(reaction: ":arr:").validatedReaction(), ":arr:")
	}

	func testPostReaction_AcceptsEveryKindOfSingleEmoji() throws {
		// Skin tone, ZWJ family, flag, subdivision flag, keycap, text-default emoji, and a hyphenated custom emoji.
		for emoji in ["👍🏽", "👨‍👩‍👧‍👦", "🇨🇦", "🏴󠁧󠁢󠁳󠁣󠁴󠁿", "1️⃣", "#️⃣", "☺️", "©️", ":back-deck-juice:"] {
			XCTAssertNoThrow(try PostReactionData(reaction: emoji).validatedReaction(), emoji)
		}
	}

	func testPostReaction_AcceptsStandardMultiPartEmoji() {
		// A selector before a joiner, two joined selector sequences, joined people with skin tones, the longest
		// standard emoji (a kiss between two people with skin tones), and a keycap without a selector.
		for emoji in ["❤️‍🔥", "👁️‍🗨️", "🧑🏽‍🤝‍🧑🏻", "👩🏽‍❤️‍💋‍👨🏻", "1⃣"] {
			XCTAssertNoThrow(try PostReactionData(reaction: emoji).validatedReaction(), emoji)
		}
	}

	/// The website's picker must never offer an emoji the server refuses.
	func testPostReaction_AcceptsEveryEmojiTheWebPickerOffers() throws {
		struct PickerEmoji: Decodable {
			struct Skin: Decodable {
				let emoji: String
			}
			let emoji: String
			let skins: [Skin]?
		}
		let dataURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
			.deletingLastPathComponent()
			.appendingPathComponent("Sources/swiftarr/Resources/Assets/public/emoji/data.json")
		let entries = try JSONDecoder().decode([PickerEmoji].self, from: Data(contentsOf: dataURL))
		let offered = entries.flatMap { [$0.emoji] + ($0.skins ?? []).map(\.emoji) }
		XCTAssertGreaterThan(offered.count, 3000)
		let refused = offered.filter { (try? PostReactionData(reaction: $0).validatedReaction()) == nil }
		XCTAssertEqual(refused, [])
	}

	func testPostReaction_RejectsInvisiblePadding() {
		// Each would render like an emoji the user can already send, padded with scalars that combine with nothing.
		let padded = [
			"👍\u{FE0F}\u{FE0F}",  // a second presentation selector
			"👍\u{200D}\u{FE0F}",  // a joiner with no emoji after it
			"👍\u{200D}",  // a trailing joiner
			"👍🏽🏽",  // a second skin tone
			"\u{1F3F4}\u{E0067}\u{E0062}",  // a subdivision flag that is never closed
			"👍\u{E0067}\u{E007F}",  // tag characters after something other than the black flag
			"\u{FE0F}\u{20E3}",  // a keycap with no key
		]
		for value in padded {
			XCTAssertThrowsError(try PostReactionData(reaction: value).validatedReaction(), value.debugDescription)
		}
		// A well-formed tag sequence that runs past the scalar limit.
		let longFlag = "\u{1F3F4}" + String(repeating: "\u{E0067}", count: 15) + "\u{E007F}"
		XCTAssertThrowsError(try PostReactionData(reaction: longFlag).validatedReaction())
	}

	func testPostReaction_RejectsAnythingThatIsNotOneEmoji() {
		// Words, an unknown token, bare digits and punctuation (emoji only as keycaps), two emoji, emoji with text.
		for value in ["lol", "nope!", ":notanemoji:", "1", "#", "*", "42", "👍👍", "👍a", "a👍", "<b>", "é"] {
			XCTAssertThrowsError(try PostReactionData(reaction: value).validatedReaction(), value)
		}
	}

	func testPostReaction_LimitAllowsTenAndRefusesTheEleventh() {
		XCTAssertEqual(PostReactionData.maxReactionsPerUserPerPost, 10)
		XCTAssertNoThrow(try PostReactionData.guardBelowReactionLimit(9))
		XCTAssertThrowsError(try PostReactionData.guardBelowReactionLimit(10))
	}

	func testPostReaction_RejectsBlankWhitespaceAndOversizedValues() {
		XCTAssertThrowsError(try PostReactionData(reaction: " \n ").validatedReaction())
		XCTAssertThrowsError(try PostReactionData(reaction: "two words").validatedReaction())
		XCTAssertThrowsError(try PostReactionData(reaction: String(repeating: "a", count: 65)).validatedReaction())
	}

	// MARK: - ForumCreateData

	func testForumCreate_Valid() throws {
		let json = #"{"title":"My Forum","firstPost":\#(validFirstPost)}"#
		XCTAssertEqual(try validationErrors(ForumCreateData.self, json), [])
	}

	func testForumCreate_TitleTooShort() throws {
		let json = #"{"title":"x","firstPost":\#(validFirstPost)}"#
		let errs = try validationErrors(ForumCreateData.self, json)
		XCTAssertTrue(errs.contains("forum title has a 2 character minimum"), "errs=\(errs)")
	}

	func testForumCreate_TitleTooLong() throws {
		let title = String(repeating: "a", count: 101)
		let json = #"{"title":"\#(title)","firstPost":\#(validFirstPost)}"#
		let errs = try validationErrors(ForumCreateData.self, json)
		XCTAssertTrue(errs.contains("forum title has a 100 character limit"), "errs=\(errs)")
	}

	// MARK: - NoteCreateData

	func testNoteCreate_Valid() throws {
		XCTAssertEqual(try validationErrors(NoteCreateData.self, #"{"note":"hi"}"#), [])
	}

	func testNoteCreate_Empty() throws {
		let errs = try validationErrors(NoteCreateData.self, #"{"note":""}"#)
		XCTAssertTrue(errs.contains("post text cannot be empty."), "errs=\(errs)")
	}

	func testNoteCreate_TooLong() throws {
		let long = String(repeating: "a", count: 1000)
		let errs = try validationErrors(NoteCreateData.self, #"{"note":"\#(long)"}"#)
		XCTAssertTrue(errs.contains(where: { $0.contains("over the 1000 character limit") }), "errs=\(errs)")
	}

	func testNoteCreate_TooManyLines() throws {
		// 26 lines (25 newlines) — over the 25-line limit. Use JSON-escaped \n.
		let lines = (1...26).map { "L\($0)" }.joined(separator: "\\n")
		let errs = try validationErrors(NoteCreateData.self, #"{"note":"\#(lines)"}"#)
		XCTAssertTrue(errs.contains("posts are limited to 25 lines of text"), "errs=\(errs)")
	}

	func testNoteCreate_CRLFNormalizedBeforeLineCount() throws {
		// Spec: \r\n is normalized to \r before counting lines, so this is 25 lines, not 50.
		let segments = (1...25).map { "L\($0)" }.joined(separator: "\\r\\n")
		let errs = try validationErrors(NoteCreateData.self, #"{"note":"\#(segments)"}"#)
		// Should NOT trip the 25-line limit.
		XCTAssertFalse(errs.contains("posts are limited to 25 lines of text"), "errs=\(errs)")
	}

	// MARK: - PostContentData

	func testPostContent_Valid() throws {
		let errs = try validationErrors(PostContentData.self, #"{"text":"hello","images":[],"postAsModerator":false,"postAsTwitarrTeam":false}"#)
		XCTAssertEqual(errs, [])
	}

	func testPostContent_Empty() throws {
		let errs = try validationErrors(PostContentData.self, #"{"text":"","images":[],"postAsModerator":false,"postAsTwitarrTeam":false}"#)
		XCTAssertTrue(errs.contains("post text cannot be empty."), "errs=\(errs)")
	}

	func testPostContent_TextTooLong() throws {
		let long = String(repeating: "a", count: 2048)
		let errs = try validationErrors(PostContentData.self, #"{"text":"\#(long)","images":[],"postAsModerator":false,"postAsTwitarrTeam":false}"#)
		XCTAssertTrue(errs.contains(where: { $0.contains("over the 2048 character limit") }), "errs=\(errs)")
	}

	func testPostContent_TooManyImages() throws {
		let nineImages = (1...9).map { _ in #"{"filename":null,"image":null}"# }.joined(separator: ",")
		let json = #"{"text":"hi","images":[\#(nineImages)],"postAsModerator":false,"postAsTwitarrTeam":false}"#
		let errs = try validationErrors(PostContentData.self, json)
		XCTAssertTrue(errs.contains("posts are limited to 8 image attachments"), "errs=\(errs)")
	}

	func testPostContent_TooManyLines() throws {
		let lines = (1...26).map { "L\($0)" }.joined(separator: "\\n")
		let errs = try validationErrors(PostContentData.self, #"{"text":"\#(lines)","images":[],"postAsModerator":false,"postAsTwitarrTeam":false}"#)
		XCTAssertTrue(errs.contains("posts are limited to 25 lines of text"), "errs=\(errs)")
	}

	func testPostContent_OmittedModeratorFlagsDecodeAsFalse() throws {
		let data = #"{"text":"hello","images":[]}"#.data(using: .utf8)!
		let post = try decoder.decode(PostContentData.self, from: data)
		XCTAssertFalse(post.postAsModerator)
		XCTAssertFalse(post.postAsTwitarrTeam)
	}

	func testPostContent_PresentModeratorFlagsAreRespected() throws {
		let data = #"{"text":"hello","images":[],"postAsModerator":true,"postAsTwitarrTeam":true}"#.data(using: .utf8)!
		let post = try decoder.decode(PostContentData.self, from: data)
		XCTAssertTrue(post.postAsModerator)
		XCTAssertTrue(post.postAsTwitarrTeam)
	}

	func testPostContent_BothModeratorFlagsAreRejected() throws {
		let errs = try validationErrors(
			PostContentData.self,
			#"{"text":"hello","images":[],"postAsModerator":true,"postAsTwitarrTeam":true}"#
		)
		XCTAssertTrue(errs.contains("cannot post as both @moderator and @TwitarrTeam"), "errs=\(errs)")
	}

	func testForumCreate_BothModeratorFlagsOnFirstPostAreRejected() throws {
		let json = #"{"title":"My Forum","firstPost":{"text":"hello","images":[],"postAsModerator":true,"postAsTwitarrTeam":true}}"#
		let errs = try validationErrors(ForumCreateData.self, json)
		XCTAssertTrue(errs.contains("cannot post as both @moderator and @TwitarrTeam"), "errs=\(errs)")
	}

	// MARK: - ClientSettingsData

	func testClientSettings_EncodesMaxImageSize() throws {
		let settings = ClientSettingsData(installationID: "test-installation")
		let data = try JSONEncoder().encode(settings)
		let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

		XCTAssertEqual(json["maxImageSize"] as? Int, Settings.shared.maxImageSize)
	}

	func testClientSettings_EncodesPhotostreamUploadRateLimit() throws {
		let settings = ClientSettingsData(installationID: "test-installation")
		let data = try JSONEncoder().encode(settings)
		let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

		XCTAssertEqual(json["photostreamUploadRateLimit"] as? Int, Settings.shared.photostreamUploadRateLimit)
		XCTAssertEqual(json["photostreamUploadRateLimit"] as? Int, 300)
	}

	// MARK: - ImageUploadData

	func testImageUploadData_EmptyFilenameBecomesNil() {
		// Unused photo-form slots submit filename="" -- it must not be stored as a real image.
		XCTAssertNil(ImageUploadData("").filename)
		XCTAssertNil(ImageUploadData(nil).filename)
	}

	func testImageUploadData_RealFilenamePreserved() {
		XCTAssertEqual(ImageUploadData("photo.jpg").filename, "photo.jpg")
	}
}
