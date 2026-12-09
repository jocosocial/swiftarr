import Foundation
import Testing
@testable import swiftarr

final class ICSHelperTests{
	private let owner = try! JSONDecoder().decode(
		UserHeader.self, from: Data(#"{"userID": "\#(UUID().uuidString)", "username": "owner"}"#.utf8))

	private func makePersonalEvent(id: UUID, start: Date) -> PersonalEventData {
		return PersonalEventData(
			personalEventID: id,
			visibility: .private,
			title: "Dinner",
			description: nil,
			startTime: start,
			endTime: start.addingTimeInterval(3600),
			timeZone: "EST",
			timeZoneID: "America/New_York",
			endTimeZoneID: "America/New_York",
			location: nil,
			lastUpdateTime: start,
			owner: owner,
			participants: []
		)
	}

	private func makeFez(id: UUID, start: Date) throws -> FezData {
		let json = """
			{"fezID": "\(id.uuidString)", "owner": {"userID": "\(owner.userID.uuidString)", "username": "owner"},
			"fezType": "personalEvent", "visibility": "private", "title": "Dinner", "info": "",
			"startTime": \(start.timeIntervalSinceReferenceDate), "endTime": \(start.addingTimeInterval(3600).timeIntervalSinceReferenceDate),
			"participantCount": 1, "minParticipants": 0, "maxParticipants": 0, "cancelled": false,
			"lastModificationTime": \(start.timeIntervalSinceReferenceDate)}
			"""
		return try JSONDecoder().decode(FezData.self, from: Data(json.utf8))
	}

	private func uids(in ics: String) -> [String] {
		return ics.split(whereSeparator: \.isNewline).filter { $0.hasPrefix("UID:") }.map { String($0.dropFirst(4)) }
	}

	@Test
	func testPersonalEventUIDMatchesDayPlannerUID() throws {
		let id = UUID()
		let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
		let download = ICSHelper.buildPersonalEventICS(personalEvents: [makePersonalEvent(id: id, start: start)])
		let dayPlanner = ICSHelper.buildICSFile(lfgs: [try makeFez(id: id, start: start)], contentType: .dayplanner)
		#expect(uids(in: download).count == 1)
		#expect(uids(in: download) == uids(in: dayPlanner))
	}

	@Test
	func testUIDDoesNotChangeWhenRescheduled() throws {
		let id = UUID()
		let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
		let later = start.addingTimeInterval(7200)
		#expect(
			uids(in: ICSHelper.buildPersonalEventICS(personalEvents: [makePersonalEvent(id: id, start: start)])) ==
			uids(in: ICSHelper.buildPersonalEventICS(personalEvents: [makePersonalEvent(id: id, start: later)]))
		)
		#expect(
			uids(in: ICSHelper.buildICSFile(lfgs: [try makeFez(id: id, start: start)], contentType: .dayplanner)) ==
			uids(in: ICSHelper.buildICSFile(lfgs: [try makeFez(id: id, start: later)], contentType: .dayplanner))
		)
	}

	@Test
	func testDifferentEventsHaveDifferentUIDs() {
		#expect(ICSHelper.stableUID(for: UUID()) != ICSHelper.stableUID(for: UUID()))
	}
}
