import Fluent
import Testing
import XCTVapor

@testable import swiftarr

// Staff account lookup and one-time registration-code recovery unlock (issue #520).
class AdminAccountManagementTests: XCTestCase, SwiftarrBaseTest {

	private func makeUser(
		_ app: Application,
		username: String,
		accessLevel: UserAccessLevel,
		verification: String? = nil
	) async throws -> User {
		let user = User(
			username: username,
			password: try Bcrypt.hash("password1"),
			recoveryKey: try Bcrypt.hash("recovery key"),
			verification: verification,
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

	private func recoveryBody(username: String, key: String) -> UserRecoveryData {
		UserRecoveryData(username: username, recoveryKey: key, newPassword: "newpassword1")
	}

	private func bootCache(_ app: Application) async throws {
		try await app.asyncBoot()
		try await app.initializeUserCache(app)
	}

	func testFindByUser_ReportsSpentRecovery() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let staff = try await makeUser(app, username: "acctmgr-\(suffix)", accessLevel: .verified)
			try await UserRole(user: staff.requireID(), role: .accountmanager).create(on: app.db)
			let target = try await makeUser(
				app,
				username: "spent-\(suffix)",
				accessLevel: .verified,
				verification: "*abc123"
			)
			let staffToken = try await makeToken(app, for: staff)
			try await bootCache(app)

			try await app.test(
				.GET,
				"/api/v3/admin/regcodes/findbyuser/\(try target.requireID())",
				headers: bearer(staffToken),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
					let data = try res.content.decode(RegistrationCodeUserData.self)
					XCTAssertTrue(data.hasUsedRegCodeForPasswordRecovery)
					XCTAssertNotNil(data.accountCreatedAt)
				}
			)
		}
	}

	func testFindByUser_ReportsUnspentRecovery() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let staff = try await makeUser(app, username: "acctmgr-\(suffix)", accessLevel: .verified)
			try await UserRole(user: staff.requireID(), role: .accountmanager).create(on: app.db)
			let target = try await makeUser(
				app,
				username: "unspent-\(suffix)",
				accessLevel: .verified,
				verification: "abc123"
			)
			let staffToken = try await makeToken(app, for: staff)
			try await bootCache(app)

			try await app.test(
				.GET,
				"/api/v3/admin/regcodes/findbyuser/\(try target.requireID())",
				headers: bearer(staffToken),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
					let data = try res.content.decode(RegistrationCodeUserData.self)
					XCTAssertFalse(data.hasUsedRegCodeForPasswordRecovery)
				}
			)
		}
	}

	func testUnlock_ForbiddenWithoutRole() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let verified = try await makeUser(app, username: "verified-\(suffix)", accessLevel: .verified)
			let target = try await makeUser(
				app,
				username: "target-\(suffix)",
				accessLevel: .verified,
				verification: "*abc123"
			)
			let verifiedToken = try await makeToken(app, for: verified)
			try await bootCache(app)

			try await app.test(
				.POST,
				"/api/v3/admin/regcodes/unlock/\(try target.requireID())",
				headers: bearer(verifiedToken),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .forbidden)
				}
			)
		}
	}

	func testUnlock_AllowedForAccountManager() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let staff = try await makeUser(app, username: "acctmgr-\(suffix)", accessLevel: .verified)
			try await UserRole(user: staff.requireID(), role: .accountmanager).create(on: app.db)
			let target = try await makeUser(
				app,
				username: "unlock-mgr-\(suffix)",
				accessLevel: .verified,
				verification: "*abc123"
			)
			let staffToken = try await makeToken(app, for: staff)
			try await bootCache(app)

			try await app.test(
				.POST,
				"/api/v3/admin/regcodes/unlock/\(try target.requireID())",
				headers: bearer(staffToken),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
					let data = try res.content.decode(RegistrationCodeUserData.self)
					XCTAssertFalse(data.hasUsedRegCodeForPasswordRecovery)
				}
			)

			let reloaded = try await User.find(target.requireID(), on: app.db)
			XCTAssertEqual(reloaded?.verification, "abc123")
		}
	}

	func testUnlock_AllowedForTwitarrTeam() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let staff = try await makeUser(app, username: "tt-\(suffix)", accessLevel: .twitarrteam)
			let target = try await makeUser(
				app,
				username: "unlock-tt-\(suffix)",
				accessLevel: .verified,
				verification: "*abc123"
			)
			let staffToken = try await makeToken(app, for: staff)
			try await bootCache(app)

			try await app.test(
				.POST,
				"/api/v3/admin/regcodes/unlock/\(try target.requireID())",
				headers: bearer(staffToken),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
				}
			)

			let reloaded = try await User.find(target.requireID(), on: app.db)
			XCTAssertEqual(reloaded?.verification, "abc123")
		}
	}

	func testUnlock_SpentCodeRecoversAgain() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let staff = try await makeUser(app, username: "acctmgr-\(suffix)", accessLevel: .verified)
			try await UserRole(user: staff.requireID(), role: .accountmanager).create(on: app.db)
			let username = "recover-again-\(suffix)"
			let target = try await makeUser(
				app,
				username: username,
				accessLevel: .verified,
				verification: "*abc123"
			)
			let staffToken = try await makeToken(app, for: staff)
			try await bootCache(app)

			try await app.test(
				.POST,
				"/api/v3/admin/regcodes/unlock/\(try target.requireID())",
				headers: bearer(staffToken),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
				}
			)

			try await app.test(
				.POST,
				"/api/v3/auth/recovery",
				beforeRequest: { req async throws in
					try req.content.encode(recoveryBody(username: username, key: "abc123"))
				},
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok, "an unlocked registration code must recover the account")
				}
			)

			let reloaded = try await User.find(target.requireID(), on: app.db)
			XCTAssertEqual(reloaded?.verification, "*abc123")
		}
	}

	func testUnlock_ClearsRecoveryAttemptsLockout() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let staff = try await makeUser(app, username: "acctmgr-\(suffix)", accessLevel: .verified)
			try await UserRole(user: staff.requireID(), role: .accountmanager).create(on: app.db)
			let username = "lockout-\(suffix)"
			let target = try await makeUser(
				app,
				username: username,
				accessLevel: .verified,
				verification: "abc123"
			)
			let staffToken = try await makeToken(app, for: staff)
			try await bootCache(app)

			for _ in 0..<5 {
				try await app.test(
					.POST,
					"/api/v3/auth/recovery",
					beforeRequest: { req async throws in
						try req.content.encode(recoveryBody(username: username, key: "zzz999"))
					},
					afterResponse: { res async throws in
						XCTAssertEqual(res.status, .badRequest)
					}
				)
			}

			try await app.test(
				.POST,
				"/api/v3/auth/recovery",
				beforeRequest: { req async throws in
					try req.content.encode(recoveryBody(username: username, key: "abc123"))
				},
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .tooManyRequests, "five failed recoveries must lock the account")
				}
			)

			try await app.test(
				.POST,
				"/api/v3/admin/regcodes/unlock/\(try target.requireID())",
				headers: bearer(staffToken),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
				}
			)

			try await app.test(
				.POST,
				"/api/v3/auth/recovery",
				beforeRequest: { req async throws in
					try req.content.encode(recoveryBody(username: username, key: "abc123"))
				},
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok, "unlock must clear the recovery-attempts lockout")
				}
			)
		}
	}

	func testFind_SpacedCodeMatchesUnspaced() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(5).lowercased()
			let code = "t\(suffix)"
			let staff = try await makeUser(app, username: "acctmgr-\(suffix)", accessLevel: .verified)
			try await UserRole(user: staff.requireID(), role: .accountmanager).create(on: app.db)
			let target = try await makeUser(
				app,
				username: "find-space-\(suffix)",
				accessLevel: .verified,
				verification: code
			)
			let record = RegistrationCode(code: code)
			record.$user.id = try target.requireID()
			try await record.save(on: app.db)
			let staffToken = try await makeToken(app, for: staff)
			try await bootCache(app)

			let spaced = "\(code.prefix(3))%20\(code.dropFirst(3))"
			try await app.test(
				.GET,
				"/api/v3/admin/regcodes/find/\(spaced)",
				headers: bearer(staffToken),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
					let headers = try res.content.decode([UserHeader].self)
					XCTAssertEqual(headers.first?.userID, try target.requireID())
				}
			)

			try await app.test(
				.GET,
				"/api/v3/admin/regcodes/find/\(code)",
				headers: bearer(staffToken),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
					let headers = try res.content.decode([UserHeader].self)
					XCTAssertEqual(headers.first?.userID, try target.requireID())
				}
			)
		}
	}

	func testFindByUser_LogsRegCodeViewed() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let staff = try await makeUser(app, username: "acctmgr-\(suffix)", accessLevel: .verified)
			try await UserRole(user: staff.requireID(), role: .accountmanager).create(on: app.db)
			let target = try await makeUser(
				app,
				username: "logview-\(suffix)",
				accessLevel: .verified,
				verification: "abc123"
			)
			let staffToken = try await makeToken(app, for: staff)
			try await bootCache(app)

			try await app.test(
				.GET,
				"/api/v3/admin/regcodes/findbyuser/\(try target.requireID())",
				headers: bearer(staffToken),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
				}
			)

			let actionCount = try await ModeratorAction.query(on: app.db)
				.filter(\.$contentType == .userProfile)
				.filter(\.$actionType == .regCodeViewed)
				.filter(\.$actor.$id == staff.requireID())
				.filter(\.$target.$id == target.requireID())
				.count()
			XCTAssertEqual(actionCount, 1, "viewing a user's registration code should log one ModeratorAction")
		}
	}

	func testUnlock_LogsAccountUnlocked() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let staff = try await makeUser(app, username: "acctmgr-\(suffix)", accessLevel: .verified)
			try await UserRole(user: staff.requireID(), role: .accountmanager).create(on: app.db)
			let target = try await makeUser(
				app,
				username: "logunlock-\(suffix)",
				accessLevel: .verified,
				verification: "*abc123"
			)
			let staffToken = try await makeToken(app, for: staff)
			try await bootCache(app)

			try await app.test(
				.POST,
				"/api/v3/admin/regcodes/unlock/\(try target.requireID())",
				headers: bearer(staffToken),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
				}
			)

			let actionCount = try await ModeratorAction.query(on: app.db)
				.filter(\.$contentType == .userProfile)
				.filter(\.$actionType == .accountUnlocked)
				.filter(\.$actor.$id == staff.requireID())
				.filter(\.$target.$id == target.requireID())
				.count()
			XCTAssertEqual(actionCount, 1, "unlocking an account should log one ModeratorAction")
		}
	}

	func testFindByCode_LogsRegCodeSearched() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(5).lowercased()
			let code = "t\(suffix)"
			let staff = try await makeUser(app, username: "acctmgr-\(suffix)", accessLevel: .verified)
			try await UserRole(user: staff.requireID(), role: .accountmanager).create(on: app.db)
			let target = try await makeUser(
				app,
				username: "logfind-\(suffix)",
				accessLevel: .verified,
				verification: code
			)
			let record = RegistrationCode(code: code)
			record.$user.id = try target.requireID()
			try await record.save(on: app.db)
			let staffToken = try await makeToken(app, for: staff)
			try await bootCache(app)

			try await app.test(
				.GET,
				"/api/v3/admin/regcodes/find/\(code)",
				headers: bearer(staffToken),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
				}
			)

			let actionCount = try await ModeratorAction.query(on: app.db)
				.filter(\.$contentType == .userProfile)
				.filter(\.$actionType == .regCodeSearched)
				.filter(\.$actor.$id == staff.requireID())
				.filter(\.$target.$id == target.requireID())
				.count()
			XCTAssertEqual(actionCount, 1, "searching for a user by reg code should log one ModeratorAction")
		}
	}

	func testFind_UnusedCodeReturnsEmptyArray() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(5).lowercased()
			let code = "t\(suffix)"
			let staff = try await makeUser(app, username: "acctmgr-\(suffix)", accessLevel: .verified)
			try await UserRole(user: staff.requireID(), role: .accountmanager).create(on: app.db)
			let record = RegistrationCode(code: code)
			try await record.save(on: app.db)
			let staffToken = try await makeToken(app, for: staff)
			try await bootCache(app)

			try await app.test(
				.GET,
				"/api/v3/admin/regcodes/find/\(code)",
				headers: bearer(staffToken),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
					let headers = try res.content.decode([UserHeader].self)
					XCTAssertTrue(headers.isEmpty, "an unused reg code should return an empty array")
				}
			)

			let actionCount = try await ModeratorAction.query(on: app.db)
				.filter(\.$contentType == .userProfile)
				.filter(\.$actionType == .regCodeSearched)
				.filter(\.$actor.$id == staff.requireID())
				.count()
			XCTAssertEqual(actionCount, 0, "searching for an unused reg code has no target user, so nothing is logged")
		}
	}

	// MARK: - Staff targets

	/// Returns the status of `findbyuser` and `unlock` against `target` when called by `caller`.
	private func manageStatuses(_ app: Application, token: String, target: User) async throws -> [HTTPStatus] {
		try await bootCache(app)
		var statuses: [HTTPStatus] = []
		let targetID = try target.requireID()
		try await app.test(.GET, "/api/v3/admin/regcodes/findbyuser/\(targetID)", headers: bearer(token)) { res async in
			statuses.append(res.status)
		}
		try await app.test(.POST, "/api/v3/admin/regcodes/unlock/\(targetID)", headers: bearer(token)) { res async in
			statuses.append(res.status)
		}
		return statuses
	}

	// A registration code resets the account's password, so an Account Manager must not see or unlock a staff account's code.
	func testAccountManager_CannotManageStaffAccounts() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let manager = try await makeUser(app, username: "acctmgr-\(suffix)", accessLevel: .verified)
			try await UserRole(user: manager.requireID(), role: .accountmanager).create(on: app.db)
			let token = try await makeToken(app, for: manager)
			for level: UserAccessLevel in [.moderator, .twitarrteam, .tho] {
				let target = try await makeUser(
					app,
					username: "staff-\(level.rawValue)-\(suffix)",
					accessLevel: level,
					verification: "*abc123"
				)
				let statuses = try await manageStatuses(app, token: token, target: target)
				XCTAssertEqual(statuses, [.forbidden, .forbidden], "account manager vs \(level)")
				let reloaded = try await User.find(target.requireID(), on: app.db)
				XCTAssertEqual(reloaded?.verification, "*abc123", "a refused unlock must not un-spend the code")
			}
		}
	}

	// A staff alt account protects the whole family, since the alts share a registration code.
	func testAccountManager_CannotManageUserWithStaffAlt() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let manager = try await makeUser(app, username: "acctmgr-\(suffix)", accessLevel: .verified)
			try await UserRole(user: manager.requireID(), role: .accountmanager).create(on: app.db)
			let primary = try await makeUser(app, username: "primary-\(suffix)", accessLevel: .verified, verification: "abc123")
			let alt = User(
				username: "alt-\(suffix)",
				password: try Bcrypt.hash("password1"),
				recoveryKey: try Bcrypt.hash("recovery key"),
				verification: "abc123",
				parent: primary,
				accessLevel: .moderator
			)
			try await alt.save(on: app.db)
			let token = try await makeToken(app, for: manager)
			let statuses = try await manageStatuses(app, token: token, target: primary)
			XCTAssertEqual(statuses, [.forbidden, .forbidden])
		}
	}

	func testTwitarrTeam_CanManageModeratorButNotTHO() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let tt = try await makeUser(app, username: "tt-\(suffix)", accessLevel: .twitarrteam)
			let mod = try await makeUser(app, username: "mod-\(suffix)", accessLevel: .moderator, verification: "*abc123")
			let tho = try await makeUser(app, username: "tho-\(suffix)", accessLevel: .tho, verification: "*bcd234")
			let token = try await makeToken(app, for: tt)
			let modStatuses = try await manageStatuses(app, token: token, target: mod)
			XCTAssertEqual(modStatuses, [.ok, .ok])
			let thoStatuses = try await manageStatuses(app, token: token, target: tho)
			XCTAssertEqual(thoStatuses, [.forbidden, .forbidden])
		}
	}
}
