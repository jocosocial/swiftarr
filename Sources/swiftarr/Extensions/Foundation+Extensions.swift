import Foundation
import Redis

let usernameSeparatorString: String = "-.+_"
extension CharacterSet {
	/// Defines a character set containing characters other than alphanumerics that are allowed
	/// in a username. However, these characters cannot be at the start or end of a username.
	static var usernameSeparators: CharacterSet {
		var separatorChars: CharacterSet = .init()
		separatorChars.insert(charactersIn: usernameSeparatorString)
		return separatorChars
	}

	static var validUsernameChars: CharacterSet {
		var usernameChars: CharacterSet = .init()
		usernameChars.insert(charactersIn: usernameSeparatorString)
		usernameChars.formUnion(.alphanumerics)
		return usernameChars
	}

	/// Defines a character set containing characters that might delineate hashtags or
	/// usernames within text content.
	static var contentSeparators: CharacterSet {
		var separatorChars: CharacterSet = .init()
		separatorChars.insert(charactersIn: ".,;:!?")
		return separatorChars
	}
}

@available(OSX 10.13, *)
extension ISO8601DateFormatter {
	/// Convenience initializer that defaults to UTC.
	///
	/// - Parameters:
	///   - formatOptions: `ISO8601DateFormater.Options` array to pass to the initialization.
	///   - timeZone: The time zone for representations, defaults to UTC.
	/// - Returns: An initialized `ISO8601DateFormatter`.
	convenience init(_ formatOptions: Options, timeZone: TimeZone? = TimeZone(identifier: "GMT")) {
		self.init()
		self.formatOptions = formatOptions
		self.timeZone = timeZone
	}
}

@available(OSX 10.13, *)
extension Date {
	/// Returns an iso8601 string representation with milliseconds.
	var iso8601ms: String {
		return ISO8601DateFormatter([.withInternetDateTime, .withFractionalSeconds]).string(from: self)
	}
}

extension TimeZone {
	/// The zone's UTC offset at the given time, as a label: "GMT-4", "GMT+5:30", or "GMT" for zero. The same on every platform, and the
	/// same as a browser's `Intl.DateTimeFormat` `shortOffset` name. The web UI shows this rather than abbreviations, which Foundation
	/// spells differently on Linux and macOS.
	func gmtOffsetLabel(for date: Date) -> String {
		let seconds = secondsFromGMT(for: date)
		guard seconds != 0 else {
			return "GMT"
		}
		let hours = abs(seconds) / 3600
		let minutes = abs(seconds) % 3600 / 60
		let sign = seconds < 0 ? "-" : "+"
		return minutes == 0 ? "GMT\(sign)\(hours)" : "GMT\(sign)\(hours):\(String(format: "%02d", minutes))"
	}
}

/// Parses an ISO 8601 internet date-time, with or without fractional seconds.
/// Swiftarr always emits fractional seconds but accepts timestamps that omit them.
@available(OSX 10.13, *)
private func dateFromISO8601(_ string: String) -> Date? {
	if let date = ISO8601DateFormatter([.withInternetDateTime, .withFractionalSeconds]).date(from: string) {
		return date
	}
	return ISO8601DateFormatter([.withInternetDateTime]).date(from: string)
}

@available(OSX 10.13, *)
extension String {
	/// Returns a `Date?` from an iso8601 string representation, with or without fractional seconds.
	var iso8601ms: Date? {
		return dateFromISO8601(self)
	}

	/// Escapes Postgres LIKE/ILIKE wildcard characters ("_" and "%") so they're matched as literals
	/// instead of being interpreted as wildcards, then trims leading/trailing whitespace.
	/// Use this on any user-supplied string before passing it to `ILIKE`, `~~`, or `fullTextFilter`.
	func escapedForSQLWildcards() -> String {
		return self.replacingOccurrences(of: "_", with: "\\_")
			.replacingOccurrences(of: "%", with: "\\%")
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}
}

@available(OSX 10.13, *)
extension JSONDecoder.DateDecodingStrategy {
	/// Custom decoding strategy for iso8601 strings, with or without fractional seconds.
	static let iso8601ms = custom {
		let container = try $0.singleValueContainer()
		let string = try container.decode(String.self)
		guard let date = dateFromISO8601(string) else {
			throw DecodingError.dataCorruptedError(
				in: container,
				debugDescription: "invalid format: " + string
			)
		}
		return date
	}
}

@available(OSX 10.13, *)
extension JSONEncoder.DateEncodingStrategy {
	/// Custom encoding strategy for iso8601 strings with milliseconds.
	static let iso8601ms = custom {
		var container = $1.singleValueContainer()
		try container.encode(ISO8601DateFormatter([.withInternetDateTime, .withFractionalSeconds]).string(from: $0))
	}
}

extension Swift.Bool: RediStack.RESPValueConvertible {
	public init?(fromRESP value: RESPValue) {
		if let intValue = value.int {
			self = intValue != 0
		}
		else {
			return nil
		}
	}

	public func convertedToRESPValue() -> RESPValue {
		return RESPValue(from: self == true ? 1 : 0)
	}
}

extension Foundation.UUID: RediStack.RESPValueConvertible {
	public init?(fromRESP value: RESPValue) {
		self.init(uuidString: value.string!)
	}

	/// Creates a `RESPValue` representation of the conforming type's value.
	public func convertedToRESPValue() -> RESPValue {
		return RESPValue(from: self.uuidString)
	}

}

// Why oh why doesn't foundation already have this? This lets you do
// 15.clamped(to: 0...5), for example. An open range variant of this is problematic,
// best not to do it.
extension Comparable {
	func clamped(to limits: ClosedRange<Self>) -> Self {
		return max(limits.lowerBound, min(self, limits.upperBound))
	}
}

// Another thing Foundation ought to have. String(substring) requires a non-optional substring.
// let x: String? = substring?.string -- uses chaining to allow an optional substring to be converted into an optional String.
extension Substring {
	var string: String {
		String(self)
	}
}
