import XCTVapor
@testable import swiftarr

final class BoardgameListContextTests: XCTestCase {

	private func makeContext(_ query: String) throws -> GameListContext {
		let app = Application(.testing)
		defer { app.shutdown() }
		let req = Request(application: app, method: .GET, url: URI(string: "/boardgames?\(query)"), on: app.eventLoopGroup.next())
		let games = BoardgameResponseData(gameArray: [], paginator: Paginator(total: 200, start: 0, limit: 50))
		return try GameListContext(req, games: games)
	}

	func testPaginatorLinksKeepSearchAndFavorites() throws {
		let ctx = try makeContext("search=cata%20n%26co&favorite=true")
		let next = try XCTUnwrap(ctx.paginator.nextPageURL)
		XCTAssertEqual(next, "/boardgames?start=50&limit=50&favorite=true&search=cata%20n%26co")
	}

	func testPaginatorLinksWithoutFilters() throws {
		let ctx = try makeContext("")
		XCTAssertEqual(ctx.paginator.nextPageURL, "/boardgames?start=50&limit=50")
	}
}
