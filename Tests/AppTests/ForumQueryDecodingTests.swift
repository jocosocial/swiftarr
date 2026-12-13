import Testing
import Vapor

@testable import swiftarr

// Decoding of the Forum URL query structs. Pure Swift -- no DB or network.
struct ForumQueryDecodingTests {
	private let catA = UUID()
	private let catB = UUID()
	private let catC = UUID()
	private let literalTrue: [String: QueryFlagRule] = ["bookmarked": .exactTrue, "ownreacts": .exactTrue, "mentionself": .exactTrue]

	private func decode<T: Content>(_ type: T.Type, _ query: String, flags: [String: QueryFlagRule] = [:]) throws -> T {
		return try QueryDecoding.decode(type, from: URI(path: "/api/v3/forum/x?\(query)"), flags: flags)
	}

	private func searchQuery(_ query: String) throws -> ForumSearchQuery {
		return try decode(ForumSearchQuery.self, query)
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
		for query in ["byself=false", "byself=0"] {
			#expect(try decode(ForumPostSearchQuery.self, query, flags: literalTrue).byself != true, "\(query)")
		}
		#expect(throws: DecodingError.self) { try decode(ForumPostSearchQuery.self, "byself=garbage", flags: literalTrue) }
	}

	@Test func postSearchRejectsMalformedIdentifiers() throws {
		for query in ["mentionid=nope", "forum=x", "creatorid=y"] {
			#expect(throws: DecodingError.self, "\(query)") { try decode(ForumPostSearchQuery.self, query, flags: literalTrue) }
		}
		#expect(throws: DecodingError.self) { try decode(ForumPostSearchQuery.self, "category=nope") }
		#expect(try decode(ForumPostSearchQuery.self, "category=\(catA)").category == catA)
	}

	@Test func invalidSortAndOrderAreRejected() throws {
		#expect(throws: DecodingError.self) { try decode(ForumListQuery.self, "sort=bogus") }
		#expect(throws: DecodingError.self) { try decode(ForumListQuery.self, "order=sideways") }
		#expect(throws: DecodingError.self) { try searchQuery("search=x&sort=bogus") }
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

	@Test func malformedValuesAreRejected() throws {
		for query in ["cat=nope", "start=abc", "limit="] {
			#expect(throws: DecodingError.self, "\(query)") { try decode(ForumListQuery.self, query) }
		}
		#expect(try decode(ForumListQuery.self, "").pagination(maxPageSize: 100).limit == 50)
	}

	@Test func paginationClamps() throws {
		#expect(try decode(ForumRecentQuery.self, "start=-5&limit=0").pagination(maxPageSize: 100).start == 0)
		#expect(try decode(ForumRecentQuery.self, "start=-5&limit=0").pagination(maxPageSize: 100).limit == 1)
		#expect(try decode(ForumRecentQuery.self, "limit=5000").pagination(maxPageSize: 100).limit == 100)
		#expect(throws: DecodingError.self) { try decode(ForumRecentQuery.self, "start=99999999999999999999") }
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
		let query = try decode(ForumCategoryForumsQuery.self, "beforedate=1700000000.5")
		#expect(query.beforedate == Date(timeIntervalSince1970: 1_700_000_000.5))
		#expect(query.afterdate == nil)
		#expect(throws: DecodingError.self) { try decode(ForumCategoryForumsQuery.self, "afterdate=nope") }
		#expect(throws: DecodingError.self) { try decode(EventsQuery.self, "date=tomorrow") }
		#expect(try decode(AuditLogQuery.self, "since=1700000000").since == Date(timeIntervalSince1970: 1_700_000_000))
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
		#expect(throws: DecodingError.self) { try decode(PhotographerReportQuery.self, "cruiseday=x") }
		#expect(throws: DecodingError.self) { try decode(UserMatchQuery.self, "sort=bogus") }
		#expect(try decode(UserMatchQuery.self, "sort=favorites&favorers").favorers == true)
	}

	@Test func fezListQueryRejectsMalformedCruiseDay() throws {
		let query = try decode(FezListQuery.self, "type=activity&type=closed&type=privateEvent&cruiseday=3&lfgtypes")
		#expect(query.type == [.activity, .closed, .privateEvent])
		for alias in ["Activity", "private", "privateevent"] {
			#expect(throws: DecodingError.self) { try decode(FezListQuery.self, "type=\(alias)") }
		}
		#expect(throws: DecodingError.self) { try decode(FezListQuery.self, "type=bogus") }
		#expect(throws: DecodingError.self) { try decode(FezListQuery.self, "excludetype=bogus") }
		#expect(query.cruiseday == 3)
		#expect(query.lfgtypes == true)
		#expect(throws: DecodingError.self) { try decode(FezListQuery.self, "cruiseday=soon") }
		#expect(throws: DecodingError.self) { try decode(FezListQuery.self, "limit=x") }
	}

	@Test func realTypesRejectUnknownValues() throws {
		#expect(try decode(QuartermasterListQuery.self, "category=have").category == .have)
		#expect(throws: DecodingError.self) { try decode(QuartermasterListQuery.self, "category=HAVE") }
		#expect(throws: DecodingError.self) { try decode(QuartermasterListQuery.self, "category=want") }
		#expect(try decode(AuditLogQuery.self, "type=roleGranted&type=settingsChanged").type == [.roleGranted, .settingsChanged])
		#expect(throws: DecodingError.self) { try decode(AuditLogQuery.self, "type=nope") }
		#expect(try decode(CommunitySupportReportsQuery.self, "status=new&status=resolved").status == [.new, .resolved])
		#expect(throws: DecodingError.self) { try decode(CommunitySupportReportsQuery.self, "status=bogus") }
		#expect(try decode(KaraokeSongsQuery.self, "favorite=true").favorite == true)
		#expect(throws: DecodingError.self) { try decode(BoardgameListQuery.self, "favorite=maybe") }
	}

	@Test func clientAppPlatformFilter() throws {
		#expect(try decode(ClientAppListQuery.self, "").platform == nil)
		#expect(try decode(ClientAppListQuery.self, "platform=all").platform == .all)
		#expect(try decode(ClientAppListQuery.self, "platform=ios").platform == .ios)
		for query in ["platform=", "platform=ALL", "platform=iOS", "platform=windows"] {
			#expect(throws: DecodingError.self) { try decode(ClientAppListQuery.self, query) }
		}
	}
}
