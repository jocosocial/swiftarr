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

	/// Sched always lists the clocks-back item at 1:55 or 1:59 AM, as the last item of Wednesday. It's shown then, before the change,
	/// with its reminder ten minutes earlier, and it's the last thing on Wednesday's list. (Sched's own feed says 06:55Z, an hour
	/// later, as it does for every time while the ship is on AST.)
	@Test(arguments: [("20270225T065500Z", "2027-02-25 01:55 GMT-4", "2027-02-25 01:45 GMT-4"),
			("20270225T065900Z", "2027-02-25 01:59 GMT-4", "2027-02-25 01:49 GMT-4")])
	func clocksBackItemIsBeforeTheChange(_ schedStart: String, _ shownAt: String, _ reminderAt: String) throws {
		let sailing = try fixture.sailing()
		let set = sailing.timeZoneChanges
		let item = try schedEvent(start: schedStart, end: schedStart)
		let shown = set.portTimeToDisplayTime(item.startTime)
		#expect(shipClock(shown, set) == shownAt)
		#expect(shown < instant("2027-02-25T06:00:00Z"))	// The change: 2:00 AM AST becomes 1:00 AM EST.
		for setting in [EventNotificationSetting.cruiseWeek, .current] {
			let ticks = reminderTicks(stored: item.startTime, sailing: sailing, setting: setting)
			#expect(ticks.map { shipClock($0, set) } == [reminderAt])
		}
		// With the default 3 AM boundary it's on Wednesday's list, and nothing in the 2027 sample schedule that night comes after it.
		let wednesday = sailing.displayDayWindow(dayIndex: 4)
		#expect(sailing.currentCruiseDayIndex(now: shown) == 4)
		#expect(wednesday.contains(shown))
		let laterThatNight = try fixture.schedule().filter {
			wednesday.contains(set.portTimeToDisplayTime($0.startTime)) && set.portTimeToDisplayTime($0.startTime) > shown
		}
		#expect(laterThatNight.isEmpty, "\(laterThatNight.map(\.title))")
		// With midnight days it's on Thursday's list.
		#expect(try self.sailing(dayBoundaryHour: 0).currentCruiseDayIndex(now: shown) == 5)
	}

	/// Sched lists a show at 1:30 AM Thursday. It's the first 1:30, in AST, before the clocks go back.
	@Test
	func showInTheRepeatedHourIsOnTheFirstPass() throws {
		let set = try fixture.changeSet()
		let event = try schedEvent(start: "20270225T063000Z", end: "20270225T073000Z")
		let data = set.portTimesToDisplayTimes(start: event.startTime, end: event.endTime)
		#expect(data.start == instant("2027-02-25T05:30:00Z"))
		#expect(shipClock(data.start, set) == "2027-02-25 01:30 GMT-4")
		// It's listed as an hour long, so it lasts an hour: it ends at 2:30 on the clocks it started on, which have gone back to
		// 1:30 by then.
		#expect(data.end.timeIntervalSince(data.start) == 3600)
		#expect(shipClock(data.end, set) == "2027-02-25 01:30 GMT-5")
		#expect(wallClock(data.end, in: set.tzAtTime(data.start)) == "2027-02-25 02:30")
	}

	/// A passenger who follows the 1:30 AM show gets one reminder, ten minutes before the show really starts, not one on each pass.
	@Test(arguments: [EventNotificationSetting.cruiseWeek, .current])
	func oneReminderForTheRepeatedHour(_ setting: EventNotificationSetting) throws {
		let sailing = try fixture.sailing()
		let event = try schedEvent(start: "20270225T063000Z", end: "20270225T073000Z")
		let ticks = reminderTicks(stored: event.startTime, sailing: sailing, setting: setting)
		#expect(ticks.map { shipClock($0, sailing.timeZoneChanges) } == ["2027-02-25 01:20 GMT-4"])
	}

	/// A one-hour show from 12:30 to 1:30 AM Thursday ends before the clocks go back, so it's shown as one hour long.
	@Test
	func showEndingInTheRepeatedHourLastsAnHour() throws {
		let set = try fixture.changeSet()
		let event = try schedEvent(start: "20270225T053000Z", end: "20270225T063000Z")
		let data = set.portTimesToDisplayTimes(start: event.startTime, end: event.endTime)
		#expect(shipClock(data.start, set) == "2027-02-25 00:30 GMT-4")
		#expect(shipClock(data.end, set) == "2027-02-25 01:30 GMT-4")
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
		let stored = try #require(try posted.scheduleTimes(using: set).startTime)
		#expect(shipClock(set.portTimeToDisplayTime(stored), set) == "2027-02-23 03:30 GMT-4")
		let ticks = reminderTicks(stored: stored, sailing: sailing, setting: setting)
		#expect(ticks.map { shipClock($0, set) } == ["2027-02-23 03:20 GMT-4"])
	}

	/// Sched puts the clock change item at 1:55 or 1:59 AM, just before the 2:00 AM change. On the night the clocks go forward it's shown
	/// at that time, before the jump, its reminder comes ten minutes earlier, and it's on the list of the night it belongs to.
	@Test(arguments: [("20270223T065500Z", "2027-02-23 01:55 GMT-5", "2027-02-23 01:45 GMT-5"),
			("20270223T065900Z", "2027-02-23 01:59 GMT-5", "2027-02-23 01:49 GMT-5")])
	func clockChangeItemIsJustBeforeTheChange(_ schedStart: String, _ shownAt: String, _ reminderAt: String) throws {
		let set = try fixture.changeSet()
		let item = try schedEvent(start: schedStart, end: schedStart)
		let shown = set.portTimeToDisplayTime(item.startTime)
		#expect(shipClock(shown, set) == shownAt)
		#expect(shown < instant("2027-02-23T07:00:00Z"))	// The change: 2:00 AM EST becomes 3:00 AM AST.
		for setting in [EventNotificationSetting.cruiseWeek, .current] {
			let ticks = reminderTicks(stored: item.startTime, sailing: try fixture.sailing(), setting: setting)
			#expect(ticks.map { shipClock($0, set) } == [reminderAt])
		}
		// Monday night's list with the default 3 AM boundary; Tuesday's with midnight days.
		for (dayBoundaryHour, dayIndex) in [(3, 2), (0, 3)] {
			let sailing = try sailing(dayBoundaryHour: dayBoundaryHour)
			#expect(sailing.currentCruiseDayIndex(now: shown) == dayIndex)
			#expect(sailing.displayDayWindow(dayIndex: dayIndex).contains(shown))
		}
	}

	// MARK: - LFGs and personal events on the night the clocks go back

	/// An LFG posted the way each client posts one: the web form's wall clock and duration, and Tricordarr's instants in the zone the
	/// ship is in at the time (start, and start + duration).
	private func postLFG(at wallClock: String, minutes: Int, now: Date, client: String, existing: (Date, Bool)? = nil)
			throws -> (times: FezScheduleTimes, shown: (start: Date, end: Date?)) {
		let set = try fixture.changeSet()
		var data: FezContentData
		if client == "web" {
			let start = try #require(ShipTimeCoding.portTime(fromWallClock: wallClock, portTimeZone: fixture.portZone))
			data = FezContentData(fezType: .activity, title: "Cards", info: "Hearts", startTime: start,
					endTime: start.addingTimeInterval(Double(minutes) * 60), minCapacity: 2, maxCapacity: 4, initialUsers: [])
			data.$startTime = .wallClock
			data.$endTime = .wallClock
		}
		else {
			let start = try #require(ShipTimeCoding.portTime(fromWallClock: wallClock, portTimeZone: set.tzAtTime(now)))
			data = FezContentData(fezType: .activity, title: "Cards", info: "Hearts", startTime: start,
					endTime: start.addingTimeInterval(Double(minutes) * 60), minCapacity: 2, maxCapacity: 4, initialUsers: [])
		}
		let times = try data.scheduleTimes(using: set, now: now, existing: existing)
		let shown = set.displayTimes(start: try #require(times.startTime), end: times.endTime, startSecondPass: times.startSecondPass)
		return (times, shown)
	}

	/// At 1:15 AM Thursday after the clocks have gone back, someone posts an LFG for 1:30, in 15 minutes. It's on the second pass, when
	/// they meant, not an hour ago, and its reminder comes at 1:20.
	@Test(arguments: ["web", "app"])
	func lfgPostedDuringTheSecondPassIsInFifteenMinutes(_ client: String) throws {
		let sailing = try fixture.sailing()
		let set = sailing.timeZoneChanges
		let now = instant("2027-02-25T06:15:00Z")
		#expect(shipClock(now, set) == "2027-02-25 01:15 GMT-5")
		let lfg = try postLFG(at: "2027-02-25T01:30", minutes: 60, now: now, client: client)
		#expect(lfg.times.startSecondPass)
		#expect(shipClock(lfg.shown.start, set) == "2027-02-25 01:30 GMT-5")
		#expect(lfg.shown.start.timeIntervalSince(now) == 15 * 60)
		#expect(try #require(lfg.shown.end).timeIntervalSince(lfg.shown.start) == 3600)
		let ticks = reminderTicks(stored: try #require(lfg.times.startTime), secondPass: true, sailing: sailing, setting: .current)
		#expect(ticks.map { shipClock($0, set) } == ["2027-02-25 01:20 GMT-5"])
	}

	/// At 1:15 AM on the first pass, still AST, an LFG for 1:30 is in 15 minutes too: the first pass.
	@Test(arguments: ["web", "app"])
	func lfgPostedDuringTheFirstPassIsInFifteenMinutes(_ client: String) throws {
		let set = try fixture.changeSet()
		let now = instant("2027-02-25T05:15:00Z")
		#expect(shipClock(now, set) == "2027-02-25 01:15 GMT-4")
		let lfg = try postLFG(at: "2027-02-25T01:30", minutes: 60, now: now, client: client)
		#expect(!lfg.times.startSecondPass)
		#expect(lfg.shown.start.timeIntervalSince(now) == 15 * 60)
	}

	/// Posted on Wednesday afternoon for "1:30 AM Thursday", it's the first 1:30, the end of Wednesday night, like Sched's items.
	@Test(arguments: ["web", "app"])
	func lfgPostedTheDayBeforeIsOnTheFirstPass(_ client: String) throws {
		let set = try fixture.changeSet()
		let lfg = try postLFG(at: "2027-02-25T01:30", minutes: 60, now: instant("2027-02-24T20:00:00Z"), client: client)
		#expect(!lfg.times.startSecondPass)
		#expect(shipClock(lfg.shown.start, set) == "2027-02-25 01:30 GMT-4")
	}

	/// The owner edits the description of the second-pass LFG at 1:45, after both 1:30s have begun. Saving it back doesn't move it.
	@Test(arguments: ["web", "app"])
	func editingASecondPassLFGLeavesItThere(_ client: String) throws {
		let set = try fixture.changeSet()
		let stored = fixture.portTime(day: 5, hour: 1, minute: 30)
		let edited = try postLFG(at: "2027-02-25T01:30", minutes: 60, now: instant("2027-02-25T06:45:00Z"), client: client,
				existing: (stored, true))
		#expect(edited.times.startSecondPass)
		#expect(shipClock(edited.shown.start, set) == "2027-02-25 01:30 GMT-5")
	}

	/// A one-hour LFG from 1:30 AM on the first pass lasts an hour: it ends at 1:30 again, on the second pass.
	@Test(arguments: ["web", "app"])
	func lfgAcrossTheRepeatedHourLastsAsLongAsPosted(_ client: String) throws {
		let set = try fixture.changeSet()
		let lfg = try postLFG(at: "2027-02-25T01:30", minutes: 60, now: instant("2027-02-24T20:00:00Z"), client: client)
		#expect(shipClock(lfg.shown.start, set) == "2027-02-25 01:30 GMT-4")
		#expect(shipClock(try #require(lfg.shown.end), set) == "2027-02-25 01:30 GMT-5")
	}

	/// A two-hour LFG from 1:30 AM Tuesday, the night the clocks go forward, lasts two hours: it ends at 4:30 AST.
	@Test(arguments: ["web", "app"])
	func lfgAcrossTheSkippedHourLastsAsLongAsPosted(_ client: String) throws {
		let set = try fixture.changeSet()
		let lfg = try postLFG(at: "2027-02-23T01:30", minutes: 120, now: instant("2027-02-22T20:00:00Z"), client: client)
		#expect(shipClock(lfg.shown.start, set) == "2027-02-23 01:30 GMT-5")
		#expect(shipClock(try #require(lfg.shown.end), set) == "2027-02-23 04:30 GMT-4")
	}

	/// At 1:15 AM EST, after the clocks go back: Sched's 1:00 to 1:30 AM show was the first pass and has ended; an LFG for 1:00 to 1:30
	/// on the second pass is on now. What the "happening now" queries compare: the stored display times against the real time.
	@Test
	func happeningNowDuringTheSecondPass() throws {
		let set = try fixture.changeSet()
		let now = instant("2027-02-25T06:15:00Z")
		let show = try schedEvent(start: "20270225T060000Z", end: "20270225T063000Z")
		let showTimes = ScheduleDisplayTimes.displayTimes(of: show, using: set)
		#expect(!(showTimes.start <= now && now < showTimes.end))
		let lfg = FriendlyFez(owner: UUID(), fezType: .activity, location: "Atrium", startTime: fixture.portTime(day: 5, hour: 1),
				endTime: fixture.portTime(day: 5, hour: 1, minute: 30))
		lfg.startSecondPass = true
		let lfgTimes = ScheduleDisplayTimes.displayTimes(of: lfg, using: set)
		#expect(try #require(lfgTimes.start) <= now && now < (try #require(lfgTimes.end)))
		// The real time "now" is: not converted through port time, which can't tell the passes apart.
		#expect(try fixture.sailing().scheduleReferenceDisplayTime(.current, now: now) == now)
	}

	// MARK: - Sched's venue hours

	/// Every Sched event in every year lasts as long as Sched lists, whether or not the clocks change during it. Sched is the source
	/// of truth for an event's length. So read on the clocks the event starts on, which is how it's shown, its end is the end time
	/// Sched lists: 2022's Nighttime Quiet Zone still reads "until 3:00 AM" on both change nights.
	@Test(arguments: SailingFixture.all)
	func schedEventsKeepTheirListedLength(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		var spanningAChange = 0
		for event in try fixture.schedule() {
			let shown = ScheduleDisplayTimes.displayTimes(of: event, using: set)
			guard event.endTime >= event.startTime else { continue }
			#expect(shown.end.timeIntervalSince(shown.start) == event.endTime.timeIntervalSince(event.startTime), "\(fixture.year): \(event.title)")
			// A start in an hour the clocks skip moves forward, and its end with it. If the port timezone's own offset changes during
			// the event, the listed end isn't the start plus the length on any one clock.
			let startZone = set.tzAtTime(shown.start)
			if !set.occurrences(ofPortTime: event.startTime).isEmpty,
					fixture.portZone.secondsFromGMT(for: event.startTime) == fixture.portZone.secondsFromGMT(for: event.endTime) {
				#expect(wallClock(shown.end, in: startZone) == wallClock(event.endTime, in: fixture.portZone), "\(fixture.year): \(event.title)")
			}
			if startZone.secondsFromGMT(for: shown.start) != set.tzAtTime(shown.end).secondsFromGMT(for: shown.end) {
				spanningAChange += 1
			}
		}
		if fixture.year == 2022 {
			#expect(spanningAChange >= 4)	// The Quiet Zone and Crafting Area on both change nights.
		}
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
	@Test(arguments: [3, 0])
	func eventsAreOnTodaysListWhenTheyStart(_ dayBoundaryHour: Int) throws {
		for fixture in SailingFixture.all {
			var sailing = try fixture.sailing()
			sailing.dayBoundaryHour = dayBoundaryHour
			for event in try fixture.schedule() {
				let startsAt = sailing.timeZoneChanges.portTimeToDisplayTime(event.startTime)
				let today = sailing.currentCruiseDayIndex(now: startsAt)
				// The day filters compare real times, so this holds even for an event scheduled in an hour the ship's clocks skip
				// (2022 and 2023 put "Set clocks forward one hour" at 2:00 AM): it's shown at the time it happens, after the jump, and is
				// on that day's list. With the default boundary that's the day after the one its stored wall clock reads.
				let displayDay = sailing.cruiseDayIndex(ofDisplayTime: startsAt)
				if sailing.timeZoneChanges.displayTimeToPortTime(startsAt) != event.startTime {
					let scheduledDay = sailing.cruiseDayIndex(ofPortTime: event.startTime)
					#expect(displayDay - scheduledDay == (dayBoundaryHour == 3 ? 1 : 0), "\(fixture.year), boundary \(dayBoundaryHour): \(event.title)")
				}
				if displayDay >= 7 {
					// Debarkation morning shows embarkation day's schedule (the week wraps); see `currentCruiseDayIndex`.
					#expect(today == displayDay % 7, "\(fixture.year): \(event.title)")
					continue
				}
				#expect(sailing.displayDayWindow(dayIndex: today).contains(startsAt),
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
		#expect(sailing.displayDayWindow(dayIndex: today).contains(sailing.timeZoneChanges.portTimeToDisplayTime(show.startTime)))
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

	// MARK: - Which day's theme it is

	/// The daily theme belongs to the ship's calendar date: it changes at midnight on the ship's clocks, whatever zone they're in
	/// and whatever the schedule's day boundary, and counts down before embarkation.
	@Test(arguments: [3, 0])
	func themeDayFollowsTheShipsCalendarDate(_ dayBoundaryHour: Int) throws {
		let sailing = try sailing(dayBoundaryHour: dayBoundaryHour)
		let set = sailing.timeZoneChanges
		func themeDay(_ time: String, shipClock expected: String) -> Int {
			#expect(shipClock(instant(time), set) == expected)
			return sailing.calendarDayIndex(at: instant(time))
		}
		// Wednesday on AST: midnight on the ship is 11 PM in port, still Tuesday there.
		#expect(themeDay("2027-02-24T03:59:59Z", shipClock: "2027-02-23 23:59 GMT-4") == 3)
		#expect(themeDay("2027-02-24T04:30:00Z", shipClock: "2027-02-24 00:30 GMT-4") == 4)
		// The night the clocks go back: Thursday from midnight AST, on both passes of 1:30 AM, and until midnight EST.
		#expect(themeDay("2027-02-25T03:59:59Z", shipClock: "2027-02-24 23:59 GMT-4") == 4)
		#expect(themeDay("2027-02-25T04:00:00Z", shipClock: "2027-02-25 00:00 GMT-4") == 5)
		#expect(themeDay("2027-02-25T05:30:00Z", shipClock: "2027-02-25 01:30 GMT-4") == 5)
		#expect(themeDay("2027-02-25T06:30:00Z", shipClock: "2027-02-25 01:30 GMT-5") == 5)
		#expect(themeDay("2027-02-26T04:30:00Z", shipClock: "2027-02-25 23:30 GMT-5") == 5)
		#expect(themeDay("2027-02-26T05:00:00Z", shipClock: "2027-02-26 00:00 GMT-5") == 6)
		// Embarkation day, and before it.
		#expect(themeDay("2027-02-20T05:00:00Z", shipClock: "2027-02-20 00:00 GMT-5") == 0)
		#expect(themeDay("2027-02-20T04:59:59Z", shipClock: "2027-02-19 23:59 GMT-5") == -1)
		#expect(themeDay("2027-02-10T17:00:00Z", shipClock: "2027-02-10 12:00 GMT-5") == -10)
		// After the sailing it keeps counting; no mapping onto the sailing week.
		#expect(themeDay("2027-03-01T17:00:00Z", shipClock: "2027-03-01 12:00 GMT-5") == 9)
	}
}
