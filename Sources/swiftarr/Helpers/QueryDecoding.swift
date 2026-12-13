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
	/// See `Request.decodeQuery(_:)`.
	static func decode<T: Content>(_ type: T.Type, from url: URI) throws -> T {
		var result = try ContentConfiguration.global.requireURLDecoder().decode(type, from: url)
		try result.afterDecode()
		return result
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
