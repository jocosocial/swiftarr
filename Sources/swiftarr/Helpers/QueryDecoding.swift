import Fluent
import Vapor

/// A URL query struct with the standard `start` and `limit` paging parameters.
///
/// Each conforming struct declares its own `start` and `limit` fields, since a Swift struct can't inherit stored
/// properties and a nested struct doesn't flatten into a query string.
protocol PaginatedQuery {
	var start: Int? { get }
	var limit: Int? { get }
}

extension PaginatedQuery {
	/// Normalizes `start` and `limit` into values safe to build a database range from.
	func pagination(maxPageSize: Int, defaultLimit: Int = 50, defaultStart: Int = 0) -> Pagination {
		return Pagination(
			start: start,
			limit: limit,
			defaultStart: defaultStart,
			defaultLimit: defaultLimit,
			maxPageSize: maxPageSize
		)
	}
}

extension Request {
	/// Decodes the request's URL query into a query struct. A malformed value for any parameter fails the request with a 400.
	///
	/// - Parameter flags: Boolean parameters that only recognize one literal spelling, keyed by parameter name. See `QueryFlagRule`.
	///   Every other boolean accepts the forms Vapor does: `true`, `1`, `on`, `false`, `0`, and a bare `?flag`.
	func decodeQuery<T: Content>(_ type: T.Type, flags: [String: QueryFlagRule] = [:]) throws -> T {
		return try QueryDecoding.decode(type, from: url, flags: flags)
	}
}

/// How a boolean URL query parameter is read when it only recognizes one literal value. Anything else, including a bare
/// `?flag`, leaves the parameter unset.
enum QueryFlagRule {
	/// Set only by the exact text `true`.
	case exactTrue
	/// Set only by `true` in any letter case.
	case trueIgnoringCase
	/// Cleared only by `false` in any letter case; for flags that are on unless explicitly turned off.
	case falseIgnoringCase
}

enum QueryDecoding {
	/// See `Request.decodeQuery(_:flags:)`.
	static func decode<T: Content>(_ type: T.Type, from url: URI, flags: [String: QueryFlagRule] = [:]) throws -> T {
		let decoder = try ContentConfiguration.global.requireURLDecoder()
		var items = (url.query ?? "").split(separator: "&").map(String.init)
		for (key, rule) in flags {
			let matching = items.filter { name(of: $0) == key }
			guard let last = matching.last else {
				continue
			}
			items.removeAll { name(of: $0) == key }
			let text = value(of: last)
			switch rule {
			case .exactTrue where text == "true", .trueIgnoringCase where text?.lowercased() == "true":
				items.append("\(key)=true")
			case .falseIgnoringCase where text?.lowercased() == "false":
				items.append("\(key)=false")
			default:
				break
			}
		}
		var uri = url
		uri.query = items.isEmpty ? nil : items.joined(separator: "&")
		var result = try decoder.decode(type, from: uri)
		try result.afterDecode()
		return result
	}

	private static func decoded(_ text: Substring) -> String {
		let spaced = text.replacingOccurrences(of: "+", with: " ")
		return spaced.removingPercentEncoding ?? spaced
	}

	/// The parameter name of one `name=value` (or bare `name`) query item.
	private static func name(of item: String) -> String {
		return decoded(item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)[0])
	}

	/// The value of one `name=value` query item, or nil for a bare `name`.
	private static func value(of item: String) -> String? {
		let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
		return parts.count == 2 ? decoded(parts[1]) : nil
	}
}

extension Date {
	/// Parses a date query parameter given as seconds since 1970, the form Vapor's URL query decoder accepts for a `Date`.
	/// Returns nil if the parameter is absent; throws a 400 if it isn't a number.
	static func fromQuerySeconds(_ value: String?, parameter: String) throws -> Date? {
		guard let value = value else {
			return nil
		}
		guard let seconds = Double(value) else {
			throw Abort(.badRequest, reason: "\(parameter) must be a number of seconds since 1970.")
		}
		return Date(timeIntervalSince1970: seconds)
	}
}

extension SortDirection {
	/// The Fluent equivalent, for passing to `sort()`.
	var queryDirection: DatabaseQuery.Sort.Direction {
		switch self {
		case .ascending: return .ascending
		case .descending: return .descending
		}
	}
}

extension Request {
	/// The `foruser` URL query parameter naming a privileged mailbox, if any.
	var forUser: String? {
		return (try? decodeQuery(ForUserQuery.self))?.foruser
	}
}
