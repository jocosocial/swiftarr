import Foundation
import Testing
@testable import swiftarr

/// Runs the timezone helpers against every sailing's timezone table: the moments around each change, the hours a change skips or
/// repeats, and the round trips between port time and display time.
struct TimeZoneTransitionTests {

	/// Hours a sailing's changes skip and repeat on ship clocks, relative to port time. A change that coincides with a DST change in the
	/// port timezone, or that only changes the label, skips nothing.
	///
	/// `portGap` counts ship hours that port time can't represent: the port zone springs forward while the ship is on a zone that doesn't
	/// (2023 and 2025, AST while New York starts DST). Real times in that hour map to the next hour of port time, so "happening now"
	/// queries run an hour ahead during it. Nothing can be scheduled in it, as Sched can't express it either.
	private static let awkwardHours: [Int: (skipped: Int, repeated: Int, portGap: Int)] = [
		2022: (1, 1, 0), 2023: (1, 0, 1), 2024: (0, 0, 0), 2025: (1, 0, 1), 2026: (0, 0, 0), 2027: (1, 1, 0),
	]

	// MARK: - Tables

	@Test(arguments: SailingFixture.all)
	func tableMatchesItsSailing(_ fixture: SailingFixture) throws {
		let sailing = try fixture.sailing()
		#expect(!sailing.timeZoneChanges.changePoints.isEmpty)
		#expect(sailing.configurationWarnings() == [])
	}

	@Test
	func mismatchedConfigurationWarns() throws {
		let pacificTable = TimeZoneChangeSet(changes: try SailingFixture.year(2026).changes())
		let easternPort = SailingCalendar(startDateComponents: DateComponents(year: 2026, month: 3, day: 21), lengthInDays: 8,
				portTimeZone: TimeZone(identifier: "America/New_York")!, timeZoneChanges: pacificTable)
		#expect(easternPort.configurationWarnings().contains { $0.contains("doesn't match the port time zone") })

		let staleTable = SailingCalendar(startDateComponents: DateComponents(year: 2027, month: 2, day: 20), lengthInDays: 8,
				portTimeZone: TimeZone(identifier: "America/New_York")!, timeZoneChanges: try SailingFixture.year(2022).changeSet())
		#expect(staleTable.configurationWarnings().contains { $0.contains("earlier sailing") })

		let empty = SailingCalendar(startDateComponents: DateComponents(year: 2027, month: 2, day: 20), lengthInDays: 8,
				portTimeZone: TimeZone(identifier: "America/New_York")!, timeZoneChanges: TimeZoneChangeSet())
		#expect(empty.configurationWarnings().count == 1)
	}

	@Test
	func parseTableSkipsCommentsAndShortLines() throws {
		let text = "# comment\n// also a comment\n20270220T070000Z\tEST\tAmerica/New_York\n\nnot a line\n# 20270223T070000Z\tAST\tAmerica/Puerto_Rico\n"
		let changes = try TimeZoneChangeSet.parseTable(text)
		#expect(changes.count == 1)
		#expect(changes.first?.startTime == instant("2027-02-20T07:00:00Z"))
		#expect(changes.first?.timeZoneID == "America/New_York")
	}

	// MARK: - Around each change

	@Test(arguments: SailingFixture.all)
	func zoneAndLabelAroundEachChange(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		let points = set.changePoints
		for (index, change) in points.enumerated() {
			let previousZone = index == 0 ? fixture.portZoneID : points[index - 1].timeZoneID
			#expect(set.tzAtTime(change.startTime.addingTimeInterval(-1)).identifier == previousZone)
			#expect(set.tzAtTime(change.startTime).identifier == change.timeZoneID)
			#expect(set.tzAtTime(change.startTime.addingTimeInterval(1)).identifier == change.timeZoneID)
			// The table's own label, on every platform.
			#expect(set.abbrevAtTime(change.startTime.addingTimeInterval(3600)) == change.timeZoneName)
		}
	}

	@Test(arguments: [
		("America/New_York", "2027-02-20T12:00:00Z", "GMT-5"), ("America/New_York", "2027-07-01T12:00:00Z", "GMT-4"),
		("America/Puerto_Rico", "2027-02-24T12:00:00Z", "GMT-4"), ("America/Los_Angeles", "2026-03-25T12:00:00Z", "GMT-7"),
		("Asia/Kolkata", "2027-02-24T12:00:00Z", "GMT+5:30"), ("America/St_Johns", "2027-02-24T12:00:00Z", "GMT-3:30"),
		("Europe/London", "2027-02-24T12:00:00Z", "GMT"), ("UTC", "2027-02-24T12:00:00Z", "GMT"),
	])
	func offsetLabels(_ zoneID: String, _ at: String, _ label: String) throws {
		let zone = try #require(TimeZone(identifier: zoneID))
		#expect(zone.gmtOffsetLabel(for: instant(at)) == label)
	}

	/// The web UI's labels follow the ship's offset across each change, the same on every platform.
	@Test(arguments: SailingFixture.all)
	func offsetLabelAroundEachChange(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		for change in set.changePoints {
			for t in [change.startTime.addingTimeInterval(-1), change.startTime, change.startTime.addingTimeInterval(3600)] {
				let seconds = set.tzAtTime(t).secondsFromGMT(for: t)
				#expect(set.offsetLabelAtTime(t) == "GMT\(seconds < 0 ? "-" : "+")\(abs(seconds) / 3600)")
			}
		}
		#expect(try SailingFixture.year(2027).changeSet().offsetLabelAtTime(instant("2027-02-24T18:00:00Z")) == "GMT-4")
	}

	@Test(arguments: SailingFixture.all)
	func helpersAreIdentityBeforeTheFirstChange(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		let early = set.changePoints[0].startTime.addingTimeInterval(-3 * 86400)
		#expect(set.tzAtTime(early).identifier == fixture.portZoneID)
		#expect(set.portTimeToDisplayTime(early) == early)
		#expect(set.displayTimeToPortTime(early) == early)
		#expect(set.serverTimeToPortTime(early, now: early) == early)
	}

	// MARK: - Round trips across the whole sailing

	private func samples(_ fixture: SailingFixture) throws -> [Date] {
		let start = try fixture.sailing().cruiseStartDate()
		return stride(from: -86400.0, to: Double(fixture.lengthInDays + 1) * 86400, by: 15 * 60).map { start.addingTimeInterval($0) }
	}

	@Test(arguments: SailingFixture.all)
	func portTimesShowTheirWallClock(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		var skipped = 0
		for stored in try samples(fixture) {
			let display = set.portTimeToDisplayTime(stored)
			let back = set.displayTimeToPortTime(display)
			if back == stored {
				// The ship's clocks read the stored wall clock at the display time.
				#expect(wallClock(display, in: set.tzAtTime(display)) == wallClock(stored, in: fixture.portZone))
			}
			else {
				// A wall clock skipped by a change moves forward by the gap.
				#expect(back.timeIntervalSince(stored) == 3600, "stored \(stored)")
				skipped += 1
			}
		}
		// 15 minute samples: four per skipped hour.
		#expect(skipped == 4 * Self.awkwardHours[fixture.year]!.skipped)
	}

	@Test(arguments: SailingFixture.all)
	func realTimesRoundTrip(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		var repeated = 0
		var portGap = 0
		for real in try samples(fixture) {
			let stored = set.displayTimeToPortTime(real)
			let display = set.portTimeToDisplayTime(stored)
			#expect(set.displayTimeToPortTime(display) == stored)
			if display != real {
				if wallClock(stored, in: fixture.portZone) == wallClock(real, in: set.tzAtTime(real)) {
					// The second pass of a repeated hour comes back as the first pass, an hour earlier.
					#expect(display.timeIntervalSince(real) == -3600, "real \(real)")
					repeated += 1
				}
				else {
					// A ship hour port time skips comes back an hour later.
					#expect(display.timeIntervalSince(real) == 3600, "real \(real)")
					portGap += 1
				}
			}
		}
		#expect(repeated == 4 * Self.awkwardHours[fixture.year]!.repeated)
		#expect(portGap == 4 * Self.awkwardHours[fixture.year]!.portGap)
	}

	// MARK: - 2027, both directions

	@Test
	func shipTime2027() throws {
		let fixture = SailingFixture.year(2027)
		let set = try fixture.changeSet()
		let puertoRico = "America/Puerto_Rico"

		// Wednesday 2:00 PM, an AST day, is stored as 2:00 PM EST and happens at 2:00 PM AST.
		let wednesday = fixture.portTime(day: 4, hour: 14)
		#expect(wednesday == instant("2027-02-24T19:00:00Z"))
		#expect(set.portTimeToDisplayTime(wednesday) == instant("2027-02-24T18:00:00Z"))
		#expect(set.tzAtTime(instant("2027-02-24T18:00:00Z")).identifier == puertoRico)
		#expect(set.displayTimeToPortTime(instant("2027-02-24T18:00:00Z")) == wednesday)

		// Tuesday: clocks go from 2:00 EST to 3:00 AST. Times in the skipped hour move forward.
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 3, hour: 1, minute: 59)) == instant("2027-02-23T06:59:00Z"))
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 3, hour: 2)) == instant("2027-02-23T07:00:00Z"))
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 3, hour: 2, minute: 30)) == instant("2027-02-23T07:30:00Z"))
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 3, hour: 3)) == instant("2027-02-23T07:00:00Z"))
		#expect(set.displayTimeToPortTime(instant("2027-02-23T07:00:00Z")) == fixture.portTime(day: 3, hour: 3))

		// Thursday: clocks go from 2:00 AST back to 1:00 EST. 1:30 means the first pass, in AST, before the change.
		let thursdayOneThirty = fixture.portTime(day: 5, hour: 1, minute: 30)
		#expect(set.portTimeToDisplayTime(thursdayOneThirty) == instant("2027-02-25T05:30:00Z"))
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 5, hour: 0, minute: 59)) == instant("2027-02-25T04:59:00Z"))
		#expect(set.displayTimeToPortTime(instant("2027-02-25T05:30:00Z")) == thursdayOneThirty)
		#expect(set.displayTimeToPortTime(instant("2027-02-25T06:30:00Z")) == thursdayOneThirty)
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 5, hour: 2)) == instant("2027-02-25T07:00:00Z"))

		// Midnight and 3 AM on each side.
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 2, hour: 0)) == instant("2027-02-22T05:00:00Z"))
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 4, hour: 0)) == instant("2027-02-24T04:00:00Z"))
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 4, hour: 3)) == instant("2027-02-24T07:00:00Z"))
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 5, hour: 3)) == instant("2027-02-25T08:00:00Z"))
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 6, hour: 0)) == instant("2027-02-26T05:00:00Z"))

		#expect(set.abbrevAtTime(instant("2027-02-24T18:00:00Z")) == "AST")
		#expect(set.abbrevAtTime(instant("2027-02-26T18:00:00Z")) == "EST")
	}

	@Test
	func shipTime2022() throws {
		let fixture = SailingFixture.year(2022)
		let set = try fixture.changeSet()
		// Tuesday Mar 8 is the AST day.
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 3, hour: 14)) == instant("2022-03-08T18:00:00Z"))
		// Clocks forward at 2:00 Tuesday, back at 2:00 AST Wednesday.
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 3, hour: 2)) == instant("2022-03-08T07:00:00Z"))
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 4, hour: 1, minute: 30)) == instant("2022-03-09T05:30:00Z"))
		#expect(set.portTimeToDisplayTime(fixture.portTime(day: 4, hour: 2)) == instant("2022-03-09T07:00:00Z"))
	}

	/// A span of time reads as ship wall clocks at each end: one offset label when it doesn't change, one per end when it does.
	@Test(arguments: [
		(2027, "2027-02-24T13:30:00Z", "2027-02-24T14:30:00Z", "9:30 AM - 10:30 AM GMT-4"),
		// Across clocks back: ends at 1:10 AM on the new clocks, forty minutes after it started.
		(2027, "2027-02-25T05:30:00Z", "2027-02-25T06:10:00Z", "1:30 AM GMT-4 - 1:10 AM GMT-5"),
		// Across clocks forward.
		(2027, "2027-02-23T06:30:00Z", "2027-02-23T07:30:00Z", "1:30 AM GMT-5 - 3:30 AM GMT-4"),
		// The zone changes (Puerto Rico to Tortola) but the offset doesn't, so there's one label.
		(2023, "2023-03-09T05:30:00Z", "2023-03-09T06:30:00Z", "1:30 AM - 2:30 AM GMT-4"),
	])
	func timeRangesAreLabeledByOffset(_ year: Int, _ start: String, _ end: String, _ expected: String) throws {
		let set = try SailingFixture.year(year).changeSet()
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "h:mm a"
		let text = set.timeRangeText(start: instant(start), end: instant(end)) { time, zone, _ in
			formatter.timeZone = zone
			return formatter.string(from: time)
		}
		#expect(text == expected)
	}
}
