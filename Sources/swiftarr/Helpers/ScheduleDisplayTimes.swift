import Fluent
import Vapor

/// Keeps the stored display times on `Event` and `FriendlyFez` (`startDisplayTime`, `endDisplayTime`) in step with their stored times
/// and the time zone table, so queries can compare schedule items with the real time.
///
/// They're derived data. Model middleware sets them on every save, and `refresh` recomputes them all at startup and whenever the time
/// zone table is reloaded, so they never outlive the table they were computed from.
enum ScheduleDisplayTimes {
	/// The display times for a Sched event. It keeps its listed length; see `TimeZoneChangeSet.portTimesToDisplayTimes`.
	static func displayTimes(of event: Event, using timeZoneChanges: TimeZoneChangeSet) -> (start: Date, end: Date) {
		timeZoneChanges.portTimesToDisplayTimes(start: event.startTime, end: event.endTime)
	}

	/// The display times for an LFG or personal event, or nil for a fez without times. It keeps its length; see
	/// `TimeZoneChangeSet.displayTimes(start:end:startSecondPass:)`.
	static func displayTimes(of fez: FriendlyFez, using timeZoneChanges: TimeZoneChangeSet) -> (start: Date?, end: Date?) {
		guard let start = fez.startTime else {
			return (nil, nil)
		}
		return timeZoneChanges.displayTimes(start: start, end: fez.endTime, startSecondPass: fez.startSecondPass)
	}

	/// Recomputes the stored display times of every event and fez, including soft-deleted ones, and saves the ones that changed.
	/// Returns how many rows changed.
	@discardableResult
	static func refresh(on db: Database, using timeZoneChanges: TimeZoneChangeSet) async throws -> Int {
		let events = try await Event.query(on: db).withDeleted().all()
		let fezzes = try await FriendlyFez.query(on: db).withDeleted()
			.group(.or) { $0.filter(\.$startTime != nil).filter(\.$startDisplayTime != nil) }
			.all()
		return try await refresh(events: events, fezzes: fezzes, on: db, using: timeZoneChanges)
	}

	/// Recomputes and saves the stored display times of the given rows. Updates the columns directly, so the save middleware (which uses
	/// `Settings.shared.timeZoneChanges`) doesn't replace them. Returns how many rows changed.
	@discardableResult
	static func refresh(events: [Event], fezzes: [FriendlyFez], on db: Database, using timeZoneChanges: TimeZoneChangeSet)
			async throws -> Int {
		return try await db.transaction { db -> Int in
			var changed = 0
			for event in events {
				let times = displayTimes(of: event, using: timeZoneChanges)
				guard times.start != event.startDisplayTime || times.end != event.endDisplayTime, let id = event.id else { continue }
				try await Event.query(on: db).withDeleted().filter(\.$id == id)
					.set(\.$startDisplayTime, to: times.start).set(\.$endDisplayTime, to: times.end).update()
				event.startDisplayTime = times.start
				event.endDisplayTime = times.end
				changed += 1
			}
			for fez in fezzes {
				let times = displayTimes(of: fez, using: timeZoneChanges)
				guard times.start != fez.startDisplayTime || times.end != fez.endDisplayTime, let id = fez.id else { continue }
				try await FriendlyFez.query(on: db).withDeleted().filter(\.$id == id)
					.set(\.$startDisplayTime, to: times.start).set(\.$endDisplayTime, to: times.end).update()
				fez.startDisplayTime = times.start
				fez.endDisplayTime = times.end
				changed += 1
			}
			return changed
		}
	}
}

/// Sets an `Event`'s stored display times whenever it's saved.
struct EventDisplayTimeMiddleware: AsyncModelMiddleware {
	func create(model: Event, on db: Database, next: AnyAsyncModelResponder) async throws {
		setDisplayTimes(model)
		try await next.create(model, on: db)
	}

	func update(model: Event, on db: Database, next: AnyAsyncModelResponder) async throws {
		setDisplayTimes(model)
		try await next.update(model, on: db)
	}

	private func setDisplayTimes(_ event: Event) {
		// Skip a partially loaded model; its times aren't there to convert.
		guard event.$startTime.value != nil, event.$endTime.value != nil else {
			return
		}
		(event.startDisplayTime, event.endDisplayTime) = ScheduleDisplayTimes.displayTimes(of: event,
				using: Settings.shared.timeZoneChanges)
	}
}

/// Sets a `FriendlyFez`'s stored display times whenever it's saved.
struct FezDisplayTimeMiddleware: AsyncModelMiddleware {
	func create(model: FriendlyFez, on db: Database, next: AnyAsyncModelResponder) async throws {
		setDisplayTimes(model)
		try await next.create(model, on: db)
	}

	func update(model: FriendlyFez, on db: Database, next: AnyAsyncModelResponder) async throws {
		setDisplayTimes(model)
		try await next.update(model, on: db)
	}

	private func setDisplayTimes(_ fez: FriendlyFez) {
		if fez.$startSecondPass.value == nil {
			fez.startSecondPass = false
		}
		// Skip a partially loaded model; its times aren't there to convert.
		guard fez.$startTime.value != nil, fez.$endTime.value != nil else {
			return
		}
		if fez.startTime == nil {
			fez.startSecondPass = false
		}
		(fez.startDisplayTime, fez.endDisplayTime) = ScheduleDisplayTimes.displayTimes(of: fez, using: Settings.shared.timeZoneChanges)
	}
}

// Filters on when schedule items really happen, for comparing with the real time. Use these, not the stored `startTime`/`endTime`,
// for anything about "now", and for day filters (with `SailingCalendar.displayDayWindow`), so an item is on the day it's displayed on.
extension QueryBuilder where Model == Event {
	/// Events happening at real time `time`: started at or before it, and not yet ended.
	@discardableResult
	func filterHappening(at time: Date, endedWithin grace: TimeInterval = 0) -> Self {
		filter(\.$startDisplayTime <= time).filter(\.$endDisplayTime > time.addingTimeInterval(-grace))
	}

	/// Events that really start in `range`.
	@discardableResult
	func filterStarting(in range: Range<Date>) -> Self {
		filter(\.$startDisplayTime >= range.lowerBound).filter(\.$startDisplayTime < range.upperBound)
	}

	/// Events that really start after `time`, soonest first.
	@discardableResult
	func filterStarting(after time: Date) -> Self {
		filter(\.$startDisplayTime > time).sort(\.$startDisplayTime, .ascending)
	}

	/// Orders events by when they really start. Not by the stored `startTime`: in an hour the ship's clocks skip or repeat, stored
	/// order isn't the order things happen in.
	@discardableResult
	func sortByRealStart(_ direction: DatabaseQuery.Sort.Direction = .ascending) -> Self {
		sort(\.$startDisplayTime, direction)
	}
}

extension QueryBuilder where Model == FriendlyFez {
	/// Fezzes that really start in `range`.
	@discardableResult
	func filterStarting(in range: Range<Date>) -> Self {
		filter(\.$startDisplayTime >= range.lowerBound).filter(\.$startDisplayTime < range.upperBound)
	}

	/// Fezzes that really start after `time`, soonest first. Fezzes without a start time are left out.
	@discardableResult
	func filterStarting(after time: Date) -> Self {
		filter(\.$startDisplayTime != nil).filter(\.$startDisplayTime > time).sort(\.$startDisplayTime, .ascending)
	}

	/// Orders fezzes by when they really start; see the `Event` version. A second-pass fez in a repeated hour comes after the
	/// first-pass ones.
	@discardableResult
	func sortByRealStart(_ direction: DatabaseQuery.Sort.Direction = .ascending) -> Self {
		sort(\.$startDisplayTime, direction)
	}
}
