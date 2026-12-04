import Foundation
import Testing
@testable import swiftarr

class TimeZoneChangeSetTests {

	// MARK: - Empty change set

	@Test
	func testTzAtTime_EmptyChangeSet_ReturnsSettingsPortTimeZone() {
		let set = TimeZoneChangeSet()
		let now = Date()
		#expect(set.tzAtTime(now).identifier == Settings.shared.portTimeZone.identifier)
	}

	@Test
	func testTzAtTime_EmptyChangeSet_NoArgument_ReturnsSettingsPortTimeZone() {
		let set = TimeZoneChangeSet()
		#expect(set.tzAtTime().identifier == Settings.shared.portTimeZone.identifier)
	}

	@Test
	func testPortTimeToDisplayTime_EmptyChangeSet_ReturnsInputUnchanged() {
		let set = TimeZoneChangeSet()
		let testDate = ISO8601DateFormatter().date(from: "2024-03-12T15:00:00Z")!
		#expect(set.portTimeToDisplayTime(testDate) == testDate)
	}

	@Test
	func testDisplayTimeToPortTime_EmptyChangeSet_ReturnsInputUnchanged() {
		let set = TimeZoneChangeSet()
		let testDate = ISO8601DateFormatter().date(from: "2024-03-12T15:00:00Z")!
		#expect(set.displayTimeToPortTime(testDate) == testDate)
	}

	@Test
	func testAbbrevAtTime_EmptyChangeSet_ReturnsPortTimeZoneAbbrev() {
		let set = TimeZoneChangeSet()
		// With an empty set, falls through to Settings.shared.portTimeZone (default America/New_York).
		// On macOS the abbreviation is "EDT"/"EST"; on Linux ICU returns "GMT-4"/"GMT-5" instead.
		let summer = ISO8601DateFormatter().date(from: "2024-07-01T12:00:00Z")!
		let abbrev = set.abbrevAtTime(summer)
		let acceptable = ["EDT", "EST"]
		let isGmtOffset = abbrev.range(of: #"^GMT[+-]\d+$"#, options: .regularExpression) != nil
		#expect(acceptable.contains(abbrev) || isGmtOffset)
	}
}
