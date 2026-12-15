import Foundation
import Testing
@testable import swiftarr

// Tests for content-creation request validation and lightweight Content response encoding.
class ContentStructValidationTests {

	private let decoder = ValidatingJSONDecoder()

	private func validationErrors<T: Decodable>(_ type: T.Type, _ json: String) throws -> [String] {
		let data = json.data(using: .utf8)!
		let result = try decoder.validate(type, from: data)
		return result?.validationFailures.map { $0.errorString } ?? []
	}

	private let validFirstPost = #"{"text":"hello","images":[],"postAsModerator":false,"postAsTwitarrTeam":false}"#

	// MARK: - PostReactionData

	@Test
	func testPostReaction_AcceptsUnicodeAndCustomEmoji() throws {
		#expect(try PostReactionData(reaction: "👍").validatedReaction() == "👍")
		#expect(throws: (any Error).self) { try PostReactionData(reaction: " 👍 ").validatedReaction() }
		#expect(try PostReactionData(reaction: ":arr:").validatedReaction() == ":arr:")
	}

	// Skin tone, ZWJ family, flag, subdivision flag, keycap, text-default emoji, and a hyphenated custom emoji.
	static let singleEmojiList = ["👍🏽", "👨‍👩‍👧‍👦", "🇨🇦", "🏴󠁧󠁢󠁳󠁣󠁴󠁿", "1️⃣", "#️⃣", "☺️", "©️", ":back-deck-juice:"]

	@Test(arguments: singleEmojiList)
	func testPostReaction_AcceptsEveryKindOfSingleEmoji(emoji: String) throws {
		try PostReactionData(reaction: emoji).validatedReaction()
	}

	// A selector before a joiner, two joined selector sequences, joined people with skin tones, the longest
	// standard emoji (a kiss between two people with skin tones), and a keycap without a selector.
	static let multiPartEmoji = ["❤️‍🔥", "👁️‍🗨️", "🧑🏽‍🤝‍🧑🏻", "👩🏽‍❤️‍💋‍👨🏻", "1⃣"]

	@Test(arguments: multiPartEmoji)
	func testPostReaction_AcceptsStandardMultiPartEmoji(emoji: String) throws {
		let _ = try PostReactionData(reaction: emoji).validatedReaction()
	}

	/// The website's picker must never offer an emoji the server refuses.
	@Test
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
		#expect(offered.count >= 3000)
		offered.forEach { reaction in #expect(throws: Never.self) { try PostReactionData(reaction: reaction).validatedReaction() } }
	}

	// Each would render like an emoji the user can already send, padded with scalars that combine with nothing.
	static let padded = [
		"👍\u{FE0F}\u{FE0F}",  // a second presentation selector
		"👍\u{200D}\u{FE0F}",  // a joiner with no emoji after it
		"👍\u{200D}",  // a trailing joiner
		"👍🏽🏽",  // a second skin tone
		"\u{1F3F4}\u{E0067}\u{E0062}",  // a subdivision flag that is never closed
		"👍\u{E0067}\u{E007F}",  // tag characters after something other than the black flag
		"\u{FE0F}\u{20E3}",  // a keycap with no key
		
		// A well-formed tag sequence that runs past the scalar limit.
		"\u{1F3F4}" + String(repeating: "\u{E0067}", count: 15) + "\u{E007F}"
	]

	@Test(arguments: padded)
	func testPostReaction_RejectsInvisiblePadding(value: String) {
		#expect(throws: (any Error).self) { try PostReactionData(reaction: value).validatedReaction()}
	}

	// Words, an unknown token, bare digits and punctuation (emoji only as keycaps), two emoji, emoji with text.
	static let notEmoji = ["lol", "nope!", ":notanemoji:", "1", "#", "*", "42", "👍👍", "👍a", "a👍", "<b>", "é"]

	@Test(arguments: notEmoji)
	func testPostReaction_RejectsAnythingThatIsNotOneEmoji(value: String) {
		#expect(throws: (any Error).self) { try PostReactionData(reaction: value).validatedReaction() }
	}

	@Test
	func testPostReaction_LimitAllowsTenAndRefusesTheEleventh() {
		#expect(PostReactionData.maxReactionsPerUserPerPost == 10)
		#expect(throws: Never.self) { try PostReactionData.guardBelowReactionLimit(9) }
		#expect(throws: (any Error).self) { try PostReactionData.guardBelowReactionLimit(10) }
	}

	@Test
	func testPostReaction_RejectsBlankWhitespaceAndOversizedValues() {
		#expect(throws: (any Error).self) { try PostReactionData(reaction: " \n ").validatedReaction() }
		#expect(throws: (any Error).self) { try PostReactionData(reaction: "two words").validatedReaction() }
		#expect(throws: (any Error).self) { try PostReactionData(reaction: String(repeating: "a", count: 65)).validatedReaction() }
	}

	// MARK: - ForumCreateData

	@Test
	func testForumCreate_Valid() throws {
		let json = #"{"title":"My Forum","firstPost":\#(validFirstPost)}"#
		#expect(try validationErrors(ForumCreateData.self, json) == [])
	}

	@Test
	func testForumCreate_TitleTooShort() throws {
		let json = #"{"title":"x","firstPost":\#(validFirstPost)}"#
		let errs = try validationErrors(ForumCreateData.self, json)
		#expect(errs.contains("forum title has a 2 character minimum"))
	}

	@Test
	func testForumCreate_TitleTooLong() throws {
		let title = String(repeating: "a", count: 101)
		let json = #"{"title":"\#(title)","firstPost":\#(validFirstPost)}"#
		let errs = try validationErrors(ForumCreateData.self, json)
		#expect(errs.contains("forum title has a 100 character limit"))
	}

	// MARK: - NoteCreateData

	@Test
	func testNoteCreate_Valid() throws {
		#expect(try validationErrors(NoteCreateData.self, #"{"note":"hi"}"#) == [])
	}

	@Test
	func testNoteCreate_Empty() throws {
		let errs = try validationErrors(NoteCreateData.self, #"{"note":""}"#)
		#expect(errs.contains("post text cannot be empty."))
	}

	@Test
	func testNoteCreate_TooLong() throws {
		let long = String(repeating: "a", count: 1000)
		let errs = try validationErrors(NoteCreateData.self, #"{"note":"\#(long)"}"#)
		#expect(errs.contains(where: { $0.contains("over the 1000 character limit") }))
	}

	@Test
	func testNoteCreate_TooManyLines() throws {
		// 26 lines (25 newlines) — over the 25-line limit. Use JSON-escaped \n.
		let lines = (1...26).map { "L\($0)" }.joined(separator: "\\n")
		let errs = try validationErrors(NoteCreateData.self, #"{"note":"\#(lines)"}"#)
		#expect(errs.contains("posts are limited to 25 lines of text"))
	}

	@Test
	func testNoteCreate_CRLFNormalizedBeforeLineCount() throws {
		// Spec: \r\n is normalized to \r before counting lines, so this is 25 lines, not 50.
		let segments = (1...25).map { "L\($0)" }.joined(separator: "\\r\\n")
		let errs = try validationErrors(NoteCreateData.self, #"{"note":"\#(segments)"}"#)
		// Should NOT trip the 25-line limit.
		#expect(!errs.contains("posts are limited to 25 lines of text"))
	}

	// MARK: - PostContentData

	@Test
	func testPostContent_Valid() throws {
		let errs = try validationErrors(PostContentData.self, #"{"text":"hello","images":[],"postAsModerator":false,"postAsTwitarrTeam":false}"#)
		#expect(errs == [])
	}

	@Test
	func testPostContent_Empty() throws {
		let errs = try validationErrors(PostContentData.self, #"{"text":"","images":[],"postAsModerator":false,"postAsTwitarrTeam":false}"#)
		#expect(errs.contains("post text cannot be empty."))
	}

	@Test
	func testPostContent_TextTooLong() throws {
		let long = String(repeating: "a", count: 2048)
		let errs = try validationErrors(PostContentData.self, #"{"text":"\#(long)","images":[],"postAsModerator":false,"postAsTwitarrTeam":false}"#)
		#expect(errs.contains(where: { $0.contains("over the 2048 character limit") }))
	}

	@Test
	func testPostContent_TooManyImages() throws {
		let nineImages = (1...9).map { _ in #"{"filename":null,"image":null}"# }.joined(separator: ",")
		let json = #"{"text":"hi","images":[\#(nineImages)],"postAsModerator":false,"postAsTwitarrTeam":false}"#
		let errs = try validationErrors(PostContentData.self, json)
		#expect(errs.contains("posts are limited to 8 image attachments"))
	}

	@Test
	func testPostContent_TooManyLines() throws {
		let lines = (1...26).map { "L\($0)" }.joined(separator: "\\n")
		let errs = try validationErrors(PostContentData.self, #"{"text":"\#(lines)","images":[],"postAsModerator":false,"postAsTwitarrTeam":false}"#)
		#expect(errs.contains("posts are limited to 25 lines of text"))
	}

	@Test
	func testPostContent_OmittedModeratorFlagsDecodeAsFalse() throws {
		let data = #"{"text":"hello","images":[]}"#.data(using: .utf8)!
		let post = try decoder.decode(PostContentData.self, from: data)
		#expect(!post.postAsModerator)
		#expect(!post.postAsTwitarrTeam)
	}

	@Test
	func testPostContent_PresentModeratorFlagsAreRespected() throws {
		let data = #"{"text":"hello","images":[],"postAsModerator":true,"postAsTwitarrTeam":true}"#.data(using: .utf8)!
		let post = try decoder.decode(PostContentData.self, from: data)
		#expect(post.postAsModerator)
		#expect(post.postAsTwitarrTeam)
	}

	@Test
	func testPostContent_BothModeratorFlagsAreRejected() throws {
		let errs = try validationErrors(
			PostContentData.self,
			#"{"text":"hello","images":[],"postAsModerator":true,"postAsTwitarrTeam":true}"#
		)
		#expect(errs.contains("cannot post as both @moderator and @TwitarrTeam"))
	}

	@Test
	func testForumCreate_BothModeratorFlagsOnFirstPostAreRejected() throws {
		let json = #"{"title":"My Forum","firstPost":{"text":"hello","images":[],"postAsModerator":true,"postAsTwitarrTeam":true}}"#
		let errs = try validationErrors(ForumCreateData.self, json)
		#expect(errs.contains("cannot post as both @moderator and @TwitarrTeam"))
	}

	// MARK: - ClientSettingsData

	@Test
	func testClientSettings_EncodesMaxImageSize() throws {
		let settings = ClientSettingsData(installationID: "test-installation")
		let data = try JSONEncoder().encode(settings)
		let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

		#expect(json["maxImageSize"] as? Int == Settings.shared.maxImageSize)
	}

	@Test
	func testClientSettings_EncodesDayBoundaryHour() throws {
		let settings = ClientSettingsData(installationID: "test-installation")
		let data = try JSONEncoder().encode(settings)
		let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

		#expect(json["dayBoundaryHour"] as? Int == Settings.shared.dayBoundaryHour)
	}

	@Test
	func testClientSettings_EncodesPhotostreamUploadRateLimit() throws {
		let settings = ClientSettingsData(installationID: "test-installation")
		let data = try JSONEncoder().encode(settings)
		let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

		#expect(json["photostreamUploadRateLimit"] as? Int == Settings.shared.photostreamUploadRateLimit)
		#expect(json["photostreamUploadRateLimit"] as? Int == 300)
	}

	// MARK: - ImageUploadData

	@Test
	func testImageUploadData_EmptyFilenameBecomesNil() {
		// Unused photo-form slots submit filename="" -- it must not be stored as a real image.
		#expect(ImageUploadData("").filename == nil)
		#expect(ImageUploadData(nil).filename == nil)
	}

	@Test
	func testImageUploadData_RealFilenamePreserved() {
		#expect(ImageUploadData("photo.jpg").filename == "photo.jpg")
	}
}
