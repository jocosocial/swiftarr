import Foundation
import Vapor
import Fluent

/// A `TimeZoneChange` model says that at a specific UTC Date the ship will adopt a given timezone, specified by abbreviation and UTC offset.
/// 
/// The 'current' TimeZoneChange is the one with the a start date in the most recent past.  The timezone indicated by the current TimeZoneChange 
/// is in force until the next (in Date order) TimeZoneChange becomes current.
/// 
final class TimeZoneChange: Model, @unchecked Sendable {
	static let schema = "time_zone_change"
	
   // MARK: Properties
	
	/// The TimeZoneChange's ID, provisioned automatically.
	@ID(key: .id) var id: UUID?
	
	/// The time, in absolute tems, when this Time Zone comes into effect. The TZ stays in effect until superceded by another TimeZoneChange; the last one is in effect forever, as far as we're concerned.
	@Field(key: "start_time") var startTime: Date
		
	/// Abbreviation of the timezone, such as EST.
	@Field(key: "timezone_name") var timeZoneName: String

	/// Foundation has a bunch of TimeZone Identifier strings for timezones, and they specify a timezone with more granularity than an EST-style abbreviation.
	/// For example, `America/Halifax` and `America/Puerto_Rico` are both in the AST timezone, but Halifax observes DST and Puerto Rico doesn't.
	@Field(key: "timezone_id") var timeZoneID: String
	
	// MARK: Initializaton
	
	// Used by Fluent
 	init() { }
 	
	/// Initializes a new TimeZoneChange.
	///
	/// - Parameters:
	///   - startTime: When the timezone goes into effect
	///   - offset: GMT offset in hours.
	///   - name: The abbreviated name for the timezone, e.g. "EST".
	///   - id: The Apple identifier for the timezone, e.g. "America/New_York".
	init(startTime: Date, name: String, id: String) throws {
		guard TimeZone(identifier: id) != nil else {
			throw Abort(.internalServerError, reason: "TimeZoneChange Identifier \"\(id)\" not in the list of Time Zone Identifiers (Identifiers aren't abreviations like \"EST\").")
		}
		self.startTime = startTime
		self.timeZoneName = name
		self.timeZoneID = id
	}
}

/// This is the migration that creates the TimeZoneChange table.
struct CreateTimeZoneChangeSchema: AsyncMigration {
	func prepare(on database: Database) async throws {
		try await database.schema("time_zone_change")
				.id()
				.field("start_time", .datetime, .required)
 				.field("timezone_name", .string, .required)
 				.field("timezone_id", .string, .required)
				.create()
	}
	
	func revert(on database: Database) async throws {
		try await database.schema("time_zone_change").delete()
	}
}

// An easy way to use TimeZoneChanges. Create one of these with its async init, then get the TimeZone
// the boat will be in at a given time.
//
// Notation used in the comments below: `wall(X, Z)` is the wall clock reading of instant `X` in zone `Z`, and
// `inst(W, Z)` is the instant at which zone `Z` reads wall clock `W`.
//
// Schedule times (Events, LFGs, personal events) are 'floating': "2:00 PM Wednesday" means 2:00 PM on the ship's clocks that
// day, whatever zone the ship is in. They're stored as 'port time': `inst(W, port)`, the instant at which the port timezone
// reads that wall clock. The API converts them to 'display time', the instant the thing really happens, on the way out.
//
// Two wall clock hours need a policy when the ship changes zone:
// - An hour skipped by a change (clocks go forward 02:00 -> 03:00) doesn't exist on ship clocks. A stored time in it is
//   moved forward by the length of the gap: 02:30 becomes 03:30. That's also where Sched's own export puts it.
// - An hour repeated by a change (clocks go back 02:00 -> 01:00) happens twice. A stored time in it means the first pass, the one
//   before the change, because that's the night it's scheduled for: Sched always lists the clocks-back item at 1:55 or 1:59 AM,
//   as the last item of the day. Sched's export reads these times in the port timezone, so for this hour it's an hour later
//   than the API, as it is for every time while the ship isn't on port time.
//   LFGs and personal events can be on the second pass instead: `FriendlyFez.startSecondPass` records it (see
//   `FezContentData.scheduleTimes(using:now:existing:)` for how a posted time gets it).
//
// Every schedule item keeps its length, `end - start` as stored, even if the clocks change during it. For a Sched event that's the
// length Sched lists, which is the source of truth: an item listed 1:55 to 2:00 AM on the night the clocks go back lasts 5 minutes.
// So its end, read on the clocks it started on, is the end time Sched lists. See `portTimesToDisplayTimes(start:end:)` and
// `displayTimes(start:end:startSecondPass:)`.
//
// Display times are also stored, in `Event` and `FriendlyFez`'s `startDisplayTime` and `endDisplayTime`, so queries can compare
// them with the real time. They're derived data: `ScheduleDisplayTimes` fills them on every save and recomputes them all at startup
// and whenever this table is reloaded.
struct TimeZoneChangeSet : Codable {
	var changePoints: [TimeZoneChange] = []

	/// The ship's port timezone, which is the timezone stored schedule times are encoded in. Nil means `Settings.shared.portTimeZone`,
	/// read at the time of use. Tests set this explicitly so they don't depend on global settings.
	var portTimeZone: TimeZone?

	/// Required by Settings, but not useful with this initializer. Hopefully this becomes more fixable when Settings becomes an Actor.
	init() {
		changePoints = []
	}

	/// Loads all the `TimeZoneChange` entries in the db into an array and stores them in this object.
	init(_ db: Database) async throws {
		changePoints = try await TimeZoneChange.query(on: db).sort(\.$startTime, .ascending).all()
	}

	/// Builds a change set from the given changes, without a database. The changes needn't be sorted.
	init(changes: [TimeZoneChange], portTimeZone: TimeZone? = nil) {
		changePoints = changes.sorted { $0.startTime < $1.startTime }
		self.portTimeZone = portTimeZone
	}

	/// Parses the contents of a `time-zone-changes.txt` file. Each line has 3 tab-delimited fields: the UTC time the timezone
	/// goes into effect (e.g. `20270223T070000Z`), the timezone's abbreviation, and its TimeZone identifier. Lines starting with
	/// `#` or `//`, and lines without 3 fields, are skipped.
	static func parseTable(_ text: String) throws -> [TimeZoneChange] {
		let formatter = ISO8601DateFormatter()
		formatter.formatOptions = [.withYear, .withMonth, .withDay, .withTime, .withTimeZone]
		return try text.components(separatedBy: "\n").compactMap { line in
			let values = line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			guard values.count >= 3 else { return nil }
			let startTimeStr = values[0]
			if startTimeStr.hasPrefix("#") || startTimeStr.hasPrefix("//") { return nil }
			guard let startTime = formatter.date(from: startTimeStr) else { return nil }
			return try TimeZoneChange(startTime: startTime, name: values[1], id: values[2])
		}
	}

	/// The port timezone this set converts to and from.
	var portZone: TimeZone {
		portTimeZone ?? Settings.shared.portTimeZone
	}

	private var portCalendar: Calendar {
		var cal = Calendar(identifier: .gregorian)
		cal.timeZone = portZone
		return cal
	}

	private func record(at time: Date) -> TimeZoneChange? {
		changePoints.last(where: { $0.startTime <= time })
	}

	private func zone(for record: TimeZoneChange) -> TimeZone? {
		TimeZone(identifier: record.timeZoneID) ?? TimeZone(abbreviation: record.timeZoneName)
	}

	/// Returns the instant at which `to` reads the wall clock that `from` reads at `time`. This reinterprets calendar components;
	/// it never adds or subtracts an offset.
	private func reinterpret(_ time: Date, from: TimeZone, to: TimeZone) -> Date {
		let cal = portCalendar
		var dateComponents = cal.dateComponents(in: from, from: time)
		dateComponents.timeZone = to
		return cal.date(from: dateComponents) ?? time
	}

	/// Returns the TimeZone the ship will be in at the given Date, or the current time if no Date specified. If you're using this with a 'floating' date (e.g. "2:00 PM in whatever
	/// timezone the boat is in that day") be sure to call `portTimeToDisplayTime()` first, and call this fn with the returned Date.
	/// Before the first change, the ship is in the port timezone.
	func tzAtTime(_ time: Date? = nil) -> TimeZone {
		if let currentRecord = record(at: time ?? Date()), let result = zone(for: currentRecord) {
			return result
		}
		return portZone
	}

	/// Returns the abbreviation for the time zone the ship will be in at the given Date, or the current time if no Date specified. If you're using this with
	/// a 'floating' date (e.g. "2:00 PM in whatever timezone the boat is in that day") be sure to call `portTimeToDisplayTime()` first, and call this fn with the returned Date.
	/// Also, do not use these abbreviations to later make TimeZone objects (with `TimeZone(abbreviation:)`). Use `tzAtTime()` instead.
	///
	/// The table's own abbreviation is used while the zone still has the offset it had when the change took effect, so the result is the same on every
	/// platform (Linux's Foundation returns "GMT-4" where macOS returns "AST"). After a DST change in that zone, Foundation's abbreviation is used.
	func abbrevAtTime(_ time: Date? = nil) -> String {
		let actualTime = time ?? Date()
		if let currentRecord = record(at: actualTime), let tz = zone(for: currentRecord) {
			if tz.secondsFromGMT(for: actualTime) == tz.secondsFromGMT(for: currentRecord.startTime) {
				return currentRecord.timeZoneName
			}
			return tz.abbreviation(for: actualTime) ?? currentRecord.timeZoneName
		}
		// Before the first change. Use the first change's abbreviation if it describes the port zone at this time.
		if let first = changePoints.first, let firstZone = zone(for: first),
				firstZone.secondsFromGMT(for: first.startTime) == portZone.secondsFromGMT(for: actualTime) {
			return first.timeZoneName
		}
		return portZone.abbreviation(for: actualTime) ?? "EST"
	}

	/// The ship's UTC offset at the given real time (or now), as a label like "GMT-4". See `TimeZone.gmtOffsetLabel(for:)`.
	func offsetLabelAtTime(_ time: Date? = nil) -> String {
		let actualTime = time ?? Date()
		return tzAtTime(actualTime).gmtOffsetLabel(for: actualTime)
	}

	/// Describes a schedule item's span of real time as ship wall clocks, labeled with the UTC offset: "9:30 AM - 10:30 AM GMT-4".
	/// Both times are read in the ship's timezone at the start, so if the clocks change during the item its end still reads as the
	/// start plus its length, which is the end time that was listed or entered. `format` turns a time into text in the given zone;
	/// `isEnd` lets it shorten the end.
	func timeRangeText(start: Date, end: Date, format: (_ time: Date, _ zone: TimeZone, _ isEnd: Bool) -> String) -> String {
		let zone = tzAtTime(start)
		return "\(format(start, zone, false)) - \(format(end, zone, true)) \(zone.gmtOffsetLabel(for: start))"
	}

	// Twitarr often has to deal with Date objects that actually attempt to specify a 'floating local time', e.g. `March 10, 2:00 PM`
	// in whatever the local timezone is on March 10th. However, we store dates as Date() objects, which are just Doubles and don't
	// support a floating local time concept. And no, we're not going to switch to storing "20220310T1400" strings, that's a recipe
	// for about a million sort bugs.
	//
	// Instead, we declare floating Dates stored in the db to be in 'port time', usually EST for sailings departing Fort Lauderdale.
	// The advantage over storing GMT is that the dates are +/- one hour from the 'correct' time, reducing the severity of mistakes
	// with filters that grab "all events happening on Tuesday". When the API delivers Date objects to clients we convert the date
	// into the timezone the boat is in at that time.
	//
	// This means that if for some reason the boat isn't where it's expected to be or the captain declares an unexpected TZ change,
	// all 'floating' dates will still be correct once the TimeZoneChange table is updated.
	//
	// Finally: call this fn to convert timezones. Make another fn like this one if you need to do another kind of tz conversion.
	// Do not calculate the offset between timezones and add/subtract that value from a Date object.
	//
	// The zone is chosen by the instant the thing really happens, not by the stored value: the result is the instant `T` at which
	// the ship's clocks read the stored wall clock, with the skipped and repeated hours resolved as described at the top of this struct.
	func portTimeToDisplayTime(_ time: Date? = nil) -> Date {
		let stored = time ?? Date()
		// The first occurrence of a repeated wall clock is the first pass.
		if let first = occurrences(ofPortTime: stored).first {
			return first
		}
		// No segment reads this wall clock, so it's in an hour skipped by a change. Read it in the zone in force before the change,
		// which lands after the change and so moves it forward.
		let segments = self.segments
		for index in 0..<(segments.count - 1) {
			guard let upper = segments[index].upper else { continue }
			let before = reinterpret(stored, from: portZone, to: segments[index].zone)
			if before >= upper, reinterpret(stored, from: portZone, to: segments[index + 1].zone) < upper {
				return before
			}
		}
		return reinterpret(stored, from: portZone, to: tzAtTime(stored))
	}

	/// The display time for a stored time, on the given pass if it's in an hour a change repeats. LFGs and personal events record
	/// the pass (`FriendlyFez.startSecondPass`); Sched events are always on the first.
	func portTimeToDisplayTime(_ stored: Date, secondPass: Bool) -> Date {
		if secondPass {
			let occurrences = occurrences(ofPortTime: stored)
			if occurrences.count > 1 {
				return occurrences[1]
			}
		}
		return portTimeToDisplayTime(stored)
	}

	/// The spans of time the ship spends in one zone, in time order. Before the first change, it's in the port zone.
	private var segments: [(lower: Date?, upper: Date?, zone: TimeZone)] {
		guard let first = changePoints.first else {
			return [(nil, nil, portZone)]
		}
		var result: [(lower: Date?, upper: Date?, zone: TimeZone)] = [(nil, first.startTime, portZone)]
		for (index, change) in changePoints.enumerated() {
			let upper = index + 1 < changePoints.count ? changePoints[index + 1].startTime : nil
			result.append((change.startTime, upper, zone(for: change) ?? portZone))
		}
		return result
	}

	/// The real times at which the ship's clocks read the wall clock stored as `stored`, in time order: one for most times, two in an
	/// hour a change repeats, and none in an hour a change skips.
	func occurrences(ofPortTime stored: Date) -> [Date] {
		segments.compactMap { segment in
			let candidate = reinterpret(stored, from: portZone, to: segment.zone)
			guard segment.lower.map({ candidate >= $0 }) ?? true, segment.upper.map({ candidate < $0 }) ?? true else {
				return nil
			}
			return candidate
		}
	}

	/// The instant at which `zone` reads the wall clock stored as `stored`. Used to read a client's wall clock in the zone the client
	/// says it's in; that's a real time only if the ship is in `zone` then.
	func instant(ofPortTime stored: Date, in zone: TimeZone) -> Date {
		reinterpret(stored, from: portZone, to: zone)
	}

	/// Converts a Sched event's stored start and end to display times. The start is where the ship's clocks read its listed time (the
	/// first pass, in an hour a change repeats). The end keeps the length Sched lists, `end - start` as stored, so an event that spans a
	/// clock change lasts as long as the schedule says. Its end is then the listed end time on the clocks it started on: show both
	/// times in the zone at the start.
	func portTimesToDisplayTimes(start: Date, end: Date) -> (start: Date, end: Date) {
		// Sched events are always on the first pass. The length rule lives in `displayTimes(start:end:startSecondPass:)`.
		let times = displayTimes(start: start, end: end, startSecondPass: false)
		return (times.start, times.end ?? times.start)
	}

	/// The wall clock at which an LFG or personal event that starts at port time `start` and lasts `length` ends, on the clocks it
	/// starts on: the form `FezContentData.endTime` takes. It isn't always `start + length` read as a port time, since the port
	/// timezone and the ship's can change at different times.
	func endWallClock(ofPortTime start: Date, length: TimeInterval) -> DateComponents {
		let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = portZone
		let startWallClock = calendar.dateComponents(fields, from: start)
		let displayStart = portTimeToDisplayTime(start)
		calendar.timeZone = tzAtTime(displayStart)
		let zonedStart = calendar.date(from: startWallClock) ?? displayStart
		return calendar.dateComponents(fields, from: zonedStart.addingTimeInterval(length))
	}

	/// Converts an LFG's or personal event's stored times to display times. The start is on the pass `startSecondPass` says, in an
	/// hour a change repeats. The end keeps the item's length, `end - start` as stored, which is the length its creator entered: both
	/// clients create these as a start time plus a duration. So a one-hour LFG lasts an hour even if the clocks change during it.
	func displayTimes(start: Date, end: Date?, startSecondPass: Bool) -> (start: Date, end: Date?) {
		let displayStart = portTimeToDisplayTime(start, secondPass: startSecondPass)
		return (displayStart, end.map { displayStart.addingTimeInterval(max(0, $0.timeIntervalSince(start))) })
	}

	// Adjusts the given Date so that it's the same 'clock time' but in the boat's Port timezone. Useful for building queries
	// against Date objects in the db that are really 'floating' dates meant to be interpreted as 'clock time' in the local tz.
	// Takes a real instant: `inst(wall(time, zoneAt(time)), port)`.
	func displayTimeToPortTime(_ time: Date? = nil) -> Date {
		let actualTime = time ?? Date()
		return reinterpret(actualTime, from: tzAtTime(actualTime), to: portZone)
	}

	/// Converts a client-posted schedule time to port time, given the timezone the client computed it in: `inst(wall(posted, zone), port)`.
	/// The posted Date's wall clock in `zone` is what the user meant.
	func wallClockToPortTime(_ posted: Date, in zone: TimeZone) -> Date {
		return reinterpret(posted, from: zone, to: portZone)
	}

	// When a user submits a time value for a future date, they usually enter what's effectively an HTML 'datetime-local',
	// (even native clients do this unless they ask for a TZ specifically). The user sees "5 PM Thursday" but the server
	// sees a UTC Date value.
	//
	// Assuming the user's TZ is set correctly, the UTC date object we get is 5 PM Thursday in the *current server* TZ, not necessarily the TZ
	// the boat will be in at that future time. So, we offset the date value to be 5 PM Thursday in the port timezone when we save it to the db,
	// and offset it again on retrieval to be in the tz the boat will be in at the given time.
	//
	// Clients that know which zone they computed the time in should send it, so the server can use `wallClockToPortTime` instead.
	//
	// Note that this SHOULD NOT BE USED for timestamping things. When saving a db record with a timestamp, that timestamp is the
	// absolute time 'now', and should not be modified for time zones.
	func serverTimeToPortTime(_ time: Date?, now: Date = Date()) -> Date? {
		guard let time else { return nil }
		return wallClockToPortTime(time, in: tzAtTime(now))
	}
}
