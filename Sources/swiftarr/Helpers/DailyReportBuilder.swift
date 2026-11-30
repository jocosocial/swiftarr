import Fluent
import Foundation
import Vapor

/// A named count, e.g. one row of "content created by type".
struct LabeledCount: Codable, Sendable {
	var label: String
	var count: Int
}

/// One line of an appendix log (moderator actions or audit entries) in a daily report. Names are plain strings, not user references, so the report
/// stays readable after accounts are renamed or deleted.
struct DailyReportLogLine: Codable, Sendable {
	var timestamp: Date
	/// Who did it. Nil for events the server initiated.
	var who: String?
	var what: String
	var subject: String
	var detail: String
}

/// Everything the server measured for one reporting window. Stored with the report, and used to prefill its text.
struct DailyReportStats: Codable, Sendable {
	var windowStart: Date
	var windowEnd: Date

	// Accounts
	var newPrimaryAccounts: Int
	var newAlternateAccounts: Int
	var totalAccounts: Int
	/// Distinct accounts (including alternates) that created a forum post, chat/LFG post, or photostream photo in the window.
	var postingAccounts: Int

	// Content
	var contentCreated: [LabeledCount]
	var autoQuarantined: [LabeledCount]
	var modQuarantineActions: Int
	/// Content created in the window that is quarantined now (by auto-quarantine or a moderator).
	var createdAndQuarantinedNow: Int

	// Features, settings, and other admin events
	/// `app:feature` pairs that are disabled at the time of the report.
	var disabledFeatures: [String]
	/// Audit log entries in the window other than auto-quarantines (settings changes, role changes, rate limit clears).
	var adminEvents: [DailyReportLogLine]

	// Moderation
	var moderationActionCount: Int
	var moderationActionsByType: [LabeledCount]
	var moderationLog: [DailyReportLogLine]
	var regCodeSearches: Int
	var regCodeViews: Int
	var accountUnlocks: Int

	// Community Support. Counts only: the report leaves the platform, so no names or report details.
	var communitySupport: CommunitySupportStats

	struct CommunitySupportStats: Codable, Sendable {
		var reportsFiled: Int
		var reportsFiledFollowUp: Int
		var reportsFiledInfoOnly: Int
		var markedResolved: Int
		var markedInfoOnly: Int
		var openReportsNow: Int
		var discussionsStarted: Int
		var exports: Int
		/// Seamail threads addressed to @CommunitySupport that were created in the window.
		var seamailThreads: Int
		/// Messages in @CommunitySupport seamail threads in the window, from people outside the team.
		var seamailInbound: Int
		/// Messages sent as @CommunitySupport in the window.
		var seamailSentAsTeam: Int
		var forumThreads: Int
		var forumPosts: Int
		var roleChanges: Int
	}
}

/// Builds the data for a daily report and prefills its text. The text it writes is a starting point: people edit all of it.
enum DailyReportBuilder {

	/// The sections nobody but a person can fill in. Regeneration never touches these.
	static let freeFormSections = ["uptime", "escalations", "helpDesk", "jocoActions", "funStats", "processNotes"]

	// MARK: Window

	/// The default reporting window: the 24 hours ending at the most recent occurrence of the configured cutoff time (5PM unless
	/// `Settings.dailyReportEndHour`/`dailyReportEndMinute` say otherwise), ship time.
	static func defaultWindow(now: Date = Date(), on db: Database) async throws -> (start: Date, end: Date) {
		let tzSet = try await TimeZoneChangeSet(db)
		var cal = Calendar(identifier: .gregorian)
		cal.timeZone = tzSet.tzAtTime(now)
		var end = cal.date(
			bySettingHour: Settings.shared.dailyReportEndHour,
			minute: Settings.shared.dailyReportEndMinute,
			second: 0,
			of: now
		) ?? now
		if end > now {
			end = cal.date(byAdding: .day, value: -1, to: end) ?? end.addingTimeInterval(-86400)
		}
		let start = cal.date(byAdding: .day, value: -1, to: end) ?? end.addingTimeInterval(-86400)
		return (start, end)
	}

	/// The default report title: the weekday the period ends on, in ship time (e.g. "Monday"). A 5PM-to-5PM period is "Monday's report".
	static func defaultTitle(forWindowEnd end: Date) -> String {
		// The period is half-open, so a window that ends at exactly midnight belongs to the day before.
		let lastMoment = end.addingTimeInterval(-1)
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "EEEE"
		formatter.timeZone = Settings.shared.calendarForDate(lastMoment).timeZone
		return formatter.string(from: lastMoment)
	}

	/// A readable reporting period with weekdays, in ship time: "Mon 3/21/26, 5:00 PM - Tue 3/22/26, 5:00 PM PDT". If the period spans a time
	/// zone change, each end shows its own zone.
	static func windowText(start: Date, end: Date) -> String {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "EEE M/d/yy, h:mm a"
		func describe(_ date: Date) -> (text: String, zone: String) {
			let zone = Settings.shared.calendarForDate(date).timeZone
			formatter.timeZone = zone
			return (formatter.string(from: date), zone.abbreviation(for: date) ?? "")
		}
		let from = describe(start)
		let to = describe(end)
		if from.zone == to.zone {
			return "\(from.text) - \(to.text) \(to.zone)"
		}
		return "\(from.text) \(from.zone) - \(to.text) \(to.zone)"
	}

	/// Which day of the cruise (1 = embarkation day) a moment falls on, or nil if it's outside the cruise.
	static func cruiseDay(for date: Date) -> Int? {
		let cal = Settings.shared.calendarForDate(date)
		let startDay = cal.startOfDay(for: Settings.shared.cruiseStartDate())
		guard let days = cal.dateComponents([.day], from: startDay, to: cal.startOfDay(for: date)).day else {
			return nil
		}
		let day = days + 1
		return (1...Settings.shared.cruiseLengthInDays).contains(day) ? day : nil
	}

	// MARK: Collection

	/// Measures the window `[start, end)`.
	static func collect(start: Date, end: Date, on req: Request) async throws -> DailyReportStats {
		let db = req.db

		// Accounts
		let newPrimary = try await User.query(on: db).filter(\.$createdAt >= start).filter(\.$createdAt < end)
			.filter(\.$parent.$id == nil).count()
		let newAlts = try await User.query(on: db).filter(\.$createdAt >= start).filter(\.$createdAt < end)
			.filter(\.$parent.$id != nil).count()
		let totalAccounts = try await User.query(on: db).count()

		// Content created. Deleted content was still created, so these include soft-deleted rows.
		let forums = try await Forum.query(on: db).withDeleted().filter(\.$createdAt >= start).filter(\.$createdAt < end).count()
		let forumPosts = try await ForumPost.query(on: db).withDeleted().filter(\.$createdAt >= start).filter(\.$createdAt < end)
			.all(\.$author.$id)
		let fezPosts = try await FezPost.query(on: db).withDeleted().filter(\.$createdAt >= start).filter(\.$createdAt < end)
			.all(\.$author.$id)
		let photos = try await StreamPhoto.query(on: db).withDeleted().filter(\.$createdAt >= start).filter(\.$createdAt < end)
			.all(\.$author.$id)
		let fezTypes = try await FriendlyFez.query(on: db).withDeleted().filter(\.$createdAt >= start).filter(\.$createdAt < end)
			.all(\.$fezType)
		let quartermaster = try await QuartermasterItem.query(on: db).withDeleted().filter(\.$createdAt >= start)
			.filter(\.$createdAt < end).count()
		let userReports = try await Report.query(on: db).filter(\.$createdAt >= start).filter(\.$createdAt < end).count()
		let posters = Set(forumPosts).union(fezPosts).union(photos)
		let contentCreated = [
			LabeledCount(label: "Forum threads", count: forums),
			LabeledCount(label: "Forum posts", count: forumPosts.count),
			LabeledCount(label: "Seamail threads", count: fezTypes.filter { $0.isSeamailType }.count),
			LabeledCount(label: "LFGs", count: fezTypes.filter { $0.isLFGType }.count),
			LabeledCount(label: "Private/personal events", count: fezTypes.filter { FezType.privateEventTypes.contains($0) }.count),
			LabeledCount(label: "Seamail/LFG/event chat posts", count: fezPosts.count),
			LabeledCount(label: "Photostream photos", count: photos.count),
			LabeledCount(label: "Quartermaster items", count: quartermaster),
			LabeledCount(label: "Reports filed by users", count: userReports),
		]

		// Quarantine
		let auditEntries = try await AuditLogEntry.query(on: db).filter(\.$createdAt >= start).filter(\.$createdAt < end)
			.sort(\.$createdAt, .ascending).all()
		var autoByType: [String: Int] = [:]
		for entry in auditEntries where entry.eventType == .contentAutoQuarantined {
			let label = ReportType(rawValue: entry.details["contentType"] ?? "")?.label ?? "Other"
			autoByType[label, default: 0] += 1
		}
		let quarantinedStatuses: [ContentModerationStatus] = [.autoQuarantined, .quarantined]
		var quarantinedNow = 0
		quarantinedNow += try await ForumPost.query(on: db).filter(\.$createdAt >= start).filter(\.$createdAt < end)
			.filter(\.$moderationStatus ~~ quarantinedStatuses).count()
		quarantinedNow += try await Forum.query(on: db).filter(\.$createdAt >= start).filter(\.$createdAt < end)
			.filter(\.$moderationStatus ~~ quarantinedStatuses).count()
		quarantinedNow += try await StreamPhoto.query(on: db).filter(\.$createdAt >= start).filter(\.$createdAt < end)
			.filter(\.$moderationStatus ~~ quarantinedStatuses).count()

		// Moderation
		let modActions = try await ModeratorAction.query(on: db).filter(\.$createdAt >= start).filter(\.$createdAt < end)
			.sort(\.$createdAt, .ascending).all()
		var byType: [ModeratorActionType: Int] = [:]
		for action in modActions {
			byType[action.actionType, default: 0] += 1
		}
		let modLog = modActions.map { action -> DailyReportLogLine in
			DailyReportLogLine(
				timestamp: action.createdAt ?? start,
				who: req.userCache.getUser(action.$actor.id)?.username,
				what: action.actionType.visibleName(),
				subject: "\(action.contentType.label) \(action.contentID)",
				detail: req.userCache.getUser(action.$target.id).map { "user: \($0.username)" } ?? ""
			)
		}

		// Settings and other admin events
		let adminEvents = auditEntries.filter { $0.eventType != .contentAutoQuarantined }.map { entry -> DailyReportLogLine in
			// The subject already names what changed (e.g. the role), so the detail says who it applied to, then anything the subject doesn't cover.
			var detail: [String] = []
			if let targetID = entry.$targetUser.id, let target = req.userCache.getUser(targetID) {
				detail.append("user: \(target.username)")
			}
			let isRoleChange = entry.eventType == .roleGranted || entry.eventType == .roleRevoked
			detail += entry.details.filter { !(isRoleChange && $0.key == "role") }.sorted { $0.key < $1.key }
				.map { "\($0.key): \($0.value)" }
			return DailyReportLogLine(
				timestamp: entry.createdAt ?? start,
				who: entry.$actor.id.flatMap { req.userCache.getUser($0)?.username },
				what: entry.eventType.visibleName(),
				subject: entry.subject,
				detail: detail.joined(separator: "; ")
			)
		}
		let disabled = Settings.shared.disabledFeatures.value.flatMap { app, features in
			features.map { "\(app.rawValue):\($0.rawValue)" }
		}.sorted()

		let communitySupport = try await collectCommunitySupport(start: start, end: end, audit: auditEntries, on: req)

		return DailyReportStats(
			windowStart: start,
			windowEnd: end,
			newPrimaryAccounts: newPrimary,
			newAlternateAccounts: newAlts,
			totalAccounts: totalAccounts,
			postingAccounts: posters.count,
			contentCreated: contentCreated,
			autoQuarantined: autoByType.sorted { $0.key < $1.key }.map { LabeledCount(label: $0.key, count: $0.value) },
			modQuarantineActions: byType[.quarantine] ?? 0,
			createdAndQuarantinedNow: quarantinedNow,
			disabledFeatures: disabled,
			adminEvents: adminEvents,
			moderationActionCount: modActions.count,
			moderationActionsByType: byType.sorted { $0.key.rawValue < $1.key.rawValue }
				.map { LabeledCount(label: $0.key.visibleName(), count: $0.value) },
			moderationLog: modLog,
			regCodeSearches: byType[.regCodeSearched] ?? 0,
			regCodeViews: byType[.regCodeViewed] ?? 0,
			accountUnlocks: byType[.accountUnlocked] ?? 0,
			communitySupport: communitySupport
		)
	}

	private static func collectCommunitySupport(
		start: Date,
		end: Date,
		audit: [AuditLogEntry],
		on req: Request
	) async throws -> DailyReportStats.CommunitySupportStats {
		let db = req.db
		let reports = try await CommunitySupportReport.query(on: db).filter(\.$createdAt >= start).filter(\.$createdAt < end)
			.all(\.$intent)
		let actions = try await CommunitySupportAction.query(on: db).filter(\.$createdAt >= start).filter(\.$createdAt < end).all()
		let openNow = try await CommunitySupportReport.query(on: db)
			.filter(\.$status ~~ [CommunitySupportReportStatus.new, .inProgress]).count()

		// Seamail to and from the shared @CommunitySupport mailbox, and the private forum category.
		var seamailThreads = 0
		var inbound = 0
		var sentAsTeam = 0
		if let csUser = PrivilegedUser.CommunitySupport.cachedUser(on: req) {
			let fezIDs = try await FezParticipant.query(on: db).filter(\.$user.$id == csUser.userID).all(\.$fez.$id)
			if !fezIDs.isEmpty {
				seamailThreads = try await FriendlyFez.query(on: db).withDeleted().filter(\.$id ~~ fezIDs)
					.filter(\.$createdAt >= start).filter(\.$createdAt < end).count()
				let authors = try await FezPost.query(on: db).withDeleted().filter(\.$fez.$id ~~ fezIDs)
					.filter(\.$createdAt >= start).filter(\.$createdAt < end).all(\.$author.$id)
				sentAsTeam = authors.filter { $0 == csUser.userID }.count
				inbound = authors.count - sentAsTeam
			}
		}
		var forumThreads = 0
		var forumPosts = 0
		if let category = try await Category.query(on: db).filter(\.$requiredRole == .communitysupport).first() {
			let categoryID = try category.requireID()
			forumThreads = try await Forum.query(on: db).withDeleted().filter(\.$category.$id == categoryID)
				.filter(\.$createdAt >= start).filter(\.$createdAt < end).count()
			forumPosts = try await ForumPost.query(on: db).withDeleted().join(Forum.self, on: \ForumPost.$forum.$id == \Forum.$id)
				.filter(Forum.self, \.$category.$id == categoryID)
				.filter(\.$createdAt >= start).filter(\.$createdAt < end).count()
		}

		return .init(
			reportsFiled: reports.count,
			reportsFiledFollowUp: reports.filter { $0 == .followUp }.count,
			reportsFiledInfoOnly: reports.filter { $0 == .infoOnly }.count,
			markedResolved: actions.filter { $0.actionType == .statusChanged && $0.newStatus == .resolved }.count,
			markedInfoOnly: actions.filter { $0.actionType == .statusChanged && $0.newStatus == .infoOnly }.count,
			openReportsNow: openNow,
			discussionsStarted: actions.filter { $0.actionType == .discussionStarted }.count,
			exports: actions.filter { $0.actionType == .reportsExported }.count,
			seamailThreads: seamailThreads,
			seamailInbound: inbound,
			seamailSentAsTeam: sentAsTeam,
			forumThreads: forumThreads,
			forumPosts: forumPosts,
			roleChanges: audit.filter {
				($0.eventType == .roleGranted || $0.eventType == .roleRevoked) && $0.details["role"] == UserRoleType.communitysupport.rawValue
			}.count
		)
	}

	// MARK: Prefill

	/// Fills the auto-drafted sections of `report` from `stats`. Leaves the free-form sections (`freeFormSections`) alone.
	static func prefill(_ report: DailyReport, from stats: DailyReportStats) {
		report.accounts = [
			"New accounts: \(stats.newPrimaryAccounts) primary, \(stats.newAlternateAccounts) alternate",
			"Total accounts: \(stats.totalAccounts)",
			"Active accounts (posted something in the window): \(stats.postingAccounts)",
		].joined(separator: "\n")

		var content = stats.contentCreated.map { "\($0.label): \($0.count)" }
		let autoTotal = stats.autoQuarantined.reduce(0) { $0 + $1.count }
		content.append("Auto-quarantined: \(autoTotal)" + (autoTotal == 0 ? "" : " (" + stats.autoQuarantined
			.map { "\($0.label) \($0.count)" }.joined(separator: ", ") + ")"))
		content.append("Created in this window and quarantined now: \(stats.createdAndQuarantinedNow)")
		report.content = content.joined(separator: "\n")

		report.features = stats.disabledFeatures.isEmpty
			? "No features are disabled."
			: "Disabled features: " + stats.disabledFeatures.joined(separator: ", ")

		var moderation = ["Moderation actions: \(stats.moderationActionCount)"]
		moderation += stats.moderationActionsByType.map { "  \($0.label): \($0.count)" }
		report.moderation = moderation.joined(separator: "\n")

		var flags = [
			"Registration-code searches: \(stats.regCodeSearches); views: \(stats.regCodeViews); account unlocks: \(stats.accountUnlocks)"
		]
		let settingsEvents = stats.adminEvents.filter { $0.what == AuditEventType.settingsChanged.visibleName() }
		if settingsEvents.isEmpty {
			flags.append("No feature-flag or settings changes.")
		}
		else {
			flags.append("Feature-flag and settings changes:")
			flags += settingsEvents.map { "  \(Self.timeString($0.timestamp)) \($0.who ?? "system"): \($0.detail)" }
		}
		report.regCodesAndFlags = flags.joined(separator: "\n")

		let cs = stats.communitySupport
		report.communitySupport = [
			"Reports filed: \(cs.reportsFiled) (\(cs.reportsFiledFollowUp) follow-up, \(cs.reportsFiledInfoOnly) info-only)",
			"Marked resolved: \(cs.markedResolved); marked info-only: \(cs.markedInfoOnly); open now: \(cs.openReportsNow)",
			"Discussion threads started: \(cs.discussionsStarted)",
			"@CommunitySupport seamail: \(cs.seamailThreads) new threads, \(cs.seamailInbound) inbound messages, "
				+ "\(cs.seamailSentAsTeam) sent as the team",
			"Private forum: \(cs.forumThreads) new threads, \(cs.forumPosts) posts",
			"Team role changes: \(cs.roleChanges)",
		].joined(separator: "\n")
	}

	private static func timeString(_ date: Date) -> String {
		let formatter = DateFormatter()
		formatter.dateFormat = "MMM d HH:mm"
		formatter.timeZone = Settings.shared.calendarForDate(date).timeZone
		return formatter.string(from: date)
	}
}
