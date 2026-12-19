import Fluent
import Foundation
import Testing
import Vapor
@testable import swiftarr

extension SharedAppTests {

/// The stored display times and the queries built on them, against the database, with each year's real schedule and LFGs at awkward
/// times. For moments all through each sailing (and closely around every clock change), the database must return exactly the items
/// a passenger would expect: what's on now, what's next, and what a reminder tick picks up.
///
/// The rows are soft-deleted as they're created, so tests running in parallel on the shared database never see them; every query
/// here uses `withDeleted()`.
///
/// Serialized because these tests make thousands of queries, and CI's pool has one connection per core: run in parallel, they starve
/// the other suites sharing the app.
@Suite(.serialized) struct ScheduleDisplayTimeQueryTests: SwiftarrBaseTest {
	/// A few seed users exist in every test database.
	private func ownerID(_ app: Application) async throws -> UUID {
		try #require(try await User.query(on: app.db).filter(\.$username == "admin").first()).requireID()
	}

	/// Stores `fixture`'s schedule and a set of LFGs, tagged so this test can find them, with display times from the fixture's table.
	private func store(_ fixture: SailingFixture, tag: String, on app: Application) async throws -> (events: [Event], fezzes: [FriendlyFez]) {
		let set = try fixture.changeSet()
		let events = try fixture.schedule()
		for (index, event) in events.enumerated() {
			event.uid = "\(tag)-\(index)"
			event.info = tag
			event.deletedAt = Date()
		}
		let owner = try await ownerID(app)
		var fezzes: [FriendlyFez] = []
		for day in 0..<fixture.lengthInDays {
			for (hour, minute) in [(0, 30), (1, 0), (1, 30), (1, 59), (2, 0), (2, 30), (3, 0), (12, 0), (23, 30)] {
				let start = fixture.portTime(day: day, hour: hour, minute: minute)
				let passes = set.occurrences(ofPortTime: start).count > 1 ? [false, true] : [false]
				for secondPass in passes {
					for minutes in [30, 120] {
						let fez = FriendlyFez(owner: owner, fezType: .activity, title: tag, info: tag, location: "Atrium", startTime: start,
								endTime: start.addingTimeInterval(Double(minutes) * 60))
						fez.startSecondPass = secondPass
						fez.participantArray = [owner]
						fez.deletedAt = Date()
						fezzes.append(fez)
					}
				}
			}
		}
		let newFezzes = fezzes
		// Batch inserts (the save middleware still runs for each row).
		try await app.db.transaction { db in
			try await events.create(on: db)
			try await newFezzes.create(on: db)
		}
		// The save middleware used the server's table. Recompute with this sailing's, as a table reload does.
		try await ScheduleDisplayTimes.refresh(events: events, fezzes: fezzes, on: app.db, using: set)
		return (events, fezzes)
	}

	private func remove(tag: String, on app: Application) async throws {
		try await Event.query(on: app.db).withDeleted().filter(\.$info == tag).delete(force: true)
		try await FriendlyFez.query(on: app.db).withDeleted().filter(\.$title == tag).delete(force: true)
	}

	/// Moments to check: every 4 hours and a quarter through the sailing (so the minutes and hours vary from day to day), and every
	/// 10 minutes for the 3 hours around each clock change, plus a second either side of it. Each moment is several queries, and CI's
	/// connection pool is as small as its core count, so the suite stays light enough not to starve the tests running beside it.
	private func moments(_ fixture: SailingFixture, _ set: TimeZoneChangeSet) -> [Date] {
		let start = fixture.portTime(day: 0, hour: 0)
		var result = stride(from: 0.0, to: Double(fixture.lengthInDays) * 86400, by: 15300).map { start.addingTimeInterval($0) }
		for change in set.changePoints {
			result += stride(from: -5400.0, through: 5400, by: 600).map { change.startTime.addingTimeInterval($0) }
			result += [change.startTime.addingTimeInterval(-1), change.startTime.addingTimeInterval(1)]
		}
		return result
	}

	@Test(arguments: SailingFixture.all)
	func queriesFindWhatsReallyOn(_ fixture: SailingFixture) async throws {
		try await withApp { app in
			let set = try fixture.changeSet()
			let tag = "displaytimes-\(fixture.year)-\(UUID().uuidString.prefix(8))"
			let (events, fezzes) = try await store(fixture, tag: tag, on: app)

			// What a passenger expects, from the conversions the API uses.
			let eventTimes = Dictionary(uniqueKeysWithValues: events.map { ($0.uid, ScheduleDisplayTimes.displayTimes(of: $0, using: set)) })
			let fezTimes = try Dictionary(uniqueKeysWithValues: fezzes.map { fez in
				let times = ScheduleDisplayTimes.displayTimes(of: fez, using: set)
				return (try fez.requireID(), (start: try #require(times.start), end: try #require(times.end)))
			})

			// The stored columns hold those times.
			let storedEvents = try await Event.query(on: app.db).withDeleted().filter(\.$info == tag).all()
			#expect(storedEvents.count == events.count)
			for event in storedEvents {
				let expected = try #require(eventTimes[event.uid])
				#expect(event.startDisplayTime == expected.start && event.endDisplayTime == expected.end, "\(fixture.year): \(event.title)")
			}
			let storedFezzes = try await FriendlyFez.query(on: app.db).withDeleted().filter(\.$title == tag).all()
			#expect(storedFezzes.count == fezzes.count)
			for fez in storedFezzes {
				let expected = try #require(fezTimes[try fez.requireID()])
				#expect(fez.startDisplayTime == expected.start && fez.endDisplayTime == expected.end)
			}

			for now in moments(fixture, set) {
				// Happening now (the Events `time` filter, the photostream's current events).
				let happening = Set(try await Event.query(on: app.db).withDeleted().filter(\.$info == tag).filterHappening(at: now).all()
						.map(\.uid))
				let expectedHappening = Set(eventTimes.filter { $0.value.start <= now && now < $0.value.end }.keys)
				#expect(happening == expectedHappening, "\(fixture.year) at \(now): \(happening.symmetricDifference(expectedHappening))")

				// What's next (the next followed event and the next joined LFG): the soonest real start after now.
				let nextEvent = try await Event.query(on: app.db).withDeleted().filter(\.$info == tag).filterStarting(after: now).first()
				let soonestEvent = eventTimes.values.map(\.start).filter { $0 > now }.min()
				#expect(nextEvent?.startDisplayTime == soonestEvent, "\(fixture.year) at \(now)")
				let nextFez = try await FriendlyFez.query(on: app.db).withDeleted().filter(\.$title == tag).filterStarting(after: now).first()
				let soonestFez = fezTimes.values.map(\.start).filter { $0 > now }.min()
				#expect(nextFez?.startDisplayTime == soonestFez, "\(fixture.year) at \(now)")

				// A reminder tick for items starting ten minutes from now.
				let sailing = try fixture.sailing()
				guard case .displayTimes(let slot) = UserEventNotificationJob.upcomingStarts(now: now, leadSeconds: 600,
						setting: .current, sailing: sailing) else {
					Issue.record("The .current setting should match on real times")
					continue
				}
				let dueEvents = Set(try await Event.query(on: app.db).withDeleted().filter(\.$info == tag).filterStarting(in: slot).all()
						.map(\.uid))
				#expect(dueEvents == Set(eventTimes.filter { slot.contains($0.value.start) }.keys), "\(fixture.year) at \(now)")
				let dueFezzes = Set(try await FriendlyFez.query(on: app.db).withDeleted().filter(\.$title == tag).filterStarting(in: slot)
						.all().map { try $0.requireID() })
				#expect(dueFezzes == Set(fezTimes.filter { slot.contains($0.value.start) }.keys), "\(fixture.year) at \(now)")
			}
			try await remove(tag: tag, on: app)
		}
	}

	/// Each LFG gets exactly one reminder from the job's once-a-minute ticks, at the moment the database query picks it up, across the
	/// whole sailing. Simulating every tick in the database is slow, so this runs the ticks in the six hours around each LFG.
	@Test
	func everyLFGIsDueOnExactlyOneTick() async throws {
		try await withApp { app in
			let fixture = SailingFixture.year(2027)
			let set = try fixture.changeSet()
			let sailing = try fixture.sailing()
			let tag = "displaytimes-ticks-\(UUID().uuidString.prefix(8))"
			let (_, fezzes) = try await store(fixture, tag: tag, on: app)
			// Thursday's LFGs, on both passes of the repeated hour.
			let thursday = fezzes.filter { sailing.cruiseDayIndex(ofPortTime: $0.startTime!) == 4 }
			var dueCount: [UUID: Int] = [:]
			let first = instant("2027-02-25T03:00:00Z")
			for tick in stride(from: 0.0, to: 5 * 3600, by: 60).map({ first.addingTimeInterval($0) }) {
				guard case .displayTimes(let slot) = UserEventNotificationJob.upcomingStarts(now: tick, leadSeconds: 600,
						setting: .current, sailing: sailing) else { continue }
				for fez in try await FriendlyFez.query(on: app.db).withDeleted().filter(\.$title == tag).filterStarting(in: slot).all() {
					dueCount[try fez.requireID(), default: 0] += 1
					let start = try #require(ScheduleDisplayTimes.displayTimes(of: fez, using: set).start)
					#expect(start.timeIntervalSince(tick) >= 600 && start.timeIntervalSince(tick) < 660)
				}
			}
			for fez in thursday {
				let start = try #require(fez.startDisplayTime)
				guard start >= first.addingTimeInterval(600) && start < first.addingTimeInterval(5 * 3600 + 600) else { continue }
				#expect(dueCount[try fez.requireID()] == 1, "LFG at \(start)\(fez.startSecondPass ? " (second pass)" : "")")
			}
			try await remove(tag: tag, on: app)
		}
	}

	/// The day filters (Events `day`/`cruiseday`/`date`, LFG and personal event `cruiseday`) return each item on the day it's displayed
	/// on, and only that day. An event and an LFG stored in the hour the clocks skip are shown at 3 AM or later, so they're on the
	/// next day's list, not the day their stored wall clock reads.
	@Test(arguments: [SailingFixture.year(2022), SailingFixture.year(2027)])
	func dayFiltersReturnItemsOnTheDayTheyDisplayOn(_ fixture: SailingFixture) async throws {
		try await withApp { app in
			let set = try fixture.changeSet()
			let sailing = try fixture.sailing()
			let tag = "displaytimes-days-\(fixture.year)-\(UUID().uuidString.prefix(8))"
			let stored = try await store(fixture, tag: tag, on: app)
			var events = stored.events
			let fezzes = stored.fezzes

			// An event and an LFG at 2:30 AM on the morning the clocks go from 2:00 to 3:00, plus whatever the schedule has there.
			let skippedStart = fixture.portTime(day: 3, hour: 2, minute: 30)
			#expect(set.occurrences(ofPortTime: skippedStart).isEmpty)
			let skippedEvent = Event(startTime: skippedStart, endTime: skippedStart.addingTimeInterval(3600), title: "Skipped hour",
					description: tag, location: "Main", eventType: .general, uid: "\(tag)-skipped")
			skippedEvent.info = tag
			skippedEvent.deletedAt = Date()
			try await skippedEvent.create(on: app.db)
			events.append(skippedEvent)
			try await ScheduleDisplayTimes.refresh(events: [skippedEvent], fezzes: [], on: app.db, using: set)
			let skippedFez = try #require(fezzes.first { $0.startTime == skippedStart })
			let skippedFezID = try skippedFez.requireID()

			var eventDays: [String: [Int]] = [:]
			var fezDays: [UUID: [Int]] = [:]
			var overlapDays: [UUID: [Int]] = [:]
			for day in -1...fixture.lengthInDays {
				let window = sailing.displayDayWindow(dayIndex: day)
				for event in try await Event.query(on: app.db).withDeleted().filter(\.$info == tag).filterStarting(in: window).all() {
					eventDays[event.uid, default: []].append(day)
				}
				for fez in try await FriendlyFez.query(on: app.db).withDeleted().filter(\.$title == tag).filterStarting(in: window).all() {
					fezDays[try fez.requireID(), default: []].append(day)
				}
				// The personal event list's filter: anything that overlaps the day.
				for fez in try await FriendlyFez.query(on: app.db).withDeleted().filter(\.$title == tag)
						.filter(\.$endDisplayTime > window.lowerBound).filter(\.$startDisplayTime < window.upperBound).all() {
					overlapDays[try fez.requireID(), default: []].append(day)
				}
			}

			// Each item is returned for exactly the day its API start time falls on.
			for event in events {
				let display = ScheduleDisplayTimes.displayTimes(of: event, using: set).start
				#expect(eventDays[event.uid] == [sailing.cruiseDayIndex(ofDisplayTime: display)], "\(fixture.year): \(event.title)")
			}
			for fez in fezzes {
				let times = ScheduleDisplayTimes.displayTimes(of: fez, using: set)
				let (start, end) = (try #require(times.start), try #require(times.end))
				let id = try fez.requireID()
				let startDay = sailing.cruiseDayIndex(ofDisplayTime: start)
				#expect(fezDays[id] == [startDay], "\(fixture.year): LFG at \(start)\(fez.startSecondPass ? " (second pass)" : "")")
				// Overlapping days run from the day it starts to the day of its last moment.
				let lastDay = sailing.cruiseDayIndex(ofDisplayTime: end.addingTimeInterval(-1))
				#expect(overlapDays[id] == Array(startDay...lastDay), "\(fixture.year): LFG at \(start)")
			}

			// The skipped hour items: stored on day 2's wall clock, displayed and filed on day 3.
			#expect(sailing.cruiseDayIndex(ofPortTime: skippedStart) == 2)
			#expect(sailing.dayWindow(dayIndex: 2).contains(skippedStart))
			#expect(eventDays[skippedEvent.uid] == [3])
			#expect(fezDays[skippedFezID] == [3])
			#expect(overlapDays[skippedFezID] == [3])
			if fixture.year == 2022 {
				let clocksForward = try #require(events.first { $0.title == "Set clocks forward one hour" })
				#expect(clocksForward.startTime == instant("2022-03-08T07:00:00Z"))
				#expect(eventDays[clocksForward.uid] == [3])
			}
			try await remove(tag: tag, on: app)
		}
	}

	/// After the table changes (a reload, or startup with a new table), a refresh recomputes exactly the rows whose times moved, and a
	/// second refresh changes nothing.
	@Test
	func refreshFixesStaleTimes() async throws {
		try await withApp { app in
			let fixture = SailingFixture.year(2027)
			let tag = "displaytimes-refresh-\(UUID().uuidString.prefix(8))"
			let (events, fezzes) = try await store(fixture, tag: tag, on: app)
			let set = try fixture.changeSet()
			#expect(try await ScheduleDisplayTimes.refresh(events: events, fezzes: fezzes, on: app.db, using: set) == 0)

			// As if the captain dropped the AST days: the ship stays on EST, so only items on those days move.
			let estOnly = TimeZoneChangeSet(changes: [try fixture.changes()[0]], portTimeZone: fixture.portZone)
			let reloadedEvents = try await Event.query(on: app.db).withDeleted().filter(\.$info == tag).all()
			let reloadedFezzes = try await FriendlyFez.query(on: app.db).withDeleted().filter(\.$title == tag).all()
			let moving = reloadedEvents.filter { ScheduleDisplayTimes.displayTimes(of: $0, using: estOnly) != ScheduleDisplayTimes.displayTimes(of: $0, using: set) }.count
					+ reloadedFezzes.filter { ScheduleDisplayTimes.displayTimes(of: $0, using: estOnly) != ScheduleDisplayTimes.displayTimes(of: $0, using: set) }.count
			#expect(moving > 0)
			#expect(try await ScheduleDisplayTimes.refresh(events: reloadedEvents, fezzes: reloadedFezzes, on: app.db, using: estOnly) == moving)
			for event in try await Event.query(on: app.db).withDeleted().filter(\.$info == tag).all() {
				let expected = ScheduleDisplayTimes.displayTimes(of: event, using: estOnly)
				#expect(event.startDisplayTime == expected.start && event.endDisplayTime == expected.end)
			}
			let again = try await Event.query(on: app.db).withDeleted().filter(\.$info == tag).all()
			#expect(try await ScheduleDisplayTimes.refresh(events: again, fezzes: [], on: app.db, using: estOnly) == 0)
			try await remove(tag: tag, on: app)
		}
	}

	/// Saving through Fluent fills the display times from the server's table, for new rows and edits, including a fez made with the bare
	/// initializer that never set `startSecondPass`. (Fluent doesn't update soft-deleted rows, so these rows are live, far from now,
	/// and removed at the end.)
	@Test
	func savingSetsTheDisplayTimes() async throws {
		try await withApp { app in
			let set = Settings.shared.timeZoneChanges
			let tag = "displaytimes-save-\(UUID().uuidString.prefix(8))"
			let start = Date(timeIntervalSince1970: 1_800_000_000)
			let event = Event(startTime: start, endTime: start.addingTimeInterval(5400), title: "Save", description: tag, location: "Main",
					eventType: .general, uid: "\(tag)-0")
			try await event.create(on: app.db)
			#expect(event.startDisplayTime == set.portTimeToDisplayTime(start))
			#expect(event.endDisplayTime == set.portTimeToDisplayTime(start.addingTimeInterval(5400)))
			event.startTime = start.addingTimeInterval(3600)
			try await event.save(on: app.db)
			let reloaded = try #require(try await Event.query(on: app.db).withDeleted().filter(\.$uid == "\(tag)-0").first())
			#expect(reloaded.startDisplayTime == set.portTimeToDisplayTime(start.addingTimeInterval(3600)))

			let fez = FriendlyFez()
			fez.$owner.id = try await ownerID(app)
			fez.fezType = .activity
			fez.visibility = FezVisibility.defaultVisibility(for: .activity)
			fez.title = tag
			fez.info = tag
			fez.moderationStatus = .normal
			fez.startTime = start
			fez.endTime = start.addingTimeInterval(1800)
			fez.minCapacity = 0
			fez.maxCapacity = 0
			fez.postCount = 0
			fez.cancelled = false
			fez.participantArray = []
			try await fez.create(on: app.db)
			#expect(fez.startSecondPass == false)
			#expect(fez.startDisplayTime == set.portTimeToDisplayTime(start))
			#expect(fez.endDisplayTime == set.portTimeToDisplayTime(start).addingTimeInterval(1800))
			fez.startTime = nil
			fez.endTime = nil
			try await fez.save(on: app.db)
			#expect(fez.startDisplayTime == nil && fez.endDisplayTime == nil)
			try await remove(tag: tag, on: app)
		}
	}

	/// Lists are in the order things really happen, including in the hour the clocks skip (a 2:30 AM item is shown at 3:30, after the
	/// 3:00 one) and the hour they repeat (a second-pass 1:30 AM item comes after a first-pass 1:59 one). Stored order gets both wrong.
	@Test(arguments: [2022, 2027])
	func listsAreInTheOrderThingsHappen(_ year: Int) async throws {
		try await withApp { app in
			let fixture = SailingFixture.year(year)
			let set = try fixture.changeSet()
			let tag = "displaytimes-sort-\(year)-\(UUID().uuidString.prefix(8))"
			let (events, fezzes) = try await store(fixture, tag: tag, on: app)

			let sortedFezzes = try await FriendlyFez.query(on: app.db).withDeleted().filter(\.$title == tag).sortByRealStart().all()
			#expect(sortedFezzes.count == fezzes.count)
			let fezStarts = try sortedFezzes.map { try #require(ScheduleDisplayTimes.displayTimes(of: $0, using: set).start) }
			#expect(fezStarts == fezStarts.sorted(), "\(year): fezzes out of order")
			let latestFirst = try await FriendlyFez.query(on: app.db).withDeleted().filter(\.$title == tag).sortByRealStart(.descending).all()
			#expect(try latestFirst.map { try #require(ScheduleDisplayTimes.displayTimes(of: $0, using: set).start) } == fezStarts.reversed())

			// The stored fezzes include the cases stored order gets wrong, so this test would catch a sort on `startTime`.
			let byStoredTime = try await FriendlyFez.query(on: app.db).withDeleted().filter(\.$title == tag).sort(\.$startTime, .ascending).all()
			let storedOrderStarts = try byStoredTime.map { try #require(ScheduleDisplayTimes.displayTimes(of: $0, using: set).start) }
			#expect(storedOrderStarts != storedOrderStarts.sorted(), "\(year): the fixture has nothing out of order by stored time")
			// Specifically: the skipped-hour item after the one at the hour the clocks jump to, and the second pass after the first.
			let changeDay = try #require((0..<fixture.lengthInDays).first { set.occurrences(ofPortTime: fixture.portTime(day: $0, hour: 2, minute: 30)).isEmpty })
			let skipped = set.portTimeToDisplayTime(fixture.portTime(day: changeDay, hour: 2, minute: 30))
			let afterTheJump = set.portTimeToDisplayTime(fixture.portTime(day: changeDay, hour: 3))
			#expect(try #require(fezStarts.firstIndex(of: afterTheJump)) < (try #require(fezStarts.firstIndex(of: skipped))))
			let repeatDay = try #require((0..<fixture.lengthInDays).first { set.occurrences(ofPortTime: fixture.portTime(day: $0, hour: 1, minute: 30)).count > 1 })
			let passes = set.occurrences(ofPortTime: fixture.portTime(day: repeatDay, hour: 1, minute: 30))
			let firstPassLater = set.portTimeToDisplayTime(fixture.portTime(day: repeatDay, hour: 1, minute: 59))
			#expect(try #require(fezStarts.lastIndex(of: firstPassLater)) < (try #require(fezStarts.firstIndex(of: passes[1]))))

			let sortedEvents = try await Event.query(on: app.db).withDeleted().filter(\.$info == tag).sortByRealStart().all()
			#expect(sortedEvents.count == events.count)
			let eventStarts = sortedEvents.map { ScheduleDisplayTimes.displayTimes(of: $0, using: set).start }
			#expect(eventStarts == eventStarts.sorted(), "\(year): events out of order")
			try await remove(tag: tag, on: app)
		}
	}
}

}
