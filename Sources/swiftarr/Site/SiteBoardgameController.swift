import FluentSQL
import LeafKit
import Vapor

struct GameListContext: Encodable {
	var trunk: TrunkContext
	var games: BoardgameResponseData
	var showingFavorites: Bool
	var showingExpansions: Bool			// TRUE if on the expansions page
	var favoriteBtnURL: String
	var searchText: String
	var paginator: PaginatorContext

	// URL query options for the boardgame recommendation call
	var query: QueryOptions
	struct QueryOptions: Content {
		var numplayers: Int?
		var timetoplay: Int?
		var maxage: Int?
		var complexity: Int?
	}

	init(_ req: Request, games: BoardgameResponseData) throws {
		trunk = .init(req, title: "Board Games List", tab: .games)
		self.games = games
		self.showingExpansions = false
		let listQuery = try req.decodeQuery(BoardgameListQuery.self)
		searchText = listQuery.search ?? ""
		if listQuery.favorite == true {
			showingFavorites = true
			favoriteBtnURL = "/boardgames"
			if !searchText.isEmpty {
				favoriteBtnURL.append("?search=\(searchText)")
			}
		}
		else {
			showingFavorites = false
			favoriteBtnURL = "/boardgames?favorite=true"
			if !searchText.isEmpty {
				favoriteBtnURL.append("&search=\(searchText)")
			}
		}
		let limit = games.paginator.limit
		let favoritesOnly = showingFavorites
		let searchTerm = searchText
		paginator = .init(games.paginator) { pageIndex in
			var link = "/boardgames?start=\(pageIndex * limit)&limit=\(limit)"
			if favoritesOnly {
				link.append("&favorite=true")
			}
			if let encodedSearch = searchTerm.percentEncodeQueryValue(), !searchTerm.isEmpty {
				link.append("&search=\(encodedSearch)")
			}
			return link
		}
		query = try req.query.decode(QueryOptions.self)
	}
}

/// Pages for displaying board games in the onboard Board Game Library.
struct SiteBoardgameController: SiteControllerUtils {

	func registerRoutes(_ app: Application) throws {
		// Routes that the user does not need to be logged in to access.
		let openRoutes = getOpenRoutes(app).grouped(DisabledSiteSectionMiddleware(feature: .gameslist))
		openRoutes.get("boardgames", use: gamesPageHandler).destination("the boardgames list")
		openRoutes.get("boardgames", boardgameIDParam, "expansions", use: expansionPageHandler).destination("this boardgame")
		openRoutes.get("boardgames", boardgameIDParam, "createfez", use: createFezForGame).destination("the LFG page to play a game")
		openRoutes.get("boardgames", "guide", use: boardgameGuideHandler).destination("the boardgames guide")

		// Routes that the user needs to be logged in to access.
		let privateRoutes = getPrivateRoutes(app, feature: .gameslist)
		privateRoutes.post("boardgames", boardgameIDParam, "favorite", use: addFavoriteGame)
		privateRoutes.delete("boardgames", boardgameIDParam, "favorite", use: removeFavoriteGame)
	}

	/// `GET /boardgames`
	///
	/// Returns a list of boardgames matching the query. Pageable.
	///
	/// Query Parameters:
	/// - search=STRING		Filter only games whose title that match the given string.
	/// - favorite=TRUE		Filter only favorites
	/// - start=INT
	/// - limit=INT
	func gamesPageHandler(_ req: Request) async throws -> View {
		let response = try await apiQuery(req, endpoint: "/boardgames")
		let games = try response.content.decode(BoardgameResponseData.self)
		let gameListContext = try GameListContext(req, games: games)
		return try await req.view.render("GamesAndSongs/boardgameList", gameListContext)
	}

	/// `GET /boardgames/:boardgameID/expansions`
	///
	///
	func expansionPageHandler(_ req: Request) async throws -> View {
		guard let gameID = req.parameters.get(boardgameIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw Abort(.badRequest, reason: "Missing game ID parameter.")
		}
		let response = try await apiQuery(req, endpoint: "/boardgames/expansions/\(gameID)")
		let games = try response.content.decode(BoardgameResponseData.self)
		var ctx = try GameListContext(req, games: games)
		ctx.trunk.title = "Board Games + Expansions"
		ctx.showingExpansions = true
		return try await req.view.render("GamesAndSongs/boardgameExpansions", ctx)
	}

	/// `GET /boardgames/:boardgameID/createfez`
	///
	/// Opens the Create Fez page, prefilled with info aboutt he given board game.
	func createFezForGame(_ req: Request) async throws -> View {
		guard let gameID = req.parameters.get(boardgameIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw Abort(.badRequest, reason: "Missing game ID parameter.")
		}
		let response = try await apiQuery(req, endpoint: "/boardgames/\(gameID)")
		let game = try response.content.decode(BoardgameData.self)
		if game.isExpansion {
			let expansionsResponse = try await apiQuery(req, endpoint: "/boardgames/expansions/\(gameID)")
			let expansions = try expansionsResponse.content.decode(BoardgameResponseData.self)
			let basegame = expansions.gameArray.first(where: { !$0.isExpansion })
			var ctx = FezCreateUpdatePageContext(req, forGame: game, baseGame: basegame)
			ctx.locations = await locationSuggestions(req)
			return try await req.view.render("Fez/fezCreate", ctx)
		}
		else {
			var ctx = FezCreateUpdatePageContext(req, forGame: game)
			ctx.locations = await locationSuggestions(req)
			return try await req.view.render("Fez/fezCreate", ctx)
		}
	}

	/// `GET /boardgames/guide`
	///
	/// Finds boardgames that match a set of user's criteria. Uses a scoring system to find games that best match the criteria given in the URL query.
	/// With no query, just shows the input form.
	///
	/// To avoid confusion: The API has both maxAge and minAge parameters. The URL query in the UI only has maxage, but considers the value 14
	/// to actually be a minAge parameter.
	///
	/// Query Parameters:
	/// - `numplayers=INT`		The desired number of players. Filters for games that allow this # of players, and sorts for recommendedPlayers close to this.
	/// - `timetoplay=INT`		How much time you have to play. Filters for games with a avgPlayTime shorter than this, sorts for games with avgPlayTime close to this.
	/// - `maxage=INT`			If nonzero, filters out games with a minAge greater than this value. Special Case: The value 14 filters out games with minAge less than 14.
	/// - `complexity=INT`		If nonzero, sorts for games with near this complexity value.
	func boardgameGuideHandler(_ req: Request) async throws -> View {
		let queryStruct = try req.query.decode(GameListContext.QueryOptions.self)
		var games = BoardgameResponseData(gameArray: [], paginator: Paginator(total: 0, start: 0, limit: 50))
		if let numPlayers = queryStruct.numplayers, let timeToPlay = queryStruct.timetoplay,
			var maxAge = queryStruct.maxage, let complexity = queryStruct.complexity
		{
			var minAge = 0
			if maxAge == 14 {
				maxAge = 0
				minAge = 14
			}
			let queryContent = BoardgameRecommendationData(
				numPlayers: numPlayers,
				timeToPlay: timeToPlay,
				maxAge: maxAge,
				minAge: minAge,
				complexity: complexity
			)
			let response = try await apiQuery(req, endpoint: "/boardgames/recommend", method: .POST, encodeContent: queryContent)
			games = try response.content.decode(BoardgameResponseData.self)
		}
		let gameListContext = try GameListContext(req, games: games)
		return try await req.view.render("GamesAndSongs/boardgameGuide", gameListContext)
	}

	/// `GET /boardgame/:boardgameID/favorite`
	///
	func addFavoriteGame(_ req: Request) async throws -> HTTPStatus {
		guard let gameID = req.parameters.get(boardgameIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw Abort(.badRequest, reason: "Missing game ID parameter.")
		}
		let response = try await apiQuery(req, endpoint: "/boardgames/\(gameID)/favorite", method: .POST)
		return response.status
	}

	/// `DELETE /boardgame/:boardgameID/favorite`
	///
	func removeFavoriteGame(_ req: Request) async throws -> HTTPStatus {
		guard let gameID = req.parameters.get(boardgameIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw Abort(.badRequest, reason: "Missing game ID parameter.")
		}
		let response = try await apiQuery(req, endpoint: "/boardgames/\(gameID)/favorite", method: .DELETE)
		return response.status
	}

}
