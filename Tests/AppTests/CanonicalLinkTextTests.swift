import Foundation
import Testing
@testable import swiftarr

class CanonicalLinkTextTests {

	private func linkText(for url: String) -> String? {
		FormatPostTextTag.canonicalLinkText(pathComponents: URL(string: url)!.pathComponents)
	}

	// MARK: - LFG routes (current site paths)

	@Test
	func testLFGRoot() {
		#expect(linkText(for: "https://twitarr.com/lfg") == "[LFGs Link]")
		#expect(linkText(for: "https://twitarr.com/lfg/") == "[LFGs Link]")
	}

	@Test
	func testLFGJoined() {
		#expect(linkText(for: "https://twitarr.com/lfg/joined") == "[Joined LFGs Link]")
	}

	@Test
	func testLFGOwned() {
		#expect(linkText(for: "https://twitarr.com/lfg/owned") == "[Your LFGs Link]")
	}

	@Test
	func testLFGFAQ() {
		#expect(linkText(for: "https://twitarr.com/lfg/faq") == "[LFG FAQ Link]")
	}

	@Test
	func testLFGSpecific() {
		#expect(linkText(for: "https://twitarr.com/lfg/ADDBA5D9-1154-4033-88AE-07B12F3AE162") == "[LFG Link]")
	}

	// MARK: - Legacy /fez paths still posted in older content

	@Test
	func testLegacyFezPathsStillLabeledAsLFG() {
		#expect(linkText(for: "https://twitarr.com/fez") == "[LFGs Link]")
		#expect(linkText(for: "https://twitarr.com/fez/joined") == "[Joined LFGs Link]")
		#expect(linkText(for: "https://twitarr.com/fez/owned") == "[Your LFGs Link]")
		#expect(linkText(for: "https://twitarr.com/fez/faq") == "[LFG FAQ Link]")
		#expect(linkText(for: "https://twitarr.com/fez/ADDBA5D9-1154-4033-88AE-07B12F3AE162") == "[LFG Link]")
	}

	// MARK: - Other canonical paths still rewrite

	@Test
	func testTweetsPath() {
		#expect(linkText(for: "https://twitarr.com/tweets") == "[Twitarr Tweet Link]")
	}

	@Test
	func testUnrecognizedSitePath() {
		#expect(linkText(for: "https://twitarr.com/photostream") == "[Twitarr Link]")
	}

	@Test
	func testPathTooShortIsNotRewritten() {
		#expect(FormatPostTextTag.canonicalLinkText(pathComponents: ["/"]) == nil)
		#expect(FormatPostTextTag.canonicalLinkText(pathComponents: []) == nil)
	}

	// MARK: - Community Support

	@Test
	func testCommunitySupportReport() {
		#expect(linkText(for: "https://twitarr.com/communitysupport/report/568017B0-444E-4FF7-B669-3748C842440E") == "[Community Support Report Link]")
		#expect(linkText(for: "https://twitarr.com/communitysupport/reports") == "[Community Support Link]")
		#expect(linkText(for: "https://twitarr.com/communitysupport") == "[Community Support Link]")
	}
}
