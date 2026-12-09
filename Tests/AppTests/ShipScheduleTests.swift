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

			// Reminders go out ten real minutes before each dinner, AST days included.
			for display in [redDisplay, goldDisplay] {
				let stored = set.displayTimeToPortTime(display)
				for setting in [EventNotificationSetting.cruiseWeek, .current] {
					let window = UserEventNotificationJob.storageWindow(now: display.addingTimeInterval(-600), leadSeconds: 600,
							setting: setting, sailing: sailing)
					#expect(window.contains(stored), "day \(day), \(setting)")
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
		#expect(UserEventNotificationJob.storageWindow(now: now, leadSeconds: 600, setting: .cruiseWeek, sailing: sailing).contains(stored))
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
		#expect(UserEventNotificationJob.storageWindow(now: now, leadSeconds: 600, setting: .cruiseWeek, sailing: sailing)
				.contains(fixture.portTime(day: 3, hour: 14)))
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
}
