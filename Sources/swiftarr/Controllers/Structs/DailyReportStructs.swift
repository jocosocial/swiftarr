import Vapor

// DTOs for the Daily Report API (`/api/v3/admin/dailyreport/*`), served by `DailyReportController`.

/// Used to generate a new draft daily report. All fields are optional: with none, the report covers the 24 hours ending at the most recent daily report cutoff time (a server setting, 5PM by default).
///
/// Used by: `POST /api/v3/admin/dailyreport/create`
public struct DailyReportCreateData: Content {
	/// What to call the report. Defaults to the weekday the period ends on, e.g. "Monday".
	var title: String?
	/// Start of the reporting period. If given, `windowEnd` is required too.
	var windowStart: Date?
	/// End of the reporting period (exclusive).
	var windowEnd: Date?
	/// Which day of the cruise this covers. Defaults to the day `windowEnd` falls on, if that's during the cruise.
	var cruiseDay: Int?
}

/// Used to edit a daily report. Only the fields present are changed. The text sections match the lines of the contract's daily report list.
///
/// Used by: `POST /api/v3/admin/dailyreport/:daily_report_id/update`
public struct DailyReportUpdateData: Content {
	/// Must not be blank when present.
	var title: String?
	var cruiseDay: Int?
	var windowStart: Date?
	var windowEnd: Date?
	/// Set to `final` to sign the report off, or back to `draft` to reopen it. A final report rejects all other changes until it's reopened
	/// (a request that reopens it may also make changes).
	var status: DailyReportStatus?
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

/// A row in the list of daily reports.
///
/// Returned by: `GET /api/v3/admin/dailyreport`
public struct DailyReportListData: Content {
	var id: UUID
	var title: String
	var cruiseDay: Int?
	var windowStart: Date
	var windowEnd: Date
	var status: DailyReportStatus
	var author: UserHeader
	var updatedAt: Date

	init(_ report: DailyReport, on req: Request) throws {
		id = try report.requireID()
		title = report.title
		cruiseDay = report.cruiseDay
		windowStart = report.windowStart
		windowEnd = report.windowEnd
		status = report.status
		author = try req.userCache.getHeader(report.$author.id)
		updatedAt = report.updatedAt ?? report.createdAt ?? Date()
	}
}

/// A full daily report.
///
/// Returned by: `POST /api/v3/admin/dailyreport/create`, `GET /api/v3/admin/dailyreport/:daily_report_id`, and the update and regenerate routes.
public struct DailyReportData: Content {
	var id: UUID
	var title: String
	var cruiseDay: Int?
	var windowStart: Date
	var windowEnd: Date
	var status: DailyReportStatus
	var author: UserHeader
	var lastEditor: UserHeader?
	var createdAt: Date
	var updatedAt: Date

	// Text sections, in the order of the contract's list.
	var uptime: String
	var accounts: String
	var content: String
	var features: String
	var moderation: String
	var escalations: String
	var helpDesk: String
	var regCodesAndFlags: String
	var communitySupport: String
	var jocoActions: String
	var funStats: String
	var processNotes: String

	/// The numbers the prefilled sections were drafted from, including the window's moderator log (`moderationLog`) and
	/// settings/role/other audit events (`adminEvents`).
	var stats: DailyReportStats

	init(_ report: DailyReport, on req: Request) throws {
		id = try report.requireID()
		title = report.title
		cruiseDay = report.cruiseDay
		windowStart = report.windowStart
		windowEnd = report.windowEnd
		status = report.status
		author = try req.userCache.getHeader(report.$author.id)
		lastEditor = try report.$lastEditor.id.map { try req.userCache.getHeader($0) }
		createdAt = report.createdAt ?? Date()
		updatedAt = report.updatedAt ?? createdAt
		uptime = report.uptime
		accounts = report.accounts
		content = report.content
		features = report.features
		moderation = report.moderation
		escalations = report.escalations
		helpDesk = report.helpDesk
		regCodesAndFlags = report.regCodesAndFlags
		communitySupport = report.communitySupport
		jocoActions = report.jocoActions
		funStats = report.funStats
		processNotes = report.processNotes
		stats = report.stats
	}
}
