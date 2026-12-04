import Foundation
import Testing
@testable import swiftarr

class EventParserTests {

	private let parser = EventParser()

	// MARK: - unescapedTextValue

	@Test
	func testUnescapedTextValue_PassesThroughPlainText() {
		#expect(parser.unescapedTextValue("hello world") == "hello world")
	}

	@Test
	func testUnescapedTextValue_DecodesAmpersandEntity() {
		#expect(parser.unescapedTextValue("Tom &amp; Jerry") == "Tom & Jerry")
	}

	@Test
	func testUnescapedTextValue_DecodesEscapedComma() {
		#expect(parser.unescapedTextValue(#"alpha\,beta"#) == "alpha,beta")
	}

	@Test
	func testUnescapedTextValue_DecodesEscapedSemicolon() {
		#expect(parser.unescapedTextValue(#"alpha\;beta"#) == "alpha;beta")
	}

	@Test
	func testUnescapedTextValue_DecodesLowercaseNewlineEscape() {
		#expect(parser.unescapedTextValue(#"line1\nline2"#) == "line1\nline2")
	}

	@Test
	func testUnescapedTextValue_DecodesUppercaseNewlineEscape() {
		// RFC 5545 allows both \n and \N
		#expect(parser.unescapedTextValue(#"line1\Nline2"#) == "line1\nline2")
	}

	@Test
	func testUnescapedTextValue_DecodesEscapedBackslash() {
		#expect(parser.unescapedTextValue(#"path\\to\\file"#) == #"path\to\file"#)
	}

	@Test
	func testUnescapedTextValue_HandlesMultipleEscapesInOneString() {
		#expect(
			parser.unescapedTextValue(#"Hello\, world\nLine 2 &amp; more"#) ==
			"Hello, world\nLine 2 & more"
		)
	}

	// MARK: - parse edge cases

	@Test
	func testParse_EmptyString_ReturnsEmptyArray() throws {
		// Empty input must not trap building `1..<0` (server-process crash).
		#expect(try parser.parse("").count == 0)
	}

	@Test
	func testParse_NewlineOnlyString_ReturnsEmptyArray() throws {
		// split(whereSeparator:) drops empty subsequences, so a newline-only body is also empty.
		#expect(try parser.parse("\n\n").count == 0)
	}

	// MARK: - incomplete feeds

	private func fullSchedule() throws -> String {
		let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
			.appendingPathComponent("TestData/FullSchedule2026.ics")
		return try String(contentsOf: url, encoding: .utf8)
	}

	@Test
	func testParse_CompleteFeed_Succeeds() throws {
		#expect(try parser.parse(try fullSchedule()).count > 100)
	}

	@Test
	func testParse_AllRealFeeds_Succeed() throws {
		let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
			.appendingPathComponent("TestData")
		let feeds = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
			.filter { $0.pathExtension == "ics" }
		#expect(!feeds.isEmpty)
		for feed in feeds {
			#expect(throws: Never.self, "file: \(feed.lastPathComponent)") { try parser.parse(try String(contentsOf: feed, encoding: .utf8)) }
		}
	}

	@Test
	func testParse_FeedTruncatedInsideFinalEvent_Throws() throws {
		let full = try fullSchedule()
		let lastBegin = try #require(full.range(of: "BEGIN:VEVENT", options: .backwards))
		let lastEnd = try #require(full.range(of: "END:VEVENT", options: .backwards))
		let mid = full.index(lastBegin.upperBound, offsetBy: (full.distance(from: lastBegin.upperBound, to: lastEnd.lowerBound)) / 2)
		#expect(throws: (any Error).self) { try parser.parse(String(full[..<mid])) }
	}

	@Test
	func testParse_FeedMissingFinalEndCalendar_Throws() throws {
		let full = try fullSchedule()
		let end = try #require(full.range(of: "END:VCALENDAR", options: .backwards))
		#expect(throws: (any Error).self) { try parser.parse(String(full[..<end.lowerBound])) }
	}
}
