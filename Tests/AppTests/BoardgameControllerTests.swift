import Testing
import Vapor
@testable import swiftarr

extension SharedAppTests {

final class BoardgameControllerTests: SwiftarrBaseTest {

	private func makeGame(_ name: String, expands: UUID? = nil) -> Boardgame {
		let game = Boardgame()
		game.gameName = name
		game.numCopies = 1
		game.gameTypes = []
		game.categories = []
		game.mechanisms = []
		game.$expands.id = expands
		return game
	}

	// The expansions endpoint documents the base game as the first element. Expansions are
	// saved before the base game here so an unordered query returns them first.
	@Test
	func testExpansions_BaseGameComesFirst() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let base = makeGame("Base \(suffix)")
			try await base.save(on: app.db)
			let baseID = try base.requireID()
			let expansionA = makeGame("Expansion A \(suffix)", expands: baseID)
			let expansionB = makeGame("Expansion B \(suffix)", expands: baseID)
			try await expansionA.save(on: app.db)
			try await expansionB.save(on: app.db)
			// Rewriting the base row moves its heap tuple after the expansions.
			base.numCopies = 2
			try await base.save(on: app.db)

			try await app.asyncBoot()
			try await app.test(
				.GET,
				"/api/v3/boardgames/expansions/\(try expansionB.requireID())",
				afterResponse: { res async throws in
					try #require(res.status == .ok)
					let data = try res.content.decode(BoardgameResponseData.self)
					#expect(data.gameArray.count == 3)
					#expect(data.gameArray.first?.gameID == baseID)
				}
			)
		}
	}
}

}