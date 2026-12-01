import FluentSQL
import Vapor

struct SiteSeamailController: SiteControllerUtils {

	struct SeamailRootPageContext: Encodable {
		var trunk: TrunkContext
		var fezList: FezListData
		var fezzes: [FezData]
		var effectiveUser: String?
		var paginator: PaginatorContext
		var query: SeamailQueryOptions
		var queryDescription: String
		var unreadFilterURL: String?
		var unreadFilterActive: Bool
		var favoriteFilterURL: String?
		var favoriteFilterActive: Bool

		init(_ req: Request, fezList: FezListData, fezzes: [FezData]) throws {
			let (title, tab) = titleAndTab(for: req)
			trunk = .init(req, title: title, tab: tab)
			self.fezList = fezList
			self.fezzes = fezzes
			let limit = fezList.paginator.limit
			let searchQuery = try req.query.decode(SeamailQueryOptions.self)
			query = searchQuery
			effectiveUser = searchQuery.foruser
			queryDescription = query.describeQuery()
			unreadFilterActive = searchQuery.onlynew == true
			favoriteFilterActive = searchQuery.favorite == true
			unreadFilterURL = searchQuery.toggling(onlynew: true, baseURL: "/seamail")
			favoriteFilterURL = searchQuery.toggling(favorite: true, baseURL: "/seamail")
			if query.search != nil {
				paginator = .init(fezList.paginator) { pageIndex in
					return searchQuery.buildQuery(baseURL: "/seamail/search", startOffset: pageIndex * limit) ?? "/seamail/search"
				}
			}
			else {
				paginator = .init(fezList.paginator) { pageIndex in
					searchQuery.buildQuery(baseURL: "/seamail", startOffset: pageIndex * limit) ?? "/seamail"
				}
			}
		}
	}
		
	struct SeamailQueryOptions: Content {
		var search: String?
		var start: Int?
		var limit: Int?
		var onlynew: Bool?
		var foruser: String?
		var favorite: Bool?

		func describeQuery() -> String {
			let mailbox: String
			switch foruser?.lowercased() {
			case PrivilegedUser.TwitarrTeam.queryParam:
				mailbox = "TwitarrTeam Seamail"
			case PrivilegedUser.moderator.queryParam:
				mailbox = "Moderator Seamail"
			case PrivilegedUser.CommunitySupport.queryParam:
				mailbox = "Community Support Seamail"
			default:
				mailbox = "Seamail"
			}
			return "\(onlynew == true ? "New " : "")\(favorite == true ? "Favorite " : "")\(mailbox)\(search != nil ? " containing \"\(search!)\"" : "")"
		}

		// Builds a new URL given the saved query options plus the given baseURL and startOffset. Used
		// to build paginator links.
		func buildQuery(baseURL: String, startOffset: Int?) -> String? {
			guard var components = URLComponents(string: baseURL) else {
				return nil
			}
			// We don't expose the type=open&type=closed paramters here because they could
			// get overridden elsewhere.
			var elements = [URLQueryItem]()
			if let search = search { elements.append(URLQueryItem(name: "search", value: search)) }
			if let foruser = foruser { elements.append(URLQueryItem(name: "foruser", value: foruser)) }
			let newOffset = max(startOffset ?? start ?? 0, 0)
			if newOffset != 0 { elements.append(URLQueryItem(name: "start", value: String(newOffset))) }
			if let limit = limit { elements.append(URLQueryItem(name: "limit", value: String(limit))) }
			if let onlynew = onlynew { elements.append(URLQueryItem(name: "onlynew", value: String(onlynew))) }
			if let favorite = favorite { elements.append(URLQueryItem(name: "favorite", value: String(favorite))) }

			if !elements.isEmpty {
				components.queryItems = elements
			}
			return components.string
		}

		// Builds the URL for a filter toggle button: flips the given flag (onlynew/favorite) while
		// preserving the other query options, and clears pagination since the result set changes.
		func toggling(onlynew toggleOnlynew: Bool = false, favorite toggleFavorite: Bool = false, baseURL: String) -> String? {
			var newOptions = self
			newOptions.start = 0
			if toggleOnlynew { newOptions.onlynew = (onlynew == true) ? nil : true }
			if toggleFavorite { newOptions.favorite = (favorite == true) ? nil : true }
			return newOptions.buildQuery(baseURL: baseURL, startOffset: 0)
		}
	}

	struct SeamailCreateFormContent: Content {
		var subject: String
		var postText: String
		var participants: String  // Comma separated list of participant usernames
		var openchat: String?
		var postAs: String?
		var foruser: String?

		var createdByModerator: Bool {
			postAs?.lowercased() == PrivilegedUser.moderator.queryParam
		}

		var createdByTwitarrTeam: Bool {
			postAs?.lowercased() == PrivilegedUser.TwitarrTeam.queryParam
		}

		var createdByCommunitySupport: Bool {
			postAs?.lowercased() == PrivilegedUser.CommunitySupport.queryParam
		}
	}

	func registerRoutes(_ app: Application) throws {
		// Routes that require login but are generally 'global' -- Two logged-in users could share this URL and both see the content
		// Not for Seamails, pages for posting new content, mod pages, etc. Logged-out users given one of these links should get
		// redirect-chained through /login and back.
		let globalRoutes = getGlobalRoutes(app).grouped(DisabledSiteSectionMiddleware(feature: .seamail))
		globalRoutes.get("seamail", use: seamailRootPageHandler).destination("your seamail chats")
		globalRoutes.get("seamail", fezIDParam, use: seamailViewPageHandler).destination("this seamail chat")

		// Routes for non-shareable content. If you're not logged in we failscreen.
		let privateRoutes = getPrivateRoutes(app).grouped(DisabledSiteSectionMiddleware(feature: .seamail))
		privateRoutes.get("seamail", "search", use: seamailSearchHandler)
		privateRoutes.get("seamail", "create", use: seamailCreatePageHandler)
		privateRoutes.get("seamail", "usernames", "search", ":searchString", use: seamailUsernameAutocompleteHandler)
		privateRoutes.post("seamail", "create", use: seamailCreatePostHandler)
		privateRoutes.post("seamail", fezIDParam, use: seamailViewPageHandler)
		privateRoutes.post("seamail", fezIDParam, "post", use: seamailThreadPostHandler)
		privateRoutes.post("seamail", "post", postIDParam, "react", use: seamailPostReactHandler)
		privateRoutes.post("seamail", "post", postIDParam, "unreact", use: seamailPostUnreactHandler)
		privateRoutes.post("seamail", fezIDParam, "markRead", use: seamailMarkReadPostHandler)
		privateRoutes.post("seamail", fezIDParam, "mute", use: seamailAddMutePostHandler)
		privateRoutes.delete("seamail", fezIDParam, "mute", use: seamailRemoveMutePostHandler)
		privateRoutes.post("seamail", fezIDParam, "favorite", use: seamailAddFavoritePostHandler)
		privateRoutes.delete("seamail", fezIDParam, "favorite", use: seamailRemoveFavoritePostHandler)
		privateRoutes.get("seamail", fezIDParam, "edit", use: seamailEditViewHandler)
		privateRoutes.post("seamail", fezIDParam, "edit", use: seamailEditHandler)
		privateRoutes.webSocket("seamail", fezIDParam, "socket", shouldUpgrade: shouldCreateMsgSocket, onUpgrade: createMsgSocket)
	}

	// MARK: - Seamail
	// GET /seamail
	//
	// Shows the root Seamail page, with a list of all conversations.
	func seamailRootPageHandler(_ req: Request) async throws -> View {
		let typeList = [URLQueryItem(name: "type", value: "closed"), URLQueryItem(name: "type", value: "open"),
				URLQueryItem(name: "type", value: "privateEvent")]
		let response = try await apiQuery(req, endpoint: "/fez/joined", query: typeList, passThroughQuery: true)
		let fezList = try response.content.decode(FezListData.self)
		// Re-sort fezzes so ones with new msgs are first. Keep most-recent-change sort within each group.
		var newMsgFezzes: [FezData] = []
		var noNewMsgFezzes: [FezData] = []
		fezList.fezzes.forEach {
			if let members = $0.members, members.postCount > members.readCount, !members.isMuted {
				newMsgFezzes.append($0)
			}
			else {
				noNewMsgFezzes.append($0)
			}
		}
		let allFezzes = newMsgFezzes + noNewMsgFezzes
		let ctx = try SeamailRootPageContext(req, fezList: fezList, fezzes: allFezzes)
		return try await req.view.render("Fez/seamails", ctx)
	}

	// GET /seamail/search
	//
	// Searches seamail. Passes through the search query. to "/api/v3/fez/joined"
	func seamailSearchHandler(_ req: Request) async throws -> View {
		let response = try await apiQuery(req, endpoint: "/fez/joined", query: [URLQueryItem(name: "type", value: "closed"),
				URLQueryItem(name: "type", value: "open")], passThroughQuery: true)
		let fezList = try response.content.decode(FezListData.self)
		let ctx = try SeamailRootPageContext(req, fezList: fezList, fezzes: fezList.fezzes)
		return try await req.view.render("Fez/seamails", ctx)
	}

	// GET /seamail/create
	//
	// Query Parameters:
	// * `?withuser=UUID` - prefills the participant list with the given user. Currently can only be applied once.
	// * `?foruser=NAME` - prefills "Post as Moderator" or "Post as TwitarrTeam" when creating from
	//   those mailboxes. Also returns to `/seamail?foruser=NAME` after a successful create.
	// * `?withsubject=STRING` - prefills the subject line.
	//
	// Shows the Create New Seamail page. This page lets you add users to the chat, and give the chat a subject and initial message.
	func seamailCreatePageHandler(_ req: Request) async throws -> View {
		var withUser: UserHeader?
		if let initialUser = req.query[UUID.self, at: "withuser"] {
			let response = try await apiQuery(req, endpoint: "/users/\(initialUser)")
			withUser = try response.content.decode(UserHeader.self)
		}

		struct SeamaiCreatePageContext: Encodable {
			var trunk: TrunkContext
			var post: MessagePostContext
			var withUser: UserHeader?
			var effectiveUser: String?
			var creatorUsername: String
			var moderatorUsername: String
			var twitarrTeamUsername: String
			var communitySupportUsername: String
			var withSubject: String

			init(_ req: Request, withUser: UserHeader?) throws {
				let mailbox = SeamailCreateMailbox(req)
				let (_, tab) = titleAndTab(for: req)
				trunk = .init(req, title: "New Seamail", tab: tab)
				self.withUser = withUser
				var post = MessagePostContext(forType: .seamail, foruser: mailbox.effectiveUser)
				post.formAction = mailbox.formAction
				post.postSuccessURL = mailbox.postSuccessURL
				self.post = post
				effectiveUser = mailbox.effectiveUser
				moderatorUsername = PrivilegedUser.moderator.rawValue
				twitarrTeamUsername = PrivilegedUser.TwitarrTeam.rawValue
				communitySupportUsername = PrivilegedUser.CommunitySupport.rawValue
				if mailbox.postAsCommunitySupport {
					creatorUsername = communitySupportUsername
				}
				else if mailbox.postAsTwitarrTeam {
					creatorUsername = twitarrTeamUsername
				}
				else if mailbox.postAsModerator {
					creatorUsername = moderatorUsername
				}
				else {
					creatorUsername = trunk.username
				}
				withSubject = req.query[String.self, at: "withsubject"] ?? ""
				post = .init(forType: .seamail)
			}
		}
		let ctx = try SeamaiCreatePageContext(req, withUser: withUser)
		return try await req.view.render("Fez/seamailCreate", ctx)
	}

	// GET /seamail/usernames/search/STRING
	//
	// Called by JS when searching for usernames to add to a seamail.
	func seamailUsernameAutocompleteHandler(_ req: Request) async throws -> Response {
		guard let searchString = req.parameters.get("searchString")?.percentEncodeFilePathEntry() else {
			throw "Missing search string"
		}
		let response = try await apiQuery(
			req,
			endpoint: "/users/match/allnames/\(searchString)",
			query: [URLQueryItem(name: "sort", value: "favorites")]
		)
		return try await response.encodeResponse(for: req)
	}

	// POST /seamail/create
	//
	// POSTs a seamail creation request.
	func seamailCreatePostHandler(_ req: Request) async throws -> Response {
		let user = try req.auth.require(UserCacheData.self)
		let formContent = try req.content.decode(SeamailCreateFormContent.self)
		// Catch the common validation errors here so the user gets a friendly message before we hit the API.
		guard formContent.subject.count > 0 else {
			throw Abort(.badRequest, reason: "Subject cannot be empty.")
		}
		guard formContent.postText.count > 0 else {
			throw Abort(.badRequest, reason: "First message cannot be empty.")
		}
		let lines = formContent.postText.replacingOccurrences(of: "\r\n", with: "\r").components(separatedBy: .newlines).count
		guard lines <= 25 else {
			throw Abort(.badRequest, reason: "Messages are limited to 25 lines of text.")
		}
		let participants = formContent.participants.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
		var allUsers = Set(participants)
		allUsers.insert(user.userID)
		guard allUsers.count >= 2 else {
			throw Abort(.badRequest, reason: "Seamail conversations require at least 2 users.")
		}

		let fezType = formContent.openchat == nil ? FezType.closed : FezType.open
		let postContentData = PostContentData(
			text: formContent.postText,
			images: [],
			postAsModerator: formContent.createdByModerator,
			postAsTwitarrTeam: formContent.createdByTwitarrTeam,
			postAsCommunitySupport: formContent.createdByCommunitySupport
		)
		let fezContent = FezContentData(
			fezType: fezType,
			title: formContent.subject,
			info: "",
			startTime: nil,
			endTime: nil,
			location: nil,
			minCapacity: 0,
			maxCapacity: 0,
			initialUsers: participants,
			createdByModerator: formContent.createdByModerator,
			createdByTwitarrTeam: formContent.createdByTwitarrTeam,
			createdByCommunitySupport: formContent.createdByCommunitySupport,
			firstPost: postContentData
		)
		let createResponse = try await apiQuery(req, endpoint: "/fez/create", method: .POST, encodeContent: fezContent)
		let mailbox = SeamailCreateMailbox(foruser: formContent.foruser ?? req.query[String.self, at: "foruser"])
		// Prefer the mailbox the user came from over any Location the API forwards.
		let encoded = try await createResponse.encodeResponse(for: req)
		encoded.headers.replaceOrAdd(name: .location, value: mailbox.postSuccessURL)
		return encoded
	}

	// GET /seamail/:seamail_ID
	// POST /seamail/:seamail_ID 		-- only used for cases where we create a chat but then the initial post fails
	//
	// Paginated.
	//
	// Shows a seamail thread. Participants up top, then a list of messages, then a form for composing.
	func seamailViewPageHandler(_ req: Request) async throws -> View {
		guard let fezID = req.parameters.get(fezIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw Abort(.badRequest, reason: "Missing fez_id")
		}
		let response = try await apiQuery(req, endpoint: "/fez/\(fezID)")
		let fez = try response.content.decode(FezData.self)
		guard fez.members != nil else {
			throw Abort(.forbidden, reason: "You are not a member of this seamail.")
		}
		struct SeamailThreadPageContext: Encodable {
			var trunk: TrunkContext
			var fez: FezData
			var oldPosts: [SocketFezPostData]
			var showDivider: Bool
			var newPosts: [SocketFezPostData]
			var post: MessagePostContext
			var socketURL: String
			var breadcrumbURL: String
			var paginator: PaginatorContext
			var breadcrumbTitle: String
			var canEditTitle: Bool
			var userID: UUID
			var reactionActionPrefix: String

			init(_ req: Request, fez: FezData) throws {
				let (title, tab) = titleAndTab(for: req, seamail: fez)
				trunk = .init(req, title: title, tab: tab)
				userID = trunk.userID
				reactionActionPrefix = fez.fezType.sitePostPath
				self.fez = fez
				oldPosts = []
				newPosts = []
				showDivider = false
				post = .init(forType: .seamailPost(fez), foruser: req.query[String.self, at: "foruser"])
				
				// Determine if user can edit title
				let isOwner = fez.owner.userID == trunk.userID
				var canEdit = isOwner
				
				if !isOwner {
					// Check if this is a privileged mailbox
					let ownerUsername = fez.owner.username.lowercased()
					if ownerUsername == PrivilegedUser.moderator.rawValue.lowercased() {
						canEdit = trunk.userIsMod
					}
					else if ownerUsername == PrivilegedUser.TwitarrTeam.rawValue.lowercased() {
						canEdit = trunk.userIsTwitarrTeam
					}
					else if ownerUsername == PrivilegedUser.THO.rawValue.lowercased() {
						canEdit = trunk.userIsTHO
					}
				}
				
				self.canEditTitle = canEdit
				if req.method == .POST, let formContent = try? req.content.decode(SeamailCreateFormContent.self) {
					post.messageText = formContent.postText
					post.postErrorString = "Created the chat, but was not able to post the initial message."
				}
				socketURL = "/seamail/\(fez.fezID)/socket"
				(breadcrumbTitle, _) = titleAndTab(for: req)
				breadcrumbURL = "/seamail"
				if let foruser = req.query[String.self, at: "foruser"],
					var comp = URLComponents(string: post.postSuccessURL)
				{
					comp.query = "foruser=\(foruser)"
					if let newstr = comp.string {
						post.postSuccessURL = newstr
					}
					socketURL.append("?foruser=\(foruser)")
					breadcrumbURL.append("?foruser=\(foruser)")
				}
				paginator = PaginatorContext(
					start: 0,
					total: 40,
					limit: 50,
					urlForPage: { pageIndex in
						"/seamail/\(fez.fezID)?start=\(pageIndex * 50)&limit=50"
					}
				)
				if let members = fez.members, let posts = members.posts, let paginator = members.paginator {
					for index in 0..<posts.count {
						let post = posts[index]
						if index + paginator.start < members.readCount {
							oldPosts.append(SocketFezPostData(post: post))
						}
						else {
							newPosts.append(SocketFezPostData(post: post))
						}
					}
					self.showDivider = oldPosts.count > 0 && newPosts.count > 0
					let limit = paginator.limit
					self.paginator = PaginatorContext(paginator) { pageIndex in
						"/seamail/\(fez.fezID)?start=\(pageIndex * limit)&limit=\(limit)"
					}
				}
			}
		}
		let ctx = try SeamailThreadPageContext(req, fez: fez)
		return try await req.view.render("Fez/seamailThread", ctx)
	}

	// GET /seamail/:seamail_ID/socket
	func shouldCreateMsgSocket(_ req: Request) async throws -> HTTPHeaders? {
		guard let paramVal = req.parameters.get(fezIDParam.paramString), let seamailID = UUID(uuidString: paramVal)
		else {
			throw Abort(.badRequest, reason: "Request parameter lfg_ID is missing.")
		}
		let response = try await apiQuery(req, endpoint: "/fez/\(seamailID)")
		let seamail = try response.content.decode(FezData.self)
		// Although moderators can see into any LFG chat, they can't get make a websocket for chats they aren't in.
		guard let _ = seamail.members else {
			return nil
		}
		return HTTPHeaders()
	}

	// WS /seamail/:seamail_ID/socket
	//
	// Takes the `foruser` parameter which is forwarded to `/api/v3/fez/:fez_ID`
	// - `?foruser=NAME` - Access the "moderator" or "twitarrteam" seamail accounts.
	//
	// Opens a WebSocket that receives updates on the given Seamail. This websocket is intended for use by the
	// web client and updates are in the form of HTML fragments.
	// There are no messages intended to be sent from the client of this socket. Although this socket sends HTML for
	// new posts to the client, new posts *created* by the client should use the regular POST method.
	func createMsgSocket(_ req: Request, _ ws: WebSocket) async {
		guard let user = try? req.auth.require(UserCacheData.self),
			let lfgID = req.parameters.get(fezIDParam.paramString, as: UUID.self)
		else {
			try? await ws.close()
			return
		}
		let userSocket = UserSocket(userID: user.userID, socket: ws, fezID: lfgID, htmlOutput: true)
		try? await req.webSocketStore.storeChatSocket(userSocket)

		ws.onClose.whenComplete { result in
			try? req.webSocketStore.removeChatSocket(userSocket)
		}
	}

	// POST /seamail/:seamail_ID/post
	//
	// Creates a new message in a seamail thread.
	func seamailThreadPostHandler(_ req: Request) async throws -> HTTPStatus {
		guard let fezID = req.parameters.get(fezIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw Abort(.badRequest, reason: "Missing fez_id")
		}
		let postStruct = try req.content.decode(MessagePostFormContent.self)
		let postContent = postStruct.buildPostContentData()
		try await apiQuery(req, endpoint: "/fez/\(fezID)/post", method: .POST, encodeContent: postContent)
		return .created
	}

	/// Adds the selected Unicode or custom emoji reaction to a Seamail post.
	func seamailPostReactHandler(_ req: Request) async throws -> FezPostData {
		return try await seamailPostReactionHandler(req, endpoint: "react")
	}

	/// Removes the selected Unicode or custom emoji reaction from a Seamail post.
	func seamailPostUnreactHandler(_ req: Request) async throws -> FezPostData {
		return try await seamailPostReactionHandler(req, endpoint: "unreact")
	}

	/// Forwards a Seamail reaction request from the site UI to the API.
	private func seamailPostReactionHandler(_ req: Request, endpoint: String) async throws -> FezPostData {
		guard let postID = req.parameters.get(postIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw Abort(.badRequest, reason: "Missing Seamail post ID")
		}
		let reaction = try req.content.decode(PostReactionData.self)
		let response = try await apiQuery(
			req,
			endpoint: "/fez/post/\(postID)/\(endpoint)",
			method: .POST,
			encodeContent: reaction
		)
		return try response.content.decode(FezPostData.self)
	}

	// POST /seamail/:seamail_ID/markRead
	//
	// Marks a seamail as read for the current user. Used by the live-message websocket JS to clear
	// unread state for posts that were already rendered into the page live.
	func seamailMarkReadPostHandler(_ req: Request) async throws -> HTTPStatus {
		guard let fezID = req.parameters.get(fezIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw Abort(.badRequest, reason: "Missing fez_id parameter.")
		}
		let response = try await apiQuery(req, endpoint: "/fez/\(fezID)/markRead", method: .POST)
		return response.status
	}

	// POST /seamail/mute/:seamail_ID
	//
	// Adds a seamail to the user's mute list.
	func seamailAddMutePostHandler(_ req: Request) async throws -> HTTPStatus {
		guard let fezID = req.parameters.get(fezIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw Abort(.badRequest, reason: "Missing fez_id parameter.")
		}
		try await apiQuery(req, endpoint: "/fez/\(fezID)/mute", method: .POST)
		return .created
	}

	// DELETE /seamail/mute/:seamail_ID
	//
	// Removes a seamail from the user's mute list.
	func seamailRemoveMutePostHandler(_ req: Request) async throws -> HTTPStatus {
		guard let fezID = req.parameters.get(fezIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw Abort(.badRequest, reason: "Missing fez_id parameter.")
		}
		try await apiQuery(req, endpoint: "/fez/\(fezID)/mute/remove", method: .POST)
		return .noContent
	}

	// POST /seamail/:seamail_ID/favorite
	//
	// Adds a seamail to the user's favorites list.
	func seamailAddFavoritePostHandler(_ req: Request) async throws -> HTTPStatus {
		guard let fezID = req.parameters.get(fezIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw Abort(.badRequest, reason: "Missing fez_id parameter.")
		}
		try await apiQuery(req, endpoint: "/fez/\(fezID)/favorite", method: .POST)
		return .created
	}

	// DELETE /seamail/:seamail_ID/favorite
	//
	// Removes a seamail from the user's favorites list.
	func seamailRemoveFavoritePostHandler(_ req: Request) async throws -> HTTPStatus {
		guard let fezID = req.parameters.get(fezIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw Abort(.badRequest, reason: "Missing fez_id parameter.")
		}
		try await apiQuery(req, endpoint: "/fez/\(fezID)/favorite/remove", method: .POST)
		return .noContent
	}

	// GET /seamail/:seamail_ID/edit
	//
	// Returns a view with a form for editing a seamail conversation.
	func seamailEditViewHandler(_ req: Request) async throws -> View {
		guard let fezID = req.parameters.get(fezIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw Abort(.badRequest, reason: "Invalid seamail ID")
		}
		let response = try await apiQuery(req, endpoint: "/fez/\(fezID)")
		let fez = try response.content.decode(FezData.self)
		struct SeamailEditPageContext: Encodable {
			var trunk: TrunkContext
			var fez: FezData
			var post: MessagePostContext

			init(_ req: Request, fez: FezData) throws {
				trunk = .init(req, title: "Edit Seamail", tab: .seamail)
				self.fez = fez
				self.post = .init(forType: .seamailEdit(fez))
			}
		}
		var ctx = try SeamailEditPageContext(req, fez: fez)
		if ctx.trunk.userID != fez.owner.userID {
			ctx.post.authorName = fez.owner.username
		}
		return try await req.view.render("Fez/seamailEdit", ctx)
	}

	// POST /seamail/:seamail_ID/edit
	//
	// Handles the POST that edits a seamail conversation.
	func seamailEditHandler(_ req: Request) async throws -> HTTPStatus {
		guard let fezID = req.parameters.get(fezIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw Abort(.badRequest, reason: "Invalid seamail ID")
		}
		let formStruct = try req.content.decode(MessagePostFormContent.self)
		guard let newTitle = formStruct.forumTitle else {
			throw Abort(.badRequest, reason: "No new title specified.")
		}
		
		// Get current fez data to preserve other fields
		let fezResponse = try await apiQuery(req, endpoint: "/fez/\(fezID)")
		let fez = try fezResponse.content.decode(FezData.self)
		
		// Create FezContentData with updated title, preserving all other fields
		let fezContent = FezContentData(
			fezType: fez.fezType,
			title: newTitle,
			info: fez.info,
			startTime: fez.startTime,
			endTime: fez.endTime,
			location: fez.location,
			minCapacity: fez.minParticipants,
			maxCapacity: fez.maxParticipants,
			initialUsers: []
		)
		
		try await apiQuery(req, endpoint: "/fez/\(fezID)/update", method: .POST, encodeContent: fezContent)
		return .created
	}
}

// Maps `foruser` onto the Post-as radios and, for seamail create, the form's success URL.
// Unrecognized or absent values leave both radios on "self" and return to the personal inbox.
struct SeamailCreateMailbox {
	var postAsModerator: Bool
	var postAsTwitarrTeam: Bool
	var postAsCommunitySupport: Bool
	var effectiveUser: String?
	var formAction: String
	var postSuccessURL: String

	init(_ req: Request) {
		self.init(foruser: req.query[String.self, at: "foruser"])
	}

	init(foruser: String?) {
		let param = foruser?.lowercased()
		postAsModerator = param == PrivilegedUser.moderator.queryParam
		postAsTwitarrTeam = param == PrivilegedUser.TwitarrTeam.queryParam
		postAsCommunitySupport = param == PrivilegedUser.CommunitySupport.queryParam
		if postAsCommunitySupport {
			effectiveUser = PrivilegedUser.CommunitySupport.queryParam
		}
		else if postAsTwitarrTeam {
			effectiveUser = PrivilegedUser.TwitarrTeam.queryParam
		}
		else if postAsModerator {
			effectiveUser = PrivilegedUser.moderator.queryParam
		}
		else {
			effectiveUser = nil
		}
		if let effectiveUser {
			formAction = "/seamail/create?foruser=\(effectiveUser)"
			postSuccessURL = "/seamail?foruser=\(effectiveUser)"
		}
		else {
			formAction = "/seamail/create"
			postSuccessURL = "/seamail"
		}
	}
}

// Returns the correct page title and tab name for the effective user.
// Fileprivate (instead of in an extension) because struct initializers can't access their containing object.
private func titleAndTab(for req: Request) -> (String, TrunkContext.Tab) {
	let effectiveUser = req.query[String.self, at: "foruser"]
	var title: String
	var tab: TrunkContext.Tab
	switch effectiveUser?.lowercased() {
	case "twitarrteam":
		title = "TwitarrTeam Seamail"
		tab = .admin
	case "moderator":
		title = "Moderator Seamail"
		tab = .moderator
	case PrivilegedUser.CommunitySupport.queryParam:
		title = "Community Support Seamail"
		tab = .communitySupport
	default:
		if req.url.path.contains("/privateevent") {
			title = "Private Events"
			tab = .home
		}
		else {
			title = "Seamail"
			tab = .seamail
		}
	}
	return (title, tab)
}

// This version of titleAndTab is for a single Seamail rather than the lists.
private func titleAndTab(for req: Request, seamail: FezData) -> (String, TrunkContext.Tab) {
	let title: String = "\(seamail.title) | Seamail"
	let tab: TrunkContext.Tab = .seamail
	return (title, tab)
}
