import Testing
import Vapor
@testable import swiftarr

class PaginationTests {

	@Test
	func testDefaults() {
		let pagination = Pagination(start: nil, limit: nil, maxPageSize: 200)
		#expect(pagination.start == 0)
		#expect(pagination.limit == 50)
		#expect(pagination.range == 0..<50)
	}

	@Test
	func testStartClampsNegativeValues() {
		#expect(Pagination(start: -1, limit: nil, maxPageSize: 200).start == 0)
		#expect(Pagination(start: nil, limit: nil, defaultStart: -5, maxPageSize: 200).start == 0)
	}

	@Test
	func testPreservesValuesAndBuildsRange() {
		let pagination = Pagination(start: 12, limit: 25, maxPageSize: 200)
		#expect(pagination.start == 12)
		#expect(pagination.limit == 25)
		#expect(pagination.range == 12..<37)
	}

	@Test
	func testLimitClampsToNonzeroBounds() {
		#expect(Pagination(start: nil, limit: 0, maxPageSize: 200).limit == 1)
		#expect(Pagination(start: nil, limit: -10, maxPageSize: 200).limit == 1)
		#expect(Pagination(start: nil, limit: nil, defaultLimit: 0, maxPageSize: 200).limit == 1)
		#expect(Pagination(start: nil, limit: 201, maxPageSize: 200).limit == 200)
		#expect(Pagination(start: nil, limit: 10, maxPageSize: 0).limit == 1)
	}

	@Test
	func testDecodesRequestQuery() async throws {
		// Async make/shutdown: the sync `Application.shutdown()` blocks a Swift concurrency thread until the app's thread pool
		// drains, which stalls every other parallel test.
		let app = try await Application.make(.testing)
		let req = Request(
			application: app,
			method: .GET,
			url: URI(string: "/?start=12&limit=201"),
			on: app.eventLoopGroup.next()
		)
		let pagination = try req.decodeQuery(PaginationQuery.self).pagination(maxPageSize: 200, defaultLimit: 30)
		try await app.asyncShutdown()
		#expect(pagination.start == 12)
		#expect(pagination.limit == 200)
		#expect(pagination.range == 12..<212)
	}
}
