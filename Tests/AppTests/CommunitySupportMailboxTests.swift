import Foundation
import Testing
import Vapor

@testable import swiftarr

// Covers the Community Support additions to the privileged-mailbox table (#517): the mailbox row, the phantom account and its
// reserved name, and who may read the shared mailbox. The general machinery is covered by `PrivilegedMailboxTests`.
class CommunitySupportMailboxPureTests {

	// MARK: - Pure logic

	@Test
	func testCommunitySupportRowIsLast() {
		#expect(PrivilegedMailbox.all.map { $0.user } == [.TwitarrTeam, .moderator, .CommunitySupport])
	}

	@Test
	func testCommunitySupportRequirementAdmitsRoleHoldersAndTwitarrTeamButNotModerators() {
		guard let mailbox = PrivilegedMailbox.matching(queryParam: "CommunitySupport") else {
			Issue.record("No matching mailbox")
			return
		}
		#expect(mailbox.inbox == .communitySupportSeamail)
		#expect(mailbox.isSatisfied(accessLevel: .verified, roles: [.communitysupport]))
		#expect(mailbox.isSatisfied(accessLevel: .twitarrteam, roles: []))
		#expect(mailbox.isSatisfied(accessLevel: .tho, roles: []))
		#expect(!mailbox.isSatisfied(accessLevel: .moderator, roles: []))
		#expect(!mailbox.isSatisfied(accessLevel: .verified, roles: []))
	}

	@Test
	func testReservedUsernameIsCaseInsensitive() {
		for name in ["CommunitySupport", "communitysupport", "COMMUNITYSUPPORT", "cOmMuNiTySuPpOrT"] {
			#expect(PrivilegedUser.isReservedUsername(name))
		}
		#expect(!PrivilegedUser.isReservedUsername("communitysupporter"))
		#expect(!PrivilegedUser.isReservedUsername("community-support"))
	}

	@Test
	func testUsernameValidationRejectsReservedName() throws {
		let decoder = ValidatingJSONDecoder()
		for name in ["CommunitySupport", "communitysupport"] {
			let data = #"{"username":"\#(name)"}"#.data(using: .utf8)!
			let errors =
				try decoder.validate(UserUsernameData.self, from: data)?.validationFailures.map { $0.errorString } ?? []
			#expect(errors.contains("username is reserved"), "\(name): \(errors)")
		}
		let ok = try decoder.validate(
			UserUsernameData.self,
			from: #"{"username":"communitysupporter"}"#.data(using: .utf8)!
		)
		#expect(ok == nil)
	}
}

	// MARK: - Against a real app
extension SharedAppTests {

class CommunitySupportMailboxAppTests: SwiftarrBaseTest {

	private func makeUser(_ app: Application, username: String, accessLevel: UserAccessLevel, role: UserRoleType? = nil)
	async throws -> (token: String, id: UUID)
	{
		let user = User(
			username: username,
			password: try Bcrypt.hash("password1"),
			recoveryKey: try Bcrypt.hash("recovery key"),
			accessLevel: accessLevel
		)
		try await user.save(on: app.db)
		if let role = role {
			try await UserRole(user: user.requireID(), role: role).save(on: app.db)
		}
		let token = try Token.generate(for: user)
		try await token.save(on: app.db)
		try await app.updateUser(user.requireID())
		return (token.token, try user.requireID())
	}

	private func makeRequest(_ app: Application) -> Request {
		Request(application: app, method: .GET, url: URI(string: "/"), on: app.eventLoopGroup.next())
	}

	@Test
	func testPhantomAccountAndCategoryAreSeeded() async throws {
		try await withApp { app in
			let req = makeRequest(app)
			#expect(req.userCache.getUser(username: PrivilegedUser.CommunitySupport.rawValue) != nil)
			let category = try await Category.query(on: app.db).all()
				.first { $0.title == AddCommunitySupportCategory.title }
			#expect(category?.requiredRole == .communitysupport)
		}
	}

	@Test
	func testForChatPrefersModeratorOverCommunitySupport() async throws {
		try await withApp { app in
			let req = makeRequest(app)
			guard let modUser = req.userCache.getUser(username: PrivilegedUser.moderator.rawValue),
				let csUser = req.userCache.getUser(username: PrivilegedUser.CommunitySupport.rawValue)
			else {
				Issue.record("seed migrations should have created the moderator and CommunitySupport phantom accounts")
				return
			}
			let mailbox = PrivilegedMailbox.forChat(participantArray: [csUser.userID, modUser.userID], on: req)
			#expect(mailbox?.user == .moderator)
			#expect(
				PrivilegedMailbox.forChat(participantArray: [csUser.userID], on: req)?.user ==
				.CommunitySupport
			)
		}
	}

	@Test
	func testRosterIsRoleHoldersAndTwitarrTeamOnly() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8)
			let member = try await makeUser(
				app,
				username: "csm-\(suffix)",
				accessLevel: .verified,
				role: .communitysupport
			)
			let moderator = try await makeUser(app, username: "csmod-\(suffix)", accessLevel: .moderator)
			let tt = try await makeUser(app, username: "cstt-\(suffix)", accessLevel: .twitarrteam)
			let roster = PrivilegedMailbox.matching(queryParam: "communitysupport")!.members(on: makeRequest(app))
				.map { $0.userID }
			#expect(roster.contains(member.id))
			#expect(roster.contains(tt.id))
			#expect(
				!roster.contains(moderator.id),
				"plain moderators must not be in the Community Support roster"
			)
		}
	}

	@Test
	func testForuserCommunitySupportAccess() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8)
			let member = try await makeUser(
				app,
				username: "csm-\(suffix)",
				accessLevel: .verified,
				role: .communitysupport
			)
			let moderator = try await makeUser(app, username: "csmod-\(suffix)", accessLevel: .moderator)
			let plain = try await makeUser(app, username: "csplain-\(suffix)", accessLevel: .verified)
			for (token, expected, name) in [
				(member.token, HTTPResponseStatus.ok, "member"), (moderator.token, .forbidden, "moderator"), (plain.token, .forbidden, "plain"),
			] {
				try await app.test(
					.GET,
					"/api/v3/fez/owner?foruser=communitysupport",
					beforeRequest: { req async throws in
						req.headers.bearerAuthorization = BearerAuthorization(token: token)
					},
					afterResponse: { res async throws in #expect(res.status == expected, "\(name)") }
				)
			}
		}
	}
}
}
