import Fluent
import XCTVapor

@testable import swiftarr

// Moderators can act on regular users, but not on staff accounts above them, and can't post as a role they don't hold.
class ModerationStaffGuardTests: XCTestCase, SwiftarrBaseTest {

	private func makeUser(_ app: Application, prefix: String, accessLevel: UserAccessLevel, parent: User? = nil)
		async throws -> User
	{
		let user = User(
			username: "\(prefix)-\(UUID().uuidString.prefix(8).lowercased())",
			password: try Bcrypt.hash("password1", cost: 4),
			recoveryKey: try Bcrypt.hash("recovery key", cost: 4),
			parent: parent,
			accessLevel: accessLevel
		)
		try await user.save(on: app.db)
		return user
	}

	private func makeToken(_ app: Application, for user: User) async throws -> String {
		let token = try Token.generate(for: user)
		try await token.save(on: app.db)
		return token.token
	}

	private func bootCache(_ app: Application) async throws {
		try await app.asyncBoot()
		try await app.initializeUserCache(app)
	}

	private func headers(_ token: String) -> HTTPHeaders {
		var headers = HTTPHeaders()
		headers.bearerAuthorization = BearerAuthorization(token: token)
		headers.contentType = .json
		return headers
	}

	// MARK: - Temp quarantine

	func testTempQuarantine_StillWorksOnRegularUsers() async throws {
		try await withApp { app in
			let target = try await makeUser(app, prefix: "tq-user", accessLevel: .verified)
			let moderator = try await makeUser(app, prefix: "tq-mod", accessLevel: .moderator)
			let token = try await makeToken(app, for: moderator)
			try await bootCache(app)

			try await app.test(.POST, "/api/v3/mod/user/\(try target.requireID())/tempquarantine/24", headers: headers(token)) { res async in
				XCTAssertEqual(res.status, .ok)
			}
			let reloaded = try await User.find(target.requireID(), on: app.db)
			XCTAssertNotNil(reloaded?.tempQuarantineUntil)
		}
	}

	// MARK: - Profile moderation

	func testProfileSetState_RefusesStaffProfiles() async throws {
		try await withApp { app in
			let staff = try await makeUser(app, prefix: "pm-staff", accessLevel: .tho)
			let target = try await makeUser(app, prefix: "pm-user", accessLevel: .verified)
			let moderator = try await makeUser(app, prefix: "pm-mod", accessLevel: .moderator)
			let token = try await makeToken(app, for: moderator)
			try await bootCache(app)

			try await app.test(.POST, "/api/v3/mod/profile/\(try staff.requireID())/setstate/locked", headers: headers(token)) { res async in
				XCTAssertEqual(res.status, .badRequest)
			}
			try await app.test(.POST, "/api/v3/mod/profile/\(try target.requireID())/setstate/locked", headers: headers(token)) { res async in
				XCTAssertEqual(res.status, .ok)
			}
			let reloadedStaff = try await User.find(staff.requireID(), on: app.db)
			XCTAssertEqual(reloadedStaff?.moderationStatus, .normal)
		}
	}

	// MARK: - Posting as @TwitarrTeam

	/// Creates a forum in a regular category with `postAsTwitarrTeam` set, returning the first post's author username.
	private func createForumPostingAsTwitarrTeam(_ app: Application, token: String) async throws -> String? {
		let category = Category(title: "PostAs \(UUID().uuidString.prefix(8))", purpose: "test fixture")
		try await category.save(on: app.db)
		let body = """
			{"title":"Notice","firstPost":{"text":"hi","images":[],"postAsModerator":false,"postAsTwitarrTeam":true}}
			"""
		var author: String?
		try await app.test(.POST, "/api/v3/forum/categories/\(try category.requireID())/create", headers: headers(token),
				body: ByteBuffer(string: body)) { res async throws in
			XCTAssertEqual(res.status, .ok, res.body.string)
			author = try res.content.decode(ForumData.self).posts.first?.author.username
		}
		return author
	}

	func testPostAsTwitarrTeam_IgnoredForModerators() async throws {
		try await withApp { app in
			let moderator = try await makeUser(app, prefix: "pa-mod", accessLevel: .moderator)
			let token = try await makeToken(app, for: moderator)
			try await bootCache(app)
			let author = try await createForumPostingAsTwitarrTeam(app, token: token)
			XCTAssertEqual(author, moderator.username, "a moderator must not be able to post as @TwitarrTeam")
		}
	}

	func testPostAsTwitarrTeam_WorksForTwitarrTeam() async throws {
		try await withApp { app in
			let tt = try await makeUser(app, prefix: "pa-tt", accessLevel: .twitarrteam)
			let token = try await makeToken(app, for: tt)
			try await bootCache(app)
			let author = try await createForumPostingAsTwitarrTeam(app, token: token)
			XCTAssertEqual(author, "TwitarrTeam")
		}
	}
}
