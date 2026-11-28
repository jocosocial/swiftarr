import XCTVapor

@testable import swiftarr

// `GET /api/v3/fez/open` must exclude fezzes the user can't join before counting and paging (#670).
class FezOpenListTests: XCTestCase, SwiftarrBaseTest {

	private func makeUser(_ app: Application, username: String) async throws -> User {
		let user = User(
			username: username,
			password: try Bcrypt.hash("password1"),
			recoveryKey: try Bcrypt.hash("recovery key"),
			accessLevel: .verified
		)
		try await user.save(on: app.db)
		return user
	}

	private func makeFez(_ app: Application, owner: User, title: String, hoursAhead: Double, participants: [UUID]) async throws {
		let start = Date().addingTimeInterval(hoursAhead * 3600)
		let fez = FriendlyFez(
			owner: try owner.requireID(),
			fezType: .activity,
			title: title,
			location: nil,
			startTime: start,
			endTime: start.addingTimeInterval(3600)
		)
		fez.participantArray = participants
		try await fez.save(on: app.db)
	}

	func testOpenList_ExcludesJoinedFezBeforePaging() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let owner = try await makeUser(app, username: "owner-\(suffix)")
			let viewer = try await makeUser(app, username: "viewer-\(suffix)")
			let ownerID = try owner.requireID()
			let viewerID = try viewer.requireID()
			try await makeFez(app, owner: owner, title: "Joined \(suffix)", hoursAhead: 2, participants: [ownerID, viewerID])
			try await makeFez(app, owner: owner, title: "Eligible \(suffix)", hoursAhead: 3, participants: [ownerID])

			let token = try Token.generate(for: viewer)
			try await token.save(on: app.db)
			try await app.asyncBoot()
			try await app.initializeUserCache(app)
			var headers = HTTPHeaders()
			headers.bearerAuthorization = BearerAuthorization(token: token.token)

			try await app.test(
				.GET,
				"/api/v3/fez/open?limit=1&search=\(suffix)",
				headers: headers,
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
					let list = try res.content.decode(FezListData.self)
					XCTAssertEqual(list.fezzes.map(\.title), ["Eligible \(suffix)"])
					XCTAssertEqual(list.paginator.total, 1)
				}
			)
		}
	}
}
