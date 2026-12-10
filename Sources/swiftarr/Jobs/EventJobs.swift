import Fluent
import Queues
import Vapor

/// AsyncJobs require a payload, and apparently we can't just shove Codable at it.
/// So this struct exists in case the job ever decides to need runtime parameters.
public struct EmptyJobPayload: Codable, Sendable {}

/// Base class for the Sched schedule update job. This is common between the AsyncScheduledJob
/// and AsyncJob.
class UpdateScheduleJobBase {
	static func execute(context: QueueContext) async throws {
		do {
			context.logger.notice("Starting UpdateScheduleJob")
			let updateEvents: [Event]
			let updatesAgeRating: Bool
			if !Settings.shared.schedApiKey.isEmpty {
				updateEvents = try await SchedClient(client: context.application.client).exportSessions()
					.compactMap { try $0.makeEvent() }
				updatesAgeRating = true
			}
			else {
				guard let events = try await fetchICSEvents(context: context) else {
					return
				}
				updateEvents = events
				updatesAgeRating = false
			}
			// Validate, throw if >50 events deleted (require manual in this case)
			let differences = try await EventParser().validateEvents(updateEvents, updatesAgeRating: updatesAgeRating,
					on: context.application.db)
			if differences.deletedEvents.count > 50 {
				throw Abort(
					.badRequest,
					reason:
						"This update deletes more than 50 events and should be done manually, not via automatic updating."
				)
			}
			if differences.deletedEvents.isEmpty && differences.createdEvents.isEmpty
				&& differences.timeChangeEvents.isEmpty && differences.locationChangeEvents.isEmpty
				&& differences.minorChangeEvents.isEmpty
			{
				// Log that no change was needed
				try await ScheduleLog(diff: nil, isAutomatic: true).save(on: context.application.db)
				context.logger.notice(
					"UpdateScheduleJob completed successfully. Source schedule hasn't changed, no updates to apply."
				)
			}
			else {
				// Apply changes to db, log what happened
				guard let forumAuthor = context.application.getUserHeader("admin") else {
					throw Abort(
						.internalServerError,
						reason: "Could not find admin user when running schedule updater."
					)
				}
				try await EventParser().updateDatabase(from: updateEvents, updatesAgeRating: updatesAgeRating,
						on: context.application.db, forumAuthor: forumAuthor)
				try await ScheduleLog(diff: differences, isAutomatic: true).save(on: context.application.db)
				context.logger.notice("UpdateScheduleJob completed successfully--there were updates to apply.")
			}
		}
		catch {
			context.logger.notice("UpdateScheduleJob failed. \(String(reflecting: error))")
			try await ScheduleLog(error: error).save(on: context.application.db)
		}
	}

	/// Gets the schedule from sched.com's `.ics` export. Used when there's no Sched API key.
	/// Returns nil if there's no schedule URL to fetch from.
	private static func fetchICSEvents(context: QueueContext) async throws -> [Event]? {
		let scheduleURLString = Settings.shared.scheduleUpdateURL
		guard !scheduleURLString.isEmpty else {
			return nil
		}
		let scheduleURL = URI(string: scheduleURLString)
		let userAgent =
			"Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
		let response = try await context.application.client.get(scheduleURL, headers: ["User-Agent": userAgent])
		guard response.status == .ok else {
			throw Abort(
				.internalServerError,
				reason:
					"Failed to GET schedule data from \(String(reflecting: scheduleURL)) got response \(response.status.code)"
			)
		}
		guard let fileLen = response.body?.readableBytes,
			let scheduleFileStr = response.body?.getString(at: 0, length: fileLen)
		else {
			throw Abort(.badRequest, reason: "Could not read schedule data.")
		}
		return try EventParser().parse(scheduleFileStr)
	}
}

/// Job to update the Sched schedule on a "cron" (and by "cron" I mean Vapor Queue).
public struct UpdateScheduleJob: AsyncScheduledJob {
	public func run(context: QueueContext) async throws {
		try await UpdateScheduleJobBase.execute(context: context)
	}
}

/// Job to update the Sched schedule on demand.
public struct OnDemandScheduleUpdateJob: AsyncJob, Sendable {
	public typealias Payload = EmptyJobPayload

	public func dequeue(_ context: QueueContext, _ payload: EmptyJobPayload) async throws {
		try await UpdateScheduleJobBase.execute(context: context)
	}
}

/// Job to push socket notifications of an upcoming event on a "cron" (and by "cron" I mean Vapor Queue).
public struct UserEventNotificationJob: AsyncScheduledJob {
	/// The range of start times that should be notified on a tick running at `now`. The job runs once a minute, so this is
	/// the one-minute slot containing `now + offset`; every start time falls in exactly one tick's slot, whether or not
	/// the offset is a whole number of minutes.
	static func startTimeWindow(from now: Date, offsetSeconds: Double) -> Range<Date> {
		let target = now.addingTimeInterval(offsetSeconds).timeIntervalSinceReferenceDate
		let slotStart = (target / 60).rounded(.down) * 60
		return Date(timeIntervalSinceReferenceDate: slotStart)..<Date(timeIntervalSinceReferenceDate: slotStart + 60)
	}

	/// Which schedule items a tick should notify: fetch those with stored (port time) start times in `candidates`, then keep the ones
	/// whose stored start `matches`.
	struct UpcomingStarts {
		let candidates: Range<Date>
		let matches: (Date) -> Bool
	}

	/// The schedule items to notify on a tick running at real time `now`, for items starting `leadSeconds` from now.
	///
	/// During the sailing (or with the `.current` setting), an item is due when its display time, the moment it really starts, falls in
	/// the tick's one-minute slot. Matching on display time sends exactly one notification for an item in an hour the ship repeats, and
	/// still sends one for an item in an hour the ship skips; converting "now" to port time does neither. Outside the sailing with the
	/// `.cruiseWeek` setting, "now" is already a ship wall clock moving through the sailing week (see `SailingCalendar.dateInCruiseWeek`),
	/// so matching on stored time is exact.
	static func upcomingStarts(now: Date, leadSeconds: Double, setting: EventNotificationSetting, sailing: SailingCalendar)
			-> UpcomingStarts {
		let target = now.addingTimeInterval(leadSeconds)
		if setting == .cruiseWeek && !sailing.isDuringSailing(target) {
			return UpcomingStarts(candidates: startTimeWindow(from: sailing.dateInCruiseWeek(from: target), offsetSeconds: 0),
					matches: { _ in true })
		}
		let slot = startTimeWindow(from: target, offsetSeconds: 0)
		let changes = sailing.timeZoneChanges
		let margin = changes.maxDisplayShift
		return UpcomingStarts(candidates: slot.lowerBound.addingTimeInterval(-margin)..<slot.upperBound.addingTimeInterval(margin),
				matches: { slot.contains(changes.portTimeToDisplayTime($0)) })
	}

	func processEvents(_ context: QueueContext) async throws {
		guard Settings.shared.upcomingEventNotificationSetting != .disabled else {
			context.logger.info("Upcoming event notifications have been disabled.")
			return
		}

		let upcoming = Self.upcomingStarts(now: Date(), leadSeconds: Settings.shared.upcomingEventNotificationSeconds,
				setting: Settings.shared.upcomingEventNotificationSetting, sailing: Settings.shared.sailing)

		let upcomingEvents = try await Event.query(on: context.application.db)
			.with(\.$favorites)
			.filter(\.$startTime >= upcoming.candidates.lowerBound)
			.filter(\.$startTime < upcoming.candidates.upperBound)
			.all()
			.filter { upcoming.matches($0.startTime) }
		context.logger.debug("Found \(upcomingEvents.count) upcoming events")
		for event in upcomingEvents {
			let eventID = try event.requireID()
			let favoriteUserIDs = try event.favorites.map { try $0.requireID() }
			let infoStr = "\(event.title) is starting Soon™ in \(event.location)."
			context.logger.debug("\"\(infoStr)\" sent to \(favoriteUserIDs.count) users")
			let notificationID = await logNotification(
				type: .followedEventStarting(eventID),
				info: infoStr,
				recipients: favoriteUserIDs,
				db: context.application.db,
				logger: context.logger
			)
			await context.application.notificationSockets.forwardToSockets(
				app: context.application,
				idList: favoriteUserIDs,
				type: .followedEventStarting(eventID),
				info: infoStr,
				notificationID: notificationID
			)
		}
	}

	func processFezzes(_ context: QueueContext) async throws {
		guard Settings.shared.upcomingLFGNotificationSetting != .disabled else {
			context.logger.info("LFG joined LFG notifications have been disabled.")
			return
		}

		let upcoming = Self.upcomingStarts(now: Date(), leadSeconds: Settings.shared.upcomingEventNotificationSeconds,
				setting: Settings.shared.upcomingLFGNotificationSetting, sailing: Settings.shared.sailing)

		let upcomingFezzes = try await FriendlyFez.query(on: context.application.db)
			.filter(\.$startTime >= upcoming.candidates.lowerBound)
			.filter(\.$startTime < upcoming.candidates.upperBound)
			.filter(\.$fezType !~ [.open, .closed])
			.filter(\.$cancelled == false)
			.all()
			.filter { $0.startTime.map(upcoming.matches) ?? false }
		for fez in upcomingFezzes {
			let fezID = try fez.requireID()
			var infoStr = "\(fez.title) is starting Soon™"
			if let location = fez.location {
				infoStr += " in \(location)."
			}
			let notificationID = await logNotification(
				type: .chatStarting(fezID, type: fez.fezType),
				info: infoStr,
				recipients: fez.participantArray,
				db: context.application.db,
				logger: context.logger
			)
			await context.application.notificationSockets.forwardToSockets(app: context.application, idList: fez.participantArray,
					type: .chatStarting(fezID, type: fez.fezType), info: infoStr, notificationID: notificationID)
		}
	}

	public func run(context: QueueContext) async throws {
		context.logger.info("Running UserEventNotificationJob")
		try await processEvents(context)
		try await processFezzes(context)
	}
}
