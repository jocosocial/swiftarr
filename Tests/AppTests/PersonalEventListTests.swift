import Fluent
import XCTVapor

@testable import swiftarr

// Personal event list only returns personal/private events (issue #661).
final class PersonalEventListTests: XCTestCase, SwiftarrBaseTest {

	private func addFez(_ app: Application, owner: User, type: FezType, timed: Bool) async throws -> FriendlyFez {
		let start = Date().addingTimeInterval(3600)
		let fez = FriendlyFez(
			owner: try owner.requireID(),
			fezType: type,
			title: "\(type.rawValue) fixture",
			info: "fixture",
			location: nil,
			startTime: timed ? start : nil,
			endTime: timed ? start.addingTimeInterval(3600) : nil
		)
		fez.participantArray = [try owner.requireID()]
		try await fez.save(on: app.db)
		try await FezParticipant(try owner.requireID(), fez).save(on: app.db)
		return fez
	}

	func testListOnlyReturnsPersonalEvents() async throws {
		try await withApp { app in
			let user = User(
				username: "pe-list-\(UUID().uuidString.prefix(6))",
				password: try Bcrypt.hash("password1"),
				recoveryKey: try Bcrypt.hash("recovery key"),
				accessLevel: .verified
			)
			try await user.save(on: app.db)
			let token = try Token.generate(for: user)
			try await token.save(on: app.db)
			try await app.asyncBoot()
			try await app.initializeUserCache(app)

			let personal = try await addFez(app, owner: user, type: .personalEvent, timed: true)
			_ = try await addFez(app, owner: user, type: .closed, timed: false)
			_ = try await addFez(app, owner: user, type: .activity, timed: true)

			var headers = HTTPHeaders()
			headers.bearerAuthorization = BearerAuthorization(token: token.token)

			for query in ["", "?owned=true"] {
				try await app.test(.GET, "/api/v3/personalevents\(query)", headers: headers) { res async throws in
					XCTAssertEqual(res.status, .ok)
					let events = try res.content.decode([PersonalEventData].self)
					XCTAssertEqual(events.map { $0.personalEventID }, [try personal.requireID()])
				}
			}
		}
	}
}
