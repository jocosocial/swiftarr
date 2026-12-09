import Fluent
import XCTVapor

@testable import swiftarr

// The daily report to JoCo Cruise Operations (issue #613).
class DailyReportTests: XCTestCase, SwiftarrBaseTest {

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

	/// Creates a report whose window runs from `since` for two hours. The test database isn't reset between tests (and migrations seed rows), so
	/// every test captures `since = Date()` before it creates anything, and only that test's rows fall inside the window.
	private func createReport(_ app: Application, token: String, since: Date, start: Date? = nil, end: Date? = nil) async throws
		-> DailyReportData
	{
		var result: DailyReportData?
		let data = DailyReportCreateData(
			windowStart: start ?? since,
			windowEnd: end ?? since.addingTimeInterval(7200),
			cruiseDay: 3
		)
		try await app.test(
			.POST,
			"/api/v3/admin/dailyreport/create",
			headers: bearer(token),
			beforeRequest: { req in try req.content.encode(data) },
			afterResponse: { res async throws in
				XCTAssertEqual(res.status, .created)
				result = try res.content.decode(DailyReportData.self)
			}
		)
		return try XCTUnwrap(result)
	}

	private func update(_ app: Application, token: String, id: UUID, _ data: DailyReportUpdateData, expect: HTTPStatus = .ok) async throws
		-> DailyReportData?
	{
		var result: DailyReportData?
		try await app.test(
			.POST,
			"/api/v3/admin/dailyreport/\(id)/update",
			headers: bearer(token),
			beforeRequest: { req in try req.content.encode(data) },
			afterResponse: { res async throws in
				XCTAssertEqual(res.status, expect)
				if expect == .ok {
					result = try res.content.decode(DailyReportData.self)
				}
			}
		)
		return result
	}

	/// A forum with one post by `author`, in a throwaway category.
	@discardableResult
	private func makeForumPost(_ app: Application, author: User) async throws -> ForumPost {
		let category = Category(title: "Cat \(UUID().uuidString.prefix(8))", purpose: "test")
		try await category.save(on: app.db)
		let forum = try Forum(title: "Forum", category: category, creatorID: try author.requireID())
		try await forum.save(on: app.db)
		let post = try ForumPost(forum: forum, authorID: try author.requireID(), text: "post", images: [])
		try await post.save(on: app.db)
		return post
	}

	func testOnlyTwitarrTeamHasAccess() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let moderator = try await makeUser(app, username: "mod-\(suffix)", accessLevel: .moderator)
			let team = try await makeUser(app, username: "team-\(suffix)", accessLevel: .twitarrteam)
			let modToken = try await makeToken(app, for: moderator)
			let teamToken = try await makeToken(app, for: team)
			try await bootCache(app)

			try await app.test(
				.GET,
				"/api/v3/admin/dailyreport",
				headers: bearer(modToken),
				afterResponse: { res async throws in XCTAssertEqual(res.status, .forbidden) }
			)
			try await app.test(
				.GET,
				"/api/v3/admin/dailyreport",
				headers: bearer(teamToken),
				afterResponse: { res async throws in XCTAssertEqual(res.status, .ok) }
			)
		}
	}

	func testCreateCountsOnlyContentInsideWindow() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let team = try await makeUser(app, username: "team-\(suffix)", accessLevel: .twitarrteam)
			let poster = try await makeUser(app, username: "poster-\(suffix)", accessLevel: .verified)
			try await makeForumPost(app, author: poster)
			try await makeForumPost(app, author: poster)
			let token = try await makeToken(app, for: team)
			try await bootCache(app)

			let inside = try await createReport(app, token: token, since: since)
			let postRow = try XCTUnwrap(inside.stats.contentCreated.first { $0.label == "Forum posts" })
			XCTAssertEqual(postRow.count, 2)
			XCTAssertEqual(inside.stats.contentCreated.first { $0.label == "Forum threads" }?.count, 2)
			XCTAssertEqual(inside.stats.postingAccounts, 1)
			XCTAssertEqual(inside.stats.newPrimaryAccounts, 2)  // team and poster were created just now
			XCTAssertEqual(inside.status, .draft)
			XCTAssertEqual(inside.cruiseDay, 3)
			XCTAssertTrue(inside.content.contains("Forum posts: 2"))
			XCTAssertTrue(inside.accounts.contains("2 primary"))
			XCTAssertTrue(inside.communitySupport.contains("Reports filed: 0"))
			XCTAssertEqual(inside.uptime, "", "free-form sections start empty")

			let past = try await createReport(
				app,
				token: token,
				since: since,
				start: Date().addingTimeInterval(-3 * 86400),
				end: Date().addingTimeInterval(-2 * 86400)
			)
			XCTAssertEqual(past.stats.contentCreated.first { $0.label == "Forum posts" }?.count, 0)
			XCTAssertEqual(past.stats.newPrimaryAccounts, 0)
		}
	}

	func testWindowValidation() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let team = try await makeUser(app, username: "team-\(suffix)", accessLevel: .twitarrteam)
			let token = try await makeToken(app, for: team)
			try await bootCache(app)

			let backwards = DailyReportCreateData(windowStart: Date(), windowEnd: Date().addingTimeInterval(-60), cruiseDay: nil)
			try await app.test(
				.POST,
				"/api/v3/admin/dailyreport/create",
				headers: bearer(token),
				beforeRequest: { req in try req.content.encode(backwards) },
				afterResponse: { res async throws in XCTAssertEqual(res.status, .badRequest) }
			)
			let halfOpen = DailyReportCreateData(windowStart: Date(), windowEnd: nil, cruiseDay: nil)
			try await app.test(
				.POST,
				"/api/v3/admin/dailyreport/create",
				headers: bearer(token),
				beforeRequest: { req in try req.content.encode(halfOpen) },
				afterResponse: { res async throws in XCTAssertEqual(res.status, .badRequest) }
			)
			// No window at all means the default one.
			try await app.test(
				.POST,
				"/api/v3/admin/dailyreport/create",
				headers: bearer(token),
				beforeRequest: { req in try req.content.encode(DailyReportCreateData()) },
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .created)
					let report = try res.content.decode(DailyReportData.self)
					XCTAssertEqual(report.windowEnd.timeIntervalSince(report.windowStart), 86400, accuracy: 3700)
				}
			)
		}
	}

	func testUpdateAndFinalizeLifecycle() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let team = try await makeUser(app, username: "team-\(suffix)", accessLevel: .twitarrteam)
			let other = try await makeUser(app, username: "other-\(suffix)", accessLevel: .tho)
			let token = try await makeToken(app, for: team)
			let otherToken = try await makeToken(app, for: other)
			try await bootCache(app)
			let report = try await createReport(app, token: token, since: since)

			var edit = DailyReportUpdateData()
			edit.uptime = "No interruptions."
			edit.helpDesk = "Mostly password resets."
			let edited = try await update(app, token: otherToken, id: report.id, edit)
			XCTAssertEqual(edited?.uptime, "No interruptions.")
			XCTAssertEqual(edited?.lastEditor?.username, "other-\(suffix)")
			XCTAssertEqual(edited?.author.username, "team-\(suffix)")

			var finalize = DailyReportUpdateData()
			finalize.status = .final
			_ = try await update(app, token: token, id: report.id, finalize)

			var late = DailyReportUpdateData()
			late.funStats = "too late"
			_ = try await update(app, token: token, id: report.id, late, expect: .conflict)
			try await app.test(
				.POST,
				"/api/v3/admin/dailyreport/\(report.id)/regenerate",
				headers: bearer(token),
				afterResponse: { res async throws in XCTAssertEqual(res.status, .conflict) }
			)

			var reopen = DailyReportUpdateData()
			reopen.status = .draft
			reopen.funStats = "reopened and edited in one request"
			let reopened = try await update(app, token: token, id: report.id, reopen)
			XCTAssertEqual(reopened?.status, .draft)
			XCTAssertEqual(reopened?.funStats, "reopened and edited in one request")
			XCTAssertEqual(reopened?.uptime, "No interruptions.")
		}
	}

	func testRegenerateKeepsFreeFormSections() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let team = try await makeUser(app, username: "team-\(suffix)", accessLevel: .twitarrteam)
			let poster = try await makeUser(app, username: "poster-\(suffix)", accessLevel: .verified)
			let token = try await makeToken(app, for: team)
			try await bootCache(app)
			let report = try await createReport(app, token: token, since: since)
			XCTAssertTrue(report.content.contains("Forum posts: 0"))

			var edit = DailyReportUpdateData()
			edit.uptime = "Kept."
			edit.content = "hand-written content that regenerate should replace"
			_ = try await update(app, token: token, id: report.id, edit)

			try await makeForumPost(app, author: poster)
			try await app.test(
				.POST,
				"/api/v3/admin/dailyreport/\(report.id)/regenerate",
				headers: bearer(token),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
					let regenerated = try res.content.decode(DailyReportData.self)
					XCTAssertEqual(regenerated.uptime, "Kept.")
					XCTAssertTrue(regenerated.content.contains("Forum posts: 1"))
					XCTAssertFalse(regenerated.content.contains("hand-written"))
				}
			)
		}
	}

	func testReportsSettingsChangesAndAutoQuarantinesFromAuditLog() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let team = try await makeUser(app, username: "team-\(suffix)", accessLevel: .twitarrteam)
			let author = try await makeUser(app, username: "author-\(suffix)", accessLevel: .verified)
			try await AuditLogEntry.record(
				.settingsChanged,
				subject: "settings",
				actor: try team.requireID(),
				details: ["featuresDisabled": "all:forums"],
				on: app.db
			)
			try await AuditLogEntry.record(
				.contentAutoQuarantined,
				subject: "forumPost:1",
				target: try author.requireID(),
				details: ["contentType": ReportType.forumPost.rawValue],
				on: app.db
			)
			let token = try await makeToken(app, for: team)
			try await bootCache(app)

			let report = try await createReport(app, token: token, since: since)
			XCTAssertTrue(report.regCodesAndFlags.contains("all:forums"))
			XCTAssertTrue(report.regCodesAndFlags.contains("team-\(suffix)"))
			XCTAssertTrue(report.content.contains("Auto-quarantined: 1 (Forum Post 1)"))
			XCTAssertEqual(report.stats.adminEvents.count, 1)
		}
	}

	func testRoleChangesShowTheAffectedUserNotTheRoleTwice() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let team = try await makeUser(app, username: "team-\(suffix)", accessLevel: .twitarrteam)
			let target = try await makeUser(app, username: "target-\(suffix)", accessLevel: .verified)
			try await AuditLogEntry.record(
				.roleGranted,
				subject: "role:communitysupport",
				actor: try team.requireID(),
				target: try target.requireID(),
				details: ["role": "communitysupport"],
				on: app.db
			)
			let token = try await makeToken(app, for: team)
			try await bootCache(app)

			let report = try await createReport(app, token: token, since: since)
			let line = try XCTUnwrap(report.stats.adminEvents.first)
			XCTAssertEqual(line.subject, "role:communitysupport")
			XCTAssertEqual(line.detail, "user: target-\(suffix)")
			XCTAssertEqual(line.who, "team-\(suffix)")
		}
	}

	func testDefaultWindowEndsAtConfiguredTime() async throws {
		try await withApp { app in
			let originalHour = Settings.shared.dailyReportEndHour
			let originalMinute = Settings.shared.dailyReportEndMinute
			defer {
				Settings.shared.dailyReportEndHour = originalHour
				Settings.shared.dailyReportEndMinute = originalMinute
			}
			Settings.shared.dailyReportEndHour = 9
			Settings.shared.dailyReportEndMinute = 30
			let now = Date()
			let window = try await DailyReportBuilder.defaultWindow(now: now, on: app.db)

			let tz = try await TimeZoneChangeSet(app.db).tzAtTime(now)
			var cal = Calendar(identifier: .gregorian)
			cal.timeZone = tz
			let endParts = cal.dateComponents([.hour, .minute, .second], from: window.end)
			XCTAssertEqual(endParts.hour, 9)
			XCTAssertEqual(endParts.minute, 30)
			XCTAssertEqual(endParts.second, 0)
			XCTAssertLessThanOrEqual(window.end, now, "the window ends at the most recent cutoff, never one that's still ahead")
			XCTAssertLessThan(now.timeIntervalSince(window.end), 25 * 3600)
			XCTAssertEqual(window.end.timeIntervalSince(window.start), 86400, accuracy: 3600)
		}
	}

	func testCutoffSettingCanBeChangedAndIsValidated() async throws {
		let since = Date()
		try await withApp { app in
			let originalHour = Settings.shared.dailyReportEndHour
			let originalMinute = Settings.shared.dailyReportEndMinute
			defer {
				Settings.shared.dailyReportEndHour = originalHour
				Settings.shared.dailyReportEndMinute = originalMinute
			}
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let admin = try await makeUser(app, username: "admin-\(suffix)", accessLevel: .admin)
			let token = try await makeToken(app, for: admin)
			try await bootCache(app)

			var bad = SettingsUpdateData(enableFeatures: [], disableFeatures: [])
			bad.minUserAccessLevel = "\(Settings.shared.minAccessLevel.rawValue)"
			bad.dailyReportEndHour = 24
			try await app.test(
				.POST,
				"/api/v3/admin/serversettings/update",
				headers: bearer(token),
				beforeRequest: { req in try req.content.encode(bad) },
				afterResponse: { res async throws in XCTAssertEqual(res.status, .badRequest) }
			)
			bad.dailyReportEndHour = 8
			bad.dailyReportEndMinute = 60
			try await app.test(
				.POST,
				"/api/v3/admin/serversettings/update",
				headers: bearer(token),
				beforeRequest: { req in try req.content.encode(bad) },
				afterResponse: { res async throws in XCTAssertEqual(res.status, .badRequest) }
			)
			XCTAssertEqual(Settings.shared.dailyReportEndHour, originalHour, "a rejected update changes nothing")

			var good = SettingsUpdateData(enableFeatures: [], disableFeatures: [])
			good.minUserAccessLevel = "\(Settings.shared.minAccessLevel.rawValue)"
			good.dailyReportEndHour = 6
			good.dailyReportEndMinute = 45
			try await app.test(
				.POST,
				"/api/v3/admin/serversettings/update",
				headers: bearer(token),
				beforeRequest: { req in try req.content.encode(good) },
				afterResponse: { res async throws in XCTAssertEqual(res.status, .ok) }
			)
			XCTAssertEqual(Settings.shared.dailyReportEndHour, 6)
			XCTAssertEqual(Settings.shared.dailyReportEndMinute, 45)
			try await app.test(
				.GET,
				"/api/v3/admin/serversettings",
				headers: bearer(token),
				afterResponse: { res async throws in
					let settings = try res.content.decode(SettingsAdminData.self)
					XCTAssertEqual(settings.dailyReportEndHour, 6)
					XCTAssertEqual(settings.dailyReportEndMinute, 45)
				}
			)
			let entries = try await AuditLogEntry.query(on: app.db).filter(\.$eventType == .settingsChanged)
				.filter(\.$actor.$id == (try admin.requireID())).filter(\.$createdAt >= since).all()
			XCTAssertEqual(entries.count, 1, "only the accepted update is logged")
			XCTAssertEqual(entries.first?.details["dailyReportEndHour"], "\(originalHour) -> 6")
		}
	}

	func testModeratorActionsAreCounted() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let team = try await makeUser(app, username: "team-\(suffix)", accessLevel: .twitarrteam)
			let created = try await makeUser(app, username: "mod-\(suffix)", accessLevel: .moderator)
			// A freshly built User hasn't had `actionGroup` loaded, and ModeratorAction reads it, so use a fetched one.
			let fetched = try await User.find(try created.requireID(), on: app.db)
			let mod = try XCTUnwrap(fetched)
			let author = try await makeUser(app, username: "author-\(suffix)", accessLevel: .verified)
			let post = try await makeForumPost(app, author: author)
			try await ModeratorAction(content: post, action: .quarantine, moderator: mod).save(on: app.db)
			try await ModeratorAction(content: post, action: .edit, moderator: mod).save(on: app.db)
			try await ModeratorAction(content: author, action: .regCodeSearched, moderator: mod).save(on: app.db)
			let token = try await makeToken(app, for: team)
			try await bootCache(app)

			let report = try await createReport(app, token: token, since: since)
			XCTAssertEqual(report.stats.moderationActionCount, 3)
			XCTAssertEqual(report.stats.modQuarantineActions, 1)
			XCTAssertEqual(report.stats.regCodeSearches, 1)
			XCTAssertEqual(report.stats.moderationLog.count, 3)
			XCTAssertTrue(report.moderation.contains("Moderation actions: 3"))
			XCTAssertTrue(report.regCodesAndFlags.contains("Registration-code searches: 1"))
		}
	}

	func testHTMLExport() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let team = try await makeUser(app, username: "team-\(suffix)", accessLevel: .twitarrteam)
			let token = try await makeToken(app, for: team)
			try await bootCache(app)
			let report = try await createReport(app, token: token, since: since)
			var edit = DailyReportUpdateData()
			edit.title = "Sailaway Day!"
			edit.uptime = "Wi-Fi dropped 14:02 to 14:20 <b>unescaped?</b>"
			_ = try await update(app, token: token, id: report.id, edit)

			try await app.test(
				.GET,
				"/api/v3/admin/dailyreport/\(report.id)/html",
				headers: bearer(token),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
					XCTAssertEqual(res.headers.contentType?.subType, "html")
					XCTAssertNil(res.headers.contentDisposition)
					let html = res.body.string
					XCTAssertTrue(html.contains("Wi-Fi dropped 14:02 to 14:20"))
					XCTAssertTrue(html.contains("&lt;b&gt;"), "free text must be HTML-escaped")
					XCTAssertFalse(html.contains("<b>unescaped?</b>"))
					XCTAssertTrue(html.contains("Twitarr Daily Report - Sailaway Day!"))
					XCTAssertTrue(html.contains("Nothing to report."), "empty sections say so")
				}
			)
			try await app.test(
				.GET,
				"/api/v3/admin/dailyreport/\(report.id)/html?download=true",
				headers: bearer(token),
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
					let filename = try XCTUnwrap(res.headers.contentDisposition?.filename)
					XCTAssertTrue(filename.hasPrefix("daily-report-sailaway-day-"), filename)
					XCTAssertNotNil(filename.range(of: #"-\d{4}-\d{2}-\d{2}\.html$"#, options: .regularExpression), filename)
				}
			)
		}
	}

	func testTitleDefaultsToWeekdayAndCanBeSetAndChanged() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let team = try await makeUser(app, username: "team-\(suffix)", accessLevel: .twitarrteam)
			let token = try await makeToken(app, for: team)
			try await bootCache(app)

			let weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
			let defaulted = try await createReport(app, token: token, since: since)
			XCTAssertEqual(defaulted.title, DailyReportBuilder.defaultTitle(forWindowEnd: defaulted.windowEnd))
			XCTAssertTrue(weekdays.contains(defaulted.title), defaulted.title)

			// Blank at creation means "use the default".
			var blank: DailyReportData?
			let blankData = DailyReportCreateData(title: "   ", windowStart: since, windowEnd: since.addingTimeInterval(7200))
			try await app.test(
				.POST,
				"/api/v3/admin/dailyreport/create",
				headers: bearer(token),
				beforeRequest: { req in try req.content.encode(blankData) },
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .created)
					blank = try res.content.decode(DailyReportData.self)
				}
			)
			XCTAssertEqual(blank?.title, defaulted.title)

			var named: DailyReportData?
			let namedData = DailyReportCreateData(title: "  Sailaway  ", windowStart: since, windowEnd: since.addingTimeInterval(7200))
			try await app.test(
				.POST,
				"/api/v3/admin/dailyreport/create",
				headers: bearer(token),
				beforeRequest: { req in try req.content.encode(namedData) },
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .created)
					named = try res.content.decode(DailyReportData.self)
				}
			)
			XCTAssertEqual(named?.title, "Sailaway", "titles are trimmed")

			var rename = DailyReportUpdateData()
			rename.title = "Day 3 - Port"
			let renamed = try await update(app, token: token, id: defaulted.id, rename)
			XCTAssertEqual(renamed?.title, "Day 3 - Port")

			// Omitting the title leaves it alone; a blank or over-long one is rejected.
			var other = DailyReportUpdateData()
			other.uptime = "fine"
			let untouched = try await update(app, token: token, id: defaulted.id, other)
			XCTAssertEqual(untouched?.title, "Day 3 - Port")
			var empty = DailyReportUpdateData()
			empty.title = "  "
			_ = try await update(app, token: token, id: defaulted.id, empty, expect: .badRequest)
			var tooLong = DailyReportUpdateData()
			tooLong.title = String(repeating: "x", count: 101)
			_ = try await update(app, token: token, id: defaulted.id, tooLong, expect: .badRequest)

			try await app.test(
				.GET,
				"/api/v3/admin/dailyreport?limit=200",
				headers: bearer(token),
				afterResponse: { res async throws in
					let page = try res.content.decode(Paginated<DailyReportListData>.self)
					XCTAssertEqual(page.items.first { $0.id == defaulted.id }?.title, "Day 3 - Port")
				}
			)
		}
	}

	func testWindowTextShowsWeekdaysAndZone() async throws {
		try await withApp { app in
			// A fixed moment (2026-11-27 22:00 UTC); the ship's zone comes from the seeded schedule, so only the shape is checked.
			let start = Date(timeIntervalSince1970: 1_795_816_800)
			let text = DailyReportBuilder.windowText(start: start, end: start.addingTimeInterval(86400))
			let pattern = #"^(Mon|Tue|Wed|Thu|Fri|Sat|Sun) \d{1,2}/\d{1,2}/\d{2}, \d{1,2}:\d{2} [AP]M - (Mon|Tue|Wed|Thu|Fri|Sat|Sun) \d{1,2}/\d{1,2}/\d{2}, \d{1,2}:\d{2} [AP]M GMT([+-]\d{1,2}(:\d{2})?)?$"#
			XCTAssertNotNil(text.range(of: pattern, options: .regularExpression), text)
			XCTAssertTrue(text.contains(" - "), text)
		}
	}

	func testDeleteHidesReport() async throws {
		let since = Date()
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let team = try await makeUser(app, username: "team-\(suffix)", accessLevel: .twitarrteam)
			let token = try await makeToken(app, for: team)
			try await bootCache(app)
			let report = try await createReport(app, token: token, since: since)

			try await app.test(
				.DELETE,
				"/api/v3/admin/dailyreport/\(report.id)",
				headers: bearer(token),
				afterResponse: { res async throws in XCTAssertEqual(res.status, .noContent) }
			)
			try await app.test(
				.GET,
				"/api/v3/admin/dailyreport?limit=200",
				headers: bearer(token),
				afterResponse: { res async throws in
					let page = try res.content.decode(Paginated<DailyReportListData>.self)
					XCTAssertFalse(page.items.contains { $0.id == report.id })
				}
			)
			try await app.test(
				.GET,
				"/api/v3/admin/dailyreport/\(report.id)",
				headers: bearer(token),
				afterResponse: { res async throws in XCTAssertEqual(res.status, .notFound) }
			)
		}
	}
}
