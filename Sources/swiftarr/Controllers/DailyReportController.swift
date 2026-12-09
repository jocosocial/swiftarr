import Fluent
import Vapor

/// The collection of `/api/v3/admin/dailyreport/*` route endpoints and handler functions for the daily report to JoCo Cruise Operations.
///
/// The server drafts a report from what it can measure, then TwitarrTeam members edit the text and mark it final. See `DailyReport`.
struct DailyReportController: APIRouteCollection {

	/// Longest any one text section may be, in characters.
	private static let maxSectionLength = 20_000
	private static let maxTitleLength = 100

	/// Required. Registers routes to the incoming router.
	func registerRoutes(_ app: Application) throws {
		let baseRoutes = app.grouped("api", "v3", "admin", "dailyreport")
		let ttAuthGroup = baseRoutes.tokenRoutes(minAccess: .twitarrteam)
		ttAuthGroup.get(use: listHandler)
		ttAuthGroup.post("create", use: createHandler)
		ttAuthGroup.get(dailyReportIDParam, use: reportHandler)
		ttAuthGroup.post(dailyReportIDParam, "update", use: updateHandler)
		ttAuthGroup.post(dailyReportIDParam, "regenerate", use: regenerateHandler)
		ttAuthGroup.get(dailyReportIDParam, "html", use: htmlHandler)
		ttAuthGroup.post(dailyReportIDParam, "delete", use: deleteHandler)
		ttAuthGroup.delete(dailyReportIDParam, use: deleteHandler)
	}

	// MARK: - Handlers

	/// `GET /api/v3/admin/dailyreport`
	///
	/// Lists daily reports, newest reporting period first. TwitarrTeam and above.
	///
	/// **URL Query Parameters:**
	/// * `?start=INT`, `?limit=INT` - pagination, limit 1-200, default 50.
	///
	/// - Returns: `Paginated<DailyReportListData>`
	func listHandler(_ req: Request) async throws -> Paginated<DailyReportListData> {
		let pagination = try req.decodeQuery(PaginationQuery.self).pagination(maxPageSize: 200)
		let total = try await DailyReport.query(on: req.db).count()
		let reports = try await DailyReport.query(on: req.db).sort(\.$windowStart, .descending).range(pagination.range).all()
		return Paginated(
			items: try reports.map { try DailyReportListData($0, on: req) },
			paginator: Paginator(total: total, start: pagination.start, limit: pagination.limit)
		)
	}

	/// `POST /api/v3/admin/dailyreport/create`
	///
	/// Measures the reporting window, drafts the report's text from the numbers, and saves it as a draft. The free-form sections (uptime, escalations, help desk,
	/// anything needing JoCo action, fun stats, process notes) start empty.
	///
	/// - Parameter requestBody: `DailyReportCreateData`. May be empty (`{}`) to take the default window.
	/// - Returns: 201 Created with `DailyReportData`.
	func createHandler(_ req: Request) async throws -> Response {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let data = try ValidatingJSONDecoder().decode(DailyReportCreateData.self, fromBodyOf: req)
		let window = try await resolveWindow(start: data.windowStart, end: data.windowEnd, on: req.db)
		let stats = try await DailyReportBuilder.collect(start: window.start, end: window.end, on: req)
		let day = data.cruiseDay ?? DailyReportBuilder.cruiseDay(for: window.end.addingTimeInterval(-1))
		let title = try Self.validatedTitle(data.title) ?? DailyReportBuilder.defaultTitle(forWindowEnd: window.end)
		let report = DailyReport(
			author: cacheUser.userID,
			title: title,
			cruiseDay: day,
			windowStart: window.start,
			windowEnd: window.end,
			stats: stats
		)
		DailyReportBuilder.prefill(report, from: stats)
		try await report.save(on: req.db)
		let response = Response(status: .created)
		try response.content.encode(try DailyReportData(report, on: req), as: .json)
		return response
	}

	/// `GET /api/v3/admin/dailyreport/:daily_report_id`
	///
	/// - Returns: `DailyReportData`
	func reportHandler(_ req: Request) async throws -> DailyReportData {
		let report = try await DailyReport.findFromParameter(dailyReportIDParam, on: req)
		return try DailyReportData(report, on: req)
	}

	/// `POST /api/v3/admin/dailyreport/:daily_report_id/update`
	///
	/// Changes the fields present in the body. A final report can't be changed unless the same request sets `status` back to `draft`.
	///
	/// - Parameter requestBody: `DailyReportUpdateData`
	/// - Throws: 409 if the report is final and the request doesn't reopen it. 400 for an invalid window or an over-long section.
	/// - Returns: `DailyReportData`
	func updateHandler(_ req: Request) async throws -> DailyReportData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let data = try ValidatingJSONDecoder().decode(DailyReportUpdateData.self, fromBodyOf: req)
		let report = try await DailyReport.findFromParameter(dailyReportIDParam, on: req)
		if report.status == .final && data.status != .draft {
			throw Abort(.conflict, reason: "This report is final. Set its status back to draft to edit it.")
		}
		let sections: [(String?, ReferenceWritableKeyPath<DailyReport, String>)] = [
			(data.uptime, \.uptime), (data.accounts, \.accounts), (data.content, \.content), (data.features, \.features),
			(data.moderation, \.moderation), (data.escalations, \.escalations), (data.helpDesk, \.helpDesk),
			(data.regCodesAndFlags, \.regCodesAndFlags), (data.communitySupport, \.communitySupport),
			(data.jocoActions, \.jocoActions), (data.funStats, \.funStats), (data.processNotes, \.processNotes),
		]
		for (value, _) in sections {
			if let value, value.count > Self.maxSectionLength {
				throw Abort(.badRequest, reason: "Report sections are limited to \(Self.maxSectionLength) characters.")
			}
		}
		let window = try await resolveWindow(
			start: data.windowStart ?? report.windowStart,
			end: data.windowEnd ?? report.windowEnd,
			on: req.db
		)
		for (value, keyPath) in sections {
			if let value {
				report[keyPath: keyPath] = value
			}
		}
		report.windowStart = window.start
		report.windowEnd = window.end
		if let title = data.title {
			guard let valid = try Self.validatedTitle(title) else {
				throw Abort(.badRequest, reason: "A report's title can't be blank.")
			}
			report.title = valid
		}
		if let day = data.cruiseDay {
			report.cruiseDay = day
		}
		if let status = data.status {
			report.status = status
		}
		report.$lastEditor.id = cacheUser.userID
		try await report.save(on: req.db)
		return try DailyReportData(report, on: req)
	}

	/// `POST /api/v3/admin/dailyreport/:daily_report_id/regenerate`
	///
	/// Re-measures the report's (possibly edited) window and redrafts the auto-filled sections: accounts, content, features, moderation, registration codes and
	/// flags, and Community Support. Anything a person typed in those sections is replaced; the free-form sections are untouched.
	///
	/// - Throws: 409 if the report is final.
	/// - Returns: `DailyReportData`
	func regenerateHandler(_ req: Request) async throws -> DailyReportData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let report = try await DailyReport.findFromParameter(dailyReportIDParam, on: req)
		guard report.status == .draft else {
			throw Abort(.conflict, reason: "This report is final. Set its status back to draft to regenerate it.")
		}
		let stats = try await DailyReportBuilder.collect(start: report.windowStart, end: report.windowEnd, on: req)
		report.stats = stats
		DailyReportBuilder.prefill(report, from: stats)
		report.$lastEditor.id = cacheUser.userID
		try await report.save(on: req.db)
		return try DailyReportData(report, on: req)
	}

	/// `GET /api/v3/admin/dailyreport/:daily_report_id/html`
	///
	/// The report as a standalone HTML document, with its own styles, that prints cleanly (print to PDF from the browser). Suitable for emailing.
	///
	/// **URL Query Parameters:**
	/// * `?download=true` - send as an attachment instead of displaying inline.
	///
	/// - Returns: `text/html`
	func htmlHandler(_ req: Request) async throws -> Response {
		let report = try await DailyReport.findFromParameter(dailyReportIDParam, on: req)
		let context = try DailyReportExportContext(report, on: req)
		let view = try await req.view.render("dailyReport/export", context)
		var headers = HTTPHeaders()
		headers.contentType = HTTPMediaType(type: "text", subType: "html", parameters: ["charset": "UTF-8"])
		if try req.decodeQuery(DailyReportHTMLQuery.self).download == true {
			headers.contentDisposition = .init(.attachment, filename: context.filename)
		}
		return Response(status: .ok, headers: headers, body: Response.Body(buffer: view.data))
	}

	/// `POST /api/v3/admin/dailyreport/:daily_report_id/delete`
	/// `DELETE /api/v3/admin/dailyreport/:daily_report_id`
	///
	/// Deletes a report. It's soft-deleted: it disappears from the list but stays in the database.
	///
	/// - Returns: 204 No Content
	func deleteHandler(_ req: Request) async throws -> HTTPStatus {
		let report = try await DailyReport.findFromParameter(dailyReportIDParam, on: req)
		try await report.delete(on: req.db)
		return .noContent
	}

	// MARK: - Helpers

	/// The title trimmed, or nil if there isn't one (nil or blank).
	private static func validatedTitle(_ title: String?) throws -> String? {
		guard let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
			return nil
		}
		guard trimmed.count <= maxTitleLength else {
			throw Abort(.badRequest, reason: "A report's title is limited to \(maxTitleLength) characters.")
		}
		return trimmed
	}

	/// Fills in the default window and checks it's sensible.
	private func resolveWindow(start: Date?, end: Date?, on db: Database) async throws -> (start: Date, end: Date) {
		switch (start, end) {
		case (nil, nil):
			return try await DailyReportBuilder.defaultWindow(on: db)
		case (let start?, let end?):
			guard end > start else {
				throw Abort(.badRequest, reason: "The report window must end after it starts.")
			}
			guard end.timeIntervalSince(start) <= 7 * 86400 else {
				throw Abort(.badRequest, reason: "The report window can't be longer than 7 days.")
			}
			return (start, end)
		default:
			throw Abort(.badRequest, reason: "Give both windowStart and windowEnd, or neither.")
		}
	}
}

/// Data for the standalone HTML version of a daily report (`dailyReport/export.html`).
struct DailyReportExportContext: Encodable {
	struct Section: Encodable {
		var heading: String
		var text: String
		/// Leaf treats an empty string as truthy, so the template asks this instead.
		var hasText: Bool
		init(heading: String, text: String) {
			self.heading = heading
			self.text = text
			self.hasText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		}
	}
	struct LogLine: Encodable {
		var time: String
		var who: String
		var what: String
		var subject: String
		var detail: String
	}

	var title: String
	var filename: String
	var windowText: String
	var statusText: String
	var authorName: String
	var sections: [Section]
	var moderationLog: [LogLine]
	var adminEvents: [LogLine]

	init(_ report: DailyReport, on req: Request) throws {
		let formatter = DateFormatter()
		formatter.dateFormat = "EEE MMM d, HH:mm"
		func format(_ date: Date) -> String {
			let zone = Settings.shared.calendarForDate(date).timeZone
			formatter.timeZone = zone
			return "\(formatter.string(from: date)) \(zone.gmtOffsetLabel(for: date))"
		}
		title = "Twitarr Daily Report - \(report.title)"
		let slug = report.title.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).joined(separator: "-")
		let dateFormatter = DateFormatter()
		dateFormatter.locale = Locale(identifier: "en_US_POSIX")
		dateFormatter.dateFormat = "yyyy-MM-dd"
		dateFormatter.timeZone = Settings.shared.calendarForDate(report.windowEnd).timeZone
		filename = "daily-report-\(slug.isEmpty ? "report" : slug)-\(dateFormatter.string(from: report.windowEnd.addingTimeInterval(-1))).html"
		windowText = "Reporting period: \(DailyReportBuilder.windowText(start: report.windowStart, end: report.windowEnd))"
		statusText = report.status == .final ? "Final" : "Draft"
		authorName = try req.userCache.getHeader(report.$author.id).username
		sections = [
			Section(heading: "Uptime", text: report.uptime),
			Section(heading: "Accounts", text: report.accounts),
			Section(heading: "Content", text: report.content),
			Section(heading: "Features disabled or restricted", text: report.features),
			Section(heading: "Moderation actions", text: report.moderation),
			Section(heading: "Escalations", text: report.escalations),
			Section(heading: "Help desk", text: report.helpDesk),
			Section(heading: "Registration-code lookups and feature-flag changes", text: report.regCodesAndFlags),
			Section(heading: "Community Support", text: report.communitySupport),
			Section(heading: "Needing JoCo Cruise action before the next report", text: report.jocoActions),
			Section(heading: "Fun stats", text: report.funStats),
			Section(heading: "Process improvement notes", text: report.processNotes),
		]
		func lines(_ source: [DailyReportLogLine]) -> [LogLine] {
			source.map {
				LogLine(time: format($0.timestamp), who: $0.who ?? "system", what: $0.what, subject: $0.subject, detail: $0.detail)
			}
		}
		moderationLog = lines(report.stats.moderationLog)
		adminEvents = lines(report.stats.adminEvents)
	}
}
