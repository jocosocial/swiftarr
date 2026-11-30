import Fluent
import Foundation
import Vapor

/// Whether a daily report is still being worked on.
enum DailyReportStatus: String, Codable, CaseIterable, Sendable {
	/// Being edited. The default for a newly generated report.
	case draft
	/// Signed off and ready to send. Final reports can't be edited until they're set back to draft.
	case final
}

/// The daily report the Collaborator Lead delivers to JoCo Cruise Operations for each day of the cruise. The server drafts it from what it can measure
/// (`DailyReportBuilder`), then a TwitarrTeam member edits the text and marks it final. Each text field matches one line of the contract's list.
///
/// Fields prefilled from `stats` can be rebuilt with `DailyReportBuilder`; the free-form fields (see `DailyReportBuilder.freeFormSections`) are only ever
/// written by people.
///
/// - See Also: `DailyReportData` the DTO for returning reports. `CreateDailyReportSchema` the migration.
final class DailyReport: Model, @unchecked Sendable {
	static let schema = "daily_report"

	// MARK: Properties

	@ID(key: .id) var id: UUID?

	/// What the report is called in lists and the export. Defaults to the weekday the period ends on (e.g. "Monday"); people can rename it.
	@Field(key: "title") var title: String

	/// Which day of the cruise this covers (1 = embarkation day), if it maps to one. Kept for API clients; the site UI doesn't show it.
	@OptionalField(key: "cruise_day") var cruiseDay: Int?

	/// The reporting period, `[windowStart, windowEnd)`. Usually 24 hours (e.g. 5PM to 5PM); it need not line up with day boundaries.
	@Field(key: "window_start") var windowStart: Date
	@Field(key: "window_end") var windowEnd: Date

	@Field(key: "status") var status: DailyReportStatus

	// Text sections, one per line of the contract.
	/// Uptime, with the start and end of each interruption. Free-form.
	@Field(key: "uptime") var uptime: String
	/// Accounts created and active accounts.
	@Field(key: "accounts") var accounts: String
	/// Content created by type, and content auto-quarantined.
	@Field(key: "content") var content: String
	/// Features disabled or restricted.
	@Field(key: "features") var features: String
	/// Number of moderation actions.
	@Field(key: "moderation") var moderation: String
	/// Escalations to JoCo Cruise Operations, the Ship's Listener, or Holland America Line onboard IT. Free-form.
	@Field(key: "escalations") var escalations: String
	/// Help desk status and the most common issues. Free-form.
	@Field(key: "help_desk") var helpDesk: String
	/// Registration-code lookups and feature-flag changes.
	@Field(key: "reg_codes_and_flags") var regCodesAndFlags: String
	/// Community Support activity. Counts only.
	@Field(key: "community_support") var communitySupport: String
	/// Anything needing JoCo Cruise action before the next report. Free-form.
	@Field(key: "joco_actions") var jocoActions: String
	/// Fun stats the Collaborator wants to report. Free-form.
	@Field(key: "fun_stats") var funStats: String
	/// Notes for process improvement for the next cruise. Free-form.
	@Field(key: "process_notes") var processNotes: String

	/// Everything the builder measured for the window. Backs the prefilled text, the appendix (mod log, audit entries), and regeneration.
	@Field(key: "stats") var stats: DailyReportStats

	@Timestamp(key: "created_at", on: .create) var createdAt: Date?
	@Timestamp(key: "updated_at", on: .update) var updatedAt: Date?
	@Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

	// MARK: Relations

	/// The user who generated the report.
	@Parent(key: "author") var author: User

	/// The user who last changed it.
	@OptionalParent(key: "last_editor") var lastEditor: User?

	// MARK: Initialization

	// Used by Fluent
	init() {}

	init(author: UUID, title: String, cruiseDay: Int?, windowStart: Date, windowEnd: Date, stats: DailyReportStats) {
		self.$author.id = author
		self.$lastEditor.id = author
		self.title = title
		self.cruiseDay = cruiseDay
		self.windowStart = windowStart
		self.windowEnd = windowEnd
		self.status = .draft
		self.stats = stats
		self.uptime = ""
		self.accounts = ""
		self.content = ""
		self.features = ""
		self.moderation = ""
		self.escalations = ""
		self.helpDesk = ""
		self.regCodesAndFlags = ""
		self.communitySupport = ""
		self.jocoActions = ""
		self.funStats = ""
		self.processNotes = ""
	}
}

struct CreateDailyReportSchema: AsyncMigration {
	func prepare(on database: Database) async throws {
		try await database.schema("daily_report")
			.id()
			.field("title", .string, .required)
			.field("cruise_day", .int)
			.field("window_start", .datetime, .required)
			.field("window_end", .datetime, .required)
			.field("status", .string, .required)
			.field("uptime", .string, .required)
			.field("accounts", .string, .required)
			.field("content", .string, .required)
			.field("features", .string, .required)
			.field("moderation", .string, .required)
			.field("escalations", .string, .required)
			.field("help_desk", .string, .required)
			.field("reg_codes_and_flags", .string, .required)
			.field("community_support", .string, .required)
			.field("joco_actions", .string, .required)
			.field("fun_stats", .string, .required)
			.field("process_notes", .string, .required)
			.field("stats", .json, .required)
			.field("created_at", .datetime)
			.field("updated_at", .datetime)
			.field("deleted_at", .datetime)
			.field("author", .uuid, .required, .references("user", "id", onDelete: .cascade))
			.field("last_editor", .uuid, .references("user", "id", onDelete: .setNull))
			.create()
	}

	func revert(on database: Database) async throws {
		try await database.schema("daily_report").delete()
	}
}
