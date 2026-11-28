import XCTVapor
@testable import swiftarr

class EventParserTests: XCTestCase {

	private let parser = EventParser()

	// MARK: - unescapedTextValue

	func testUnescapedTextValue_PassesThroughPlainText() {
		XCTAssertEqual(parser.unescapedTextValue("hello world"), "hello world")
	}

	func testUnescapedTextValue_DecodesAmpersandEntity() {
		XCTAssertEqual(parser.unescapedTextValue("Tom &amp; Jerry"), "Tom & Jerry")
	}

	func testUnescapedTextValue_DecodesEscapedComma() {
		XCTAssertEqual(parser.unescapedTextValue(#"alpha\,beta"#), "alpha,beta")
	}

	func testUnescapedTextValue_DecodesEscapedSemicolon() {
		XCTAssertEqual(parser.unescapedTextValue(#"alpha\;beta"#), "alpha;beta")
	}

	func testUnescapedTextValue_DecodesLowercaseNewlineEscape() {
		XCTAssertEqual(parser.unescapedTextValue(#"line1\nline2"#), "line1\nline2")
	}

	func testUnescapedTextValue_DecodesUppercaseNewlineEscape() {
		// RFC 5545 allows both \n and \N
		XCTAssertEqual(parser.unescapedTextValue(#"line1\Nline2"#), "line1\nline2")
	}

	func testUnescapedTextValue_DecodesEscapedBackslash() {
		XCTAssertEqual(parser.unescapedTextValue(#"path\\to\\file"#), #"path\to\file"#)
	}

	func testUnescapedTextValue_HandlesMultipleEscapesInOneString() {
		XCTAssertEqual(
			parser.unescapedTextValue(#"Hello\, world\nLine 2 &amp; more"#),
			"Hello, world\nLine 2 & more"
		)
	}

	// MARK: - parse edge cases

	func testParse_EmptyString_ReturnsEmptyArray() throws {
		// Empty input must not trap building `1..<0` (server-process crash).
		XCTAssertEqual(try parser.parse("").count, 0)
	}

	func testParse_NewlineOnlyString_ReturnsEmptyArray() throws {
		// split(whereSeparator:) drops empty subsequences, so a newline-only body is also empty.
		XCTAssertEqual(try parser.parse("\n\n").count, 0)
	}

	// MARK: - incomplete feeds

	private func fullSchedule() throws -> String {
		let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
			.appendingPathComponent("TestData/FullSchedule2026.ics")
		return try String(contentsOf: url, encoding: .utf8)
	}

	func testParse_CompleteFeed_Succeeds() throws {
		XCTAssertGreaterThan(try parser.parse(try fullSchedule()).count, 100)
	}

	func testParse_AllRealFeeds_Succeed() throws {
		let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
			.appendingPathComponent("TestData")
		let feeds = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
			.filter { $0.pathExtension == "ics" }
		XCTAssertFalse(feeds.isEmpty)
		for feed in feeds {
			XCTAssertNoThrow(try parser.parse(try String(contentsOf: feed, encoding: .utf8)), feed.lastPathComponent)
		}
	}

	func testParse_FeedTruncatedInsideFinalEvent_Throws() throws {
		let full = try fullSchedule()
		let lastBegin = try XCTUnwrap(full.range(of: "BEGIN:VEVENT", options: .backwards))
		let lastEnd = try XCTUnwrap(full.range(of: "END:VEVENT", options: .backwards))
		let mid = full.index(lastBegin.upperBound, offsetBy: (full.distance(from: lastBegin.upperBound, to: lastEnd.lowerBound)) / 2)
		XCTAssertThrowsError(try parser.parse(String(full[..<mid])))
	}

	func testParse_FeedMissingFinalEndCalendar_Throws() throws {
		let full = try fullSchedule()
		let end = try XCTUnwrap(full.range(of: "END:VCALENDAR", options: .backwards))
		XCTAssertThrowsError(try parser.parse(String(full[..<end.lowerBound])))
	}
}
