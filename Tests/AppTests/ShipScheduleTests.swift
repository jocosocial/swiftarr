import Foundation
import Testing
@testable import swiftarr

/// Each sailing's schedule against its timezone table: every event is shown at the wall clock it was scheduled for, falls on one
/// cruise day, and gets its "starting soon" reminder before it really starts.
struct ShipScheduleTests {

	// MARK: - Schedules

	@Test(arguments: SailingFixture.all)
	func eventsShowTheirScheduledWallClock(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		var moved: [String] = []
		for event in try fixture.schedule() {
			let display = set.portTimeToDisplayTime(event.startTime)
			let shown = wallClock(display, in: set.tzAtTime(display))
			if shown != wallClock(event.startTime, in: fixture.portZone) {
				// Only an event in an hour the ship skips may move, and then by exactly that hour.
				#expect(set.displayTimeToPortTime(display).timeIntervalSince(event.startTime) == 3600, "\(event.title)")
				moved.append(event.title)
			}
			#expect(set.portTimesToDisplayTimes(start: event.startTime, end: event.endTime).end >= display)
		}
		// Only Sched's own reminder moves: it's at 2:00 AM, the first minute that doesn't exist on ship clocks that night.
		#expect(moved.allSatisfy { $0.localizedCaseInsensitiveContains("clocks forward") }, "\(moved)")
		#expect(moved.count == ([2022, 2023].contains(fixture.year) ? 1 : 0), "\(moved)")
	}

	@Test(arguments: SailingFixture.all)
	func eventsFallOnOneCruiseDay(_ fixture: SailingFixture) throws {
		let sailing = try fixture.sailing()
		for event in try fixture.schedule() {
			let day = sailing.cruiseDayIndex(ofPortTime: event.startTime)
			#expect((0..<fixture.lengthInDays).contains(day), "\(event.title) on day \(day)")
			#expect(sailing.dayWindow(dayIndex: day).contains(event.startTime))
			#expect(!sailing.dayWindow(dayIndex: day + 1).contains(event.startTime))
			// The day filters use real times: the event is on the day its displayed start falls on, and no other.
			let display = sailing.timeZoneChanges.portTimeToDisplayTime(event.startTime)
			let days = (-1...fixture.lengthInDays).filter { sailing.displayDayWindow(dayIndex: $0).contains(display) }
			#expect(days == [sailing.cruiseDayIndex(ofDisplayTime: display)], "\(event.title)")
		}
	}

	/// The 2027 sample schedule: Red Team dinner at 5:00 PM and Gold Team at 7:30 PM, every day, in ship time.
	@Test
	func dinners2027() throws {
		let fixture = SailingFixture.year(2027)
		let sailing = try fixture.sailing()
		let set = sailing.timeZoneChanges
		let events = try fixture.schedule()
		#expect(events.count == 16)
		let astDays = [3, 4]
		for day in 0..<8 {
			let date = fixture.portCalendar.date(byAdding: .day, value: day, to: sailing.cruiseStartDate())!
			let ymd = wallClock(date, in: fixture.portZone).prefix(10)
			let red = try #require(events.first { $0.title == "Red Team Dinner" && sailing.cruiseDayIndex(ofPortTime: $0.startTime) == day })
			let gold = try #require(events.first { $0.title == "Gold Team Dinner" && sailing.cruiseDayIndex(ofPortTime: $0.startTime) == day })
			let redDisplay = set.portTimeToDisplayTime(red.startTime)
			let goldDisplay = set.portTimeToDisplayTime(gold.startTime)
			let zone = astDays.contains(day) ? "America/Puerto_Rico" : "America/New_York"
			#expect(set.tzAtTime(redDisplay).identifier == zone)
			#expect(set.tzAtTime(goldDisplay).identifier == zone)
			#expect(wallClock(redDisplay, in: set.tzAtTime(redDisplay)) == "\(ymd) 17:00")
			#expect(wallClock(goldDisplay, in: set.tzAtTime(goldDisplay)) == "\(ymd) 19:30")
			// UTC is an hour earlier on the AST days.
			#expect(redDisplay.timeIntervalSince(red.startTime) == (astDays.contains(day) ? -3600 : 0))

			// One reminder goes out ten real minutes before each dinner, AST days included.
			for (stored, display) in [(red.startTime, redDisplay), (gold.startTime, goldDisplay)] {
				for setting in [EventNotificationSetting.cruiseWeek, .current] {
					#expect(reminderTicks(stored: stored, sailing: sailing, setting: setting) == [display.addingTimeInterval(-600)],
							"day \(day), \(setting)")
				}
			}
		}
	}

	// MARK: - "Now", in real and virtual weeks

	@Test
	func referenceTimeOnAnASTDay() throws {
		let fixture = SailingFixture.year(2022)
		let sailing = try fixture.sailing()
		// 2:00 PM Tuesday Mar 8, an AST day: stored at 19:00Z, starts at 18:00Z.
		let stored = fixture.portTime(day: 3, hour: 14)
		#expect(stored == instant("2022-03-08T19:00:00Z"))
		let now = instant("2022-03-08T17:50:00Z")
		#expect(sailing.isDuringSailing(now))
		#expect(sailing.scheduleReferencePortTime(.current, now: now) == instant("2022-03-08T18:50:00Z"))
		#expect(sailing.scheduleReferencePortTime(.cruiseWeek, now: now) == instant("2022-03-08T18:50:00Z"))
		#expect(sailing.scheduleReferenceDisplayTime(.cruiseWeek, now: now) == now)
		#expect(reminderTicks(stored: stored, sailing: sailing, setting: .cruiseWeek) == [now])
	}

	@Test
	func referenceTimeInTheVirtualWeek() throws {
		let fixture = SailingFixture.year(2022)
		let sailing = try fixture.sailing()
		// Tuesday Dec 8 2026, 1:50 PM Eastern, maps to Tuesday Mar 8 2022 1:50 PM ship time. It's already a port time.
		let now = instant("2026-12-08T18:50:00Z")
		#expect(!sailing.isDuringSailing(now))
		let reference = sailing.scheduleReferencePortTime(.cruiseWeek, now: now)
		#expect(reference == fixture.portTime(day: 3, hour: 13, minute: 50))
		#expect(sailing.scheduleReferenceDisplayTime(.cruiseWeek, now: now) == instant("2022-03-08T17:50:00Z"))
		// The 2:00 PM item's reminder goes out at 1:50 PM Eastern today, the matching moment of the virtual week.
		#expect(reminderTicks(stored: fixture.portTime(day: 3, hour: 14), sailing: sailing, setting: .cruiseWeek,
				around: now) == [now])
		// With the real-time setting, now is now.
		#expect(sailing.scheduleReferencePortTime(.current, now: now) == now)
	}

	@Test
	func dateInCruiseWeekKeysOffTheGivenDate() throws {
		let sailing = try SailingFixture.year(2027).sailing()
		let during = instant("2027-02-24T18:00:00Z")
		#expect(sailing.dateInCruiseWeek(from: during) == during)
	}

	// MARK: - Cruise days

	@Test(arguments: SailingFixture.all)
	func dayWindowsRunFrom3AMTo3AM(_ fixture: SailingFixture) throws {
		let sailing = try fixture.sailing()
		for day in 0..<fixture.lengthInDays {
			let window = sailing.dayWindow(dayIndex: day)
			#expect(wallClock(window.lowerBound, in: fixture.portZone).hasSuffix("03:00"))
			#expect(window.upperBound == sailing.dayWindow(dayIndex: day + 1).lowerBound)
			#expect(sailing.cruiseDayIndex(ofPortTime: window.lowerBound) == day)
			#expect(sailing.cruiseDayIndex(ofPortTime: window.upperBound.addingTimeInterval(-1)) == day)
		}
	}

	/// The day windows the day filters use, in real time: each starts when the ship's clocks reach 3 AM and ends where the next
	/// begins, and they're the same instants the Day Planner draws from.
	@Test(arguments: SailingFixture.all)
	func displayDayWindowsRunFrom3AMTo3AMOnShipClocks(_ fixture: SailingFixture) throws {
		let sailing = try fixture.sailing()
		let set = sailing.timeZoneChanges
		for day in -1...fixture.lengthInDays {
			let window = sailing.displayDayWindow(dayIndex: day)
			let portWindow = sailing.dayWindow(dayIndex: day)
			#expect(window.lowerBound == set.portTimeToDisplayTime(portWindow.lowerBound))
			#expect(window.upperBound == set.portTimeToDisplayTime(portWindow.upperBound))
			#expect(wallClock(window.lowerBound, in: set.tzAtTime(window.lowerBound)).hasSuffix("03:00"))
			#expect(window.upperBound == sailing.displayDayWindow(dayIndex: day + 1).lowerBound)
			#expect(sailing.cruiseDayIndex(ofDisplayTime: window.lowerBound) == day)
			// The last second of the day, unless its ship wall clock doesn't exist in the port zone (2:59 AM on the morning the port
			// starts DST while the ship doesn't change, as in 2023 and 2025). No stored time can display then, and
			// `displayTimeToPortTime` can't represent it.
			let last = window.upperBound.addingTimeInterval(-1)
			if set.portTimeToDisplayTime(set.displayTimeToPortTime(last)) == last {
				#expect(sailing.cruiseDayIndex(ofDisplayTime: last) == day)
			}
			else {
				#expect([2023, 2025].contains(fixture.year) && day == 6, "\(fixture.year) day \(day)")
			}
		}
	}

	/// Every wall clock through the sailing, five minutes apart and on each pass of a repeated hour, is in exactly one display day
	/// window: the day `cruiseDayIndex(ofDisplayTime:)` gives for the time it's shown at. A time in an hour the clocks skip is shown
	/// an hour later, so with the default boundary it's on the next day, not the day its stored wall clock reads.
	/// The events `date` filter returns the cruise day a time belongs to, so the window it uses contains that time. A time between
	/// midnight and the day boundary is on the day before.
	@Test(arguments: [
		("2027-02-21T05:30:00Z", 0),	// 12:30 AM Sunday, EST: still Saturday's day.
		("2027-02-21T08:00:00Z", 1),	// 3:00 AM Sunday: Sunday's.
		("2027-02-21T17:00:00Z", 1),
		("2027-02-24T04:30:00Z", 3),	// 12:30 AM Wednesday, AST: still Tuesday's, the 23-hour day.
		("2027-02-25T06:30:00Z", 4),	// 1:30 AM Thursday on the second pass: still Wednesday's.
	])
	func dayWindowContainingATime(_ time: String, _ day: Int) throws {
		let sailing = try SailingFixture.year(2027).sailing()
		let window = sailing.displayDayWindow(containing: instant(time))
		#expect(window == sailing.displayDayWindow(dayIndex: day))
		#expect(window.contains(instant(time)))
	}

	@Test(arguments: [3, 0, 2, 5], [2022, 2027])
	func everyWallClockIsOnTheDayItDisplaysOn(_ dayBoundaryHour: Int, _ year: Int) throws {
		let fixture = SailingFixture.year(year)
		var sailing = try fixture.sailing()
		sailing.dayBoundaryHour = dayBoundaryHour
		let set = sailing.timeZoneChanges
		let days = -2...(fixture.lengthInDays + 1)
		let windows = days.map { ($0, sailing.displayDayWindow(dayIndex: $0)) }
		var skipped = 0, repeated = 0, movedDay = 0
		for day in 0..<fixture.lengthInDays {
			for minuteOfDay in stride(from: 0, to: 24 * 60, by: 5) {
				let stored = fixture.portTime(day: day, hour: minuteOfDay / 60, minute: minuteOfDay % 60)
				let occurrences = set.occurrences(ofPortTime: stored)
				skipped += occurrences.isEmpty ? 1 : 0
				repeated += occurrences.count > 1 ? 1 : 0
				for secondPass in occurrences.count > 1 ? [false, true] : [false] {
					let display = set.portTimeToDisplayTime(stored, secondPass: secondPass)
					let containing = windows.filter { $0.1.contains(display) }.map(\.0)
					let displayDay = sailing.cruiseDayIndex(ofDisplayTime: display)
					#expect(containing == [displayDay], "\(wallClock(stored, in: fixture.portZone))\(secondPass ? " (second pass)" : "")")
					let storedDay = sailing.cruiseDayIndex(ofPortTime: stored)
					if occurrences.isEmpty {
						// Shown an hour later; that's the next day only if the boundary falls right after the gap.
						#expect(displayDay - storedDay == (dayBoundaryHour == 3 ? 1 : 0))
						movedDay += displayDay - storedDay
					}
					else {
						#expect(displayDay == storedDay)
					}
				}
			}
		}
		// One skipped and one repeated hour in each of these sailings.
		#expect(skipped == 12 && repeated == 12)
		#expect(movedDay == (dayBoundaryHour == 3 ? 12 : 0))
	}

	/// The items from the bug report: stored in the hour the clocks skip, shown at 3 AM or later the next cruise day, and on that
	/// day's filter only.
	@Test(arguments: [(2022, "2022-03-08T07:00:00Z", "2022-03-08 03:00"), (2027, "2027-02-23T07:30:00Z", "2027-02-23 03:30")])
	func skippedHourItemsAreOnTheNextDay(_ year: Int, _ storedInstant: String, _ shownAt: String) throws {
		let sailing = try SailingFixture.year(year).sailing()
		let set = sailing.timeZoneChanges
		let stored = instant(storedInstant)
		let display = set.portTimeToDisplayTime(stored)
		#expect(wallClock(display, in: set.tzAtTime(display)) == shownAt)
		#expect(sailing.cruiseDayIndex(ofPortTime: stored) == 2)
		#expect(sailing.cruiseDayIndex(ofDisplayTime: display) == 3)
		#expect(!sailing.displayDayWindow(dayIndex: 2).contains(display))
		#expect(sailing.displayDayWindow(dayIndex: 3).contains(display))
	}

	/// A server configured with a later day boundary moves both the windows and the day an early-morning item belongs to.
	@Test
	func dayBoundaryHourIsConfigurable() throws {
		let fixture = SailingFixture.year(2027)
		var sailing = try fixture.sailing()
		#expect(sailing.dayBoundaryHour == 3)
		let fourAM = fixture.portTime(day: 4, hour: 4)
		#expect(sailing.cruiseDayIndex(ofPortTime: fourAM) == 4)
		sailing.dayBoundaryHour = 5
		#expect(sailing.cruiseDayIndex(ofPortTime: fourAM) == 3)
		#expect(sailing.cruiseDayIndex(ofPortTime: fixture.portTime(day: 4, hour: 5)) == 4)
		let window = sailing.dayWindow(dayIndex: 4)
		#expect(window.lowerBound == fixture.portTime(day: 4, hour: 5))
		#expect(window.upperBound == fixture.portTime(day: 5, hour: 5))
	}

	/// How long each cruise day is in real hours, which is how long the Day Planner draws it.
	@Test(arguments: [(2022, [24, 24, 23, 25, 24, 24, 24, 23]), (2027, [24, 24, 23, 24, 25, 24, 24, 24])])
	func dayLengths(_ year: Int, _ hours: [Int]) throws {
		let sailing = try SailingFixture.year(year).sailing()
		let set = sailing.timeZoneChanges
		let lengths = (0..<8).map { day in
			let window = sailing.dayWindow(dayIndex: day)
			return Int(set.portTimeToDisplayTime(window.upperBound).timeIntervalSince(set.portTimeToDisplayTime(window.lowerBound)) / 3600)
		}
		#expect(lengths == hours)
	}

	/// Sched's "Set clocks forward one hour" item is listed inside the hour the ship skips. It displays at the moment the clocks
	/// change, keeps its listed length, and the Day Planner draws it on the day it displays on. An item with no length at all is
	/// still drawn, at the planner's minimum length.
	@Test
	func plannerKeepsTheClocksForwardItem() throws {
		let fixture = SailingFixture.year(2022)
		let sailing = try fixture.sailing()
		let set = sailing.timeZoneChanges
		let event = try #require(try fixture.schedule().first { $0.title == "Set clocks forward one hour" })
		let times = set.portTimesToDisplayTimes(start: event.startTime, end: event.endTime)
		#expect(wallClock(times.start, in: set.tzAtTime(times.start)) == "2022-03-08 03:00")
		#expect(times.end.timeIntervalSince(times.start) == event.endTime.timeIntervalSince(event.startTime))
		func planned(start: Date, end: Date, day: Int) -> SitePrivateEventController.AppointmentVisualData? {
			let item = SitePrivateEventController.AppointmentVisualData(cols: 1)
			item.startTime = start
			item.endTime = end
			let window = sailing.displayDayWindow(dayIndex: day)
			return item.adjustStartEndTimes(dayStart: window.lowerBound, dayEnd: window.upperBound)
		}
		let tuesday = try #require(planned(start: times.start, end: times.end, day: 3))
		#expect(tuesday.startTime == times.start)
		#expect(planned(start: times.start, end: times.end, day: 2) == nil)
		let marker = try #require(planned(start: times.start, end: times.start, day: 3))
		#expect(marker.endTime.timeIntervalSince(marker.startTime) == 20 * 60)
		#expect(planned(start: times.start, end: times.start, day: 2) == nil)
		// An item that ends as the day starts, or ends before it starts, still isn't drawn.
		let dayStart = sailing.displayDayWindow(dayIndex: 3).lowerBound
		#expect(planned(start: dayStart.addingTimeInterval(-600), end: dayStart, day: 3) == nil)
		#expect(planned(start: dayStart.addingTimeInterval(600), end: dayStart, day: 3) == nil)
	}
}
