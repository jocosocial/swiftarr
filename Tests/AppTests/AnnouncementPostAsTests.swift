import Testing
import Vapor

@testable import swiftarr

extension SharedAppTests {

// Who may author announcements as whom (issue #589):
//
// Caller          | self | TwitarrTeam | THO | admin
// ----------------+------+-------------+-----+------
// TwitarrTeam     | yes  | yes         | no  | yes
// THO             | yes  | no          | yes | yes
// admin           | yes  | yes         | yes | yes
//
// Unknown values (including "moderator") are forbidden. Editing never changes the
// existing author, even when a decoded postAsUser value is supplied.
class AnnouncementPostAsTests: SwiftarrBaseTest {

	private struct Accounts {
		let ttUsername: String
		let ttToken: String
		let thoUsername: String
		let thoToken: String
		let adminUsername: String
		let adminToken: String
	}

	private func makeUser(_ app: Application, username: String, accessLevel: UserAccessLevel) async throws -> User {
		let user = User(
			username: username,
			password: try Bcrypt.hash("password1"),
			recoveryKey: try Bcrypt.hash("recovery key"),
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

	private func bearer(_ token: String) -> HTTPHeaders {
		var headers = HTTPHeaders()
		headers.bearerAuthorization = BearerAuthorization(token: token)
		return headers
	}

	private func makeAccounts(_ app: Application) async throws -> Accounts {
		let suffix = UUID().uuidString.prefix(8).lowercased()
		let tt = try await makeUser(app, username: "tt-\(suffix)", accessLevel: .twitarrteam)
		let tho = try await makeUser(app, username: "tho-\(suffix)", accessLevel: .tho)
		let admin = try await makeUser(app, username: "adm-\(suffix)", accessLevel: .admin)
		let ttToken = try await makeToken(app, for: tt)
		let thoToken = try await makeToken(app, for: tho)
		let adminToken = try await makeToken(app, for: admin)
		try await app.updateUsers([tt.requireID(), tho.requireID(), admin.requireID()])
		return Accounts(
			ttUsername: tt.username,
			ttToken: ttToken,
			thoUsername: tho.username,
			thoToken: thoToken,
			adminUsername: admin.username,
			adminToken: adminToken
		)
	}

	private func futureISO() -> String {
		ISO8601DateFormatter([.withInternetDateTime, .withFractionalSeconds])
			.string(from: Date().addingTimeInterval(86_400))
	}

	private func bodyJSON(text: String, postAsUser: String?) -> String {
		let until = futureISO()
		if let postAsUser {
			return #"{"text":"\#(text)","displayUntil":"\#(until)","postAsUser":"\#(postAsUser)"}"#
		}
		return #"{"text":"\#(text)","displayUntil":"\#(until)"}"#
	}

	private func uniqueText(_ label: String) -> String {
		"589-\(label)-\(UUID().uuidString.prefix(8).lowercased())"
	}

	@discardableResult
	private func postCreate(
		_ app: Application,
		token: String,
		text: String,
		postAsUser: String? = nil
	) async throws -> HTTPStatus {
		var status: HTTPStatus = .internalServerError
		try await app.test(
			.POST,
			"/api/v3/notification/announcement/create",
			headers: bearer(token),
			beforeRequest: { req async throws in
				req.headers.contentType = .json
				req.body = ByteBuffer(string: bodyJSON(text: text, postAsUser: postAsUser))
			},
			afterResponse: { res async throws in
				status = res.status
			}
		)
		return status
	}

	private func fetchByText(_ app: Application, token: String, text: String) async throws -> AnnouncementData {
		var match: AnnouncementData?
		try await app.test(
			.GET,
			"/api/v3/notification/announcements?inactives=true",
			headers: bearer(token),
			afterResponse: { res async throws in
				#expect(res.status == .ok)
				let all = try res.content.decode([AnnouncementData].self)
				match = all.first { $0.text == text }
			}
		)
		return try #require(match, "expected an announcement with text \(text)")
	}

	private func postEdit(
		_ app: Application,
		token: String,
		id: Int,
		text: String,
		postAsUser: String? = nil
	) async throws -> (HTTPStatus, AnnouncementData?) {
		var status: HTTPStatus = .internalServerError
		var decoded: AnnouncementData?
		try await app.test(
			.POST,
			"/api/v3/notification/announcement/\(id)/edit",
			headers: bearer(token),
			beforeRequest: { req async throws in
				req.headers.contentType = .json
				req.body = ByteBuffer(string: bodyJSON(text: text, postAsUser: postAsUser))
			},
			afterResponse: { res async throws in
				status = res.status
				if res.status == .ok {
					decoded = try res.content.decode(AnnouncementData.self)
				}
			}
		)
		return (status, decoded)
	}

	@Test
	func testTTPostsAsSelf() async throws {
		try await withApp { app in
			let accounts = try await makeAccounts(app)
			let text = uniqueText("tt-self")
			let status = try await postCreate(app, token: accounts.ttToken, text: text)
			#expect(status == .created)
			let announcement = try await fetchByText(app, token: accounts.ttToken, text: text)
			#expect(announcement.author.username == accounts.ttUsername)
		}
	}

	@Test
	func testTTPostsAsTwitarrTeam() async throws {
		try await withApp { app in
			let accounts = try await makeAccounts(app)
			let text = uniqueText("tt-as-tt")
			let status = try await postCreate(
				app,
				token: accounts.ttToken,
				text: text,
				postAsUser: PrivilegedUser.TwitarrTeam.rawValue
			)
			#expect(status == .created)
			let announcement = try await fetchByText(app, token: accounts.ttToken, text: text)
			#expect(announcement.author.username == PrivilegedUser.TwitarrTeam.rawValue)
		}
	}

	@Test
	func testTTPostsAsAdmin() async throws {
		try await withApp { app in
			let accounts = try await makeAccounts(app)
			let text = uniqueText("tt-as-admin")
			let status = try await postCreate(
				app,
				token: accounts.ttToken,
				text: text,
				postAsUser: PrivilegedUser.admin.rawValue
			)
			#expect(status == .created)
			let announcement = try await fetchByText(app, token: accounts.ttToken, text: text)
			#expect(announcement.author.username == PrivilegedUser.admin.rawValue)
		}
	}

	@Test
	func testTTCannotPostAsTHO() async throws {
		try await withApp { app in
			let accounts = try await makeAccounts(app)
			let status = try await postCreate(
				app,
				token: accounts.ttToken,
				text: uniqueText("tt-as-tho"),
				postAsUser: PrivilegedUser.THO.rawValue
			)
			#expect(status == .forbidden)
		}
	}

	@Test
	func testTHOPostsAsTHO() async throws {
		try await withApp { app in
			let accounts = try await makeAccounts(app)
			let text = uniqueText("tho-as-tho")
			let status = try await postCreate(
				app,
				token: accounts.thoToken,
				text: text,
				postAsUser: PrivilegedUser.THO.rawValue
			)
			#expect(status == .created)
			let announcement = try await fetchByText(app, token: accounts.thoToken, text: text)
			#expect(announcement.author.username == PrivilegedUser.THO.rawValue)
		}
	}

	@Test
	func testTHOPostsAsAdmin() async throws {
		try await withApp { app in
			let accounts = try await makeAccounts(app)
			let text = uniqueText("tho-as-admin")
			let status = try await postCreate(
				app,
				token: accounts.thoToken,
				text: text,
				postAsUser: PrivilegedUser.admin.rawValue
			)
			#expect(status == .created)
			let announcement = try await fetchByText(app, token: accounts.thoToken, text: text)
			#expect(announcement.author.username == PrivilegedUser.admin.rawValue)
		}
	}

	@Test
	func testTHOCannotPostAsTwitarrTeam() async throws {
		try await withApp { app in
			let accounts = try await makeAccounts(app)
			let status = try await postCreate(
				app,
				token: accounts.thoToken,
				text: uniqueText("tho-as-tt"),
				postAsUser: PrivilegedUser.TwitarrTeam.rawValue
			)
			#expect(status == .forbidden)
		}
	}

	@Test
	func testAdminPostsAsTwitarrTeamAndTHO() async throws {
		try await withApp { app in
			let accounts = try await makeAccounts(app)
			let asTT = uniqueText("admin-as-tt")
			let asTHO = uniqueText("admin-as-tho")
			let ttStatus = try await postCreate(
				app,
				token: accounts.adminToken,
				text: asTT,
				postAsUser: PrivilegedUser.TwitarrTeam.rawValue
			)
			let thoStatus = try await postCreate(
				app,
				token: accounts.adminToken,
				text: asTHO,
				postAsUser: PrivilegedUser.THO.rawValue
			)
			#expect(ttStatus == .created)
			#expect(thoStatus == .created)
			let ttAnnouncement = try await fetchByText(app, token: accounts.adminToken, text: asTT)
			let thoAnnouncement = try await fetchByText(app, token: accounts.adminToken, text: asTHO)
			#expect(ttAnnouncement.author.username == PrivilegedUser.TwitarrTeam.rawValue)
			#expect(thoAnnouncement.author.username == PrivilegedUser.THO.rawValue)
		}
	}

	@Test
	func testUnknownPostAsIsForbidden() async throws {
		try await withApp { app in
			let accounts = try await makeAccounts(app)
			let modStatus = try await postCreate(
				app,
				token: accounts.ttToken,
				text: uniqueText("unknown-mod"),
				postAsUser: PrivilegedUser.moderator.rawValue
			)
			let unknownStatus = try await postCreate(
				app,
				token: accounts.ttToken,
				text: uniqueText("unknown-user"),
				postAsUser: "someuser"
			)
			#expect(modStatus == .forbidden)
			#expect(unknownStatus == .forbidden)
		}
	}

	static let authorizationMatrix: [(UserAccessLevel, PrivilegedUser, Bool)] = [
			(.twitarrteam, .TwitarrTeam, true),
			(.twitarrteam, .THO, false),
			(.twitarrteam, .admin, true),
			(.tho, .TwitarrTeam, false),
			(.tho, .THO, true),
			(.tho, .admin, true),
			(.admin, .TwitarrTeam, true),
			(.admin, .THO, true),
			(.admin, .admin, true),
			(.admin, .moderator, false),
		]

	@Test(arguments: authorizationMatrix)
	func testAnnouncementPostAsAuthorizationMatrix(caller: UserAccessLevel, target: PrivilegedUser, allowed: Bool) {
		#expect(
			target.canPostAs(from: caller, for: .announcement) == allowed,
			"Unexpected announcement authorization for caller \(caller) as \(target)"
		)
	}

	@Test
	func testEditKeepsAuthorWhenPostAsAbsent() async throws {
		try await withApp { app in
			let accounts = try await makeAccounts(app)
			let text = uniqueText("edit-keep")
			let createStatus = try await postCreate(
				app,
				token: accounts.ttToken,
				text: text,
				postAsUser: PrivilegedUser.TwitarrTeam.rawValue
			)
			#expect(createStatus == .created)
			let created = try await fetchByText(app, token: accounts.ttToken, text: text)
			#expect(created.author.username == PrivilegedUser.TwitarrTeam.rawValue)
			let editedText = text + "-edited"
			let (status, edited) = try await postEdit(
				app,
				token: accounts.ttToken,
				id: created.id,
				text: editedText
			)
			#expect(status == .ok)
			#expect(try #require(edited).author.username == PrivilegedUser.TwitarrTeam.rawValue)
		}
	}

	@Test
	func testEditKeepsAuthorWhenAuthorizedPostAsIsGiven() async throws {
		try await withApp { app in
			let accounts = try await makeAccounts(app)
			let text = uniqueText("edit-change")
			let createStatus = try await postCreate(app, token: accounts.ttToken, text: text)
			#expect(createStatus == .created)
			let created = try await fetchByText(app, token: accounts.ttToken, text: text)
			#expect(created.author.username == accounts.ttUsername)
			let editedText = text + "-edited"
			let (status, edited) = try await postEdit(
				app,
				token: accounts.ttToken,
				id: created.id,
				text: editedText,
				postAsUser: PrivilegedUser.admin.rawValue
			)
			#expect(status == .ok)
			#expect(try #require(edited).author.username == accounts.ttUsername)
		}
	}

	@Test
	func testEditRejectsUnauthorizedDecodedPostAs() async throws {
		try await withApp { app in
			let accounts = try await makeAccounts(app)
			let text = uniqueText("edit-unauthorized")
			let createStatus = try await postCreate(app, token: accounts.ttToken, text: text)
			#expect(createStatus == .created)
			let created = try await fetchByText(app, token: accounts.ttToken, text: text)
			let (status, edited) = try await postEdit(
				app,
				token: accounts.ttToken,
				id: created.id,
				text: text + "-edited",
				postAsUser: PrivilegedUser.THO.rawValue
			)
			#expect(status == .forbidden)
			#expect(edited == nil)
		}
	}

	@Test
	func testRejectedEditDoesNotRestoreDeletedAnnouncement() async throws {
		try await withApp { app in
			let accounts = try await makeAccounts(app)
			let text = uniqueText("edit-deleted")
			let createStatus = try await postCreate(app, token: accounts.ttToken, text: text)
			#expect(createStatus == .created)
			let created = try await fetchByText(app, token: accounts.ttToken, text: text)

			var deleteStatus: HTTPStatus?
			try await app.test(
				.DELETE,
				"/api/v3/notification/announcement/\(created.id)",
				headers: bearer(accounts.ttToken),
				afterResponse: { res async throws in deleteStatus = res.status }
			)
			#expect(deleteStatus == .noContent)

			let (status, edited) = try await postEdit(
				app,
				token: accounts.ttToken,
				id: created.id,
				text: text + "-edited",
				postAsUser: PrivilegedUser.THO.rawValue
			)
			#expect(status == .forbidden)
			#expect(edited == nil)

			var afterRejectedEdit: AnnouncementData?
			try await app.test(
				.GET,
				"/api/v3/notification/announcement/\(created.id)",
				headers: bearer(accounts.ttToken),
				afterResponse: { res async throws in
					#expect(res.status == .ok)
					afterRejectedEdit = try res.content.decode(AnnouncementData.self)
				}
			)
			#expect(try #require(afterRejectedEdit).isDeleted)
		}
	}

}
}