import Foundation
import NIOCore
import Testing
import Vapor

@testable import swiftarr

extension SharedAppTests {
// Tests for the Community Support report API: who can file and read reports, validation, the status log, and the
// discussion thread that a report can start in the private forum.
class CommunitySupportReportTests: SwiftarrBaseTest {

	private struct Fixture {
		let memberToken: String
		let memberID: UUID
		let ttToken: String
		let thoToken: String
		let moderatorToken: String
		let verifiedToken: String
	}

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

	private func makeFixture(_ app: Application) async throws -> Fixture {
		let suffix = UUID().uuidString.prefix(8).lowercased()
		let member = try await makeUser(app, username: "csm-\(suffix)", accessLevel: .verified, role: .communitysupport)
		let tt = try await makeUser(app, username: "cstt-\(suffix)", accessLevel: .twitarrteam)
		let tho = try await makeUser(app, username: "cstho-\(suffix)", accessLevel: .tho)
		let mod = try await makeUser(app, username: "csmod-\(suffix)", accessLevel: .moderator)
		let verified = try await makeUser(app, username: "csv-\(suffix)", accessLevel: .verified)
		return Fixture(
			memberToken: member.token,
			memberID: member.id,
			ttToken: tt.token,
			thoToken: tho.token,
			moderatorToken: mod.token,
			verifiedToken: verified.token
		)
	}

	private func bearer(_ token: String) -> HTTPHeaders {
		var headers = HTTPHeaders()
		headers.bearerAuthorization = BearerAuthorization(token: token)
		return headers
	}

	private func makeCreateData(
		intent: CommunitySupportReportIntent = .followUp,
		description: String = "Something happened near the pool."
	) -> CommunitySupportReportCreateData {
		CommunitySupportReportCreateData(
			memberName: "Pat",
			reporterName: "Sam",
			reporterUserID: nil,
			reporterHandleText: "@sam",
			reporterCabin: "8123",
			subjectUserID: nil,
			subjectName: nil,
			reporterExperienced: true,
			reporterWitnessed: false,
			intent: intent,
			mayContact: true,
			experienceTime: "Tuesday evening",
			experienceLocation: "Lido deck",
			experienceDescription: description,
			preferredOutcome: nil,
			livedExperiences: nil
		)
	}

	/// Files a report as the fixture's team member and returns it.
	private func fileReport(
		_ app: Application,
		_ f: Fixture,
		data: CommunitySupportReportCreateData? = nil
	) async throws -> CommunitySupportReportData {
		var result: CommunitySupportReportData?
		try await app.test(
			.POST,
			"/api/v3/communitysupport/report",
			headers: bearer(f.memberToken),
			beforeRequest: { req throws in try req.content.encode(data ?? makeCreateData()) },
			afterResponse: { res async throws in
				try #require(res.status == .created)
				result = try res.content.decode(CommunitySupportReportData.self)
			}
		)
		return try #require(result)
	}

	// MARK: - Pure logic

	@Test
	func testStatusOpenness() {
		#expect(CommunitySupportReportStatus.new.isOpen)
		#expect(CommunitySupportReportStatus.inProgress.isOpen)
		#expect(!CommunitySupportReportStatus.resolved.isOpen)
		#expect(!CommunitySupportReportStatus.infoOnly.isOpen)
	}

	@Test
	func testValidationRequiresTheRequiredFields() throws {
		let decoder = ValidatingJSONDecoder()
		func errors(_ json: String) throws -> [String] {
			try decoder.validate(CommunitySupportReportCreateData.self, from: json.data(using: .utf8)!)?
				.validationFailures.map { $0.errorString } ?? []
		}
		let base = """
			"reporterExperienced":true,"reporterWitnessed":false,"intent":"followUp","mayContact":true
			"""
		#expect(
			try errors(
				#"{"memberName":"Pat","experienceTime":"now","experienceLocation":"here","experienceDescription":"it happened",\#(base)}"#
			) == []
		)
		let blank = try errors(
			#"{"memberName":" ","experienceTime":"","experienceLocation":"","experienceDescription":"",\#(base)}"#
		)
		#expect(blank.count == 4, "\(blank)")
		let tooLong = String(repeating: "a", count: 10_001)
		let long = try errors(
			#"{"memberName":"Pat","experienceTime":"now","experienceLocation":"here","experienceDescription":"\#(tooLong)",\#(base)}"#
		)
		#expect(long == ["description has a 10000 character limit"])
	}

	@Test
	func testUnknownIntentFailsToDecode() {
		let json = #"""
			{"memberName":"Pat","experienceTime":"now","experienceLocation":"here","experienceDescription":"x",
			"reporterExperienced":true,"reporterWitnessed":false,"intent":"whatever","mayContact":true}
			"""#
		#expect(throws: (any Error).self) {
			try ValidatingJSONDecoder().validate(CommunitySupportReportCreateData.self, from: json.data(using: .utf8)!)
		}
	}

	@Test
	func testInfoOnlyIntentStartsAsInfoOnlyStatus() {
		let report = CommunitySupportReport(author: UUID(), data: makeCreateData(intent: .infoOnly))
		#expect(report.status == .infoOnly)
		let followUp = CommunitySupportReport(author: UUID(), data: makeCreateData(intent: .followUp))
		#expect(followUp.status == .new)
	}

	@Test
	func testDiscussionPostTextFitsTheForumLimitAndKeepsEveryField() {
		let short = CommunitySupportReport(author: UUID(), data: makeCreateData())
		short.id = UUID()
		let shortText = short.discussionPostText()
		#expect(shortText.contains("Something happened near the pool."))
		#expect(shortText.contains("/communitysupport/report/\(short.id!.uuidString)"))
		#expect(!shortText.contains("cut short"))

		var data = makeCreateData(description: String(repeating: "d", count: 9_000))
		data.preferredOutcome = String(repeating: "p", count: 4_000)
		data.livedExperiences = "short lived note"
		let long = CommunitySupportReport(author: UUID(), data: data)
		long.id = UUID()
		let longText = long.discussionPostText()
		#expect(longText.count < 2048, "must fit PostContentData's 2048 character limit")
		#expect(longText.contains("cut short"))
		#expect(longText.contains("short lived note"), "short fields shouldn't be cut")
		#expect(longText.contains("Lido deck"))
		#expect(longText.contains("Preferred outcome: p"), "no field should be dropped entirely")
	}

	@Test
	func testDisplayTitleIsAboutNameLocationWhen() {
		var data = makeCreateData()
		data.subjectName = "Alex"
		let report = CommunitySupportReport(author: UUID(), data: data)
		#expect(report.displayTitle() == "Alex - Lido deck - Tuesday evening")
		// The typed name wins over a linked account's username.
		#expect(report.displayTitle(subjectUsername: "alexh") == "Alex - Lido deck - Tuesday evening")
		#expect(report.discussionTitle() == "Alex - Lido deck - Tuesday evening")
	}

	@Test
	func testDisplayTitleFallsBackToLinkedAccountThenUnspecified() {
		let report = CommunitySupportReport(author: UUID(), data: makeCreateData())
		report.subjectName = "  "
		#expect(report.displayTitle(subjectUsername: "alexh") == "alexh - Lido deck - Tuesday evening")
		#expect(report.displayTitle() == "Unspecified - Lido deck - Tuesday evening")
	}

	// Post text only linkifies full URLs; a bare path would show as plain text.
	@Test
	func testDiscussionPostLinksToReportWithAFullURL() {
		let report = CommunitySupportReport(author: UUID(), data: makeCreateData())
		report.id = UUID()
		let url = report.reportURL
		#expect(url.hasPrefix("http"), "\(url)")
		#expect(url.hasSuffix("/communitysupport/report/\(report.id!.uuidString)"), "\(url)")
		#expect(report.discussionPostText().contains("Full report: \(url)"))
	}

	@Test
	func testDiscussionTitleIsAtMost100Characters() {
		let report = CommunitySupportReport(author: UUID(), data: makeCreateData())
		report.experienceLocation = String(repeating: "L", count: 200)
		#expect(report.discussionTitle().count == 100)
	}

	// MARK: - Access control

	@Test
	func testRoleHoldersAndTwitarrTeamAndAboveCanFileReports() async throws {
		try await withApp { app in
			let f = try await makeFixture(app)
			// The `minAccess` default is `.banned`, so a role-gated route could silently admit every logged-in user.
			for token in [f.verifiedToken, f.moderatorToken] {
				try await app.test(
					.POST,
					"/api/v3/communitysupport/report",
					headers: bearer(token),
					beforeRequest: { req throws in try req.content.encode(makeCreateData()) },
					afterResponse: { res async throws in #expect(res.status == .forbidden) }
				)
			}
			for token in [f.memberToken, f.ttToken, f.thoToken] {
				try await app.test(
					.POST,
					"/api/v3/communitysupport/report",
					headers: bearer(token),
					beforeRequest: { req throws in try req.content.encode(makeCreateData()) },
					afterResponse: { res async throws in #expect(res.status == .created) }
				)
			}
		}
	}

	@Test
	func testAnEmptyStatusFilterMeansAllStatuses() async throws {
		try await withApp { app in
			let f = try await makeFixture(app)
			_ = try await fileReport(app, f)
			// The web form's "All statuses" option submits `status=`.
			try await app.test(
				.GET,
				"/api/v3/communitysupport/reports?status=",
				headers: bearer(f.memberToken),
				afterResponse: { res async throws in
					try #require(res.status == .ok)
					#expect(!(try res.content.decode(Paginated<CommunitySupportReportListData>.self)).items.isEmpty)
				}
			)
			try await app.test(
				.GET,
				"/api/v3/communitysupport/reports?status=bogus",
				headers: bearer(f.memberToken),
				afterResponse: { res async throws in #expect(res.status == .badRequest) }
			)
		}
	}

	@Test
	func testReadAccessIsRoleHoldersAndTwitarrTeamButNotModerators() async throws {
		try await withApp { app in
			let f = try await makeFixture(app)
			let report = try await fileReport(app, f)
			let paths = [
				"/api/v3/communitysupport/reports", "/api/v3/communitysupport/report/\(report.id)",
				"/api/v3/communitysupport/actionlog",
			]
			for path in paths {
				for (token, expected) in [
					(f.memberToken, HTTPResponseStatus.ok), (f.ttToken, .ok), (f.thoToken, .ok),
					(f.moderatorToken, .forbidden), (f.verifiedToken, .forbidden),
				] {
					try await app.test(
						.GET,
						path,
						headers: bearer(token),
						afterResponse: { res async throws in #expect(res.status == expected, "GET \(path)") }
					)
				}
			}
			// Writes by people who can't read.
			for token in [f.moderatorToken, f.verifiedToken] {
				try await app.test(
					.POST,
					"/api/v3/communitysupport/report/\(report.id)/discussion",
					headers: bearer(token),
					afterResponse: { res async throws in #expect(res.status == .forbidden) }
				)
			}
		}
	}

	// MARK: - Lifecycle

	@Test
	func testFilingCreatesReportAndLogEntry() async throws {
		try await withApp { app in
			let f = try await makeFixture(app)
			let report = try await fileReport(app, f)
			#expect(report.status == .new)
			#expect(report.actions.map { $0.actionType } == [.reportCreated])
			#expect(report.author.userID == f.memberID)
			#expect(report.forumID == nil)
		}
	}

	@Test
	func testInfoOnlyReportStartsInfoOnly() async throws {
		try await withApp { app in
			let f = try await makeFixture(app)
			let report = try await fileReport(app, f, data: makeCreateData(intent: .infoOnly))
			#expect(report.status == .infoOnly)
		}
	}

	@Test
	func testStatusChangeWithNoteAppearsInTimelineAndLog() async throws {
		try await withApp { app in
			let f = try await makeFixture(app)
			let report = try await fileReport(app, f)
			// A different reader (TwitarrTeam) updates it.
			try await app.test(
				.POST,
				"/api/v3/communitysupport/report/\(report.id)/status",
				headers: bearer(f.ttToken),
				beforeRequest: { req throws in
					try req.content.encode(
						CommunitySupportStatusChangeData(status: .inProgress, note: "Calling them back")
					)
				},
				afterResponse: { res async throws in
					try #require(res.status == .ok)
					let updated = try res.content.decode(CommunitySupportReportData.self)
					#expect(updated.status == .inProgress)
				}
			)
			try await app.test(
				.GET,
				"/api/v3/communitysupport/report/\(report.id)",
				headers: bearer(f.memberToken),
				afterResponse: { res async throws in
					let detail = try res.content.decode(CommunitySupportReportData.self)
					#expect(detail.actions.map { $0.actionType } == [.reportCreated, .statusChanged])
					#expect(detail.actions[1].oldStatus == .new)
					#expect(detail.actions[1].newStatus == .inProgress)
					#expect(detail.actions[1].note == "Calling them back")
				}
			)
			try await app.test(
				.GET,
				"/api/v3/communitysupport/reports?status=inProgress",
				headers: bearer(f.memberToken),
				afterResponse: { res async throws in
					let list = try res.content.decode(Paginated<CommunitySupportReportListData>.self)
					#expect(list.items.contains { $0.id == report.id })
					#expect(list.items.allSatisfy { $0.status == .inProgress })
				}
			)
		}
	}

	// Discussion happens in the report's forum thread, so reports have no comments of their own.
	@Test
	func testReportsHaveNoCommentEndpoint() async throws {
		try await withApp { app in
			let f = try await makeFixture(app)
			let report = try await fileReport(app, f)
			try await app.test(
				.POST,
				"/api/v3/communitysupport/report/\(report.id)/note",
				headers: bearer(f.memberToken),
				afterResponse: { res async throws in #expect(res.status == .notFound) }
			)
		}
	}

	// Overlapping status changes must log a continuous history: each action's old status is the previous action's new status, ending at the
	// report's current status. The overlap is not forced, so this only catches the race some of the time.
	@Test
	func testConcurrentStatusChangesLogContinuousHistory() async throws {
		try await withApp { app in
			let f = try await makeFixture(app)
			let report = try await fileReport(app, f)
			let targets: [(headers: HTTPHeaders, status: CommunitySupportReportStatus)] = [
				(bearer(f.memberToken), .inProgress), (bearer(f.ttToken), .resolved),
			]
			let path = "/api/v3/communitysupport/report/\(report.id)/status"
			try await withThrowingTaskGroup(of: Void.self) { group in
				for target in targets {
					group.addTask {
						try await app.test(
							.POST,
							path,
							headers: target.headers,
							beforeRequest: { req throws in
								try req.content.encode(CommunitySupportStatusChangeData(status: target.status, note: nil))
							},
							afterResponse: { res async throws in #expect(res.status == .ok) }
						)
					}
				}
				try await group.waitForAll()
			}
			let current = try await CommunitySupportReport.find(report.id, on: app.db)
			let actions = try await current?.$actions.query(on: app.db).sort(\.$createdAt, .ascending).all()
				.filter { $0.actionType == .statusChanged } ?? []
			#expect(actions.count == 2)
			#expect(actions.first?.oldStatus == .new)
			#expect(actions.first?.newStatus == actions.last?.oldStatus)
			#expect(actions.last?.newStatus == current?.status)
		}
	}

	@Test
	func testUnknownOrUnchangedStatusIsRejected() async throws {
		try await withApp { app in
			let f = try await makeFixture(app)
			let report = try await fileReport(app, f)
			try await app.test(
				.POST,
				"/api/v3/communitysupport/report/\(report.id)/status",
				headers: bearer(f.memberToken),
				beforeRequest: { req throws in
					req.headers.contentType = .json
					req.body = ByteBuffer(string: #"{"status":"banana"}"#)
				},
				afterResponse: { res async throws in #expect(res.status == .badRequest) }
			)
			try await app.test(
				.POST,
				"/api/v3/communitysupport/report/\(report.id)/status",
				headers: bearer(f.memberToken),
				beforeRequest: { req throws in
					try req.content.encode(CommunitySupportStatusChangeData(status: .new, note: nil))
				},
				afterResponse: { res async throws in #expect(res.status == .badRequest) }
			)
			try await app.test(
				.GET,
				"/api/v3/communitysupport/reports?status=banana",
				headers: bearer(f.memberToken),
				afterResponse: { res async throws in #expect(res.status == .badRequest) }
			)
		}
	}

	// MARK: - Discussion thread

	@Test
	func testDiscussionCreatesThreadInPrivateCategoryOnceAndIsReused() async throws {
		try await withApp { app in
			let f = try await makeFixture(app)
			let report = try await fileReport(app, f)
			let first = try await startDiscussion(app, token: f.memberToken, reportID: report.id)
			#expect(first.created)
			// A different reader gets the same thread.
			let second = try await startDiscussion(app, token: f.ttToken, reportID: report.id)
			#expect(!second.created)
			#expect(second.forumID == first.forumID)

			let forum = try await Forum.find(first.forumID, on: app.db)
			let category = try await forum?.$category.get(on: app.db)
			#expect(category?.requiredRole == .communitysupport)
			let post = try await forum?.$posts.query(on: app.db).first()
			#expect(
				post?.text.contains("Something happened near the pool.") ?? false,
				"first post is a copy of the report"
			)
			#expect(post?.text.contains("/communitysupport/report/\(report.id)") ?? false)

			try await app.test(
				.GET,
				"/api/v3/communitysupport/report/\(report.id)",
				headers: bearer(f.memberToken),
				afterResponse: { res async throws in
					let detail = try res.content.decode(CommunitySupportReportData.self)
					#expect(detail.forumID == first.forumID)
					#expect(detail.actions.filter { $0.actionType == .discussionStarted }.count == 1)
				}
			)
			// Like any role-gated category, it's open to role holders and to moderators and above.
			for (token, expected) in [
				(f.memberToken, HTTPResponseStatus.ok), (f.ttToken, .ok), (f.moderatorToken, .ok), (f.verifiedToken, .forbidden),
			] {
				try await app.test(
					.GET,
					"/api/v3/forum/\(first.forumID)",
					headers: bearer(token),
					afterResponse: { res async throws in #expect(res.status == expected) }
				)
			}
		}
	}

	@Test
	func testConcurrentDiscussionRequestsCreateOneThread() async throws {
		try await withApp { app in
			let f = try await makeFixture(app)
			let report = try await fileReport(app, f)
			async let a = startDiscussion(app, token: f.memberToken, reportID: report.id)
			async let b = startDiscussion(app, token: f.ttToken, reportID: report.id)
			let (first, second) = try await (a, b)
			#expect(first.forumID == second.forumID)
			#expect(
				[first.created, second.created].filter { $0 }.count == 1,
				"exactly one request should create the thread"
			)
		}
	}

	@Test
	func testDeletingTheThreadLetsAnotherBeStarted() async throws {
		try await withApp { app in
			let f = try await makeFixture(app)
			let report = try await fileReport(app, f)
			let first = try await startDiscussion(app, token: f.memberToken, reportID: report.id)
			// Soft-delete leaves the ID on the report, so reads must check that the thread is still there.
			try await Forum.find(first.forumID, on: app.db)?.delete(on: app.db)
			try await app.test(
				.GET,
				"/api/v3/communitysupport/report/\(report.id)",
				headers: bearer(f.memberToken),
				afterResponse: { res async throws in
					#expect(try res.content.decode(CommunitySupportReportData.self).forumID == nil)
				}
			)
			let second = try await startDiscussion(app, token: f.memberToken, reportID: report.id)
			#expect(second.created)
			#expect(second.forumID != first.forumID)
		}
	}

	// MARK: - Shared mailbox account

	@Test
	func testSharedMailboxAccountCannotBeBlocked() async throws {
		try await withApp { app in
			let f = try await makeFixture(app)
			let phantom = try #require(
				Request(application: app, method: .GET, url: URI(string: "/"), on: app.eventLoopGroup.next())
					.userCache.getUser(username: PrivilegedUser.CommunitySupport.rawValue)
			)
			#expect(PrivilegedUser.isSharedMailboxAccount("communitysupport"))
			#expect(PrivilegedUser.isSharedMailboxAccount("Moderator"))
			#expect(!PrivilegedUser.isSharedMailboxAccount("admin"))
			try await app.test(
				.POST,
				"/api/v3/users/\(phantom.userID)/block",
				headers: bearer(f.verifiedToken),
				afterResponse: { res async throws in #expect(res.status == .badRequest) }
			)
		}
	}
}
}

/// Asks for a report's discussion thread. A free function (rather than a test-case method) so tests can call it concurrently with `async let`.
private func startDiscussion(_ app: Application, token: String, reportID: UUID) async throws
	-> CommunitySupportDiscussionData
{
	var headers = HTTPHeaders()
	headers.bearerAuthorization = BearerAuthorization(token: token)
	var result: CommunitySupportDiscussionData?
	try await app.test(
		.POST,
		"/api/v3/communitysupport/report/\(reportID)/discussion",
		headers: headers,
		afterResponse: { res async throws in
			try #require(res.status == .ok)
			result = try res.content.decode(CommunitySupportDiscussionData.self)
		}
	)
	return try #require(result)
}
