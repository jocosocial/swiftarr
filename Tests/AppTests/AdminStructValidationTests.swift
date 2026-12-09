import Foundation
import Testing
@testable import swiftarr

class AdminStructValidationTests {

	private let decoder = ValidatingJSONDecoder()

	private func validationErrors<T: Decodable>(_ type: T.Type, _ json: String) throws -> [String] {
		let data = json.data(using: .utf8)!
		let result = try decoder.validate(type, from: data)
		return result?.validationFailures.map { $0.errorString } ?? []
	}

	private func iso8601ms(_ date: Date) -> String {
		ISO8601DateFormatter([.withInternetDateTime, .withFractionalSeconds]).string(from: date)
	}

	// MARK: - AnnouncementCreateData

	@Test
	func testAnnouncement_Valid() throws {
		let future = iso8601ms(Date().addingTimeInterval(3600))
		let json = #"{"text":"hello","displayUntil":"\#(future)"}"#
		#expect(try validationErrors(AnnouncementCreateData.self, json) == [])
	}

	@Test
	func testAnnouncement_TextEmpty() throws {
		let future = iso8601ms(Date().addingTimeInterval(3600))
		let json = #"{"text":"","displayUntil":"\#(future)"}"#
		let errs = try validationErrors(AnnouncementCreateData.self, json)
		#expect(errs.contains("Text cannot be empty"))
	}

	@Test
	func testAnnouncement_TextTooLong() throws {
		let long = String(repeating: "a", count: 2000)
		let future = iso8601ms(Date().addingTimeInterval(3600))
		let json = #"{"text":"\#(long)","displayUntil":"\#(future)"}"#
		let errs = try validationErrors(AnnouncementCreateData.self, json)
		#expect(errs.contains("Announcement text has a 2000 char limit"))
	}

	@Test
	func testAnnouncement_DisplayUntilInPast_Fails() throws {
		let past = iso8601ms(Date().addingTimeInterval(-3600))
		let json = #"{"text":"hello","displayUntil":"\#(past)"}"#
		let errs = try validationErrors(AnnouncementCreateData.self, json)
		#expect(errs.contains("Announcement DisplayUntil date must be in the future."))
	}

	@Test
	func testAnnouncement_WallClockDisplayUntil() throws {
		// A day either side of now, so the ship's zone can't change the answer.
		let future = ShipTimeCoding.wallClockString(fromPortTime: Date().addingTimeInterval(2 * 86400))
		let past = ShipTimeCoding.wallClockString(fromPortTime: Date().addingTimeInterval(-2 * 86400))
		#expect(try validationErrors(AnnouncementCreateData.self, #"{"text":"hello","displayUntil":"\#(future)"}"#) == [])
		let errs = try validationErrors(AnnouncementCreateData.self, #"{"text":"hello","displayUntil":"\#(past)"}"#)
		#expect(errs.contains("Announcement DisplayUntil date must be in the future."))
	}

	/// On a 2027 AST day: a wall clock is stored as entered, an instant as the wall clock the ship's clocks read then.
	@Test
	func testAnnouncement_DisplayUntilStorage() throws {
		let fixture = SailingFixture.year(2027)
		let set = try fixture.changeSet()
		let wallClock = try decoder.decode(AnnouncementCreateData.self,
				from: Data(#"{"text":"hello","displayUntil":"2027-02-24T17:00"}"#.utf8))
		#expect(wallClock.$displayUntil == .wallClock)
		#expect(wallClock.portDisplayUntil(using: set) == fixture.portTime(day: 4, hour: 17))
		#expect(set.portTimeToDisplayTime(wallClock.portDisplayUntil(using: set)) == instant("2027-02-24T21:00:00Z"))

		let real = try decoder.decode(AnnouncementCreateData.self,
				from: Data(#"{"text":"hello","displayUntil":"2027-02-24T21:00:00.000Z"}"#.utf8))
		#expect(real.$displayUntil == .instant)
		#expect(real.portDisplayUntil(using: set) == fixture.portTime(day: 4, hour: 17))
	}

	// MARK: - HuntCreateData

	@Test
	func testHunt_Valid_OnePuzzle() throws {
		let json = #"""
		{
			"title":"Hunt",
			"description":"desc",
			"puzzles":[{"title":"P1","body":"clue","answer":"42","hints":{}}]
		}
		"""#
		#expect(try validationErrors(HuntCreateData.self, json) == [])
	}

	@Test
	func testHunt_NoPuzzles_Fails() throws {
		let json = #"{"title":"Hunt","description":"desc","puzzles":[]}"#
		let errs = try validationErrors(HuntCreateData.self, json)
		#expect(errs.contains("Puzzles cannot be empty"))
	}
}
