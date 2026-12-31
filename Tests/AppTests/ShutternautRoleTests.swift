import Fluent
import XCTVapor

@testable import swiftarr

// Role gates on Shutternaut photographer sign-up and the "needs photographer" flag.
class ShutternautRoleTests: XCTestCase, SwiftarrBaseTest {

	private struct Caller {
		let userID: UUID
		let headers: HTTPHeaders
	}

	private func makeCaller(
		_ app: Application,
		accessLevel: UserAccessLevel = .verified,
		roles: [UserRoleType] = []
	) async throws -> Caller {
		let user = User(
			username: "naut-\(UUID().uuidString.prefix(8).lowercased())",
			password: try Bcrypt.hash("password1"),
			recoveryKey: try Bcrypt.hash("recovery key"),
			accessLevel: accessLevel
		)
		try await user.save(on: app.db)
		for role in roles {
			try await UserRole(user: user.requireID(), role: role).create(on: app.db)
		}
		let token = try Token.generate(for: user)
		try await token.save(on: app.db)
		var headers = HTTPHeaders()
		headers.bearerAuthorization = BearerAuthorization(token: token.token)
		return Caller(userID: try user.requireID(), headers: headers)
	}

	private func makeEvent(_ app: Application) async throws -> Event {
		let start = Settings.shared.cruiseStartDate().addingTimeInterval(36_000)
		let event = Event(
			startTime: start,
			endTime: start.addingTimeInterval(3600),
			title: "Role Gate",
			description: "fixture",
			location: "Deck 5",
			eventType: .general,
			uid: "role-gate-\(UUID().uuidString)"
		)
		try await event.save(on: app.db)
		return event
	}

	private func bootCache(_ app: Application) async throws {
		try await app.asyncBoot()
		try await app.initializeUserCache(app)
	}

	@discardableResult
	private func send(
		_ app: Application,
		_ method: HTTPMethod,
		_ path: String,
		as caller: Caller
	) async throws -> XCTHTTPResponse {
		var response: XCTHTTPResponse?
		try await app.test(method, path, headers: caller.headers, afterResponse: { res async in response = res })
		return try XCTUnwrap(response)
	}

	private func signUp(_ app: Application, userID: UUID, event: Event) async throws {
		let pivot = try EventFavorite(userID, event)
		pivot.favorite = false
		pivot.photographer = true
		try await pivot.save(on: app.db)
	}

	private func isSignedUp(_ app: Application, userID: UUID, event: Event) async throws -> Bool {
		try await EventFavorite.query(on: app.db)
			.filter(\.$user.$id == userID)
			.filter(\.$event.$id == event.requireID())
			.filter(\.$photographer == true)
			.count() > 0
	}

	func testPhotographerSignUpRequiresShutternautRoleOrAdmin() async throws {
		try await withApp { app in
			let event = try await makeEvent(app)
			let denied = [
				try await makeCaller(app),
				try await makeCaller(app, roles: [.shutternautmanager]),
				try await makeCaller(app, accessLevel: .tho),
			]
			let allowed = [
				try await makeCaller(app, roles: [.shutternaut]),
				try await makeCaller(app, accessLevel: .admin),
			]
			try await bootCache(app)
			let path = "/api/v3/events/\(try event.requireID())/photographer"

			for caller in denied {
				let res = try await send(app, .POST, path, as: caller)
				XCTAssertEqual(res.status, .forbidden)
				let signedUp = try await isSignedUp(app, userID: caller.userID, event: event)
				XCTAssertFalse(signedUp)
			}
			for caller in allowed {
				let res = try await send(app, .POST, path, as: caller)
				XCTAssertEqual(res.status, .created)
				let signedUp = try await isSignedUp(app, userID: caller.userID, event: event)
				XCTAssertTrue(signedUp)
			}
		}
	}

	func testUserWithoutRoleCanSeeAndRemoveOwnSignUp() async throws {
		try await withApp { app in
			let event = try await makeEvent(app)
			let former = try await makeCaller(app)
			let other = try await makeCaller(app, roles: [.shutternaut])
			let bystander = try await makeCaller(app)
			try await signUp(app, userID: former.userID, event: event)
			try await signUp(app, userID: other.userID, event: event)
			try await bootCache(app)
			let eventPath = "/api/v3/events/\(try event.requireID())"

			// Sees their own sign-up, so clients can offer to remove it, but nobody else's.
			var res = try await send(app, .GET, eventPath, as: former)
			var data = try res.content.decode(EventData.self)
			XCTAssertEqual(data.shutternautData?.userIsPhotographer, true)
			XCTAssertEqual(data.shutternautData?.photographers.map { $0.userID }, [former.userID])

			res = try await send(app, .GET, eventPath, as: bystander)
			data = try res.content.decode(EventData.self)
			XCTAssertNil(data.shutternautData)

			let eventID = try event.requireID()
			for path in ["/api/v3/events", "/api/v3/events/favorites"] {
				try await send(app, .POST, "\(eventPath)/favorite", as: former)
				res = try await send(app, .GET, path, as: former)
				let listed = try res.content.decode([EventData].self).first { $0.eventID == eventID }
				XCTAssertEqual(listed?.shutternautData?.photographers.map { $0.userID }, [former.userID])
			}
			try await send(app, .DELETE, "\(eventPath)/favorite", as: former)

			res = try await send(app, .DELETE, "\(eventPath)/photographer", as: former)
			XCTAssertEqual(res.status, .noContent)
			let formerSignedUp = try await isSignedUp(app, userID: former.userID, event: event)
			XCTAssertFalse(formerSignedUp)
			let otherSignedUp = try await isSignedUp(app, userID: other.userID, event: event)
			XCTAssertTrue(otherSignedUp)

			res = try await send(app, .GET, eventPath, as: former)
			data = try res.content.decode(EventData.self)
			XCTAssertNil(data.shutternautData)
		}
	}

	func testNeedsPhotographerRequiresManagerRoleOrAdmin() async throws {
		try await withApp { app in
			let event = try await makeEvent(app)
			let denied = [
				try await makeCaller(app),
				try await makeCaller(app, roles: [.shutternaut]),
				try await makeCaller(app, accessLevel: .tho),
			]
			let allowed = [
				try await makeCaller(app, roles: [.shutternautmanager]),
				try await makeCaller(app, accessLevel: .admin),
			]
			try await bootCache(app)
			let path = "/api/v3/events/\(try event.requireID())/needsphotographer"

			for caller in denied {
				let res = try await send(app, .POST, path, as: caller)
				XCTAssertEqual(res.status, .forbidden)
			}
			for caller in allowed {
				var res = try await send(app, .POST, path, as: caller)
				XCTAssertEqual(res.status, .ok)
				res = try await send(app, .DELETE, path, as: caller)
				XCTAssertEqual(res.status, .ok)
			}
		}
	}
}
