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

/// A URL query struct that filters chats by `FezType`.
protocol FezTypeFilterQuery {
	var type: [FezType] { get }
	var lfgtypes: Bool? { get }
}

/// A `FezTypeFilterQuery` that can also exclude types.
protocol FezTypeExclusionQuery: FezTypeFilterQuery {
	var excludetype: [FezType] { get }
}

extension FezTypeFilterQuery {
	/// The types to include: `type`, plus all the LFG types if `lfgtypes` is true. Nil if there is no inclusion filter.
	func getTypes() -> [FezType]? {
		var includeTypes = type
		if lfgtypes == true {
			includeTypes.append(contentsOf: FezType.lfgTypes)
		}
		includeTypes = Array(Set(includeTypes))
		return includeTypes.count > 0 ? includeTypes : nil
	}
}

extension FezTypeExclusionQuery {
	/// The types to exclude: `excludetype`, plus all the LFG types if `lfgtypes` is false. Nil if there is no exclusion filter.
	func getExcludeTypes() -> [FezType]? {
		var excludeTypes = excludetype
		if lfgtypes == false {
			excludeTypes.append(contentsOf: FezType.lfgTypes)
		}
		excludeTypes = Array(Set(excludeTypes))
		return excludeTypes.count > 0 ? excludeTypes : nil
	}
}

extension Request {
	/// Decodes the request's URL query into a query struct. A malformed value for any parameter fails the request with a 400.
	///
	/// Booleans accept the forms Vapor does: `true`, `1`, `on`, `false`, `0` in any letter case, and a bare `?flag`.
	func decodeQuery<T: Content>(_ type: T.Type) throws -> T {
		return try QueryDecoding.decode(type, from: url)
	}
}

enum QueryDecoding {
	/// The URL query decoder for every route. `configure()` also installs it as the global URL query decoder.
	static let urlDecoder = URLEncodedFormDecoder(configuration: .init(dateDecodingStrategy: .custom(decodeDate)))

	/// See `Request.decodeQuery(_:)`.
	static func decode<T: Content>(_ type: T.Type, from url: URI) throws -> T {
		var result = try urlDecoder.decode(type, from: url)
		try result.afterDecode()
		return result
	}

	/// Decodes a date URL query value. The documented format is ISO 8601, with or without fractional seconds, the same
	/// as dates in JSON bodies. Seconds since 1970 and `yyyy-MM-dd HH:mm:ss Z` (what Swift produces when interpolating a
	/// `Date` into a string) are also accepted, because existing clients send them. Anything else is a decoding error.
	@Sendable static func decodeDate(from decoder: Decoder) throws -> Date {
		let container = try decoder.singleValueContainer()
		let string = try container.decode(String.self)
		if let seconds = Double(string) {
			return Date(timeIntervalSince1970: seconds)
		}
		// The query parser turns an unencoded `+` into a space, so restore it in a trailing UTC offset.
		let restored = string.replacingOccurrences(of: #" (\d{2}:?\d{2})$"#, with: "+$1", options: .regularExpression)
		if let date = restored.iso8601ms {
			return date
		}
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
		if let date = formatter.date(from: restored) {
			return date
		}
		throw DecodingError.dataCorruptedError(
			in: container,
			debugDescription: "Expected an ISO 8601 date, but got '\(string)'."
		)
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
