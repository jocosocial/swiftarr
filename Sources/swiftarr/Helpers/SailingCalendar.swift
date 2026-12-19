import Foundation

/// The dates and timezones of one sailing, and the date arithmetic built on them.
///
/// `Settings.shared.sailing` returns the configured sailing. Everything here takes "now" as a parameter and reads nothing global,
/// so tests can build a `SailingCalendar` for any year's table and any moment.
///
/// Two kinds of Date appear here. A *port time* is a schedule time in storage form (see `TimeZoneChangeSet`): the instant at which
/// the port timezone reads the ship's wall clock. A *real* or *display* time is the instant something actually happens. Only compare
/// a Date with another of the same kind.
struct SailingCalendar {
	/// The day the ship leaves port. Only year, month and day are used.
	var startDateComponents: DateComponents
	/// The length in days of the cruise, including partial days.
	var lengthInDays: Int
	/// The timezone of the departure port, which stored schedule times are encoded in.
	var portTimeZone: TimeZone
	/// The ship's timezone changes. Always converts with `portTimeZone`.
	private(set) var timeZoneChanges: TimeZoneChangeSet

	/// Hour of the day, in ship time, at which one cruise day ends and the next begins. Lets after-midnight events belong to the night before.
	var dayBoundaryHour: Int

	/// The usual `dayBoundaryHour`.
	static let defaultDayBoundaryHour = 3

	init(startDateComponents: DateComponents, lengthInDays: Int, portTimeZone: TimeZone, timeZoneChanges: TimeZoneChangeSet,
			dayBoundaryHour: Int = SailingCalendar.defaultDayBoundaryHour) {
		self.startDateComponents = startDateComponents
		self.lengthInDays = lengthInDays
		self.portTimeZone = portTimeZone
		self.dayBoundaryHour = dayBoundaryHour
		var changes = timeZoneChanges
		changes.portTimeZone = portTimeZone
		self.timeZoneChanges = changes
	}

	/// Calendar in the port timezone. Calendar math on port times is calendar math on ship wall clocks.
	var portCalendar: Calendar {
		var cal = Calendar(identifier: .gregorian)
		cal.timeZone = portTimeZone
		return cal
	}

	/// Midnight on the day the ship leaves port, in the port timezone.
	func cruiseStartDate() -> Date {
		var startDateComponents = DateComponents()
		startDateComponents.year = self.startDateComponents.year
		startDateComponents.month = self.startDateComponents.month
		startDateComponents.day = self.startDateComponents.day
		guard let result = portCalendar.date(from: startDateComponents) else {
			fatalError("Swiftarr Settings: must be able to produce a Date from cruiseStartDate.")
		}
		return result
	}

	/// Calendar to use for calculating dates (like what day it is). The returned calendar has the ship's timezone at the given real time.
	func calendarForDate(_ date: Date) -> Calendar {
		var cal = Calendar(identifier: .gregorian)
		cal.timeZone = timeZoneChanges.tzAtTime(date)
		return cal
	}

	/// TRUE if the given real time falls within the sailing.
	func isDuringSailing(_ now: Date) -> Bool {
		let sinceStart = now.timeIntervalSince(cruiseStartDate())
		return sinceStart >= 0 && sinceStart <= Double(lengthInDays) * 24 * 60 * 60
	}

	/// The given Date with sub-second precision removed, so filters built from it behave predictably.
	func currentFilterDate(from date: Date) -> Date {
		let todayCalendar = calendarForDate(date)
		let todayComponents = todayCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
		return todayCalendar.date(from: todayComponents) ?? date
	}

	/// During the sailing, returns `date` (to the second). Outside it, maps `date` onto the sailing week by weekday, keeping its
	/// port timezone wall clock, so the schedule can be demoed and tested all year.
	///
	/// Outside the sailing the result is a port time, already in storage form; don't convert it with `displayTimeToPortTime`.
	func dateInCruiseWeek(from date: Date) -> Date {
		var filterDate = currentFilterDate(from: date)
		guard !isDuringSailing(date) else {
			return filterDate
		}
		let cal = portCalendar
		var filterDateComponents = cal.dateComponents(in: portTimeZone, from: cruiseStartDate())
		let currentDateComponents = cal.dateComponents(in: portTimeZone, from: filterDate)
		filterDateComponents.hour = currentDateComponents.hour
		filterDateComponents.minute = currentDateComponents.minute
		filterDateComponents.second = currentDateComponents.second
		filterDate = cal.date(from: filterDateComponents) ?? filterDate
		if let currentDayOfWeek = currentDateComponents.weekday,
				let startDayOfWeek = cal.dateComponents([.weekday], from: cruiseStartDate()).weekday {
			let daysToAdd = (7 + currentDayOfWeek - startDayOfWeek) % 7
			if let adjustedDate = cal.date(byAdding: .day, value: daysToAdd, to: filterDate) {
				filterDate = adjustedDate
			}
		}
		return filterDate
	}

	/// "Now" as a port time, for comparing with stored schedule times. With the `.cruiseWeek` setting outside the sailing, this is
	/// the matching moment of the sailing week (see `dateInCruiseWeek`); otherwise it's `now` converted to port time.
	func scheduleReferencePortTime(_ setting: EventNotificationSetting, now: Date) -> Date {
		if setting == .cruiseWeek && !isDuringSailing(now) {
			return dateInCruiseWeek(from: now)
		}
		return timeZoneChanges.displayTimeToPortTime(currentFilterDate(from: now))
	}

	/// "Now" as a real time, for comparing with display times: those the API returns, and the stored `startDisplayTime` and
	/// `endDisplayTime`. During the sailing (or with the `.current` setting) it's `now` itself, so it tells the two passes of a repeated
	/// hour apart, as `scheduleReferencePortTime` can't. With the `.cruiseWeek` setting outside the sailing, it's the matching moment of
	/// the sailing week (see `dateInCruiseWeek`), as a display time.
	func scheduleReferenceDisplayTime(_ setting: EventNotificationSetting, now: Date) -> Date {
		if setting == .cruiseWeek && !isDuringSailing(now) {
			return timeZoneChanges.portTimeToDisplayTime(dateInCruiseWeek(from: now))
		}
		return currentFilterDate(from: now)
	}

	/// The port times covered by the given 0-based day of the cruise: from `dayBoundaryHour` on that day's ship wall clock
	/// to `dayBoundaryHour` the next day. The day index may be outside the sailing.
	func dayWindow(dayIndex: Int) -> Range<Date> {
		let cal = portCalendar
		let start = cruiseStartDate()
		guard let day = cal.date(byAdding: .day, value: dayIndex, to: start),
				let nextDay = cal.date(byAdding: .day, value: dayIndex + 1, to: start),
				let lower = cal.date(bySettingHour: dayBoundaryHour, minute: 0, second: 0, of: day),
				let upper = cal.date(bySettingHour: dayBoundaryHour, minute: 0, second: 0, of: nextDay) else {
			fatalError("SailingCalendar: unable to compute a day window.")
		}
		return lower..<upper
	}

	/// The real (display) times covered by the given 0-based day of the cruise: the display times of the bounds of
	/// `dayWindow(dayIndex:)`. Compare with display times, such as the stored `startDisplayTime`; a day's items are the ones
	/// `cruiseDayIndex(ofDisplayTime:)` puts on it. Not always 24 hours long: the ship may change zones overnight.
	///
	/// Day filters use this rather than `dayWindow`, because a stored time in an hour the ship's clocks skip is displayed an hour
	/// later, which can be on the next day.
	func displayDayWindow(dayIndex: Int) -> Range<Date> {
		let window = dayWindow(dayIndex: dayIndex)
		let lower = timeZoneChanges.portTimeToDisplayTime(window.lowerBound)
		return lower..<max(lower, timeZoneChanges.portTimeToDisplayTime(window.upperBound))
	}

	/// The 0-based day of the cruise that the given port time belongs to, using the same boundaries as `dayWindow`.
	/// Negative before the sailing; may be `lengthInDays` or more after it.
	func cruiseDayIndex(ofPortTime portTime: Date) -> Int {
		let cal = portCalendar
		let wallClock = cal.dateComponents([.year, .month, .day, .hour], from: portTime)
		guard let hour = wallClock.hour,
				let midnight = cal.date(from: DateComponents(year: wallClock.year, month: wallClock.month, day: wallClock.day)) else {
			return 0
		}
		let days = cal.dateComponents([.day], from: cal.startOfDay(for: cruiseStartDate()), to: midnight).day ?? 0
		return hour < dayBoundaryHour ? days - 1 : days
	}

	/// The 0-based day of the cruise it is now on the ship, by the same boundaries as `dayWindow`, so "today" is the day whose
	/// window contains now. Outside the sailing, the matching day of the sailing week (see `dateInCruiseWeek`).
	///
	/// Wraps by week, so debarkation day (the same weekday as embarkation) shows embarkation day's schedule, as the site always has.
	/// That's intended for week-long sailings until debarkation-day scheduling is supported.
	func currentCruiseDayIndex(now: Date) -> Int {
		let day = cruiseDayIndex(ofPortTime: scheduleReferencePortTime(.cruiseWeek, now: now))
		return (day % 7 + 7) % 7
	}

	/// The 0-based calendar day of the cruise at the given real time, by the ship's calendar date then: midnight to midnight
	/// ship time, not `dayBoundaryHour`. Negative before the sailing, and `lengthInDays` or more after it.
	func calendarDayIndex(at now: Date) -> Int {
		let cal = portCalendar
		let shipMidnight = cal.startOfDay(for: timeZoneChanges.displayTimeToPortTime(now))
		return cal.dateComponents([.day], from: cal.startOfDay(for: cruiseStartDate()), to: shipMidnight).day ?? 0
	}

	/// The 0-based day of the cruise a schedule item belongs to, given its display (real) start time as the API returns it.
	func cruiseDayIndex(ofDisplayTime displayTime: Date) -> Int {
		cruiseDayIndex(ofPortTime: timeZoneChanges.displayTimeToPortTime(displayTime))
	}

	/// The real (display) times covered by the cruise day the given real time belongs to. See `displayDayWindow(dayIndex:)`.
	func displayDayWindow(containing displayTime: Date) -> Range<Date> {
		displayDayWindow(dayIndex: cruiseDayIndex(ofDisplayTime: displayTime))
	}

	/// Problems with the timezone configuration that would silently produce wrong times. Empty if none found.
	func configurationWarnings() -> [String] {
		let changes = timeZoneChanges.changePoints
		guard let first = changes.first else {
			return ["The time zone change table is empty, so the ship is assumed to stay on port time (\(portTimeZone.identifier))."]
		}
		var warnings: [String] = []
		let start = cruiseStartDate()
		if let firstZone = TimeZone(identifier: first.timeZoneID),
				firstZone.secondsFromGMT(for: first.startTime) != portTimeZone.secondsFromGMT(for: first.startTime) {
			warnings.append("The first time zone change (\(first.timeZoneID)) doesn't match the port time zone \(portTimeZone.identifier). Schedule times will be shifted.")
		}
		if first.startTime > start.addingTimeInterval(24 * 60 * 60) {
			warnings.append("The first time zone change is more than a day after embarkation.")
		}
		if changes.contains(where: { $0.startTime < start.addingTimeInterval(-7 * 24 * 60 * 60) }) {
			warnings.append("The time zone change table has entries from more than a week before embarkation; it may be from an earlier sailing.")
		}
		return warnings
	}
}
