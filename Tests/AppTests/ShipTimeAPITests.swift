import Fluent
import Foundation
import Testing
import XCTVapor
@testable import swiftarr

extension SharedAppTests {

/// LFGs and personal events through the API: the posted times and zone IDs are decoded, stored with their display times, and returned.
/// Uses the server's own time zone table, so it checks the wiring; the conversions themselves are checked against every sailing in
/// `ShipTimeWriteRoundTripTests` and `ScheduleDisplayTimeQueryTests`.
@Suite struct ShipTimeAPITests: SwiftarrBaseTest {
	private func makeToken(_ app: Application) async throws -> String {
		let user = User(username: "shiptime\(UUID().uuidString.prefix(6).lowercased())", password: try Bcrypt.hash("password1"),
				recoveryKey: try Bcrypt.hash("recovery key"), accessLevel: .verified)
		try await user.save(on: app.db)
		let token = try Token.generate(for: user)
		try await token.save(on: app.db)
		try await app.updateUser(user.requireID())
		return token.token
	}

	private func bearer(_ token: String) -> HTTPHeaders {
		var headers = HTTPHeaders()
		headers.bearerAuthorization = BearerAuthorization(token: token)
		headers.contentType = .json
		return headers
	}

	private func lfgJSON(start: String, end: String, zone: String? = nil, endZone: String? = nil) -> String {
		var json = #"{"fezType":"activity","title":"Shuffleboard","info":"Deck 9","location":"Lido","startTime":"\#(start)","endTime":"\#(end)","minCapacity":2,"maxCapacity":8,"initialUsers":[]"#
		if let zone { json += #","timeZoneID":"\#(zone)""# }
		if let endZone { json += #","endTimeZoneID":"\#(endZone)""# }
		return json + "}"
	}

	/// Posting wall clocks with the zone IDs a client got from the API stores the LFG with its display times, and returns them.
	@Test
	func createStoresAndReturnsTheDisplayTimes() async throws {
		try await withApp { app in
			let token = try await makeToken(app)
			let set = Settings.shared.timeZoneChanges
			let stored = try #require(ShipTimeCoding.portTime(fromWallClock: "2027-01-15T14:00"))
			let zone = set.tzAtTime(set.portTimeToDisplayTime(stored)).identifier
			var created: FezData?
			try await app.test(.POST, "/api/v3/fez/create", headers: bearer(token),
					body: ByteBuffer(string: lfgJSON(start: "2027-01-15T14:00", end: "2027-01-15T15:30", zone: zone, endZone: zone))) { res async throws in
				#expect(res.status == .created || res.status == .ok, "\(res.body.string)")
				created = try res.content.decode(FezData.self)
			}
			let fez = try #require(created)
			#expect(fez.startTime == set.portTimeToDisplayTime(stored))
			#expect(fez.endTime == set.portTimeToDisplayTime(stored).addingTimeInterval(5400))
			#expect(fez.timeZoneID == zone)
			let row = try #require(try await FriendlyFez.find(fez.fezID, on: app.db))
			#expect(row.startTime == stored)
			#expect(row.startSecondPass == false)
			#expect(row.startDisplayTime == fez.startTime)
			#expect(row.endDisplayTime == fez.endTime)

			// Saving it back unchanged leaves everything where it was.
			var updated: FezData?
			try await app.test(.POST, "/api/v3/fez/\(fez.fezID)/update", headers: bearer(token),
					body: ByteBuffer(string: lfgJSON(start: "2027-01-15T14:00", end: "2027-01-15T15:30", zone: zone, endZone: zone))) { res async throws in
				#expect(res.status == .ok, "\(res.body.string)")
				updated = try res.content.decode(FezData.self)
			}
			#expect(updated?.startTime == fez.startTime)
			#expect(updated?.endTime == fez.endTime)
		}
	}

	@Test
	func anUnknownZoneIsABadRequest() async throws {
		try await withApp { app in
			let token = try await makeToken(app)
			try await app.test(.POST, "/api/v3/fez/create", headers: bearer(token),
					body: ByteBuffer(string: lfgJSON(start: "2027-01-15T14:00", end: "2027-01-15T15:00", zone: "Atlantis/Lost"))) { res async in
				#expect(res.status == .badRequest)
			}
		}
	}

	/// The feedback form posts back the report's `eventTime`, a real time. It's stored as a port time, so reading it back gives the same time
	/// on days when the ship's offset differs from the port's.
	@Test
	func feedbackKeepsTheEventTimeItWasGiven() async throws {
		try await withApp { app in
			let fixture = SailingFixture.year(2027)
			let set = try fixture.changeSet()
			let user = User(username: "feedbackhost\(UUID().uuidString.prefix(6).lowercased())", password: try Bcrypt.hash("password1"),
					recoveryKey: try Bcrypt.hash("recovery key"), accessLevel: .verified)
			try await user.save(on: app.db)
			// Re-read with roles loaded: `UserCacheData.init` reads every field, which traps on a model that hasn't been fetched.
			let stored = try #require(try await User.find(try user.requireID(), on: app.db))
			try await stored.$roles.load(on: app.db)
			let author = UserCacheData(userID: try stored.requireID(), user: stored, blocks: nil, mutewords: nil)
			let event = Event()
			event.id = UUID()
			for day in 0..<fixture.lengthInDays {
				let shown = set.portTimeToDisplayTime(fixture.portTime(day: day, hour: 14))
				let feedback = EventFeedbackData(eventUID: "uid", eventTitle: "Game", eventLocation: "Lido", eventTime: shown, hostName: "Host",
						attendance: "10", recapString: "Fun", issuesString: "")
				let report = EventFeedback()
				try report.update(event: event, author: author, feedback: feedback, using: set)
				#expect(report.eventStartTime == fixture.portTime(day: day, hour: 14), "day \(day)")
				#expect(set.portTimeToDisplayTime(report.eventStartTime) == shown, "day \(day)")
			}
		}
	}

	/// Personal events pass their zone IDs through to the same storage.
	@Test
	func personalEventsTakeZoneIDs() async throws {
		try await withApp { app in
			let token = try await makeToken(app)
			let set = Settings.shared.timeZoneChanges
			let stored = try #require(ShipTimeCoding.portTime(fromWallClock: "2027-01-16T09:00"))
			let zone = set.tzAtTime(set.portTimeToDisplayTime(stored)).identifier
			let json = #"{"title":"Breakfast","description":"Eggs","startTime":"2027-01-16T09:00","endTime":"2027-01-16T09:45","timeZoneID":"\#(zone)","participants":[]}"#
			var created: PersonalEventData?
			try await app.test(.POST, "/api/v3/personalevents/create", headers: bearer(token), body: ByteBuffer(string: json)) { res async throws in
				#expect(res.status == .created, "\(res.body.string)")
				created = try res.content.decode(PersonalEventData.self)
			}
			let event = try #require(created)
			#expect(event.startTime == set.portTimeToDisplayTime(stored))
			#expect(event.endTime.timeIntervalSince(event.startTime) == 45 * 60)
			let row = try #require(try await FriendlyFez.find(event.personalEventID, on: app.db))
			#expect(row.startDisplayTime == event.startTime)
		}
	}
}

}
