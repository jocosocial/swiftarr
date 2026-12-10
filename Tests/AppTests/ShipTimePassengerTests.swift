import Foundation
import Testing
@testable import swiftarr

/// What a passenger sees on the 2027 sailing (port America/New_York; clocks go forward to AST at 2:00 AM Tuesday Feb 23 and back to EST
/// at 2:00 AM AST Thursday Feb 25). Each test is a situation on the ship, checked against what the API or web would show: ship wall
/// clocks with their offset, when reminders arrive, and which day's list an item is on.
struct ShipTimePassengerTests {
	let fixture = SailingFixture.year(2027)

	/// What a passenger reads for a display time: the ship's wall clock then, and its offset.
	private func shipClock(_ date: Date, _ set: TimeZoneChangeSet) -> String {
		let zone = set.tzAtTime(date)
		return "\(wallClock(date, in: zone)) \(zone.gmtOffsetLabel(for: date))"
	}

	/// One event as Sched exports it: UTC instants computed in the Sched site's zone, which is the port zone.
	private func schedEvent(start: String, end: String) throws -> Event {
		let ics = """
			BEGIN:VCALENDAR
			BEGIN:VEVENT
			DTSTART:\(start)
			DTEND:\(end)
			SUMMARY:Late Night Show
			UID:passenger-test
			LOCATION:Main Stage
			CATEGORIES:Official
			DESCRIPTION:
			END:VEVENT
			END:VCALENDAR
			"""
		return try #require(try EventParser().parse(ics).first)
	}

	private func sailing(dayBoundaryHour: Int) throws -> SailingCalendar {
		var sailing = try fixture.sailing()
		sailing.dayBoundaryHour = dayBoundaryHour
		return sailing
	}

	// MARK: - The night the clocks go back (Thursday 1:00 to 1:59 AM happens twice)

	/// Sched lists a show at 1:30 AM Thursday. Its feed says 06:30Z, which is the second 1:30 on the ship's clocks; the API must agree, or
	/// the app and a calendar subscription disagree by an hour.
	@Test
	func showInTheRepeatedHourIsWhenSchedSaysItIs() throws {
		let set = try fixture.changeSet()
		let event = try schedEvent(start: "20270225T063000Z", end: "20270225T073000Z")
		let data = set.portTimesToDisplayTimes(start: event.startTime, end: event.endTime)
		#expect(data.start == instant("2027-02-25T06:30:00Z"))
		#expect(shipClock(data.start, set) == "2027-02-25 01:30 GMT-5")
		#expect(shipClock(data.end, set) == "2027-02-25 02:30 GMT-5")
		#expect(data.end.timeIntervalSince(data.start) == 3600)
	}

	/// A passenger who follows the 1:30 AM show gets one reminder, ten minutes before the show really starts, not one on each pass.
	@Test(arguments: [EventNotificationSetting.cruiseWeek, .current])
	func oneReminderForTheRepeatedHour(_ setting: EventNotificationSetting) throws {
		let sailing = try fixture.sailing()
		let event = try schedEvent(start: "20270225T063000Z", end: "20270225T073000Z")
		let ticks = reminderTicks(stored: event.startTime, sailing: sailing, setting: setting)
		#expect(ticks.map { shipClock($0, sailing.timeZoneChanges) } == ["2027-02-25 01:20 GMT-5"])
	}

	/// A one-hour show from 1:00 to 2:00 AM Thursday is shown as one hour long.
	@Test
	func oneHourShowAcrossTheRepeatedHourLastsAnHour() throws {
		let set = try fixture.changeSet()
		let event = try schedEvent(start: "20270225T060000Z", end: "20270225T070000Z")
		let data = set.portTimesToDisplayTimes(start: event.startTime, end: event.endTime)
		#expect(shipClock(data.start, set) == "2027-02-25 01:00 GMT-5")
		#expect(data.end.timeIntervalSince(data.start) == 3600)
	}

	// MARK: - The night the clocks go forward (Tuesday 2:00 to 2:59 AM doesn't happen)

	/// Someone makes an LFG for 2:30 AM Tuesday, a time the ship's clocks skip. It's shown at 3:30 AM AST, which is when Sched would put
	/// it, and its members get a reminder at 3:20.
	@Test(arguments: [EventNotificationSetting.cruiseWeek, .current])
	func lfgInTheSkippedHourStillGetsItsReminder(_ setting: EventNotificationSetting) throws {
		let sailing = try fixture.sailing()
		let set = sailing.timeZoneChanges
		let posted = try ValidatingJSONDecoder().decode(FezContentData.self, from: Data(#"""
			{"fezType":"activity","title":"Stargazing","info":"Back deck","startTime":"2027-02-23T02:30","endTime":"2027-02-23T03:30",
			"minCapacity":2,"maxCapacity":10,"initialUsers":[]}
			"""#.utf8))
		let stored = try #require(try posted.portTimes(using: set).startTime)
		#expect(shipClock(set.portTimeToDisplayTime(stored), set) == "2027-02-23 03:30 GMT-4")
		let ticks = reminderTicks(stored: stored, sailing: sailing, setting: setting)
		#expect(ticks.map { shipClock($0, set) } == ["2027-02-23 03:20 GMT-4"])
	}

	// MARK: - Reminders on ordinary times, every day

	/// Every event in each real schedule gets exactly one reminder, ten real minutes before it starts, on every sailing's table.
	@Test(arguments: SailingFixture.all)
	func everyScheduledEventGetsOneReminder(_ fixture: SailingFixture) throws {
		let sailing = try fixture.sailing()
		// Spot-check rather than simulate every minute of every event: the first event of each hour.
		var seenHours = Set<String>()
		for event in try fixture.schedule() {
			let display = sailing.timeZoneChanges.portTimeToDisplayTime(event.startTime)
			guard seenHours.insert(wallClock(display, in: .gmt).prefix(13).description).inserted else { continue }
			#expect(reminderTicks(stored: event.startTime, sailing: sailing, setting: .current) == [display.addingTimeInterval(-600)],
					"\(fixture.year): \(event.title) at \(display)")
		}
	}

	// MARK: - Which day is "today"

	/// Whatever the server's day boundary, an event is on today's list at the moment it starts. So someone opening the schedule at
	/// 12:45 AM sees the show that started at 12:30 AM.
	@Test(arguments: [0, 3, 5])
	func eventsAreOnTodaysListWhenTheyStart(_ dayBoundaryHour: Int) throws {
		for fixture in SailingFixture.all {
			var sailing = try fixture.sailing()
			sailing.dayBoundaryHour = dayBoundaryHour
			for event in try fixture.schedule() {
				let startsAt = sailing.timeZoneChanges.portTimeToDisplayTime(event.startTime)
				let today = sailing.currentCruiseDayIndex(now: startsAt)
				if sailing.timeZoneChanges.displayTimeToPortTime(startsAt) != event.startTime {
					// Scheduled in an hour the ship's clocks skip (Sched's own "Set clocks forward one hour" at 2:00 AM in 2022 and 2023).
					// It's shown at the time it happens, after the jump, but stays on the list of the night it was scheduled for, as
					// in Sched, so passengers see it before bed. That's the day before only when the boundary falls right after the gap.
					let scheduledDay = sailing.cruiseDayIndex(ofPortTime: event.startTime)
					#expect(sailing.dayWindow(dayIndex: scheduledDay).contains(event.startTime))
					#expect(today - scheduledDay == (dayBoundaryHour == 3 ? 1 : 0), "\(fixture.year), boundary \(dayBoundaryHour): \(event.title)")
					continue
				}
				let scheduledDay = sailing.cruiseDayIndex(ofPortTime: event.startTime)
				if scheduledDay >= 7 {
					// Debarkation morning shows embarkation day's schedule (the week wraps); see `currentCruiseDayIndex`.
					#expect(today == scheduledDay % 7, "\(fixture.year): \(event.title)")
					continue
				}
				#expect(sailing.dayWindow(dayIndex: today).contains(event.startTime),
						"\(fixture.year), boundary \(dayBoundaryHour): \(event.title) isn't on day \(today)'s list as it starts")
			}
		}
	}

	/// At 1:15 AM Thursday on the ship (the first pass, still AST), a show that started at 12:30 AM is on the default schedule.
	/// With the default 3 AM boundary that's still Wednesday's list; with midnight days it's Thursday's.
	@Test(arguments: [(3, 4), (0, 5)])
	func afterMidnightTheCurrentShowIsListed(_ dayBoundaryHour: Int, _ expectedDayIndex: Int) throws {
		let sailing = try sailing(dayBoundaryHour: dayBoundaryHour)
		let now = instant("2027-02-25T05:15:00Z")
		#expect(shipClock(now, sailing.timeZoneChanges) == "2027-02-25 01:15 GMT-4")
		let show = try schedEvent(start: "20270225T053000Z", end: "20270225T063000Z")	// 12:30 AM in Sched's (EST) terms
		let today = sailing.currentCruiseDayIndex(now: now)
		#expect(today == expectedDayIndex)
		#expect(sailing.dayWindow(dayIndex: today).contains(show.startTime))
		// The event's own page highlights the same day.
		#expect(sailing.cruiseDayIndex(ofDisplayTime: sailing.timeZoneChanges.portTimeToDisplayTime(show.startTime)) == expectedDayIndex)
	}

	/// On debarkation morning the default schedule is embarkation day's, as it has always been for week-long sailings.
	@Test
	func debarkationMorningShowsEmbarkationDay() throws {
		let sailing = try fixture.sailing()
		let saturdayMorning = instant("2027-02-27T13:00:00Z")
		#expect(shipClock(saturdayMorning, sailing.timeZoneChanges) == "2027-02-27 08:00 GMT-5")
		#expect(sailing.currentCruiseDayIndex(now: saturdayMorning) == 0)
	}

	/// A developer testing at 1:15 AM on a Thursday in December gets the same "today" as a passenger at 1:15 AM Thursday on the ship.
	@Test(arguments: [(3, 4), (0, 5)])
	func virtualWeekTodayMatchesTheShip(_ dayBoundaryHour: Int, _ expectedDayIndex: Int) throws {
		let sailing = try sailing(dayBoundaryHour: dayBoundaryHour)
		let decemberThursday = instant("2026-12-10T06:15:00Z")	// 1:15 AM EST
		#expect(!sailing.isDuringSailing(decemberThursday))
		#expect(sailing.currentCruiseDayIndex(now: decemberThursday) == expectedDayIndex)
	}
}
