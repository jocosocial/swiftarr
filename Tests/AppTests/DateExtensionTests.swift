import Foundation
import RealModule
import Testing
@testable import swiftarr

class DateExtensionTests {

	// MARK: - Date.iso8601ms encoding

	@Test
	func testDateIso8601ms_IncludesFractionalSeconds() {
		let date = Date(timeIntervalSince1970: 1_710_000_000.123)
		let str = date.iso8601ms
		// The "ms" formatter must include a "." with fractional seconds.
		#expect(str.contains("."))
		#expect(str.hasSuffix("Z"))
	}

	// MARK: - String.iso8601ms parsing

	@Test
	func testStringIso8601ms_ParsesValidString() throws {
		let _ = try #require("2024-03-12T15:00:00.000Z".iso8601ms)
	}

	@Test
	func testStringIso8601ms_ParsesStringWithoutMilliseconds() throws {
		let parsed = try #require("2024-03-12T15:00:00Z".iso8601ms)
		// Same instant as its fractional-seconds twin.
		#expect(parsed == "2024-03-12T15:00:00.000Z".iso8601ms)
	}

	@Test
	func testStringIso8601ms_RejectsGarbage() {
		#expect("not a date".iso8601ms == nil)
	}

	// MARK: - Round-trip

	@Test
	func testIso8601ms_RoundTrip() throws {
		let original = Date(timeIntervalSince1970: 1_710_000_000.123)
		let str = original.iso8601ms
		let parsed = try #require(str.iso8601ms)
		
		// Equality at millisecond precision.
		#expect(parsed.timeIntervalSince1970.isApproximatelyEqual(to: original.timeIntervalSince1970, absoluteTolerance: 0.001))
	}

	// MARK: - JSONDecoder.DateDecodingStrategy.iso8601ms

	@Test
	func testIso8601msDecodingStrategy_AcceptsBothForms() throws {
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601ms
		let json = #"["2024-03-12T15:00:00.000Z","2024-03-12T15:00:00Z"]"#
		let dates = try decoder.decode([Date].self, from: json.data(using: .utf8)!)
		#expect(dates[0] == dates[1])
	}

	@Test
	func testIso8601msDecodingStrategy_StillRejectsGarbage() {
		let decoder = JSONDecoder()
		decoder.dateDecodingStrategy = .iso8601ms
		#expect(throws: (any Error).self) {try decoder.decode([Date].self, from: #"["not a date"]"#.data(using: .utf8)!) }
	}
}
