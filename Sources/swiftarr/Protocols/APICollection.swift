import Fluent
import Foundation
import Vapor

// This is a protocol of functions that interact below the hood of the API layer.
// 99% of the time what we want lives in `APIRouteCollection` because that affects
// the HTTP requests. However since we've added `Job` and `ScheduledJob` to the
// application there are times when we need to share some backend processing
// functionality with the API layer. This presents an opportunity to do that.
//
// `Request` is only available within a request context. `Application` can be accessed
// both from within a job and request context. The functions in this protocol should
// either rely on `Application` or a `Database` (that comes from either an `Application`
// or `Request`).
protocol APICollection {}

extension APICollection {
	// Get the next followed event for the user. `now` is a real time; compares real times, so it's right in both passes of an hour
	// the clocks repeat.
	func getNextFollowedEvent(userID: UUID, db: Database,
			now: Date = Settings.shared.getScheduleReferenceDisplayDate(Settings.shared.upcomingEventNotificationSetting)) async throws -> Event? {
		let nextFavoriteEvent = try await Event.query(on: db)
			.filterStarting(after: now)
			.join(EventFavorite.self, on: \Event.$id == \EventFavorite.$event.$id)
			.filter(EventFavorite.self, \.$user.$id == userID)
			.first()
		return nextFavoriteEvent
	}

	// Calculates the start time of the earliest future followed event. Caches the value in Redis for quick access.
	// This version of the function operates on the Application context for use in Jobs and such.
	func storeNextFollowedEvent(userID: UUID, on app: Application) async throws -> (Date, UUID)? {
		let nextFavoriteEvent = try await getNextFollowedEvent(userID: userID, db: app.db)
		guard let event = nextFavoriteEvent, let id = event.id else {
			return nil
		}
		// Cached as a display time, like every schedule time the API returns.
		let startTime = ScheduleDisplayTimes.displayTimes(of: event, using: Settings.shared.timeZoneChanges).start
		let userHash = try await app.redis.getUserHash(userID: userID)
		let currentNextEvent = app.redis.getNextEventFromUserHash(userHash)
		// If there are no inconsistencies then return the previous values.
		// No need to generate any notifications or alter any values.
		guard currentNextEvent?.1 != id || currentNextEvent?.0 != startTime else {
			return (startTime, id)
		}
		app.logger.info("Inconsistency found for user \(userID). Setting nextFollowedEvent to \(id).")
		// .addNotifications() has an entire chain of dependencies on Request that are very hard
		// for me to untangle so this copies the logic from inside that function instead.
		// This will "clear" the next Event values of the UserNotificationData if no Events match the
		// query (which is to say there is no next Event). Thought about using subtractNotifications()
		// but this just seems easier for now.
		try await app.redis.setNextEventInUserHash(date: startTime, eventID: id, userID: userID)
		// Whenever there's a change to notification data for a user, the API layer should add
		// that user to the set by calling .addUsersWithStateChange().
		// Doing so causes `NotificationMiddleware` to reload the user's notification data the
		// next time a page is loaded on the site.
		// .addNotifications(), .subtractNotifications(), and .markNotificationsViewed() all make
		// this call internally. Until we decide to untangle those from Request we need to
		// replicate that behavior here.
		try await app.redis.addUsersWithStateChange([userID])
		return (startTime, id)
	}

	// Get the next joined LFG or personal event for the user. `now` is a real time; see `getNextFollowedEvent`.
	func getNextAppointment(userID: UUID, db: Database,
			now: Date = Settings.shared.getScheduleReferenceDisplayDate(Settings.shared.upcomingLFGNotificationSetting)) async throws -> FriendlyFez? {
		let nextJoinedLFG = try await FriendlyFez.query(on: db)
			.join(FezParticipant.self, on: \FezParticipant.$fez.$id == \FriendlyFez.$id)
			.filter(FezParticipant.self, \.$user.$id == userID)
			.filter(\.$fezType !~ [.open, .closed])
			.filter(\.$cancelled == false)
			.filterStarting(after: now)
			.first()
		return nextJoinedLFG
	}

	// Calculates the start time of the earliest future joined LFG. Caches the value in Redis for quick access.
	// This version of the function operates on the Application context for use in Jobs and such.
	@discardableResult
	func storeNextJoinedAppointment(userID: UUID, on app: Application) async throws -> (Date, UUID)? {
		let nextJoinedLFG = try await getNextAppointment(userID: userID, db: app.db)
		// Cached as a display time, like every schedule time the API returns.
		guard let lfg = nextJoinedLFG, let id = lfg.id,
				let startTime = ScheduleDisplayTimes.displayTimes(of: lfg, using: Settings.shared.timeZoneChanges).start else {
			return nil
		}
		let userHash = try await app.redis.getUserHash(userID: userID)
		let currentNextLFG = app.redis.getNextLFGFromUserHash(userHash)
		// If there are no inconsistencies then return the previous values.
		// No need to generate any notifications or alter any values.
		guard currentNextLFG?.1 != id || currentNextLFG?.0 != startTime else {
			return (startTime, id)
		}
		app.logger.info("Inconsistency found for user \(userID). Setting nextJoinedLFG to \(id).")
		// .addNotifications() has an entire chain of dependencies on Request that are very hard
		// for me to untangle so this copies the logic from inside that function instead.
		// This will "clear" the next LFG values of the UserNotificationData if no LFGs match the
		// query (which is to say there is no next LFG). Thought about using subtractNotifications()
		// but this just seems easier for now.
		try await app.redis.setNextLFGInUserHash(date: startTime, lfgID: id, userID: userID)
		// Whenever there's a change to notification data for a user, the API layer should add
		// that user to the set by calling .addUsersWithStateChange().
		// Doing so causes `NotificationMiddleware` to reload the user's notification data the
		// next time a page is loaded on the site.
		// .addNotifications(), .subtractNotifications(), and .markNotificationsViewed() all make
		// this call internally. Until we decide to untangle those from Request we need to
		// replicate that behavior here.
		try await app.redis.addUsersWithStateChange([userID])
		return (startTime, id)
	}
}
