import Testing
import Vapor

@testable import swiftarr

// Decoding of the Forum URL query structs. Pure Swift -- no DB or network.
struct ForumQueryDecodingTests {
	private let catA = UUID()
	private let catB = UUID()
	private let catC = UUID()
	private let literalTrue: [String: QueryFlagRule] = ["bookmarked": .exactTrue, "ownreacts": .exactTrue, "mentionself": .exactTrue]

	private func decode<T: Content>(_ type: T.Type, _ query: String, lenientKeys: Set<String>? = nil, flags: [String: QueryFlagRule] = [:]) throws -> T {
		return try QueryDecoding.decode(type, from: URI(path: "/api/v3/forum/x?\(query)"), lenientKeys: lenientKeys, flags: flags)
	}

	private func searchQuery(_ query: String) throws -> ForumSearchQuery {
		return try decode(ForumSearchQuery.self, query, lenientKeys: ["sort", "order"])
	}

	@Test func bareFlagAndExplicitTrueAreEquivalent() throws {
		let bare = try searchQuery("creatorself&favorite&mute&unread&posted")
		let explicit = try searchQuery("creatorself=true&favorite=true&mute=true&unread=true&posted=true")
		for query in [bare, explicit] {
			#expect(query.creatorself == true)
			#expect(query.favorite == true)
			#expect(query.mute == true)
			#expect(query.unread == true)
			#expect(query.posted == true)
		}
	}

	@Test func flagsOnlyBecomeTrueWhenTheyAreSet() throws {
		let query = try searchQuery("favorite=false&mute=0&unread=on&search=x")
		#expect(query.favorite == false)
		#expect(query.mute == false)
		#expect(query.unread == true)
		#expect(query.posted == nil)
	}

	@Test func forumSearchRejectsMalformedValues() throws {
		#expect(throws: DecodingError.self) { try searchQuery("favorite=maybe") }
		#expect(throws: DecodingError.self) { try searchQuery("start=abc") }
		#expect(throws: DecodingError.self) { try searchQuery("category=not-a-uuid") }
	}

	@Test func postSearchLiteralTrueFlags() throws {
		for query in ["bookmarked", "bookmarked=1", "bookmarked=on", "bookmarked=false", "bookmarked=TRUE", "bookmarked=true&bookmarked=1"] {
			let result = try decode(ForumPostSearchQuery.self, query, flags: literalTrue)
			#expect(result.bookmarked != true, "\(query)")
		}
		for query in ["bookmarked=true", "bookmarked=1&bookmarked=true"] {
			let result = try decode(ForumPostSearchQuery.self, query, flags: literalTrue)
			#expect(result.bookmarked == true, "\(query)")
		}
		let result = try decode(ForumPostSearchQuery.self, "ownreacts=true&mentionself=true", flags: literalTrue)
		#expect(result.ownreacts == true)
		#expect(result.mentionself == true)
	}

	@Test func postSearchByselfAcceptsVaporBooleanForms() throws {
		for query in ["byself", "byself=true", "byself=1", "byself=on"] {
			#expect(try decode(ForumPostSearchQuery.self, query, flags: literalTrue).byself == true, "\(query)")
		}
		for query in ["byself=false", "byself=garbage", "byself="] {
			#expect(try decode(ForumPostSearchQuery.self, query, flags: literalTrue).byself != true, "\(query)")
		}
	}

	@Test func postSearchIgnoresMalformedIdentifiers() throws {
		let result = try decode(ForumPostSearchQuery.self, "mentionid=nope&mentionname=bob&forum=x&creatorid=y&search=hi", flags: literalTrue)
		#expect(result.mentionid == nil)
		#expect(result.mentionname == "bob")
		#expect(result.forum == nil)
		#expect(result.creatorid == nil)
		#expect(result.search == "hi")
		// category stays a string so the handler can report it as a 400.
		#expect(try decode(ForumPostSearchQuery.self, "category=nope").category == "nope")
	}

	@Test func invalidSortAndOrderAreIgnored() throws {
		let listQuery = try decode(ForumListQuery.self, "sort=bogus&order=sideways&start=5")
		#expect(listQuery.sort == nil)
		#expect(listQuery.order == nil)
		#expect(listQuery.start == 5)
		let search = try searchQuery("search=x&sort=bogus&order=sideways")
		#expect(search.sort == nil)
		#expect(search.order == nil)
		let valid = try decode(ForumListQuery.self, "sort=title&order=descending")
		#expect(valid.sort == .title)
		#expect(valid.order == .descending)
	}

	@Test func repeatedKeysDecodeToArrays() throws {
		let query = try searchQuery("category=\(catA)&category=\(catB)&category=\(catC)&creator=alice&creator=bob&creatorid=\(catA)&creatorid=\(catB)")
		#expect(query.category == [catA, catB, catC])
		#expect(query.creator == ["alice", "bob"])
		#expect(query.creatorid == [catA, catB])
		#expect(try searchQuery("category=\(catA)").category == [catA])
		#expect(try searchQuery("search=x").category == nil)
	}

	@Test func malformedValuesAreDroppedForLenientQueries() throws {
		let query = try decode(ForumListQuery.self, "cat=nope&start=abc&limit=")
		#expect(query.cat == nil)
		#expect(query.start == nil)
		#expect(query.limit == nil)
		#expect(query.pagination(maxPageSize: 100).start == 0)
		#expect(query.pagination(maxPageSize: 100).limit == 50)
	}

	@Test func paginationClamps() throws {
		#expect(try decode(ForumRecentQuery.self, "start=-5&limit=0").pagination(maxPageSize: 100).start == 0)
		#expect(try decode(ForumRecentQuery.self, "start=-5&limit=0").pagination(maxPageSize: 100).limit == 1)
		#expect(try decode(ForumRecentQuery.self, "limit=5000").pagination(maxPageSize: 100).limit == 100)
		#expect(try decode(ForumRecentQuery.self, "start=99999999999999999999").start == nil)
		let huge = try decode(ForumRecentQuery.self, "start=9000000000000000000").pagination(maxPageSize: 100)
		#expect(huge.start == Pagination.maxStart)
		#expect(try decode(ForumRecentQuery.self, "").pagination(maxPageSize: 100, defaultLimit: 20).limit == 20)
	}

	@Test func threadQueryDistinguishesStartFromStartPost() throws {
		let query = try decode(ForumThreadQuery.self, "startPost=42&limit=10")
		#expect(query.start == nil)
		#expect(query.startPost == 42)
		#expect(query.limit == 10)
	}

	@Test func dateParametersUseSecondsSince1970() throws {
		let query = try decode(ForumCategoryForumsQuery.self, "beforedate=1700000000.5&afterdate=nope")
		#expect(Date(querySeconds: query.beforedate) == Date(timeIntervalSince1970: 1_700_000_000.5))
		#expect(Date(querySeconds: query.afterdate) == nil)
		#expect(Date(querySeconds: nil) == nil)
	}

	@Test func caseInsensitiveFlagRules() throws {
		let flags: [String: QueryFlagRule] = ["overwrite": .trueIgnoringCase, "processUpdates": .falseIgnoringCase, "linkEvents": .falseIgnoringCase]
		for query in ["overwrite=true", "overwrite=TRUE", "overwrite=True"] {
			#expect(try decode(BulkPerformerApplyQuery.self, query, flags: flags).overwrite == true, "\(query)")
		}
		for query in ["overwrite", "overwrite=1", "overwrite=on", "overwrite=false"] {
			#expect(try decode(BulkPerformerApplyQuery.self, query, flags: flags).overwrite != true, "\(query)")
		}
		for query in ["processUpdates=false", "processUpdates=FALSE"] {
			#expect(try decode(BulkPerformerApplyQuery.self, query, flags: flags).processUpdates == false, "\(query)")
		}
		for query in ["", "processUpdates", "processUpdates=0", "processUpdates=true", "processUpdates=nope"] {
			#expect(try decode(BulkPerformerApplyQuery.self, query, flags: flags).processUpdates != false, "\(query)")
		}
	}

	@Test func strictQueriesRejectMalformedValues() throws {
		#expect(throws: DecodingError.self) { try decode(PhotographerReportQuery.self, "cruiseday=x", lenientKeys: []) }
		#expect(throws: DecodingError.self) { try decode(UserMatchQuery.self, "sort=bogus", lenientKeys: []) }
		#expect(try decode(UserMatchQuery.self, "sort=favorites&favorers", lenientKeys: []).favorers == true)
	}

	@Test func fezListQueryIgnoresMalformedCruiseDay() throws {
		let query = try decode(FezListQuery.self, "type=a&type=b&cruiseday=soon&lfgtypes", lenientKeys: ["cruiseday"])
		#expect(query.type == ["a", "b"])
		#expect(query.cruiseday == nil)
		#expect(query.lfgtypes == true)
		#expect(throws: DecodingError.self) { try decode(FezListQuery.self, "limit=x", lenientKeys: ["cruiseday"]) }
	}
}
