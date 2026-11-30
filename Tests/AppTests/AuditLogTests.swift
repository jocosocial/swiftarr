import Fluent
import XCTVapor

@testable import swiftarr

// The audit log: settings changes, auto-quarantine, role grants and revokes (issue #613).
class AuditLogTests: XCTestCase, SwiftarrBaseTest {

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

	private func bootCache(_ app: Application) async throws {
		try await app.asyncBoot()
		try await app.initializeUserCache(app)
	}

	func testSettingsUpdateIsLogged() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let admin = try await makeUser(app, username: "admin-\(suffix)", accessLevel: .admin)
			let token = try await makeToken(app, for: admin)
			try await bootCache(app)
			let originalMax = Settings.shared.maximumTwarrts
			let originalDisabled = Settings.shared.disabledFeatures
			defer {
				Settings.shared.maximumTwarrts = originalMax
				Settings.shared.disabledFeatures = originalDisabled
			}

			var update = SettingsUpdateData(enableFeatures: [], disableFeatures: [SettingsAppFeaturePair(app: "all", feature: "forums")])
			update.maximumTwarrts = originalMax + 7
			try await app.test(
				.POST,
				"/api/v3/admin/serversettings/update",
				headers: bearer(token),
				beforeRequest: { req in try req.content.encode(update) },
				afterResponse: { res async throws in XCTAssertEqual(res.status, .ok) }
			)

			let entries = try await AuditLogEntry.query(on: app.db).filter(\.$eventType == .settingsChanged)
				.filter(\.$actor.$id == (try admin.requireID())).all()
			XCTAssertEqual(entries.count, 1)
			let entry = try XCTUnwrap(entries.first)
			XCTAssertEqual(entry.$actor.id, try admin.requireID())
			XCTAssertEqual(entry.details["featuresDisabled"], "all:forums")
			XCTAssertEqual(entry.details["maximumTwarrts"], "\(originalMax) -> \(originalMax + 7)")
		}
	}

	func testSettingsAuditSnapshotCoversEveryEditableSetting() async throws {
		try await withApp { app in
			let settings = SettingsAdminData(Settings.shared)
			let snapshot = settings.auditSnapshot()
			let fields = Mirror(reflecting: settings).children.compactMap { $0.label }.filter { $0 != "disabledFeatures" }
			XCTAssertEqual(Set(snapshot.keys), Set(fields), "every field of SettingsAdminData, except feature flags, is audited")
			XCTAssertFalse(snapshot.values.contains { $0.contains("Optional(") }, "optionals are unwrapped")
		}
	}

	func testChangingAnOptionalSettingIsLogged() async throws {
		let since = Date()
		try await withApp { app in
			let originalSSID = Settings.shared.shipWifiSSID
			defer { Settings.shared.shipWifiSSID = originalSSID }
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let admin = try await makeUser(app, username: "admin-\(suffix)", accessLevel: .admin)
			let token = try await makeToken(app, for: admin)
			try await bootCache(app)

			var update = SettingsUpdateData(enableFeatures: [], disableFeatures: [])
			update.minUserAccessLevel = "\(Settings.shared.minAccessLevel.rawValue)"
			update.shipWifiSSID = "Test-\(suffix)"
			try await app.test(
				.POST,
				"/api/v3/admin/serversettings/update",
				headers: bearer(token),
				beforeRequest: { req in try req.content.encode(update) },
				afterResponse: { res async throws in XCTAssertEqual(res.status, .ok) }
			)
			let entries = try await AuditLogEntry.query(on: app.db).filter(\.$eventType == .settingsChanged)
				.filter(\.$actor.$id == (try admin.requireID())).filter(\.$createdAt >= since).all()
			XCTAssertEqual(entries.count, 1)
			XCTAssertEqual(entries.first?.details["shipWifiSSID"]?.hasSuffix("-> Test-\(suffix)"), true)
		}
	}

	func testSettingsUpdateWithNoChangesIsNotLogged() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let admin = try await makeUser(app, username: "admin-\(suffix)", accessLevel: .admin)
			let token = try await makeToken(app, for: admin)
			try await bootCache(app)
			// Settings changes are diffed, so resending the current minimum access level (which the handler always writes) logs nothing.
			var update = SettingsUpdateData(enableFeatures: [], disableFeatures: [])
			update.minUserAccessLevel = "\(Settings.shared.minAccessLevel.rawValue)"
			try await app.test(
				.POST,
				"/api/v3/admin/serversettings/update",
				headers: bearer(token),
				beforeRequest: { req in try req.content.encode(update) },
				afterResponse: { res async throws in XCTAssertEqual(res.status, .ok) }
			)
			let count = try await AuditLogEntry.query(on: app.db).filter(\.$eventType == .settingsChanged)
				.filter(\.$actor.$id == (try admin.requireID())).count()
			XCTAssertEqual(count, 0)
		}
	}

	func testAutoQuarantineIsLogged() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let author = try await makeUser(app, username: "author-\(suffix)", accessLevel: .verified)
			let category = Category(title: "Audit \(suffix)", purpose: "test")
			try await category.save(on: app.db)
			let forum = try Forum(title: "Audit forum", category: category, creatorID: try author.requireID())
			try await forum.save(on: app.db)
			let post = try ForumPost(forum: forum, authorID: try author.requireID(), text: "report me", images: [])
			try await post.save(on: app.db)
			var reporters: [User] = []
			for i in 0..<Settings.shared.postAutoQuarantineThreshold {
				reporters.append(try await makeUser(app, username: "rep\(i)-\(suffix)", accessLevel: .verified))
			}
			try await bootCache(app)

			for reporter in reporters {
				let req = Request(application: app, on: app.eventLoopGroup.next())
				let cacheUser = try XCTUnwrap(req.userCache.getUser(try reporter.requireID()))
				_ = try await post.fileReport(submitter: cacheUser, submitterMessage: "bad", on: req)
			}

			let reloaded = try await ForumPost.find(try post.requireID(), on: app.db)
			XCTAssertEqual(reloaded?.moderationStatus, .autoQuarantined)
			let entries = try await AuditLogEntry.query(on: app.db).filter(\.$eventType == .contentAutoQuarantined)
				.filter(\.$targetUser.$id == (try author.requireID())).all()
			XCTAssertEqual(entries.count, 1)
			let entry = try XCTUnwrap(entries.first)
			XCTAssertNil(entry.$actor.id, "auto-quarantine is a system event")
			XCTAssertEqual(entry.$targetUser.id, try author.requireID())
			XCTAssertEqual(entry.details["contentType"], ReportType.forumPost.rawValue)
		}
	}

	func testRoleGrantAndRevokeAreLogged() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let tho = try await makeUser(app, username: "tho-\(suffix)", accessLevel: .tho)
			let target = try await makeUser(app, username: "target-\(suffix)", accessLevel: .verified)
			let token = try await makeToken(app, for: tho)
			try await bootCache(app)
			let targetID = try target.requireID()

			try await app.test(
				.POST,
				"/api/v3/admin/userroles/communitysupport/addrole/\(targetID)",
				headers: bearer(token),
				afterResponse: { res async throws in XCTAssertEqual(res.status, .ok) }
			)
			try await app.test(
				.POST,
				"/api/v3/admin/userroles/communitysupport/removerole/\(targetID)",
				headers: bearer(token),
				afterResponse: { res async throws in XCTAssertEqual(res.status, .ok) }
			)
			// Revoking a role the user doesn't have changes nothing, so it isn't logged.
			try await app.test(
				.POST,
				"/api/v3/admin/userroles/communitysupport/removerole/\(targetID)",
				headers: bearer(token),
				afterResponse: { res async throws in XCTAssertEqual(res.status, .ok) }
			)

			let granted = try await AuditLogEntry.query(on: app.db).filter(\.$eventType == .roleGranted)
				.filter(\.$targetUser.$id == targetID).all()
			let revoked = try await AuditLogEntry.query(on: app.db).filter(\.$eventType == .roleRevoked)
				.filter(\.$targetUser.$id == targetID).all()
			XCTAssertEqual(granted.count, 1)
			XCTAssertEqual(revoked.count, 1)
			XCTAssertEqual(granted.first?.details["role"], "communitysupport")
			XCTAssertEqual(granted.first?.$targetUser.id, targetID)
			XCTAssertEqual(granted.first?.$actor.id, try tho.requireID())
		}
	}

	func testAuditLogEndpointAccessAndFilters() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let verified = try await makeUser(app, username: "ver-\(suffix)", accessLevel: .verified)
			let team = try await makeUser(app, username: "team-\(suffix)", accessLevel: .twitarrteam)
			try await AuditLogEntry.record(.settingsChanged, subject: "settings", actor: try team.requireID(), details: ["a": "b"], on: app.db)
			try await AuditLogEntry.record(.roleGranted, subject: "role:x", actor: try team.requireID(), details: [:], on: app.db)
			let verifiedToken = try await makeToken(app, for: verified)
			let teamToken = try await makeToken(app, for: team)
			try await bootCache(app)

			try await app.test(
				.GET,
				"/api/v3/admin/auditlog",
				headers: bearer(verifiedToken),
				afterResponse: { res async throws in XCTAssertEqual(res.status, .forbidden) }
			)
			try await app.test(
				.GET,
				"/api/v3/admin/auditlog?since=\(since.timeIntervalSince1970)",
				headers: bearer(teamToken),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
					XCTAssertEqual(try res.content.decode(Paginated<AuditLogEntryData>.self).items.count, 2)
				}
			)
			try await app.test(
				.GET,
				"/api/v3/admin/auditlog?since=\(since.timeIntervalSince1970)&type=roleGranted",
				headers: bearer(teamToken),
				afterResponse: { res async throws in
					let page = try res.content.decode(Paginated<AuditLogEntryData>.self)
					XCTAssertEqual(page.items.count, 1)
					XCTAssertEqual(page.items.first?.eventType, .roleGranted)
				}
			)
			try await app.test(
				.GET,
				"/api/v3/admin/auditlog?type=nonsense",
				headers: bearer(teamToken),
				afterResponse: { res async throws in XCTAssertEqual(res.status, .badRequest) }
			)
		}
	}
}
