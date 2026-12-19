import Foundation
import Vapor

/// How a client sent a schedule time.
enum ShipTimeKind: Sendable {
	/// An ISO 8601 date-time with a zone designator (`2027-02-24T19:00:00.000Z`). Read as a wall clock in the ship's timezone at the
	/// time of the request (see `TimeZoneChangeSet.serverTimeToPortTime`).
	case instant
	/// An ISO 8601 local date-time with no zone designator (`2027-02-24T14:00`). Ship wall clock time: 2:00 PM on the ship's clocks that
	/// day, whatever timezone the ship is in. The wrapped Date is the port time for that wall clock, which is the form it's stored in.
	case wallClock
}

/// Encodes and decodes a schedule time posted by a client, which may be an instant or a ship wall clock. See `ShipTimeKind`.
enum ShipTimeCoding {
	private static let wallClockPattern = #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d{1,9})?)?$"#

	/// Set a `TimeZone` under this key in a decoder's `userInfo` to decode wall clocks in that port timezone rather than
	/// `Settings.shared.portTimeZone`.
	static let portTimeZoneKey = CodingUserInfoKey(rawValue: "shipTimePortTimeZone")!

	/// The fields of a local date-time with no zone designator, as the client wrote them (fractional seconds dropped). Nil for anything
	/// else, including impossible dates and times like `2027-02-30` or `24:00`.
	static func wallClockComponents(_ string: String) -> DateComponents? {
		guard string.range(of: wallClockPattern, options: .regularExpression) != nil else {
			return nil
		}
		// Drop fractional seconds; schedule times don't need them.
		let trimmed = string.split(separator: ".", maxSplits: 1)[0]
		let fields = trimmed.split(whereSeparator: { "-T:".contains($0) }).compactMap { Int($0) }
		let gregorian = Calendar(identifier: .gregorian)
		guard fields.count >= 5, (1...12).contains(fields[1]), (0...23).contains(fields[3]), (0...59).contains(fields[4]),
				fields.count < 6 || (0...59).contains(fields[5]),
				let firstOfMonth = gregorian.date(from: DateComponents(year: fields[0], month: fields[1], day: 1)),
				let daysInMonth = gregorian.range(of: .day, in: .month, for: firstOfMonth),
				daysInMonth.contains(fields[2]) else {
			return nil
		}
		return DateComponents(year: fields[0], month: fields[1], day: fields[2], hour: fields[3], minute: fields[4],
				second: fields.count > 5 ? fields[5] : 0)
	}

	/// The instant at which `zone` reads the given wall clock.
	static func instant(of wallClock: DateComponents, in zone: TimeZone) -> Date? {
		var calendar = Calendar(identifier: .gregorian)
		calendar.timeZone = zone
		return calendar.date(from: wallClock)
	}

	/// Parses a local date-time with no zone designator as a wall clock in the port timezone. Returns nil for anything else.
	/// A wall clock the port timezone skips (its own DST change) comes back moved forward; `wallClockComponents` keeps what was sent.
	/// Uses `Calendar` rather than `DateFormatter`: on Linux a formatter returns nil for a skipped wall clock instead of moving it forward.
	static func portTime(fromWallClock string: String, portTimeZone: TimeZone = Settings.shared.portTimeZone) -> Date? {
		wallClockComponents(string).flatMap { instant(of: $0, in: portTimeZone) }
	}

	/// Formats a port time as a ship wall clock string, e.g. `2027-02-24T14:00:00`.
	static func wallClockString(fromPortTime date: Date, portTimeZone: TimeZone = Settings.shared.portTimeZone) -> String {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.calendar = Calendar(identifier: .gregorian)
		formatter.timeZone = portTimeZone
		formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
		return formatter.string(from: date)
	}

	/// Formats wall clock fields as a ship wall clock string, e.g. `2027-02-24T14:00:00`.
	static func wallClockString(from wallClock: DateComponents) -> String? {
		// UTC has every wall clock, so the fields come back out as they went in.
		guard let utc = TimeZone(secondsFromGMT: 0), let date = instant(of: wallClock, in: utc) else {
			return nil
		}
		return wallClockString(fromPortTime: date, portTimeZone: utc)
	}

	static func decode(from decoder: Decoder) throws -> (Date, ShipTimeKind, DateComponents?)? {
		let container = try decoder.singleValueContainer()
		if container.decodeNil() {
			return nil
		}
		let portTimeZone = decoder.userInfo[portTimeZoneKey] as? TimeZone ?? Settings.shared.portTimeZone
		if let string = try? container.decode(String.self), let portTime = portTime(fromWallClock: string, portTimeZone: portTimeZone) {
			return (portTime, .wallClock, wallClockComponents(string))
		}
		return (try container.decode(Date.self), .instant, nil)
	}

	/// Encodes a wall clock from `wallClock` if it's there, since a port time can't hold a wall clock the port timezone skips.
	static func encode(_ date: Date, kind: ShipTimeKind, wallClock: DateComponents?, to encoder: Encoder) throws {
		var container = encoder.singleValueContainer()
		switch kind {
		case .instant: try container.encode(date)
		case .wallClock: try container.encode(wallClock.flatMap { wallClockString(from: $0) } ?? wallClockString(fromPortTime: date))
		}
	}
}

/// A schedule time in a content struct that clients may send as an instant or as a ship wall clock. `$startTime` gives the kind.
@propertyWrapper
struct ShipTime: Codable, Sendable {
	var wrappedValue: Date
	var projectedValue: ShipTimeKind
	/// The wall clock exactly as the client sent it, for a decoded wall clock; or the wall clock to send, if it's set.
	var wallClock: DateComponents?

	init(wrappedValue: Date) {
		self.wrappedValue = wrappedValue
		self.projectedValue = .instant
	}

	init(from decoder: Decoder) throws {
		guard let (date, kind, wallClock) = try ShipTimeCoding.decode(from: decoder) else {
			throw DecodingError.valueNotFound(Date.self, .init(codingPath: decoder.codingPath, debugDescription: "Expected a date"))
		}
		wrappedValue = date
		projectedValue = kind
		self.wallClock = wallClock
	}

	func encode(to encoder: Encoder) throws {
		try ShipTimeCoding.encode(wrappedValue, kind: projectedValue, wallClock: wallClock, to: encoder)
	}
}

/// An optional `ShipTime`. A missing key decodes as nil, and nil isn't encoded.
@propertyWrapper
struct OptionalShipTime: Codable, Sendable {
	var wrappedValue: Date?
	var projectedValue: ShipTimeKind
	/// The wall clock exactly as the client sent it, for a decoded wall clock; or the wall clock to send, if it's set.
	var wallClock: DateComponents?

	init(wrappedValue: Date?) {
		self.wrappedValue = wrappedValue
		self.projectedValue = .instant
	}

	init(from decoder: Decoder) throws {
		let decoded = try ShipTimeCoding.decode(from: decoder)
		wrappedValue = decoded?.0
		projectedValue = decoded?.1 ?? .instant
		wallClock = decoded?.2
	}

	func encode(to encoder: Encoder) throws {
		guard let wrappedValue else {
			var container = encoder.singleValueContainer()
			try container.encodeNil()
			return
		}
		try ShipTimeCoding.encode(wrappedValue, kind: projectedValue, wallClock: wallClock, to: encoder)
	}
}

extension KeyedDecodingContainer {
	func decode(_ type: OptionalShipTime.Type, forKey key: Key) throws -> OptionalShipTime {
		try decodeIfPresent(type, forKey: key) ?? OptionalShipTime(wrappedValue: nil)
	}
}

extension KeyedEncodingContainer {
	mutating func encode(_ value: OptionalShipTime, forKey key: Key) throws {
		if value.wrappedValue != nil {
			try encodeIfPresent(value, forKey: key)
		}
	}
}
