import Foundation
import Testing
@testable import swiftarr

/// One past (or planned) sailing: its dates, port timezone, timezone change table, and schedule. Tables are in
/// `Tests/TestData/TimeZoneChanges`, copied from the production seed history; schedules are in `Tests/TestData`.
///
/// Everything built from a fixture is a value with its own port timezone, so tests using fixtures don't touch `Settings.shared`
/// and can run in parallel.
struct SailingFixture: Sendable, CustomTestStringConvertible {
	let year: Int
	let month: Int
	let day: Int
	let portZoneID: String
	let scheduleFile: String
	let lengthInDays = 8

	static let all: [SailingFixture] = [
		.init(year: 2022, month: 3, day: 5, portZoneID: "America/New_York", scheduleFile: "FullSchedule2022.ics"),
		.init(year: 2023, month: 3, day: 5, portZoneID: "America/New_York", scheduleFile: "FullSchedule2023v2.ics"),
		.init(year: 2024, month: 3, day: 9, portZoneID: "America/New_York", scheduleFile: "FullSchedule2024.ics"),
		.init(year: 2025, month: 3, day: 2, portZoneID: "America/New_York", scheduleFile: "FullSchedule2025.ics"),
		.init(year: 2026, month: 3, day: 21, portZoneID: "America/Los_Angeles", scheduleFile: "FullSchedule2026.ics"),
		// 2027's schedule isn't published yet; this one has two dinners a day, to exercise the AST days.
		.init(year: 2027, month: 2, day: 20, portZoneID: "America/New_York", scheduleFile: "SampleSchedule2027.ics"),
	]

	/// Fixtures whose port timezone is the default `Settings.shared.portTimeZone`. Code paths that still read the global port zone
	/// (decoding wall clock times, parsing schedules) can only be tested with these.
	static let easternPort = all.filter { $0.portZoneID == "America/New_York" }

	static func year(_ year: Int) -> SailingFixture {
		all.first { $0.year == year }!
	}

	var testDescription: String { "\(year) sailing" }

	static var testDataDirectory: URL {
		URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("TestData")
	}

	var portZone: TimeZone { TimeZone(identifier: portZoneID)! }

	var portCalendar: Calendar {
		var cal = Calendar(identifier: .gregorian)
		cal.timeZone = portZone
		return cal
	}

	func changes() throws -> [TimeZoneChange] {
		let url = Self.testDataDirectory.appendingPathComponent("TimeZoneChanges/\(year).txt")
		return try TimeZoneChangeSet.parseTable(String(contentsOf: url, encoding: .utf8))
	}

	func changeSet() throws -> TimeZoneChangeSet {
		TimeZoneChangeSet(changes: try changes(), portTimeZone: portZone)
	}

	func sailing() throws -> SailingCalendar {
		SailingCalendar(startDateComponents: DateComponents(year: year, month: month, day: day), lengthInDays: lengthInDays,
				portTimeZone: portZone, timeZoneChanges: try changeSet())
	}

	func schedule() throws -> [Event] {
		let url = Self.testDataDirectory.appendingPathComponent(scheduleFile)
		return try EventParser().parse(String(contentsOf: url, encoding: .utf8))
	}

	/// The port time for a ship wall clock on the given 0-based day of the sailing.
	func portTime(day dayIndex: Int, hour: Int, minute: Int = 0) -> Date {
		let start = portCalendar.date(from: DateComponents(year: year, month: month, day: day))!
		let date = portCalendar.date(byAdding: .day, value: dayIndex, to: start)!
		return portCalendar.date(bySettingHour: hour, minute: minute, second: 0, of: date)!
	}
}

/// Parses an ISO 8601 instant, for test expectations.
func instant(_ string: String) -> Date {
	ISO8601DateFormatter().date(from: string)!
}

/// The wall clock of `date` in `zone`, as "yyyy-MM-dd HH:mm".
func wallClock(_ date: Date, in zone: TimeZone) -> String {
	let formatter = DateFormatter()
	formatter.locale = Locale(identifier: "en_US_POSIX")
	formatter.timeZone = zone
	formatter.dateFormat = "yyyy-MM-dd HH:mm"
	return formatter.string(from: date)
}

/// Runs the "starting soon" job's once-a-minute tick (on whole minutes, as the scheduled job does) over the six hours around `around`,
/// and returns the real times of the ticks that would notify an item stored at `stored` (on the second pass of a repeated hour if
/// `secondPass`, as an LFG can be). `around` defaults to when the item really starts. Matches as the job's queries do: on the stored
/// start, or on the stored `startDisplayTime`, which is what `ScheduleDisplayTimes` computes.
func reminderTicks(stored: Date, secondPass: Bool = false, sailing: SailingCalendar, setting: EventNotificationSetting,
		leadSeconds: Double = 600, around: Date? = nil) -> [Date] {
	let display = sailing.timeZoneChanges.portTimeToDisplayTime(stored, secondPass: secondPass)
	let center = around ?? display
	let first = (center.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60 - 3 * 3600
	return stride(from: first, to: first + 6 * 3600, by: 60).map { Date(timeIntervalSinceReferenceDate: $0) }.filter { tick in
		switch UserEventNotificationJob.upcomingStarts(now: tick, leadSeconds: leadSeconds, setting: setting, sailing: sailing) {
		case .portTimes(let range): return range.contains(stored)
		case .displayTimes(let range): return range.contains(display)
		}
	}
}
