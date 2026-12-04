import Foundation
import NIOCore
import Testing
@testable import swiftarr

// Converting sched.com API sessions into Events.
class SchedSessionTests {

	private func testData(_ name: String) throws -> Data {
		let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
			.appendingPathComponent("TestData/\(name)")
		return try Data(contentsOf: url)
	}

	private func session(
		active: String = "Y",
		start: String = "2026-03-21 10:00",
		end: String = "2026-03-21 11:30",
		type: String = "Gaming",
		subtype: String? = nil,
		description: String? = nil,
		venue: String? = "Atrium",
		address: String? = nil
	) -> SchedSession {
		SchedSession(id: "abc123", active: active, name: "Test Session", eventStart: start, eventEnd: end,
				startTimeTS: 1_774_098_000, eventType: type, eventSubtype: subtype, description: description, venue: venue,
				address: address)
	}

	// MARK: - Full schedule

	// The API export and the .ics export were captured together. Switching sources must not look like a schedule change.
	@Test
	func testExportMatchesICS() throws {
		let sessions = try SchedSession.decodeSessions(from: ByteBuffer(data: try testData("SchedExport2026.json")))
		let apiEvents = try sessions.compactMap { try $0.makeEvent() }
		let icsString = String(decoding: try testData("FullSchedule2026.ics"), as: UTF8.self)
		let icsEvents = try EventParser().parse(icsString)

		#expect(sessions.count == 518)
		#expect(apiEvents.count == 517, "Inactive sessions should be skipped")
		let icsByUID = Dictionary(uniqueKeysWithValues: icsEvents.map { ($0.uid, $0) })
		#expect(Set(apiEvents.map(\.uid)) == Set(icsByUID.keys))
		for apiEvent in apiEvents {
			guard let icsEvent = icsByUID[apiEvent.uid] else {
				continue
			}
			#expect(apiEvent.startTime == icsEvent.startTime, "\(apiEvent.uid)")
			#expect(apiEvent.endTime == icsEvent.endTime, "\(apiEvent.uid)")
			#expect(apiEvent.title == icsEvent.title, "\(apiEvent.uid)")
			#expect(apiEvent.info == icsEvent.info, "\(apiEvent.uid)")
			#expect(apiEvent.location == icsEvent.location, "\(apiEvent.uid)")
			#expect(apiEvent.eventType == icsEvent.eventType, "\(apiEvent.uid)")
		}
		#expect(apiEvents.filter { $0.ageRating != nil }.count == 233)
	}

	// MARK: - makeEvent

	@Test
	func testMakeEvent_InactiveSessionIsSkipped() throws {
		#expect(try session(active: "N").makeEvent() == nil)
	}

	@Test
	func testMakeEvent_TimesComeFromTimestampAndDuration() throws {
		let event = try #require(try session(start: "2026-03-21 23:30", end: "2026-03-22 01:00").makeEvent())
		#expect(event.startTime == Date(timeIntervalSince1970: 1_774_098_000))
		#expect(event.endTime.timeIntervalSince(event.startTime) == 90 * 60)
	}

	@Test
	func testMakeEvent_AcceptsTimesWithSeconds() throws {
		let event = try #require(try session(start: "2026-03-21 10:00:00", end: "2026-03-21 10:45:00").makeEvent())
		#expect(event.endTime.timeIntervalSince(event.startTime) == 45 * 60)
	}

	@Test
	func testMakeEvent_UnparseableTimeThrows() {
		#expect(throws: (any Error).self) { try session(start: "tomorrow").makeEvent() }
	}

	@Test
	func testMakeEvent_LocationJoinsVenueAndAddress() throws {
		#expect(try session(address: "Deck 1, Midship").makeEvent()?.location == "Atrium, Deck 1, Midship")
		#expect(try session().makeEvent()?.location == "Atrium")
		#expect(try session(venue: nil, address: "Deck 1").makeEvent()?.location == "Deck 1")
	}

	@Test
	func testMakeEvent_MissingDescriptionIsEmpty() throws {
		#expect(try session().makeEvent()?.info == "")
	}

	@Test
	func testMakeEvent_AgeRatingFromSubtype() throws {
		for rating in AgeRating.allCases {
			#expect(try session(subtype: rating.label).makeEvent()?.ageRating == rating)
		}
		#expect(try session(subtype: "adults only").makeEvent()?.ageRating == .adultsOnly)
		#expect(try session(subtype: "Something Else").makeEvent()?.ageRating == nil)
		#expect(try session().makeEvent()?.ageRating == nil)
	}

	@Test
	func testMakeEvent_EventTypeFromCategory() throws {
		#expect(try session(type: "Shadow Cruise").makeEvent()?.eventType == .shadow)
		#expect(try session(type: "Q&A / Panel").makeEvent()?.eventType == .qaPanel)
		#expect(try session(type: "Mystery").makeEvent()?.eventType == .general)
	}

	// MARK: - plainText

	@Test
	func testPlainText_StripsTagsAndCollapsesWhitespace() {
		#expect(
			SchedSession.plainText(fromHTML: "Line one.<br /> <br /> See <a href=\"https://x.test\">this page</a>.\n") ==
			"Line one. See this page."
		)
	}

	@Test
	func testPlainText_KeepsNonBreakingSpaces() {
		#expect(SchedSession.plainText(fromHTML: "a.\u{a0}  b") == "a.\u{a0} b")
	}

	@Test
	func testPlainText_DecodesAmpersandEntity() {
		#expect(SchedSession.plainText(fromHTML: "Tom &amp; Jerry") == "Tom & Jerry")
	}

	// MARK: - decodeSessions

	@Test
	func testDecodeSessions_SchedErrorBodyThrows() {
		#expect(throws: (any Error).self) { try SchedSession.decodeSessions(from: ByteBuffer(string: "ERR: Authorization failed.")) }
	}

	@Test
	func testDecodeSessions_NonJSONThrows() {
		#expect(throws: (any Error).self) { try SchedSession.decodeSessions(from: ByteBuffer(string: "<html></html>")) }
	}

	// MARK: - EventType(schedCategory:)

	@Test
	func testEventTypeFromSchedCategory() {
		#expect(EventType(schedCategory: "GAMING") == .gaming)
		#expect(EventType(schedCategory: "Q&A") == .qaPanel)
		#expect(EventType(schedCategory: "panel") == .qaPanel)
		#expect(EventType(schedCategory: "Reading") == .readingPerformance)
		#expect(EventType(schedCategory: " Dining ") == .dining)
		#expect(EventType(schedCategory: "General Info") == .general)
	}
}
