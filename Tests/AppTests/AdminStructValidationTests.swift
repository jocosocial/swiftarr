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

	/// On a 2027 AST day: an instant is stored as sent, a wall clock as the real time the ship's clocks read it. An instant on the
	/// second pass of the repeated hour stays there.
	@Test
	func testAnnouncement_DisplayUntilStorage() throws {
		let fixture = SailingFixture.year(2027)
		let set = try fixture.changeSet()
		let wallClock = try decoder.decode(AnnouncementCreateData.self,
				from: Data(#"{"text":"hello","displayUntil":"2027-02-24T17:00"}"#.utf8))
		#expect(wallClock.$displayUntil == .wallClock)
		#expect(wallClock.realDisplayUntil(using: set) == instant("2027-02-24T21:00:00Z"))

		let real = try decoder.decode(AnnouncementCreateData.self,
				from: Data(#"{"text":"hello","displayUntil":"2027-02-24T21:00:00.000Z"}"#.utf8))
		#expect(real.$displayUntil == .instant)
		#expect(real.realDisplayUntil(using: set) == instant("2027-02-24T21:00:00Z"))

		let secondPass = try decoder.decode(AnnouncementCreateData.self,
				from: Data(#"{"text":"hello","displayUntil":"2027-02-25T06:30:00.000Z"}"#.utf8))
		#expect(secondPass.realDisplayUntil(using: set) == instant("2027-02-25T06:30:00Z"))
	}

	/// A wall clock in the hour the clocks repeat (Thursday 1:00 to 1:59 AM) means the next time the clocks read it. During the
	/// second pass that's the second one, so an expiry a few minutes ahead isn't rejected as being in the past.
	@Test(arguments: [
		("2027-02-24T20:00:00Z", "2027-02-25T05:45:00Z"),	// Wednesday afternoon: the first 1:45
		("2027-02-25T05:10:00Z", "2027-02-25T05:45:00Z"),	// 1:10 AM, first pass: still the first 1:45
		("2027-02-25T05:50:00Z", "2027-02-25T06:45:00Z"),	// 1:50 AM, first pass: the first 1:45 has gone, so the second
		("2027-02-25T06:10:00Z", "2027-02-25T06:45:00Z"),	// 1:10 AM, second pass: the second 1:45
		("2027-02-25T07:30:00Z", "2027-02-25T05:45:00Z"),	// Both have gone: the first, which validation then rejects
	])
	func testAnnouncement_WallClockInTheRepeatedHour(_ now: String, _ expected: String) throws {
		let set = try SailingFixture.year(2027).changeSet()
		let data = try decoder.decode(AnnouncementCreateData.self, from: Data(#"{"text":"hello","displayUntil":"2027-02-25T01:45"}"#.utf8))
		#expect(data.realDisplayUntil(using: set, now: instant(now)) == instant(expected))
		// Outside the repeated hour, `now` makes no difference. In the hour the clocks skip, the time moves forward as usual.
		let ordinary = try decoder.decode(AnnouncementCreateData.self, from: Data(#"{"text":"hello","displayUntil":"2027-02-24T17:00"}"#.utf8))
		#expect(ordinary.realDisplayUntil(using: set, now: instant(now)) == instant("2027-02-24T21:00:00Z"))
		let skipped = try decoder.decode(AnnouncementCreateData.self, from: Data(#"{"text":"hello","displayUntil":"2027-02-23T02:30"}"#.utf8))
		#expect(skipped.realDisplayUntil(using: set, now: instant(now)) == instant("2027-02-23T07:30:00Z"))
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
