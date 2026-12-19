import Vapor

/// Site pages for the daily report to JoCo Cruise Operations, under Server Settings (`/admin/dailyreport`). TwitarrTeam and above.
/// The data and rules live in `DailyReportController`; these routes call its API.
struct SiteDailyReportController: SiteControllerUtils {

	/// The form posted by the new-report form. Times are `datetime-local` strings in ship time; leave both empty for the default window.
	struct NewReportFormContent: Codable {
		/// Blank means "use the default title".
		var title: String?
		var windowStart: String?
		var windowEnd: String?
	}

	/// The form posted by the edit page.
	struct EditFormContent: Codable {
		var title: String?
		var windowStart: String?
		var windowEnd: String?
		var uptime: String?
		var accounts: String?
		var content: String?
		var features: String?
		var moderation: String?
		var escalations: String?
		var helpDesk: String?
		var regCodesAndFlags: String?
		var communitySupport: String?
		var jocoActions: String?
		var funStats: String?
		var processNotes: String?
	}

	func registerRoutes(_ app: Application) throws {
		let ttRoutes = getPrivateRoutes(app, minAccess: .twitarrteam, path: "admin", "dailyreport")
		ttRoutes.get(use: listPage)
		ttRoutes.post("create", use: createPost)
		ttRoutes.get(dailyReportParam, use: editPage)
		ttRoutes.post(dailyReportParam, "update", use: updatePost)
		ttRoutes.post(dailyReportParam, "regenerate", use: regeneratePost)
		ttRoutes.post(dailyReportParam, "finalize", use: finalizePost)
		ttRoutes.post(dailyReportParam, "reopen", use: reopenPost)
		ttRoutes.post(dailyReportParam, "delete", use: deletePost)
		ttRoutes.get(dailyReportParam, "print", use: htmlExport)
		ttRoutes.get(dailyReportParam, "download", use: htmlExport)
	}

	// MARK: - Time handling

	/// `datetime-local` inputs have no time zone, so they're read and written in ship time: the ship's clocks at the time shown, not
	/// at the time of the request, so a time on the far side of a clock change isn't an hour off.
	static func format(_ date: Date, using timeZoneChanges: TimeZoneChangeSet = Settings.shared.timeZoneChanges) -> String {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
		formatter.timeZone = timeZoneChanges.tzAtTime(date)
		return formatter.string(from: date)
	}

	/// Reads a `datetime-local` value as a ship wall clock and returns the real time the ship's clocks read it.
	static func parse(_ string: String?, using timeZoneChanges: TimeZoneChangeSet = Settings.shared.timeZoneChanges) throws -> Date? {
		guard let string, !string.isEmpty else {
			return nil
		}
		guard let portTime = ShipTimeCoding.portTime(fromWallClock: string, portTimeZone: timeZoneChanges.portZone) else {
			throw Abort(.badRequest, reason: "Couldn't read '\(string)' as a date and time.")
		}
		return timeZoneChanges.portTimeToDisplayTime(portTime)
	}

	/// The configured daily report cutoff as a clock time, e.g. "5:00 PM".
	private static func cutoffText() -> String {
		let hour = Settings.shared.dailyReportEndHour
		let minute = Settings.shared.dailyReportEndMinute
		return String(format: "%d:%02d %@", hour % 12 == 0 ? 12 : hour % 12, minute, hour < 12 ? "AM" : "PM")
	}

	// MARK: - Pages

	/// `GET /admin/dailyreport`
	///
	/// The list of reports, with a form to start a new one.
	func listPage(_ req: Request) async throws -> View {
		let response = try await apiQuery(req, endpoint: "/admin/dailyreport")
		let reports = try response.content.decode(Paginated<DailyReportListData>.self)
		struct Row: Encodable {
			var id: UUID
			var title: String
			var windowText: String
			var status: String
			var isFinal: Bool
			var author: String
			var updated: Date
		}
		struct PageContext: Encodable {
			var trunk: TrunkContext
			var rows: [Row]
			var paginator: PaginatorContext
			var defaultStart: String
			var defaultEnd: String
			/// The default period, readable, e.g. "Thu 11/26/26, 5:00 PM - Fri 11/27/26, 5:00 PM PST".
			var defaultWindowText: String
			/// The configured cutoff, e.g. "5:00 PM".
			var cutoffText: String
		}
		let rows = reports.items.map { report in
			Row(
				id: report.id,
				title: report.title,
				windowText: DailyReportBuilder.windowText(start: report.windowStart, end: report.windowEnd),
				status: report.status == .final ? "Final" : "Draft",
				isFinal: report.status == .final,
				author: report.author.username,
				updated: report.updatedAt
			)
		}
		let window = try await DailyReportBuilder.defaultWindow(on: req.db)
		let ctx = PageContext(
			trunk: .init(req, title: "Daily Reports", tab: .admin),
			rows: rows,
			paginator: PaginatorContext(reports.paginator) { pageIndex in
				"/admin/dailyreport?start=\(pageIndex * reports.paginator.limit)&limit=\(reports.paginator.limit)"
			},
			defaultStart: Self.format(window.start),
			defaultEnd: Self.format(window.end),
			defaultWindowText: DailyReportBuilder.windowText(start: window.start, end: window.end),
			cutoffText: Self.cutoffText()
		)
		return try await req.view.render("dailyReport/list", ctx)
	}

	/// `GET /admin/dailyreport/:daily_report_id`
	///
	/// The editor: one box per line of the contract, with Save, Regenerate, Finalize, Print and Download.
	func editPage(_ req: Request) async throws -> View {
		let id = try reportID(req)
		let response = try await apiQuery(req, endpoint: "/admin/dailyreport/\(id)")
		let report = try response.content.decode(DailyReportData.self)
		struct Section: Encodable {
			var key: String
			var label: String
			var hint: String
			var value: String
			var rows: Int
		}
		struct LogRow: Encodable {
			var time: String
			var who: String
			var what: String
			var subject: String
			var detail: String
		}
		struct PageContext: Encodable {
			var trunk: TrunkContext
			var id: UUID
			var title: String
			var isFinal: Bool
			var windowStart: String
			var windowEnd: String
			/// The saved period, readable, with weekdays.
			var windowText: String
			var author: String
			var lastEditor: String?
			var sections: [Section]
			var moderationLog: [LogRow]
			var adminEvents: [LogRow]
		}
		func section(_ key: String, _ label: String, _ hint: String, _ value: String, auto: Bool) -> Section {
			Section(key: key, label: label, hint: hint, value: value, rows: auto ? max(4, value.split(separator: "\n", omittingEmptySubsequences: false).count + 1) : 4)
		}
		let auto = "Drafted by the server. Edit freely; Regenerate will overwrite it."
		let person = "Write this one yourself."
		let sections = [
			section("uptime", "Uptime", "\(person) Include the start and end of each interruption, from the monitoring stack.", report.uptime, auto: false),
			section("accounts", "Accounts created and active accounts", auto, report.accounts, auto: true),
			section("content", "Content created by type, and content auto-quarantined", auto, report.content, auto: true),
			section("features", "Features disabled or restricted", auto, report.features, auto: true),
			section("moderation", "Number of moderation actions", auto, report.moderation, auto: true),
			section("escalations", "Escalations to JoCo Cruise Operations, the Ship's Listener, or Holland America Line onboard IT", person, report.escalations, auto: false),
			section("helpDesk", "Help desk status and most common issues", person, report.helpDesk, auto: false),
			section("regCodesAndFlags", "Registration-code lookups and feature-flag changes", auto, report.regCodesAndFlags, auto: true),
			section("communitySupport", "Community Support", "\(auto) Counts only; no names or report details.", report.communitySupport, auto: true),
			section("jocoActions", "Anything needing JoCo Cruise action before the next report", person, report.jocoActions, auto: false),
			section("funStats", "Fun stats", person, report.funStats, auto: false),
			section("processNotes", "Notes for process improvement for the next cruise", person, report.processNotes, auto: false),
		]
		func rows(_ lines: [DailyReportLogLine]) -> [LogRow] {
			lines.map {
				LogRow(time: Self.format($0.timestamp).replacingOccurrences(of: "T", with: " "), who: $0.who ?? "system",
						what: $0.what, subject: $0.subject, detail: $0.detail)
			}
		}
		let ctx = PageContext(
			trunk: .init(req, title: "Daily Report", tab: .admin),
			id: report.id,
			title: report.title,
			isFinal: report.status == .final,
			windowStart: Self.format(report.windowStart),
			windowEnd: Self.format(report.windowEnd),
			windowText: DailyReportBuilder.windowText(start: report.windowStart, end: report.windowEnd),
			author: report.author.username,
			lastEditor: report.lastEditor?.username,
			sections: sections,
			moderationLog: rows(report.stats.moderationLog),
			adminEvents: rows(report.stats.adminEvents)
		)
		return try await req.view.render("dailyReport/edit", ctx)
	}

	// MARK: - Actions

	/// `POST /admin/dailyreport/create`
	///
	/// Drafts a report, then sends the user to its editor.
	func createPost(_ req: Request) async throws -> Response {
		let form = try req.content.decode(NewReportFormContent.self)
		let data = DailyReportCreateData(
			title: form.title,
			windowStart: try Self.parse(form.windowStart),
			windowEnd: try Self.parse(form.windowEnd)
		)
		let response = try await apiQuery(req, endpoint: "/admin/dailyreport/create", method: .POST, passThroughQuery: false, encodeContent: data)
		let report = try response.content.decode(DailyReportData.self)
		return req.redirect(to: "/admin/dailyreport/\(report.id)")
	}

	/// `POST /admin/dailyreport/:daily_report_id/update`
	func updatePost(_ req: Request) async throws -> HTTPStatus {
		let id = try reportID(req)
		let form = try req.content.decode(EditFormContent.self)
		var data = DailyReportUpdateData()
		data.title = form.title
		data.windowStart = try Self.parse(form.windowStart)
		data.windowEnd = try Self.parse(form.windowEnd)
		data.uptime = form.uptime
		data.accounts = form.accounts
		data.content = form.content
		data.features = form.features
		data.moderation = form.moderation
		data.escalations = form.escalations
		data.helpDesk = form.helpDesk
		data.regCodesAndFlags = form.regCodesAndFlags
		data.communitySupport = form.communitySupport
		data.jocoActions = form.jocoActions
		data.funStats = form.funStats
		data.processNotes = form.processNotes
		try await apiQuery(req, endpoint: "/admin/dailyreport/\(id)/update", method: .POST, passThroughQuery: false, encodeContent: data)
		return .ok
	}

	/// `POST /admin/dailyreport/:daily_report_id/regenerate`
	func regeneratePost(_ req: Request) async throws -> HTTPStatus {
		let id = try reportID(req)
		try await apiQuery(req, endpoint: "/admin/dailyreport/\(id)/regenerate", method: .POST, passThroughQuery: false)
		return .ok
	}

	/// `POST /admin/dailyreport/:daily_report_id/finalize`
	func finalizePost(_ req: Request) async throws -> HTTPStatus {
		try await setStatus(.final, req)
	}

	/// `POST /admin/dailyreport/:daily_report_id/reopen`
	func reopenPost(_ req: Request) async throws -> HTTPStatus {
		try await setStatus(.draft, req)
	}

	private func setStatus(_ status: DailyReportStatus, _ req: Request) async throws -> HTTPStatus {
		let id = try reportID(req)
		var data = DailyReportUpdateData()
		data.status = status
		try await apiQuery(req, endpoint: "/admin/dailyreport/\(id)/update", method: .POST, passThroughQuery: false, encodeContent: data)
		return .ok
	}

	/// `POST /admin/dailyreport/:daily_report_id/delete`
	func deletePost(_ req: Request) async throws -> HTTPStatus {
		let id = try reportID(req)
		try await apiQuery(req, endpoint: "/admin/dailyreport/\(id)/delete", method: .POST, passThroughQuery: false)
		return .ok
	}

	/// `GET /admin/dailyreport/:daily_report_id/print`
	/// `GET /admin/dailyreport/:daily_report_id/download`
	///
	/// The standalone HTML document from the API: `print` shows it in the browser (print it to PDF from there), `download` sends it as a file.
	func htmlExport(_ req: Request) async throws -> Response {
		let id = try reportID(req)
		let isDownload = req.url.path.hasSuffix("/download")
		let response = try await apiQuery(
			req,
			endpoint: "/admin/dailyreport/\(id)/html",
			query: isDownload ? [URLQueryItem(name: "download", value: "true")] : nil,
			passThroughQuery: false
		)
		var body = Response.Body.empty
		if let apiResponseBody = response.body {
			body = Response.Body(buffer: apiResponseBody)
		}
		return Response(status: response.status, headers: response.headers, body: body)
	}

	private func reportID(_ req: Request) throws -> UUID {
		guard let idString = req.parameters.get(dailyReportParam.paramString), let id = UUID(uuidString: idString) else {
			throw Abort(.badRequest, reason: "Missing or malformed daily report ID.")
		}
		return id
	}
}
