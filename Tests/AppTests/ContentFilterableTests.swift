import Testing
@testable import swiftarr

class ContentFilterableTests {

	// Minimal ContentFilterable conformance for testing.
	private struct TestContent: ContentFilterable {
		let strings: [String]
		init(_ strings: String...) { self.strings = strings }
		func contentTextStrings() -> [String] { strings }
	}

	// MARK: - buildCleanWordsArray

	@Test
	func testBuildCleanWordsArray_LowercasesAndStripsPunctuation() {
		let result = TestContent.buildCleanWordsArray("Hello, World!")
		#expect(result == ["hello", "world"])
	}

	@Test
	func testBuildCleanWordsArray_DropsDigitsAndSymbols() {
		// Filter keeps only letters and whitespace, so "abc123 xyz" becomes "abc xyz".
		let result = TestContent.buildCleanWordsArray("abc123 xyz")
		#expect(result == ["abc", "xyz"])
	}

	@Test
	func testBuildCleanWordsArray_Deduplicates() {
		let result = TestContent.buildCleanWordsArray("the the THE")
		#expect(result == ["the"])
	}

	@Test
	func testBuildCleanWordsArray_EmptyString_ReturnsEmptySet() {
		#expect(TestContent.buildCleanWordsArray("") == [])
	}

	// MARK: - getMentionsSet

	@Test
	func testGetMentionsSet_FindsSingleMention() {
		#expect(TestContent.getMentionsSet(for: "hi @skyler") == ["skyler"])
	}

	@Test
	func testGetMentionsSet_FindsMultipleMentions() {
		#expect(
			TestContent.getMentionsSet(for: "@heidi likes @sam") ==	["heidi", "sam"]
		)
	}

	@Test
	func testGetMentionsSet_ExcludesTrailingPunctuation() {
		// Period is a valid username separator inside, but trailing period at the end
		// of a sentence should not be part of the captured username.
		#expect(TestContent.getMentionsSet(for: "ping @sam.") == ["sam"])
	}

	@Test
	func testGetMentionsSet_AllowsSeparatorInsideUsername() {
		#expect(TestContent.getMentionsSet(for: "@sky.ler is here") == ["sky.ler"])
	}

	@Test
	func testGetMentionsSet_EmptyOnNoAtSign() {
		#expect(TestContent.getMentionsSet(for: "no mentions here") == [])
	}

	@Test
	func testGetMentionsSet_RequiresWhitespaceOrStartBeforeAt() {
		// "foo@bar" should NOT yield 'bar' — the @ must be preceded by start-of-string or whitespace.
		#expect(TestContent.getMentionsSet(for: "email foo@bar.com") == [])
	}

	// MARK: - getHashtags

	@Test
	func testGetHashtags_FindsSimpleHashtag() {
		#expect(TestContent("loving #cribbage today").getHashtags() == ["cribbage"])
	}

	@Test
	func testGetHashtags_RequiresAtLeastTwoCharsAfterHash() {
		// "#a" is too short (total of 2 chars including #); "#ab" is exactly the minimum.
		#expect(TestContent("#a #ab").getHashtags() == ["ab"])
	}

	@Test
	func testGetHashtags_DropsTrailingPunctuation() {
		#expect(TestContent("#cribbage!").getHashtags() == ["cribbage"])
	}

	@Test
	func testGetHashtags_IgnoresEmbeddedHash() {
		// '#' must be at the start of a whitespace-delimited word.
		#expect(TestContent("not a #hashtag is foo#bar").getHashtags() == ["hashtag"])
	}

	@Test
	func testGetHashtags_RejectsHashtagOver50Chars() {
		let long = "#" + String(repeating: "a", count: 50) // total 51 chars → over the 50-char cap
		#expect(TestContent(long).getHashtags() == [])
	}

	// MARK: - containsMutewords

	@Test
	func testContainsMutewords_TrueWhenWordPresent() {
		let content = TestContent("watch out for spoilers ahead")
		#expect(content.containsMutewords(using: ["spoiler"]))
	}

	@Test
	func testContainsMutewords_CaseInsensitive() {
		let content = TestContent("Watch out for SPOILERS")
		#expect(content.containsMutewords(using: ["spoiler"]))
	}

	@Test
	func testContainsMutewords_FalseWhenNoMatch() {
		let content = TestContent("just a normal post")
		#expect(!content.containsMutewords(using: ["spoiler", "ending"]))
	}

	@Test
	func testContainsMutewords_EmptyMutewords_ReturnsFalse() {
		#expect(!TestContent("anything").containsMutewords(using: []))
	}

	// MARK: - filterOutStrings

	@Test
	func testFilterOutStrings_NilWords_ReturnsSelf() {
		let content = TestContent("anything goes here")
		#expect(content.filterOutStrings(using: nil) != nil)
	}

	@Test
	func testFilterOutStrings_NoMatch_ReturnsSelf() {
		let content = TestContent("anything goes here")
		#expect(content.filterOutStrings(using: ["spoiler"]) != nil)
	}

	@Test
	func testFilterOutStrings_HasMatch_ReturnsNil() {
		let content = TestContent("contains a spoiler")
		#expect(content.filterOutStrings(using: ["spoiler"]) == nil)
	}
}
