import Fluent
import FluentSQL
import Vapor

/// The collection of `/api/v3/forum/*` route endpoints and handler functions related
/// to forums.

struct ForumController: APIRouteCollection {

	/// Required. Registers routes to the incoming router.
	func registerRoutes(_ app: Application) throws {

		// convenience route group for all /api/v3/forum endpoints
		let forumRoutes = app.grouped("api", "v3", "forum")

		// Flex access endpoints
		let flexAuthGroup = forumRoutes.flexRoutes(feature: .forums)
		flexAuthGroup.get("categories", use: categoriesHandler)

		// Forum Route Group, requires token
		let tokenAuthGroup = forumRoutes.tokenRoutes(feature: .forums)

		// Categories
		tokenAuthGroup.get("categories", categoryIDParam, use: categoryForumsHandler)

		// Forums - CRUD first, then actions on forums
		tokenAuthGroup.on(.POST, "categories", categoryIDParam, "create", body: .collect(maxSize: ByteCount(value: Settings.shared.imageMaxBodySize)), use: forumCreateHandler)
		tokenAuthGroup.get(forumIDParam, use: forumThreadHandler)  // Returns a forum thread by ID
		tokenAuthGroup.get("post", postIDParam, "forum", use: postForumThreadHandler)  // Returns the forum a post is in.
		tokenAuthGroup.get("forevent", ":event_id", use: eventForumThreadHandler)  // Returns the forum for an event
		tokenAuthGroup.post(forumIDParam, "rename", ":new_name", use: forumRenameHandler)
		tokenAuthGroup.post(forumIDParam, "delete", use: forumDeleteHandler)
		tokenAuthGroup.delete(forumIDParam, use: forumDeleteHandler)
		tokenAuthGroup.post(forumIDParam, "report", use: forumReportHandler)
		tokenAuthGroup.post(forumIDParam, "markRead", use: forumMarkReadHandler)

		// 'Favorite' applies to forums, while 'Bookmark' is for posts
		tokenAuthGroup.get("favorites", use: favoritesHandler)
		tokenAuthGroup.post(forumIDParam, "favorite", use: favoriteAddHandler)
		tokenAuthGroup.post(forumIDParam, "favorite", "remove", use: favoriteRemoveHandler)
		tokenAuthGroup.delete(forumIDParam, "favorite", use: favoriteRemoveHandler)

		// Muted
		tokenAuthGroup.get("mutes", use: mutesHandler)
		tokenAuthGroup.post(forumIDParam, "mute", use: muteAddHandler)
		tokenAuthGroup.post(forumIDParam, "mute", "remove", use: muteRemoveHandler)
		tokenAuthGroup.delete(forumIDParam, "mute", use: muteRemoveHandler)

		// Pins
		tokenAuthGroup.post(forumIDParam, "pin", use: forumPinAddHandler)
		tokenAuthGroup.post(forumIDParam, "pin", "remove", use: forumPinRemoveHandler)
		tokenAuthGroup.delete(forumIDParam, "pin", use: forumPinRemoveHandler)
		tokenAuthGroup.get(forumIDParam, "pinnedposts", use: forumPinnedPostsHandler)

		tokenAuthGroup.get("search", use: forumSearchHandler)
		tokenAuthGroup.get("owner", use: ownerHandler)
		tokenAuthGroup.get("recent", use: recentsHandler)
		tokenAuthGroup.get("unread", use: unreadHandler)

		// Posts - CRUD first, then actions on posts
		tokenAuthGroup.on(.POST, forumIDParam, "create", body: .collect(maxSize: ByteCount(value: Settings.shared.imageMaxBodySize)), use: postCreateHandler)
		tokenAuthGroup.get("post", postIDParam, use: postHandler)
		tokenAuthGroup.on(.POST, "post", postIDParam, "update", body: .collect(maxSize: ByteCount(value: Settings.shared.imageMaxBodySize)), use: postUpdateHandler)
		tokenAuthGroup.post("post", postIDParam, "delete", use: postDeleteHandler)
		tokenAuthGroup.delete("post", postIDParam, use: postDeleteHandler)

		tokenAuthGroup.post("post", postIDParam, "react", use: postReactHandler)
		// Backward-compatible legacy reaction routes for LikeType clients.
		tokenAuthGroup.post("post", postIDParam, "laugh", use: postLaughHandler)
		tokenAuthGroup.post("post", postIDParam, "like", use: postLikeHandler)
		tokenAuthGroup.post("post", postIDParam, "love", use: postLoveHandler)
		tokenAuthGroup.post("post", postIDParam, "unreact", use: postUnreactHandler)
		tokenAuthGroup.delete("post", postIDParam, "laugh", use: postUnlaughHandler)
		tokenAuthGroup.delete("post", postIDParam, "like", use: postUnlikeHandler)
		tokenAuthGroup.delete("post", postIDParam, "love", use: postUnloveHandler)
		tokenAuthGroup.post("post", postIDParam, "report", use: postReportHandler)

		// Pins
		tokenAuthGroup.post("post", postIDParam, "pin", use: forumPostPinAddHandler)
		tokenAuthGroup.post("post", postIDParam, "pin", "remove", use: forumPostPinRemoveHandler)
		tokenAuthGroup.delete("post", postIDParam, "pin", use: forumPostPinRemoveHandler)

		// 'Favorite' applies to forums, while 'Bookmark' is for posts
		tokenAuthGroup.post("post", postIDParam, "bookmark", use: bookmarkAddHandler)
		tokenAuthGroup.post("post", postIDParam, "bookmark", "remove", use: bookmarkRemoveHandler)
		tokenAuthGroup.delete("post", postIDParam, "bookmark", use: bookmarkRemoveHandler)

		// ForumPost search. Takes a bunch of options.
		tokenAuthGroup.get("post", "search", use: postSearchHandler)
	}

	// MARK: - Open Access Handlers

	/// `GET /api/v3/forum/categories`
	///
	/// Retrieve a list of  forum `Category`s, sorted by access level and title. Access to certain categories is restricted to users of an appropriate
	/// access level, which implies those categories won't be shown if you don't provide a login token. Without a token, the 'accessible to anyone' categories
	/// are returned. You'll still need to be logged in to see the contents of the categories, or post, or do much anything else.
	///
	/// **URL Query Parameters:**
	/// - `?cat=UUID` Only return information about the given category. Will still return an array of `CategoryData`.
	///
	/// - Returns: An array of `CategoryData` containing all category IDs and titles. Or just the one, if you use the ?cat parameter.
	func categoriesHandler(_ req: Request) async throws -> [CategoryData] {
		var effectiveAccessLevel: UserAccessLevel = .unverified
		let user = req.auth.get(UserCacheData.self)
		if let user = user {
			effectiveAccessLevel = user.accessLevel
		}
		let categoryQuery = Category.query(on: req.db).categoryAccessFilter(for: user)
		if let catID = req.query[UUID.self, at: "cat"] {
			categoryQuery.filter(\.$id == catID)
		}
		let categories = try await categoryQuery.all()
		let sortedCats = categories.sorted {
			// Staff areas (the moderator forums, Community Support) come first, then everything else.
			if $0.isStaffCategory != $1.isStaffCategory {
				return $0.isStaffCategory
			}
			if $0.accessLevelToView != $1.accessLevelToView {
				return $0.accessLevelToView > $1.accessLevelToView
			}
			if $0.accessLevelToCreate != $1.accessLevelToCreate {
				return $0.accessLevelToCreate > $1.accessLevelToCreate
			}
			return $0.title < $1.title
		}
		// return as CategoryData
		return try sortedCats.map {
			// This instance of the paginator uses the Category.forumCount from the database
			// since we don't know what the user has requested yet. Used to be Category.numThreads.
			try CategoryData($0, restricted: $0.accessLevelToCreate > effectiveAccessLevel, paginator: Paginator(total: Int($0.forumCount), start: 0, limit: 50))
		}
	}

	// MARK: - tokenAuthGroup Handlers (logged in)
	// All handlers in this route group require a valid HTTP Bearer Authentication
	// header in the request.

	// MARK: Returns Forum Lists
	/// `GET /api/v3/forum/categories/:ID`
	///
	/// Retrieve a list of forums in the specifiec `Category`. Will not return forums created by blocked users.
	///
	/// **URL Query Parameters:**
	/// * `?sort=[create, update, title, event]` - Sort forums by `create` time, `update` time, or `title`, or the start time of their associated `Event`.
	/// * `?order=[ascending, descending]` - Specify a sort order. Omit this parameter to use the default ordering for the category type.
	/// Create and update return newest forums first. `event` is only valid for Event categories, is default for them, and returns forums in ascending event start time; secondary sort
	/// is alpha on event title. Categories may override the default with `defaultSort`.
	/// * `?start=INT` - The index into the sorted list of forums to start returning results. 0 for first item, which is the default.
	/// * `?limit=INT` - The max # of entries to return. Defaults to 50
	///
	/// beforedate and afterdate set the anchor point for returning threads. By default the anchor is 'newest create date'. When sorting on
	/// update time, these params may be used to ensure a series of calls see (mostly) contiguous resullts. As users keep posting
	/// to threads, the sorting for most recently updated threads is constantly changing. A paged UI, for example, may show N threads
	/// per page and use beforedate/afterdate as the user moves between pages to ensure continuity.
	/// When sorting on update time, afterdate and beforedate operate on the threads' update time. Create and Alpha sort use create time.
	/// These options are mutally exclusive; if both are present, beforeDate will be used.
	/// * `?afterdate=DATE` -
	/// * `?beforedate=DATE` -
	///
	/// With no parameters, uses the category default sort, or event sorting for event categories and update sorting otherwise.
	///
	/// If you want to ensure you have all the threads in a category, you can sort by create time and ask for threads newer than
	/// the last time you asked. If you want to update last post times and post counts, you can sort by update time and get the
	/// latest updates.
	///
	/// - Throws: 404 error if the category ID is not valid.
	/// - Returns: `CategoryData` containing category forums.
	func categoryForumsHandler(_ req: Request) async throws -> CategoryData {
		let cacheUser: UserCacheData = try req.auth.require(UserCacheData.self)
		let pagination = Pagination(on: req, maxPageSize: Settings.shared.maximumForums)
		let category = try await Category.findFromParameter(categoryIDParam, on: req)
		try guardUserCanAccessCategory(cacheUser, category: category)
		// remove blocks from results, unless it's an admin category
		let blocked = category.accessLevelToCreate.hasAccess(.moderator) ? [] : cacheUser.getBlocks()
		// sort user categories
		let countQuery = try Forum.query(on: req.db)
			.filter(\.$category.$id == category.requireID())
			.filter(\.$creator.$id !~ blocked)
			.join(ForumReaders.self, on: \Forum.$id == \ForumReaders.$forum.$id, method: .left)
			.join(
				Forum.self,
				ForumReaders.self,
				on: .custom(
					#"AND "\#(ForumReaders.schema)"."\#(ForumReaders().$user.$id.key)" = '\#(cacheUser.userID)'"#
				)
			)
			// User muting of a forum should take sort precedence over pinning.
			// They explicitly don't want to see it, so don't shove it in their face.
			// Not relevany anymore, but for anyone reading this in the future:
			// Nullibility influences sort order.
			.sort(ForumReaders.self, \.$isMuted, .descending)
			.sort(Forum.self, \.$pinned, .descending)
		if category.isEventCategory {
			_ = countQuery.join(child: \.$scheduleEvent, method: .left)
			// https://github.com/jocosocial/swiftarr/issues/199
			// .withDeleted() applies to the entire query, not just the joined table.
			// So simply slapping that on there would continue to display deleted Forums
			// in the list which is not good. The group filter afterwards mimicks the
			// behavior that Fluent defaults to when filtering soft-deleted data.
			.withDeleted()
			.group(.or) { group in 
				group.filter(\.$deletedAt == nil).filter(\.$deletedAt > Date())
			}
		}
		var dateFilterUsesUpdate = false
		let orderDirection = req.orderDirection()
		let requestedSort = req.query[String.self, at: "sort"].flatMap(ForumSort.init(rawValue:))
		let sort = requestedSort ?? category.defaultSort ?? (category.isEventCategory ? .event : .update)
		switch sort {
		case .create: _ = countQuery.sort(\.$createdAt, orderDirection ?? .descending)
		case .title: _ = countQuery.sort(.custom("lower(\"forum\".\"title\")"), orderDirection ?? .ascending)
		case .update:
			_ = countQuery.sort(\.$lastPostTime, orderDirection ?? .descending)
			dateFilterUsesUpdate = true
		case .event:
			guard category.isEventCategory else {
				throw Abort(.badRequest, reason: "Event sorting is only available for event categories.")
			}
			// Sort by event start time, then event title.
			_ = countQuery.sort(Event.self, \Event.$startTime, orderDirection ?? .ascending)
				.sort(Event.self, \Event.$title, orderDirection ?? .ascending)
		}
		if let beforeDate = req.query[Date.self, at: "beforedate"] {
			if dateFilterUsesUpdate {
				countQuery.filter(\.$lastPostTime < beforeDate)
			}
			else {
				countQuery.filter(\.$createdAt < beforeDate)
			}
		}
		else if let afterDate = req.query[Date.self, at: "afterdate"] {
			if dateFilterUsesUpdate {
				countQuery.filter(\.$lastPostTime > afterDate)
			}
			else {
				countQuery.filter(\.$createdAt > afterDate)
			}
		}
		let forumsQuery = countQuery.copy().range(pagination.range)
		let forums = try await forumsQuery.all()
		// We store the number of threads in a category in the database via Category.forumCount.
		// But this is global and doesn't account for users blocks. For the purposes of Pagination
		// we use the number of results from the query as the "forum count".
		let forumCount = try await countQuery.count()
		let forumList = try await buildForumListData(forums, on: req, user: cacheUser)
		return try CategoryData(
			category,
			restricted: category.accessLevelToCreate > cacheUser.accessLevel,
			paginator: Paginator(total: forumCount, start: pagination.start, limit: pagination.limit),
			forumThreads: forumList
		)
	}

	/// `GET /api/v3/forum/search`
	///
	/// Retrieve all `Forum`s in all categories that match the specified criteria. Results will be sorted by most recent post time by default..
	/// Does not return results from categories for which the user does not have access.
	///
	/// **URL Query Parameters**:
	/// * `?search=STRING` - Matches forums with STRING in their title.
	/// * `?category=UUID` - Limit results to forums in given category. Adding this multiple times ORs all categories together
	/// * `?creatorself` - Matches forums created by the current user..
	/// * `?creator=STRING` - Matches forums created by the given username. Adding this multiple times ORs all forum creators together
	/// * `?creatorid=UUID` - Matches forums created by the given userID. Adding this multiple times ORs all forum creators together
	/// * `?favorite` - Limit results to forums that are favorited by the current user.
	/// * `?mute` - Limit results to forums that are muted by the current user.
	/// * `?searchposts=STRING` - Matches FORUMS where any post in the forum contains the given search string.
	/// * `?unread` - Limit resuts to forums that have posts the current user hasn't read
	/// * `?posted` - Matches forums where the current user posted.
	/// 
	/// * `?start=INT` - The index into the array of forums to start returning results. 0 for first forum.
	/// * `?limit=INT` - The max # of entries to return. Defaults to 50. Clamped to a max value set in Settings.
	/// * `?sort=[create, update, title]` - Sort forums by `create`, `update`, or `title`. Create and update return newest forums first.\
	/// * `?order=[ascending, descending]` - Specify a sort order. Omit this parameter to use the default ordering.
	///
	///
	/// - Parameter searchString: In the URL path.
	/// - Returns: A `ForumSearchData` containing all matching forums.
	func forumSearchHandler(_ req: Request) async throws -> ForumSearchData {
		struct QueryStruct: Content {
			var search: String?
			var category: [UUID]?
			var creatorself: Bool?
			var creator: [String]?
			var creatorid: [UUID]?
			var favorite: Bool?
			var mute: Bool?
			var searchposts: String?
			var unread: Bool?
			var posted: Bool?
			var start: Int?
			var limit: Int?
			var sort: String?
			var order: String?

			var pagination: Pagination {
				return Pagination(start: start, limit: limit, maxPageSize: Settings.shared.maximumForums)
			}
			
			mutating func afterDecode() throws {
				search = search?.escapedForSQLWildcards()
				if let search = search, search.isEmpty {
					throw Abort(.badRequest, reason: "Search string, while optional, must not be empty if it exists.")
				}
				searchposts = searchposts?.escapedForSQLWildcards()
				if let searchposts = searchposts, searchposts.isEmpty {
					throw Abort(.badRequest, reason: "Search string, while optional, must not be empty if it exists.")
				}
			}
		}
		let cacheUser = try req.auth.require(UserCacheData.self)
		var urlQuery = try req.query.decode(QueryStruct.self)
		let pagination = urlQuery.pagination
		// Vapor/URLEncodedForm/URLEncodedFormDecoder.swift doesn't seem to want to decode 'flag' URL query params into structs.
		// Because of that, we have to do this to set the values. See https://github.com/vapor/vapor/issues/3163
		urlQuery.creatorself = req.query[Bool.self, at: "creatorself"]
		urlQuery.favorite = req.query[Bool.self, at: "favorite"]
		urlQuery.mute = req.query[Bool.self, at: "mute"]
		urlQuery.unread = req.query[Bool.self, at: "unread"]
		urlQuery.posted = req.query[Bool.self, at: "posted"]
		// Searches need to actually include a filter criteria; else this method just returns all the forums
		guard urlQuery.search != nil || urlQuery.category != nil || urlQuery.creatorself == true || urlQuery.creator != nil || 
				urlQuery.creatorid != nil || urlQuery.favorite == true || urlQuery.mute == true || urlQuery.searchposts != nil || 
				urlQuery.unread == true || urlQuery.posted == true else {
			throw Abort(.badRequest, reason: "Search request must contain at least one search option. You have to filter on something.")
		}
			
		let countQuery = Forum.query(on: req.db)
				.filter(\.$creator.$id !~ cacheUser.getBlocks())
				.categoryAccessFilter(for: cacheUser)
		if let search = urlQuery.search {
			countQuery.fullTextFilter(\.$title, search)
		}
		if let categoryFilter = urlQuery.category {
			// categoryAccessFilter() ensures that the Category is joined into the query.
			countQuery.filter(Category.self, \.$id ~~ categoryFilter)
		}
		if urlQuery.creatorself == true {
			countQuery.filter(\.$creator.$id == cacheUser.userID)
		}
		var creatorIDFilter: [UUID] = urlQuery.creatorid ?? []
		if let creatorNames = urlQuery.creator, !creatorNames.isEmpty {
			let creatingUsers = req.userCache.getUsers(usernames: creatorNames)
			guard creatingUsers.count == creatorNames.count else {
				throw Abort(.badRequest, reason: "No user with username: \(creatorNames).")
			}
			creatorIDFilter.append(contentsOf: creatingUsers.map { $0.userID })
		}
		if !creatorIDFilter.isEmpty {
			countQuery.filter(\.$creator.$id ~~ creatorIDFilter)
		}
		if urlQuery.favorite == true || urlQuery.mute == true {			
			countQuery.join(ForumReaders.self, on: \Forum.$id == \ForumReaders.$forum.$id)
					.filter(ForumReaders.self, \.$user.$id == cacheUser.userID)
			if urlQuery.favorite == true {
				countQuery.filter(ForumReaders.self, \.$isFavorite == true)
			}
			if urlQuery.mute == true {
				countQuery.filter(ForumReaders.self, \.$isMuted == true)
			}
		}
		if urlQuery.searchposts != nil || urlQuery.posted == true  {
			countQuery.join(ForumPost.self, on: \Forum.$id == \ForumPost.$forum.$id)
			if let search = urlQuery.searchposts  {
				countQuery.fullTextFilter(ForumPost.self, \.$text, search)
			}
			if urlQuery.posted == true {
				countQuery.filter(ForumPost.self, \ForumPost.$author.$id == cacheUser.userID)
			}
		}
		if urlQuery.unread == true {
			countQuery.joinWithFilter(method: .left, from: \Forum.$id, to: \ForumReaders.$forum.$id, otherFilters: 
					[.value(.path(ForumReaders.path(for: \.$user.$id), schema: ForumReaders.schema), .equal, .bind(cacheUser.userID))])
					.group(.or) { (or) in
						or.filter(ForumReaders.self, \.$lastPostReadID == nil)
						or.filter(\Forum.$lastPostID != \ForumReaders.$lastPostReadID)
					}
		}
		// get forums and total forum count, turn into [ForumListData] and then insert into ForumSearchData
		let forumCount = try await countQuery.count()
		let orderDirection = req.orderDirection();
		let forumQuery = countQuery.copy().range(pagination.range).join(child: \.$scheduleEvent, method: .left)
		switch req.query[String.self, at: "sort"].flatMap(ForumSort.init(rawValue:)) {
			case .create: _ = forumQuery.sort(\.$createdAt, orderDirection ?? .descending)
			case .title: _ = forumQuery.sort(.custom("lower(\"forum\".\"title\")"), orderDirection ?? .ascending)
			default: _ = forumQuery.sort(\.$lastPostTime, orderDirection ?? .descending)
		}
		let forums = try await forumQuery.all()
		let forumList = try await buildForumListData(forums, on: req, user: cacheUser)
		return ForumSearchData(
			paginator: Paginator(total: forumCount, start: pagination.start, limit: pagination.limit),
			forumThreads: forumList
		)
	}

	/// `GET /api/v3/forum/owner`
	///
	/// Retrieve a list of all `Forum`s created by the user. Default is to be sorted by title.
	///
	/// **URL Query Parameters**:
	/// * `?cat=CATEGORY_ID` - Limit returned list to forums in the given category (that were also created by the current user).
	/// * `?sort=[create, update, title]` - Sort forums by `create`, `update`, or `title`. Create and update return newest forums first.
	/// * `?order=[ascending, descending]` - Specify a sort order. Omit this parameter to use the default ordering.
	/// * `?start=INT` - The index into the array of forums to start returning results. 0 for first forum.
	/// * `?limit=INT` - The max # of entries to return. Defaults to 50. Clamped to a max value set in Settings.
	///
	/// - Returns: A `ForumSearchData` containing all forums created by the user.
	func ownerHandler(_ req: Request) async throws -> ForumSearchData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let pagination = Pagination(on: req, maxPageSize: Settings.shared.maximumForums)
		let countQuery = Forum.query(on: req.db).filter(\.$creator.$id == cacheUser.userID)
			.categoryAccessFilter(for: cacheUser)
		if let cat = req.query[UUID.self, at: "cat"] {
			countQuery.filter(\.$category.$id == cat)
		}
		let forumCount = try await countQuery.count()
		let orderDirection = req.orderDirection();
		let forumQuery = countQuery.copy().range(pagination.range).join(child: \.$scheduleEvent, method: .left)
		switch req.query[String.self, at: "sort"].flatMap(ForumSort.init(rawValue:)) {
		case .create: _ = forumQuery.sort(\.$createdAt, orderDirection ?? .descending)
		case .update: _ = forumQuery.sort(\.$lastPostTime, orderDirection ?? .descending)
		default: _ = forumQuery.sort(.custom("lower(forum.title)"), orderDirection ?? .ascending)
		}
		async let forums = try forumQuery.all()
		let forumList = try await buildForumListData(forums, on: req, user: cacheUser)
		return ForumSearchData(
			paginator: Paginator(total: forumCount, start: pagination.start, limit: pagination.limit),
			forumThreads: forumList
		)
	}

	/// `GET /api/v3/forum/favorites`
	///
	/// Retrieve the `Forum`s the user has favorited.
	///
	/// **URL Query Parameters**:
	/// * `?cat=CATEGORY_ID` - Only show favorites in the given category
	/// * `?sort=STRING` - Sort forums by `create`, `update`, or `title`. Create and update return newest forums first. `update` is the default.
	/// * `?order=[ascending, descending]` - Specify a sort order. Omit this parameter to use the default ordering.
	/// * `?start=INT` - The index into the sorted list of forums to start returning results. 0 for first item, which is the default.
	/// * `?limit=INT` - The max # of entries to return. Defaults to 50
	///
	/// - Returns: A `ForumSearchData` containing the user's favorited forums.
	func favoritesHandler(_ req: Request) async throws -> ForumSearchData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let pagination = Pagination(on: req, maxPageSize: Settings.shared.maximumForums)
		let countQuery = Forum.query(on: req.db).filter(\.$creator.$id !~ cacheUser.getBlocks())
			.categoryAccessFilter(for: cacheUser)
			.join(ForumReaders.self, on: \Forum.$id == \ForumReaders.$forum.$id)
			.filter(ForumReaders.self, \.$user.$id == cacheUser.userID)
			.filter(ForumReaders.self, \.$isFavorite == true)
		if let cat = req.query[UUID.self, at: "cat"] {
			countQuery.filter(\.$category.$id == cat)
		}
		let forumCount = try await countQuery.count()
		let orderDirection = req.orderDirection()
		let forumQuery = countQuery.copy().range(pagination.range).join(child: \.$scheduleEvent, method: .left)
		switch req.query[String.self, at: "sort"].flatMap(ForumSort.init(rawValue:)) {
		case .create: _ = forumQuery.sort(\.$createdAt, orderDirection ?? .descending)
		case .title: _ = forumQuery.sort(.custom("lower(\"forum\".\"title\")"), orderDirection ?? .ascending)
		default: _ = forumQuery.sort(\.$lastPostTime, orderDirection ?? .descending)
		}
		async let forums = try forumQuery.all()
		let forumList = try await buildForumListData(forums, on: req, user: cacheUser, forceIsFavorite: true)
		return ForumSearchData(
			paginator: Paginator(total: forumCount, start: pagination.start, limit: pagination.limit),
			forumThreads: forumList
		)
	}

	/// `GET /api/v3/forum/mutes`
	///
	/// Retrieve the `Forum`s the user has muted.
	///
	/// **URL Query Parameters**:
	/// * `?cat=CATEGORY_ID` - Only show favorites in the given category
	/// * `?sort=STRING` - Sort forums by `create`, `update`, or `title`. Create and update return newest forums first. `update` is the default.
	/// * `?order=[ascending, descending]` - Specify a sort order. Omit this parameter to use the default ordering.
	/// * `?start=INT` - The index into the sorted list of forums to start returning results. 0 for first item, which is the default.
	/// * `?limit=INT` - The max # of entries to return. Defaults to 50
	///
	/// - Returns: A `ForumSearchData` containing the user's muted forums.
	func mutesHandler(_ req: Request) async throws -> ForumSearchData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let pagination = Pagination(on: req, maxPageSize: Settings.shared.maximumForums)
		let countQuery = Forum.query(on: req.db).filter(\.$creator.$id !~ cacheUser.getBlocks())
			.categoryAccessFilter(for: cacheUser)
			.join(ForumReaders.self, on: \Forum.$id == \ForumReaders.$forum.$id)
			.filter(ForumReaders.self, \.$user.$id == cacheUser.userID)
			.filter(ForumReaders.self, \.$isMuted == true)
		if let cat = req.query[UUID.self, at: "cat"] {
			countQuery.filter(\.$category.$id == cat)
		}
		let forumCount = try await countQuery.count()
		let orderDirection = req.orderDirection()
		let forumQuery = countQuery.copy().range(pagination.range).join(child: \.$scheduleEvent, method: .left)
		switch req.query[String.self, at: "sort"].flatMap(ForumSort.init(rawValue:)) {
		case .create: _ = forumQuery.sort(\.$createdAt, orderDirection ?? .descending)
		case .title: _ = forumQuery.sort(.custom("lower(\"forum\".\"title\")"), orderDirection ?? .ascending)
		default: _ = forumQuery.sort(\.$lastPostTime, orderDirection ?? .descending)
		}
		async let forums = try forumQuery.all()
		let forumList = try await buildForumListData(forums, on: req, user: cacheUser, forceIsMuted: true)
		return ForumSearchData(
			paginator: Paginator(total: forumCount, start: pagination.start, limit: pagination.limit),
			forumThreads: forumList
		)
	}

	/// `GET /api/v3/forum/unread`
	///
	/// Retrieve the `Forum`s the user has not read.
	///
	/// **URL Query Parameters**:
	/// * `?cat=CATEGORY_ID` - Only show favorites in the given category
	/// * `?sort=STRING` - Sort forums by `create`, `update`, or `title`. Create and update return newest forums first. `update` is the default.
	/// * `?order=[ascending, descending]` - Specify a sort order. Omit this parameter to use the default ordering.
	/// * `?start=INT` - The index into the sorted list of forums to start returning results. 0 for first item, which is the default.
	/// * `?limit=INT` - The max # of entries to return. Defaults to 50
	///
	/// - Returns: A `ForumSearchData` containing the user's muted forums.
	func unreadHandler(_ req: Request) async throws -> ForumSearchData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let pagination = Pagination(on: req, maxPageSize: Settings.shared.maximumForums)
		// https://github.com/jocosocial/swiftarr/issues/217
		// Lots of swearing, source code reading, and AI hallucinations went into the crafting of this
		// join. Unfortunately we can't do:
		//   .join(ForumReaders.self, on: \Forum.$id == \ForumReaders.$forum.$id && \ForumReaders.$user.$id == cacheUser.userID, method: .left)
		// because we get an error that:
		//   binary operator '&&' cannot be applied to operands of type 'ComplexJoinFilter' and 'ModelValueFilter<ForumReaders>'
		// which is very sad. The resultant SQL should read something like:
		//   ... LEFT JOIN "forum+readers" ON "forum"."id"="forum+readers"."forum" AND "forum+readers"."user"='$' WHERE ...
		let joinFilters: [DatabaseQuery.Filter] = [
			.field(.path(Forum.path(for: \.$id), schema: Forum.schema), .equal, .path(ForumReaders.path(for: \.$forum.$id), schema: ForumReaders.schema)),
			.value(.path(ForumReaders.path(for: \.$user.$id), schema: ForumReaders.schema), .equal, .bind(cacheUser.userID))
		]
		let countQuery = Forum.query(on: req.db).filter(\.$creator.$id !~ cacheUser.getBlocks())
			.categoryAccessFilter(for: cacheUser)	
			.join(ForumReaders.self, joinFilters, method: .left)
			.group(.or) { (or) in
				or.filter(ForumReaders.self, \.$isMuted == nil)
				or.filter(ForumReaders.self, \.$isMuted == false)
			}
			.group(.or) { (or) in
				or.filter(ForumReaders.self, \.$lastPostReadID == nil)
				or.filter(\Forum.$lastPostID != \ForumReaders.$lastPostReadID)
			}
		if let cat = req.query[UUID.self, at: "cat"] {
			countQuery.filter(\.$category.$id == cat)
		}
		let forumCount = try await countQuery.count()
		let orderDirection = req.orderDirection()
		let forumQuery = countQuery.copy().range(pagination.range).join(child: \.$scheduleEvent, method: .left)
		switch req.query[String.self, at: "sort"].flatMap(ForumSort.init(rawValue:)) {
		case .create: _ = forumQuery.sort(\.$createdAt, orderDirection ?? .descending)
		case .title: _ = forumQuery.sort(.custom("lower(\"forum\".\"title\")"), orderDirection ?? .ascending)
		default: _ = forumQuery.sort(\.$lastPostTime, orderDirection ?? .descending)
		}
		let forums = try await forumQuery.all()
		let forumList = try await buildForumListData(forums, on: req, user: cacheUser)
		return ForumSearchData(
			paginator: Paginator(total: forumCount, start: pagination.start, limit: pagination.limit),
			forumThreads: forumList
		)
	}

	/// `GET /api/v3/forum/recent`
	///
	/// Retrieve the `Forum`s the user has recently visited. Results are sorted by most recent time each forum was visited.
	///
	/// **URL Query Parameters**:
	/// * `?start=INT` - The index into the sorted list of forums to start returning results. 0 for first item, which is the default.
	/// * `?limit=INT` - The max # of entries to return. Defaults to 50
	///
	/// - Returns: A `ForumSearchData` containing the user's favorited forums.
	func recentsHandler(_ req: Request) async throws -> ForumSearchData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let pagination = Pagination(on: req, maxPageSize: Settings.shared.maximumForums)
		let countQuery = Forum.query(on: req.db).filter(\.$creator.$id !~ cacheUser.getBlocks())
				.categoryAccessFilter(for: cacheUser)
				.join(ForumReaders.self, on: \Forum.$id == \ForumReaders.$forum.$id)
				.filter(ForumReaders.self, \.$user.$id == cacheUser.userID)
		let forumCount = try await countQuery.count()
		let rangeQuery = countQuery.copy().range(pagination.range)
				.sort(ForumReaders.self, \.$updatedAt, .descending)
				.join(child: \.$scheduleEvent, method: .left)
		let forums = try await rangeQuery.all()
		let forumList = try await buildForumListData(forums, on: req, user: cacheUser, forceIsFavorite: false)
		return ForumSearchData(
			paginator: Paginator(total: forumCount, start: pagination.start, limit: pagination.limit),
			forumThreads: forumList
		)
	}

	// MARK: Returns Posts
	/// `GET /api/v3/forum/ID`
	///
	/// Retrieve a `Forum` with all its `ForumPost`s. Content from blocked or muted users,
	/// or containing user's muteWords, is not returned. Posts are always sorted by creation time.
	///
	/// **URL Query Parameters:**
	/// * `?start=INT` - The index into the array of posts to start returning results. 0 for first post. Not compatible with `startPost`.
	/// * `?startPost=INT` - PostID of a post in the thread.  Acts as if `start` had been used with the index of this post within the thread.
	/// * `?limit=INT` - The max # of entries to return. Defaults to 50. Clamped to a max value set in Settings.
	///
	/// The first post in the result `posts` array (assuming it isn't blocked/muted) will be, in priority order:
	/// 1. The `start`-th post in the thread (first post has index 0).
	/// 2. The post with id of `startPost`
	/// 3. The page of thread posts (with `limit` as pagesize) that contains the last post read by the user.
	/// 4. The first post in the thread.
	///
	/// Start and Limit may not take all of the forum post filters into account, meaning you may receive fewer posts than requested even if your response doesn't include the last post.
	/// When asking for e.g. the first 50 posts in a thread you may only receive 46 posts, as 4 posts in that batch were filtered out after the database query.
	/// To continue reading the thread, ask to start with post 50 (not post 47)--you'll receive however many posts are viewable by the user in the range 50...99 .
	/// Doing it this way makes Forum read counts invariant to blocks--if a user reads a forum, then blocks a user, then
	/// comes back to the forum, they should come back to the same place they were in previously.
	///
	/// - Parameter forumID: in URL path
	/// - Throws: 404 error if the forum is not available.
	/// - Returns: `ForumData` containing the forum's metadata and posts.
	func forumThreadHandler(_ req: Request) async throws -> ForumData {
		let user = try req.auth.require(UserCacheData.self)
		let forum = try await Forum.findFromParameter(forumIDParam, on: req) { query in
			query.with(\.$category)
		}
		try guardUserCanAccessCategory(user, category: forum.category)
		return try await buildForumData(forum, on: req)
	}

	/// `GET /api/v3/forum/post/ID/forum`
	///
	/// Retrieve the `ForumData` of the specified `ForumPost`'s parent `Forum`.
	///
	/// **URL Query Parameters**:
	/// * `?start=INT` - The index into the array of posts to start returning results. 0 for first post.
	/// * `?limit=INT` - The max # of entries to return. Defaults to 50. Clamped to a max value set in Settings.
	///
	/// The first post in the result `posts` array (assuming it isn't blocked/muted) will be, in priority order:
	/// 	- The `start`-th post in the thread (first post has index 0).
	/// 	- The post with ID given by the `ID` path parameter
	///
	/// Start and Limit do not take blocks and mutes into account, matching the behavior of the totalPosts values. Instead, when asking for e.g. the first 50 posts in a thread,
	/// you may only receive 46 posts, as 4 posts in that batch were blocked/muted. To continue reading the thread, ask to start with post 50 (not post 47)--you'll receive however
	/// many posts are viewable by the user in the range 50...99 . Doing it this way makes Forum read counts invariant to blocks--if a user reads a forum, then blocks a user, then
	/// comes back to the forum, they should come back to the same place they were in previously.
	///
	/// - Parameter postID: In the URL path.
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `ForumData` containing the post's parent forum.
	func postForumThreadHandler(_ req: Request) async throws -> ForumData {
		let user = try req.auth.require(UserCacheData.self)
		let post = try await ForumPost.findFromParameter(postIDParam, on: req) { query in
			query.with(\.$forum) { forum in
				forum.with(\.$category)
			}
		}
		guard let forum = post.$forum.value else {
			throw Abort(.internalServerError, reason: "Could not find the forum containing this forum post.")
		}
		try guardUserCanAccessCategory(user, category: post.forum.category)
		return try await buildForumData(forum, on: req, startPostID: post.requireID())
	}

	/// `GET /api/v3/forum/forevent/ID`
	///
	/// Retrieve the `Forum` associated with an `Event`, with its `ForumPost`s. Content from
	/// blocked or muted users, or containing user's muteWords, is not returned.
	///
	/// **URL Query Parameters**:
	/// * `?start=INT` - The index into the array of posts to start returning results. 0 for first post. Default is the last post the user read, rounded down to a multiple of `limit`.
	/// * `?limit=INT` - The max # of entries to return. Defaults to 50. Clamped to a max value set in Settings.
	///
	/// - Parameter eventID: In the URL path.
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `ForumData` containing the forum's metadata and all posts.
	func eventForumThreadHandler(_ req: Request) async throws -> ForumData {
		let user = try req.auth.require(UserCacheData.self)
		let event = try await Event.findFromParameter("event_id", on: req) { query in
			query.with(\.$forum) { forum in
				forum.with(\.$category)
			}
		}
		guard let forum = event.forum else {
			throw Abort(.internalServerError, reason: "event has no forum")
		}
		try guardUserCanAccessCategory(user, category: forum.category)
		return try await buildForumData(forum, on: req)
	}

	/// `GET /api/v3/forum/post/ID`
	///
	/// Retrieve the specified `ForumPost` with full reaction data.
	///
	/// - Parameter postID: In the URL path.
	/// - Throws: 404 error if the post is not available.
	/// - Returns: `PostDetailData` containing the specified post.
	func postHandler(_ req: Request) async throws -> PostDetailData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let post = try await ForumPost.findFromParameter(postIDParam, on: req) { query in
			query.with(\.$forum) { forum in
				forum.with(\.$category)
			}
		}
		try guardUserCanAccessCategory(cacheUser, category: post.forum.category)
		if cacheUser.getBlocks().contains(post.$author.id) || cacheUser.getMutes().contains(post.$author.id)
			|| post.containsMutewords(using: cacheUser.mutewords ?? [])
		{
			throw Abort(.notFound, reason: "post is not available")
		}
		// get bookmark state and grouped reactions
		let postLikes = try await PostLikes.query(on: req.db).filter(\.$post.$id == post.requireID()).all()
		let snapshot = try await PostReactionBuilder.forum(postIDs: [post.requireID()], hiding: cacheUser.getBlocks(),
			on: req)[post.requireID()] ?? .init()
		let reactions = snapshot.reactions
		var isFavorite = false
		for postLike in postLikes {
			if postLike.isFavorite && postLike.$user.id == cacheUser.userID {
				isFavorite = true
			}
		}
		// init return struct. Editors (moderators) see the real text/images of quarantined posts so
		// that editing one preserves its images instead of wiping them; matches ModerationController.
		var postDetailData = try PostDetailData(
			post: post,
			author: req.userCache.getHeader(post.$author.id),
			overrideQuarantine: cacheUser.accessLevel.canEditOthersContent()
		)
		postDetailData.isBookmarked = isFavorite
		postDetailData.userLike = ReactionData.legacyLikeType(in: reactions, for: cacheUser.userID)
		postDetailData.laughs = ReactionData.users(in: reactions, for: .laugh)
		postDetailData.likes = ReactionData.users(in: reactions, for: .like)
		postDetailData.loves = ReactionData.users(in: reactions, for: .love)
		postDetailData.reactions = reactions
		postDetailData.reactionRevision = snapshot.revision
		return postDetailData
	}

	/// `GET /api/v3/forum/post/search`
	///
	/// Search all `ForumPost`s that match the filters given in the URL query parameters:
	///
	/// **URL Query Parameters**:
	/// * `?search=STRING` - Matches posts whose text contains the given search string.
	/// * `?hashtag=STRING` - Matches posts whose text contains the given #hashtag. The leading # is optional in the query parameter.
	/// * `?mentionname=STRING` - Matches posts whose text contains a @mention of the given username. The leading @ is optional in the query parameter.
	/// * `?mentionid=UUID` - Matches posts whose text contains a @mention of the user with the given userID. Do not prefix userID with @.
	/// * `?mentionself=true` - Matches posts whose text contains a @mention of the current user.
	/// * `?ownreacts=true` - Matches posts the current user has reacted to.
	/// * `?byself=true` - Matches posts the current user authored.
	/// * `?bookmarked=true` - Matches posts the user has bookmarked.
	/// * `?creatorid=STRING` - Matches posts created by the given userID.
	///
	/// Additionally, you can constrain results to either posts in a specific category, or a specific forum. If both are specified, forum is ignored.
	/// * `?forum=UUID` - Confines the search to posts in the given forum thread.
	/// * `?category=UUID` - Confines the search to posts in the given forum category.
	///
	/// While `mentionname` does not test whether the @mention matches any user's username, `mentionid` does. Also `mentionname`, `mentionid`
	/// and `mentionself` are mutually exclusive parameters.
	///
	/// * `?start=INT` - The index into the sorted list of forums to start returning results. 0 for first item, which is the default.
	/// * `?limit=INT` - The max # of entries to return. Defaults to 50
	///
	/// - Returns: `PostSearchData` containing the search results..
	func postSearchHandler(_ req: Request) async throws -> PostSearchData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		var postFilterMentions: String? = nil
		let pagination = Pagination(on: req, maxPageSize: Settings.shared.maximumForumPosts)
		// Start building a query.
		// Note: categoryAccessFilter() joins the post's forum and category, but other filters (below) may require the join as well.
		var query = ForumPost.query(on: req.db).filter(\.$author.$id !~ cacheUser.getBlocks())
			.filter(\.$author.$id !~ cacheUser.getMutes())
			.sort(\.$id, .descending)
			.categoryAccessFilter(for: cacheUser)

		let matchBookmarked = req.query[String.self, at: "bookmarked"] == "true"
		let ownReacts = req.query[String.self, at: "ownreacts"] == "true"
		if matchBookmarked {
			query.join(PostLikes.self, on: \ForumPost.$id == \PostLikes.$post.$id)
				.filter(PostLikes.self, \.$user.$id == cacheUser.userID)
			query.filter(PostLikes.self, \.$isFavorite == true)
		}
		if ownReacts {
			// A subquery, not a join: a user can leave several reactions on one post, and a join would repeat the post.
			let reactedPostIDs = SQLSubquery.select { subquery in
				subquery.column("forumPost").from(ForumPostReaction.schema).where("user", .equal, cacheUser.userID)
			}
			query.filter(.sql(SQLColumn("id", table: ForumPost.schema), SQLBinaryOperator.in, reactedPostIDs))
		}
		if let categoryStr = req.query[String.self, at: "category"] {
			guard let categoryID = UUID(categoryStr) else {
				throw Abort(.badRequest, reason: "category parameter requires a valid UUID")
			}
			// Depends on `.join(Forum.self, on: \ForumPost.$forum.$id == \Forum.$id)`, above
			query = query.filter(Forum.self, \.$category.$id == categoryID)
		}
		else if let forumID = req.query[UUID.self, at: "forum"] {
			query = query.filter(\.$forum.$id == forumID)
		}
		// https://github.com/jocosocial/swiftarr/issues/167
		// Limiting this to mods for the moment because the amount of dishonorable uses I can
		// think of is very high. This feature is useful in the mod context because it allows
		// mods to get a sense of the content that the user has been posting.
		// For example: If a user has been reported multiple times and a ban decision is being
		// considered, seeing if the user has been perpetually un-excellent in the forums
		// is much easier. In the Twarrt Stream we had a feature where you could see all posts
		// by user for a similar reason (and because that's what a lot of social media tools do).
		// This limitation is very much open to consideration.
		// There's a corresponding userIsMod in the Site HTML template.
		if let creatorID = req.query[UUID.self, at: "creatorid"], let creatingUser = req.userCache.getUser(creatorID) {
			guard cacheUser.accessLevel.hasAccess(.moderator) else {
				throw Abort(.forbidden, reason: "Only moderators can use creatorid on this endpoint")
			}
			query = query.filter(\.$author.$id == creatingUser.userID)
		}

		if var searchStr = req.query[String.self, at: "search"] {
			searchStr = searchStr.escapedForSQLWildcards()
			query.fullTextFilter(\.$text, searchStr)
			if !searchStr.contains(" ") && pagination.start == 0 {
				try await markNotificationViewed(user: cacheUser, type: .alertwordPost(searchStr, 0), on: req)
			}
		}
		if var hashtag = req.query[String.self, at: "hashtag"] {
			hashtag = hashtag.escapedForSQLWildcards()
			if !hashtag.hasPrefix("#") {
				hashtag = "#\(hashtag)"
			}
			query.filter(\.$text, .custom("ILIKE"), "%\(hashtag)%")
		}
		if let mentionID = req.query[String.self, at: "mentionid"], let mentionUUID = UUID(mentionID),
			let mentionedUser = req.userCache.getUser(mentionUUID)
		{
			postFilterMentions = mentionedUser.username
		}
		else if let mentionName = req.query[String.self, at: "mentionname"] {
			postFilterMentions = mentionName
		}
		else if let mentionSelf = req.query[String.self, at: "mentionself"], mentionSelf == "true" {
			postFilterMentions = cacheUser.username
			// TODO: Set user's mentionsViewed to == mentions
		}
		if var mentionName = postFilterMentions {
			if !mentionName.hasPrefix("@") {
				mentionName = "@\(mentionName)"
			}
			postFilterMentions = mentionName
			query.filter(\.$text, .custom("ILIKE"), "%\(mentionName)%")
			// Looking at a mailbox's mentions clears that mailbox's unread mention count, for members of the mailbox.
			for mailbox in PrivilegedMailbox.all
			where mailbox.user.matches(String(mentionName.dropFirst())) && mailbox.isSatisfied(by: cacheUser) {
				try await markNotificationViewed(user: cacheUser, type: mailbox.forumMentionType(0, nil), on: req)
			}
		}
		if let byself = req.query[Bool.self, at: "byself"], byself == true {
			query.filter(\.$author.$id == cacheUser.userID)
		}

		var totalPostsFound = 0
		var postFilteredPosts: [ForumPost]
		if let postFilter = postFilterMentions {
			// The filter() for mentions will include usernames that are prefixes for other usernames and other false positives.
			// Those can only be filtered out in memory, so the exact match has to happen before counting and paging.
			let matchedPosts = try await query.all().compactMap { $0.filterForMention(of: postFilter) }
			totalPostsFound = matchedPosts.count
			let pageStart = min(pagination.start, matchedPosts.count)
			let pageEnd = min(pagination.start + pagination.limit, matchedPosts.count)
			postFilteredPosts = Array(matchedPosts[pageStart..<pageEnd])
			if postFilter == "@\(cacheUser.username)" {
				try await markNotificationViewed(user: cacheUser, type: .forumMention(0), on: req)
			}
		}
		else {
			let countQuery = query.copy()
			let rangeQuery = query.copy()
			totalPostsFound = try await countQuery.count()
			postFilteredPosts = try await rangeQuery.range(pagination.range).all()
		}
		let postData = try await buildPostData(postFilteredPosts, userID: cacheUser.userID, on: req, mutewords: cacheUser.mutewords)
		return PostSearchData(queryString: req.url.query ?? "", posts: postData,
				paginator: Paginator(total: totalPostsFound, start: pagination.start, limit: pagination.limit))
	}

	// MARK: POST and DELETE actions

	/// `POST /api/v3/forum/post/ID/bookmark`
	///
	/// Add a bookmark of the specified `ForumPost`.
	///
	/// - Parameter postID: In the URL path.
	/// - Throws: 400 error if the post is already bookmarked.
	/// - Returns: 201 Created on success; 200 OK if already bookmarked.
	func bookmarkAddHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let post = try await ForumPost.findFromParameter(postIDParam, on: req) { query in
			query.categoryAccessFilter(for: cacheUser)
		}
		let postLike =
			try await PostLikes.query(on: req.db).filter(\.$post.$id == post.requireID())
			.filter(\.$user.$id == cacheUser.userID)
			.first() ?? PostLikes(cacheUser.userID, post)
		if postLike.isFavorite {
			return .ok
		}
		postLike.isFavorite = true
		try await postLike.save(on: req.db)
		return .created
	}

	/// `POST /api/v3/forum/post/ID/bookmark/remove`
	/// `DELETE /api/v3/forum/post/ID/bookmark`
	///
	/// Remove a bookmark of the specified `ForumPost`.
	///
	/// - Parameter postID: In the URL path.
	/// - Throws: 400 error if the user has not bookmarked any posts.
	/// - Returns: 204 NoContent on success.
	func bookmarkRemoveHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let post = try await ForumPost.findFromParameter(postIDParam, on: req) { query in
			query.categoryAccessFilter(for: cacheUser)
		}
		guard
			let postLike = try await PostLikes.query(on: req.db).filter(\.$post.$id == post.requireID())
				.filter(\.$user.$id == cacheUser.userID).first(), postLike.isFavorite == true
		else {
			return .noContent
		}
		postLike.isFavorite = false
		try await postLike.save(on: req.db)
		return .noContent
	}

	/// `POST /api/v3/forum/ID/favorite`
	///
	/// Add the specified `Forum` to the user's tagged forums list.
	///
	/// - Parameter forumID: In the URL path.
	/// - Returns: 201 Created on success; 200 OK if already favorited.
	func favoriteAddHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let forum = try await Forum.findFromParameter(forumIDParam, on: req) { query in
			query.categoryAccessFilter(for: cacheUser)
		}
		let forumReader =
			try await ForumReaders.query(on: req.db).filter(\.$forum.$id == forum.requireID())
			.filter(\.$user.$id == cacheUser.userID).first() ?? ForumReaders(cacheUser.userID, forum)
		if forumReader.isMuted == true {
			throw Abort(.badRequest, reason: "Cannot favorite a muted forum.")
		}
		if forumReader.isFavorite {
			return .ok
		}
		forumReader.isFavorite = true
		try await forumReader.save(on: req.db)
		return .created
	}

	/// `POST /api/v3/forum/ID/favorite/remove`
	/// `DELETE /api/v3/forum/ID/favorite`
	///
	/// Remove the specified `Forum` from the user's tagged forums list.
	///
	/// - Parameter forumID: In the URL path.
	/// - Throws: 400 error if the forum was not favorited.
	/// - Returns: 204 No Content on success; 200 OK if already not favorited.
	func favoriteRemoveHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		guard let forumID = req.parameters.get(forumIDParam.paramString, as: UUID.self) else {
			throw Abort(.badRequest, reason: "Invalid Forum ID parameter")
		}
		guard
			let forumReader = try await ForumReaders.query(on: req.db).filter(\.$forum.$id == forumID)
				.filter(\.$user.$id == cacheUser.userID).first(), forumReader.isFavorite == true
		else {
			return .ok
		}
		forumReader.isFavorite = false
		try await forumReader.save(on: req.db)
		return .noContent
	}

	/// `POST /api/v3/forum/ID/mute`
	///
	/// Mute the `Forum` for the current user.
	///
	/// - Parameter forumID: In the URL path.
	/// - Returns: 201 Created on success; 200 OK if already muted.
	func muteAddHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let forum = try await Forum.findFromParameter(forumIDParam, on: req) { query in
			query.categoryAccessFilter(for: cacheUser)
		}
		let forumReader =
			try await ForumReaders.query(on: req.db).filter(\.$forum.$id == forum.requireID())
			.filter(\.$user.$id == cacheUser.userID).first() ?? ForumReaders(cacheUser.userID, forum)
		if forumReader.isFavorite {
			throw Abort(.badRequest, reason: "Cannot mute a favorited forum.")
		}
		if forumReader.isMuted != nil {
			return .ok
		}
		forumReader.isMuted = true
		try await forumReader.save(on: req.db)
		return .created
	}

	/// `DELETE /api/v3/forum/ID/mute`
	///
	/// Unmute the specified `Forum` for the current user.
	///
	/// - Parameter forumID: In the URL path.
	/// - Throws: 400 error if the forum was not muted.
	/// - Returns: 204 No Content on success; 200 OK if already not muted.
	func muteRemoveHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		guard let forumID = req.parameters.get(forumIDParam.paramString, as: UUID.self) else {
			throw Abort(.badRequest, reason: "Invalid Forum ID parameter")
		}
		guard
			let forumReader = try await ForumReaders.query(on: req.db).filter(\.$forum.$id == forumID)
				.filter(\.$user.$id == cacheUser.userID).first(), forumReader.isMuted == true
		else {
			return .ok
		}
		forumReader.isMuted = nil
		try await forumReader.save(on: req.db)
		return .noContent
	}

	/// `POST /api/v3/forum/ID/pin`
	///
	/// Pin the forum to the category.
	///
	/// - Parameter forumID: In the URL path.
	/// - Returns: 201 Created on success; 200 OK if already pinned.
	func forumPinAddHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		guard cacheUser.accessLevel.hasAccess(.moderator) else {
			throw Abort(.forbidden, reason: "Only moderators can pin a forum thread.")
		}
		let forum = try await Forum.findFromParameter(forumIDParam, on: req) { query in
			query.categoryAccessFilter(for: cacheUser)
		}
		if forum.pinned == true {
			return .ok
		}
		forum.pinned = true;
		try await req.db.transaction { db in
			try await forum.save(on: db)
			try await forum.logIfModeratorAction(.pin, moderatorID: cacheUser.userID, on: db)
		}
		return .created
	}

	/// `DELETE /api/v3/forum/ID/pin`
	///
	/// Unpin the forum from the category.
	///
	/// - Parameter forumID: In the URL path.
	/// - Returns: 204 No Content on success; 200 OK if already not pinned.
	func forumPinRemoveHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		guard cacheUser.accessLevel.hasAccess(.moderator) else {
			throw Abort(.forbidden, reason: "Only moderators can pin a forum thread.")
		}
		let forum = try await Forum.findFromParameter(forumIDParam, on: req) { query in
			query.categoryAccessFilter(for: cacheUser)
		}
		if forum.pinned != true {
			return .ok
		}
		forum.pinned = false;
		try await req.db.transaction { db in
			try await forum.save(on: db)
			try await forum.logIfModeratorAction(.unpin, moderatorID: cacheUser.userID, on: db)
		}
		return .noContent
	}

	/// `POST /api/v3/forum/categories/ID/create`
	///
	/// Creates a new `Forum` in the specified `Category`, and the first `ForumPost` within
	/// the newly created forum. Creating a forum in a category requires a `userAccessLevel` >= the category's `accessLevelToCreate`.
	///
	/// - Note: Users may be able to add posts to existing forum threads in categories where they don't have access to create new threads.
	///
	/// This function intentionally does not generate a ForumReader pivot for the user that created it.
	/// https://github.com/jocosocial/swiftarr/issues/168
	/// See SiteForumController.swift for more.
	/// 
	/// - Parameter categoryID: in URL path
	/// - Parameter requestBody: `ForumCreateData` payload in the HTTP body.
	/// - Throws: 403 error if the user is not authorized to create a forum.
	/// - Returns: `ForumData` containing the new forum's contents.
	func forumCreateHandler(_ req: Request) async throws -> ForumData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		// see `ForumCreateData.validations()`
		try cacheUser.guardCanCreateContent()
		let data = try ValidatingJSONDecoder().decode(ForumCreateData.self, fromBodyOf: req)
		try guardForumPostImages(data.firstPost.images, for: cacheUser)
		// check authorization to create
		let category = try await Category.findFromParameter(categoryIDParam, on: req)
		guard cacheUser.accessLevel.hasAccess(category.accessLevelToCreate) else {
			throw Abort(.forbidden, reason: "users cannot create forums in category")
		}
		try guardUserCanAccessCategory(cacheUser, category: category)
		let effectiveAuthor = data.firstPost.effectiveAuthor(actualAuthor: cacheUser, on: req)
		let (forum, forumPost) = try await withProcessedImages(data.firstPost.images, usage: .forumPost,
				maxImages: Settings.shared.getMaxForumPostImages(for: cacheUser), on: req) { imageFilenames in
			try await createForum(
				in: category,
				title: data.title,
				text: data.firstPost.text,
				images: imageFilenames,
				effectiveAuthor: effectiveAuthor,
				actingUser: cacheUser,
				on: req
			)
		}
		let creatorHeader = effectiveAuthor.makeHeader()
		let postData = try PostData(post: forumPost, author: creatorHeader, bookmarked: false, userLike: nil, likeCount: 0, reactions: [])
		let forumData = try ForumData(forum: forum, creator: creatorHeader, isFavorite: false, isMuted: false, posts: [postData],
				pager: Paginator(total: 1, start: 0, limit: 50), readCount: 0)
		return forumData
	}

	/// Creates a forum thread and its first post, and does the bookkeeping that goes with it: the forum's last-post fields, the category's
	/// forum count, moderator-action logging, and mention/alertword/hashtag processing. Used by `forumCreateHandler`.
	///
	/// All the database writes happen in one transaction, and mention processing runs after it commits. Callers that need to write more
	/// in the same transaction (such as a Community Support report's discussion thread, which links the new forum to the report) should
	/// call `insertForum` inside their own transaction, then `publishForumPost`.
	///
	/// This does no permission checking--callers must already have checked that `actingUser` may create content in `category`.
	///
	/// - Parameters:
	///   - category: The category to create the forum in.
	///   - title: The forum title.
	///   - text: The text of the first post.
	///   - images: Filenames of already-processed images for the first post.
	///   - effectiveAuthor: Who the forum and post appear to be from; usually `actingUser`, unless a moderator is posting as `moderator`/`TwitarrTeam`.
	///   - actingUser: The user actually making the request. `req` must be authenticated as this user.
	/// - Returns: The new forum and its first post.
	func createForum(
		in category: Category,
		title: String,
		text: String,
		images: [String] = [],
		effectiveAuthor: UserCacheData,
		actingUser: UserCacheData,
		on req: Request
	) async throws -> (forum: Forum, post: ForumPost) {
		let result = try await req.db.transaction { db in
			try await insertForum(in: category, title: title, text: text, images: images, effectiveAuthor: effectiveAuthor,
					actingUser: actingUser, on: db)
		}
		await publishForumPost(result.post, on: req)
		return result
	}

	/// The database half of `createForum`. Every write goes through `db`, so call this inside a transaction, and call `publishForumPost`
	/// for the first post after the transaction commits.
	func insertForum(
		in category: Category,
		title: String,
		text: String,
		images: [String] = [],
		effectiveAuthor: UserCacheData,
		actingUser: UserCacheData,
		on db: Database
	) async throws -> (forum: Forum, post: ForumPost) {
		// create forum
		let forum = try Forum(title: title, category: category, creatorID: effectiveAuthor.userID, isLocked: false)
		try await forum.save(on: db)
		try await forum.logIfModeratorAction(.post, moderatorID: actingUser.userID, on: db)
		// create first post
		let forumPost = try ForumPost(forum: forum, authorID: effectiveAuthor.userID, text: text, images: images)
		try await forumPost.save(on: db)
		try await forumPost.logIfModeratorAction(.post, moderatorID: actingUser.userID, on: db)
		// Update the forum last post at
		forum.lastPostTime = Date()
		forum.lastPostID = forumPost.id
		try await forum.save(on: db)
		// Update the Category's cached count of forums
		category.forumCount = try await Int32(category.$forums.query(on: db).count())
		try await category.save(on: db)
		return (forum, forumPost)
	}

	/// The side-effect half of creating a forum post: if the post @mentions anyone, update their mention counts (and alertword/hashtag state).
	/// Call after the transaction that inserted the post has committed.
	func publishForumPost(_ post: ForumPost, on req: Request) async {
		await dispatchEffect(on: req) {
			try await processForumMentions(post: post, editedText: nil, isCreate: true, on: req)
		}
	}

	/// `POST /api/v3/forum/ID/rename/:new_name`
	///
	/// Rename the specified `Forum` to the specified title string.
	///
	/// - Parameter forumID: in URL path
	/// - Parameter new_name: in URL path; URL-path encoded.
	/// - Throws: 403 error if the user does not have credentials to modify the forum. 404 error
	///   if the forum ID is not valid.
	/// - Returns: 201 Created on success.
	func forumRenameHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		guard let nameParameter = req.parameters.get("new_name")?.removingPercentEncoding, nameParameter.count > 0
		else {
			throw Abort(.badRequest, reason: "No new name parameter for forum name change.")
		}
		let forum = try await Forum.findFromParameter(forumIDParam, on: req) { query in
			query.categoryAccessFilter(for: cacheUser)
		}
		// must be forum owner or .moderator
		try cacheUser.guardCanModifyContent(forum, customErrorString: "User cannot modify forum title.")
		if forum.title != nameParameter {
			let forumEdit = try ForumEdit(forum: forum, editorID: cacheUser.userID, categoryChanged: false)
			forum.title = nameParameter
			try await req.db.transaction { db in
				try await forumEdit.save(on: db)
				try await forum.logIfModeratorAction(.edit, moderatorID: cacheUser.userID, on: db)
				try await forum.save(on: db)
			}
		}
		return .created
	}

	/// `POST /api/v3/forum/ID/report`
	///
	/// Creates a `Report` regarding the specified `Forum`. The 'correct' use of this method is to report issues with the forum title. However,
	/// no amount of guidance is going to get users to not use this method to report on individual posts in the thread, even though there's a
	/// separate reporting API for reporting posts.
	///
	/// - Note: The accompanying report message is optional on the part of the submitting user,
	///   but the `ReportData` is mandatory in order to allow one. If there is no message,
	///   send an empty string in the `.message` field.
	///
	/// - Parameter forumID: in URL path
	/// - Parameter requestBody: `ReportData` payload in the HTTP body.
	/// - Returns: 201 Created on success.
	func forumReportHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let data = try req.content.decode(ReportData.self)
		let forum = try await Forum.findFromParameter(forumIDParam, on: req) { query in
			query.categoryAccessFilter(for: cacheUser)
		}
		return try await forum.fileReport(submitter: cacheUser, submitterMessage: data.message, on: req)
	}

	/// `POST /api/v3/forum/ID/markRead`
	///
	/// Mark the specified `Forum` as read for the current user. This sets the user's read position
	/// to the last post in the forum, effectively marking all posts in the forum as read without
	/// requiring the user to paginate through all posts.
	///
	/// - Parameter forumID: in URL path
	/// - Throws: 404 error if the forum is not available.
	/// - Returns: 201 Created on success; 200 OK if already marked as read.
	func forumMarkReadHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let forum = try await Forum.findFromParameter(forumIDParam, on: req) { query in
			query.with(\.$category)
		}
		try guardUserCanAccessCategory(cacheUser, category: forum.category)
		let forumReader =
			try await ForumReaders.query(on: req.db).filter(\.$forum.$id == forum.requireID())
			.filter(\.$user.$id == cacheUser.userID).first() ?? ForumReaders(cacheUser.userID, forum)
		// Query for the actual last post ID in the forum, filtering out blocked/muted users
		// This is more reliable than using forum.lastPostID which may be outdated
		// I was testing this against the event forums so maybe something is special with them?
		let lastPost = try await forum.$posts.query(on: req.db)
			.filter(\.$author.$id !~ cacheUser.getBlocks())
			.filter(\.$author.$id !~ cacheUser.getMutes())
			.sort(\.$id, .descending)
			.first()
		let lastPostID = lastPost?.id ?? 0
		if let currentReadID = forumReader.lastPostReadID, currentReadID >= lastPostID {
			return .ok
		}
		forumReader.lastPostReadID = lastPostID
		try await forumReader.save(on: req.db)
		return .created
	}

	/// `POST /api/v3/forum/ID/delete`
	/// `DELETE /api/v3/forum/ID`
	///
	/// Delete the specified `Forum`. This soft-deletes the forum itself and all the forum's posts. The posts have to be deleted so they
	/// won't be returned by search methods.
	///
	/// To delete, the user must have an access level allowing them to delete the forum. Currently this means moderators and above.
	/// This means a regular user cannot delete a forum they created themselves.
	///
	/// - Parameter forumID: in URL path
	/// - Throws: 403 error if the user is not permitted to delete.
	/// - Returns: 204 No Content on success.
	func forumDeleteHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		guard cacheUser.accessLevel.canEditOthersContent() else {
			throw Abort(.forbidden, reason: "User does not have access to delete forums.")
		}
		let forum = try await Forum.findFromParameter(forumIDParam, on: req) { query in
			query.categoryAccessFilter(for: cacheUser)
		}
		let category = try await forum.$category.get(on: req.db)
		try cacheUser.guardCanModifyContent(forum)
		let posts = try await ForumPost.query(on: req.db).filter(\.$forum.$id == forum.requireID()).all()
		try await req.db.transaction { db in
			try await forum.logIfModeratorAction(.delete, moderatorID: cacheUser.userID, on: db)
			try await posts.delete(on: db)
			try await forum.delete(on: db)
			// Update Category's cached forum count
			let count = try await category.$forums.query(on: db).count()
			category.forumCount = Int32(count)
			try await category.save(on: db)
		}
		await dispatchEffect(on: req) {
			try await processThreadDeleteMentions(posts: posts, on: req)
		}
		return .noContent
	}

	/// `POST /api/v3/forum/ID/create`
	///
	/// Create a new `ForumPost` in the specified `Forum`.
	///
	/// Creating a new post in a forum updates that forum's `lastPostTime` timestamp. Editing, deleting, or reacting to posts does not change the timestamp.
	/// This behavior sets the sort order for forums in a category when using the `update` sort order.
	///
	/// - Parameter forumID: in URL path
	/// - Parameter requestBody: `PostContentData`
	/// - Throws: 403 error if the forum is locked or user is blocked.
	/// - Returns: `PostData` containing the post's contents and metadata.
	func postCreateHandler(_ req: Request) async throws -> Response {
		let cacheUser = try req.auth.require(UserCacheData.self)
		// see `PostContentData.validations()`
		let newPostData = try ValidatingJSONDecoder().decode(PostContentData.self, fromBodyOf: req)
		try guardForumPostImages(newPostData.images, for: cacheUser)
		// get forum
		let forum = try await Forum.findFromParameter(forumIDParam, on: req) { query in
			query.with(\.$category)
		}
		try guardUserCanAccessCategory(cacheUser, category: forum.category)
		try guardUserCanPostInForum(cacheUser, in: forum)
		// ensure user has access to forum; user cannot retrieve block-owned forum, but prevent end-run
		guard !cacheUser.getBlocks().contains(forum.$creator.id) else {
			throw Abort(.forbidden, reason: "user cannot post in forum")
		}
		let effectiveAuthor = newPostData.effectiveAuthor(actualAuthor: cacheUser, on: req)
		do {
			let forumPost = try await withProcessedImages(newPostData.images, usage: .forumPost,
					maxImages: Settings.shared.getMaxForumPostImages(for: cacheUser), on: req) { filenames in
				try await req.db.transaction { db in
					let forumPost = try ForumPost(
						forum: forum,
						authorID: effectiveAuthor.userID,
						text: newPostData.text,
						images: filenames,
						idempotencyKey: newPostData.idempotencyKey,
					)
					try await forumPost.createDebounced(on: db)
					forum.lastPostTime = Date()
					forum.lastPostID = forumPost.id
					try await forum.save(on: db)
					try await forumPost.logIfModeratorAction(.post, moderatorID: cacheUser.userID, on: db)
					return forumPost
				}
			}
			// If the post @mentions anyone, update their mention counts
			await publishForumPost(forumPost, on: req)
			// return as PostData, with 201 status
			let response = Response(status: .created)
			try response.content.encode(PostData(post: forumPost, author: effectiveAuthor.makeHeader(), bookmarked: false, reactions: []))
			return response
		} catch let error as AlreadyExistsError<ForumPost> {
			// A retry returns the post its first attempt created, which may have collected reactions since.
			let postID = try error.existing.requireID()
			let snapshot =
				try await PostReactionBuilder.forum(postIDs: [postID], hiding: cacheUser.getBlocks(), on: req)[postID]
				?? .init()
			let response = Response(status: .ok)
			try response.content.encode(
				PostData(post: error.existing, author: effectiveAuthor.makeHeader(), bookmarked: false,
					reactions: snapshot.reactions, reactionRevision: snapshot.revision)
			)
			return response
		}
	}

	/// `POST /api/v3/forum/post/ID/delete`
	/// `DELETE /api/v3/forum/post/ID`
	///
	/// Delete the specified `ForumPost`.
	///
	/// To delete, the user must have an access level allowing them to delete the post, and the forum itself must not be locked or in quarantine.
	///
	/// - Parameter postID: in URL path
	/// - Throws: 403 error if the user is not permitted to delete.
	/// - Returns: 204 No Content on success.
	func postDeleteHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let post = try await ForumPost.findFromParameter(postIDParam, on: req) { query in
			query.with(\.$forum) { forum in
				forum.with(\.$category)
			}
		}
		try guardUserCanAccessCategory(cacheUser, category: post.forum.category)
		try guardUserCanPostInForum(cacheUser, in: post.forum, editingPost: post)
		try await req.db.transaction { db in
			try await post.logIfModeratorAction(.delete, moderatorID: cacheUser.userID, on: db)
			try await post.delete(on: db)
		}
		await dispatchEffect(on: req) {
			try await processForumMentions(post: post, editedText: nil, on: req)
		}
		return .noContent
	}

	/// `POST /api/v3/forum/post/ID/report`
	///
	/// Create a `Report` regarding the specified `ForumPost`.
	///
	/// - Note: The accompanying report message is optional on the part of the submitting user,
	///   but the `ReportData` is mandatory in order to allow one. If there is no message,
	///   send an empty string in the `.message` field.
	///
	/// - Parameter requestBody:`ReportData``
	/// - Throws: 409 error if user has already reported the post.
	/// - Returns: 201 Created on success.
	func postReportHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let data = try req.content.decode(ReportData.self)
		let post = try await ForumPost.findFromParameter(postIDParam, on: req) { query in
			query.with(\.$forum) { forum in
				forum.with(\.$category)
			}
		}
		try guardUserCanAccessCategory(cacheUser, category: post.forum.category)
		return try await post.fileReport(submitter: cacheUser, submitterMessage: data.message, on: req)
	}

	/// Legacy `POST /api/v3/forum/post/ID/laugh`
	func postLaughHandler(_ req: Request) async throws -> PostData {
		return try await postReactHandler(req, emoji: ReactionData.legacyEmoji(for: .laugh), replaceLegacyReaction: true)
	}

	/// Legacy `POST /api/v3/forum/post/ID/like`
	func postLikeHandler(_ req: Request) async throws -> PostData {
		return try await postReactHandler(req, emoji: ReactionData.legacyEmoji(for: .like), replaceLegacyReaction: true)
	}

	/// Legacy `POST /api/v3/forum/post/ID/love`
	func postLoveHandler(_ req: Request) async throws -> PostData {
		return try await postReactHandler(req, emoji: ReactionData.legacyEmoji(for: .love), replaceLegacyReaction: true)
	}

	/// `POST /api/v3/forum/post/ID/react`
	///
	/// Adds the `PostReactionData` reaction to the post. This endpoint is idempotent.
	///
	/// - Throws: 400 error if the reaction is not a single emoji or a custom emoji token, or if the user already has
	///   `PostReactionData.maxReactionsPerUserPerPost` different reactions on the post. 403 error if user is the post's creator.
	func postReactHandler(_ req: Request) async throws -> PostData {
		let emoji = try req.content.decode(PostReactionData.self).validatedReaction()
		return try await postReactHandler(req, emoji: emoji, replaceLegacyReaction: false)
	}

	/// Removes the legacy laugh reaction from a forum post.
	func postUnlaughHandler(_ req: Request) async throws -> PostData {
		return try await postUnreactHandler(req, emoji: ReactionData.legacyEmoji(for: .laugh))
	}

	/// Removes the legacy like reaction from a forum post.
	func postUnlikeHandler(_ req: Request) async throws -> PostData {
		return try await postUnreactHandler(req, emoji: ReactionData.legacyEmoji(for: .like))
	}

	/// Removes the legacy love reaction from a forum post.
	func postUnloveHandler(_ req: Request) async throws -> PostData {
		return try await postUnreactHandler(req, emoji: ReactionData.legacyEmoji(for: .love))
	}

	/// Adds a reaction under a post lock, optionally replacing the user's legacy LikeType reaction atomically.
	private func postReactHandler(_ req: Request, emoji: String, replaceLegacyReaction: Bool) async throws -> PostData {
		return try await forumPostReactionHandler(req, addsReaction: true) { post, userID, db in
			// Old clients can hold one LikeType reaction: replace only those three emoji,
			// retaining any unrelated reactions submitted by modern clients.
			var replacedLegacyReaction = false
			if replaceLegacyReaction {
				let legacyEmojis = ReactionData.allLegacy
				let oldLegacyReacts = try await ForumPostReaction.query(on: db)
					.filter(\.$user.$id == userID)
					.filter(\.$post.$id == post.requireID())
					.all()
					.filter { legacyEmojis.contains($0.emoji) && $0.emoji != emoji }
				for reaction in oldLegacyReacts {
					try await reaction.delete(on: db)
				}
				replacedLegacyReaction = !oldLegacyReacts.isEmpty
			}
			let ownReactions = try await ForumPostReaction.query(on: db).filter(\.$user.$id == userID)
				.filter(\.$post.$id == post.requireID())
				.all()
			guard !ownReactions.contains(where: { $0.emoji == emoji }) else {
				return replacedLegacyReaction
			}
			try PostReactionData.guardBelowReactionLimit(ownReactions.count)
			let reaction = try ForumPostReaction(userID, post, emoji: emoji)
			try await reaction.adoptChipPosition(on: db)
			try await reaction.save(on: db)
			return true
		}
	}

	/// `POST /api/v3/forum/post/ID/unreact`
	///
	/// Removes the `PostReactionData` reaction from the post. A bodyless request removes the user's
	/// legacy LikeType reaction for compatibility with older clients.
	func postUnreactHandler(_ req: Request) async throws -> PostData {
		if (req.body.data?.readableBytes ?? 0) > 0 {
			let emoji = try req.content.decode(PostReactionData.self).validatedReaction()
			return try await postUnreactHandler(req, emoji: emoji)
		}
		return try await postUnreactHandler(req, emoji: nil)
	}

	/// Removes a specific reaction or all legacy reactions while serializing against additions to the post.
	private func postUnreactHandler(_ req: Request, emoji: String?) async throws -> PostData {
		return try await forumPostReactionHandler(req, addsReaction: false) { post, userID, db in
			let postReactions = try await ForumPostReaction.query(on: db).filter(\.$user.$id == userID)
				.filter(\.$post.$id == post.requireID())
				.all()
			let reactionsToRemove = postReactions.filter { reaction in
				if let emoji {
					return reaction.emoji == emoji
				}
				return ReactionData.allLegacy.contains(reaction.emoji)
			}
			for reaction in reactionsToRemove {
				try await reaction.delete(on: db)
			}
			return !reactionsToRemove.isEmpty
		}
	}

	/// Checks that the user may react to the post, applies `change` under the post's reaction lock, and returns the
	/// post with its current reactions. `change` returns whether it altered the reactions. Only users who may post can
	/// add reactions, and not to posts by users they block or who block them, but anyone can remove their own.
	private func forumPostReactionHandler(
		_ req: Request,
		addsReaction: Bool,
		_ change: @escaping @Sendable (ForumPost, UUID, Database) async throws -> Bool
	) async throws -> PostData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		if addsReaction {
			try cacheUser.guardCanCreateContent(customErrorString: "user cannot add reactions")
		}
		let post = try await ForumPost.findFromParameter(postIDParam, on: req) { query in
			query.with(\.$forum) { forum in
				forum.with(\.$category)
			}
		}
		try guardUserCanAccessCategory(cacheUser, category: post.forum.category)
		guard post.$author.id != cacheUser.userID else {
			throw Abort(.forbidden, reason: "user cannot react to own post")
		}
		if addsReaction, cacheUser.getBlocks().contains(post.$author.id) {
			throw Abort(.notFound, reason: "post is not available")
		}
		let userID = cacheUser.userID
		try await PostReactionTransaction(post).run(on: req.db) { db in
			try await change(post, userID, db)
		}
		let postDataArray = try await buildPostData([post], userID: cacheUser.userID, on: req)
		return postDataArray[0]
	}

	/// `POST /api/v3/forum/post/ID/update`
	///
	/// Update the specified `ForumPost`.
	///
	/// - Parameter postID: in URL path
	/// - Parameter requestBody: `PostContentData`
	/// - Throws: 403 error if user is not post owner or has read-only access.
	/// - Returns: `PostData` containing the post's contents and metadata.
	func postUpdateHandler(_ req: Request) async throws -> PostData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		// see `PostContentData.validations()`
		let newPostData = try ValidatingJSONDecoder().decode(PostContentData.self, fromBodyOf: req)
		try guardForumPostImages(newPostData.images, for: cacheUser)
		let post = try await ForumPost.findFromParameter(postIDParam, on: req) { query in
			query.with(\.$forum) { forum in
				forum.with(\.$category)
			}
		}
		// Ensure use can view items in this category
		try guardUserCanAccessCategory(cacheUser, category: post.forum.category)
		// ensure user has write access, the post can be modified by them, and the forum isn't locked.
		try guardUserCanPostInForum(cacheUser, in: post.forum, editingPost: post)
		let normalizedText = newPostData.text.replacingOccurrences(of: "\r\n", with: "\r")
		let previousPost: ForumPost? = try await withProcessedImages(newPostData.images, usage: .forumPost,
				maxImages: Settings.shared.getMaxForumPostImages(for: cacheUser), existing: post.images ?? [], on: req) { filenames in
			// update if there are changes
			guard post.text != normalizedText || post.images != filenames else {
				return nil
			}
			// Save current contents into an Edit record first
			let forumEdit = try ForumPostEdit(post: post, editorID: cacheUser.userID)
			// Mention processing diffs the post's old text against the new text, and runs after the commit, so keep a copy of the old post for it.
			let previousPost = try ForumPost(forum: post.forum, authorID: post.$author.id, text: post.text)
			previousPost.id = post.id
			post.text = normalizedText
			post.images = filenames
			try await req.db.transaction { db in
				try await post.logIfModeratorAction(.edit, moderatorID: cacheUser.userID, on: db)
				try await forumEdit.save(on: db)
				try await post.save(on: db)
			}
			return previousPost
		}
		if let previousPost = previousPost {
			// If the post @mentions anyone, update their mention counts
			await dispatchEffect(on: req) {
				try await processForumMentions(post: previousPost, editedText: normalizedText, on: req)
			}
		}
		// return updated post as PostData
		let postDataArray = try await buildPostData([post], userID: cacheUser.userID, on: req)
		return postDataArray[0]
	}

	/// `GET /api/v3/forum/:forumID/pinnedposts`
	///
	/// Get a list of all of the pinned posts within this forum.
	/// This currently does not implement paginator because if pagination is needed for pinned
	/// posts what the frak have you done?
	///
	/// - Parameter forumID: In the URL path.
	/// - Returns array of `PostData`.
	func forumPinnedPostsHandler(_ req: Request) async throws -> [PostData] {
		let user = try req.auth.require(UserCacheData.self)
		let forum = try await Forum.findFromParameter(forumIDParam, on: req) { query in
			query.with(\.$category)
		}
		try guardUserCanAccessCategory(user, category: forum.category)
		let query = try await ForumPost.query(on: req.db)
			.filter(\.$author.$id !~ user.getBlocks())
			.filter(\.$author.$id !~ user.getMutes())
			.categoryAccessFilter(for: user)
			.filter(\.$forum.$id == forum.requireID())
			.filter(\.$pinned == true)
			.all()
		return try await buildPostData(query, userID: user.userID, on: req, mutewords: user.mutewords)
	}

	/// `POST /api/v3/forum/post/:postID/pin`
	///
	/// Pin the post to the forum.
	///
	/// - Parameter postID: In the URL path.
	/// - Returns: 201 Created on success; 200 OK if already pinned.
	func forumPostPinAddHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let post = try await ForumPost.findFromParameter(postIDParam, on: req) { query in
			query.with(\.$forum) { forum in
				forum.with(\.$category)
			}
		}
		try guardUserCanAccessCategory(cacheUser, category: post.forum.category)
		// Only forum creator and moderators can pin posts within a forum.
		try cacheUser.guardCanModifyContent(post, customErrorString: "User cannot pin posts in this forum.")
		// But it becomes moderators only if the forum is locked.
		if (post.forum.moderationStatus == .locked && !cacheUser.accessLevel.hasAccess(.moderator)) {
			throw Abort(.forbidden, reason: "Only moderators can perform pin actions on a locked forum.")
		}

		if post.pinned == true {
			return .ok
		}
		post.pinned = true;
		try await req.db.transaction { db in
			try await post.save(on: db)
			try await post.logIfModeratorAction(.pin, moderatorID: cacheUser.userID, on: db)
		}
		return .created
	}

	/// `DELETE /api/v3/forum/:postID/ID/pin`
	///
	/// Unpin the post from the forum.
	///
	/// - Parameter postID: In the URL path.
	/// - Returns: 204 No Content on success; 200 OK if already not pinned.
	func forumPostPinRemoveHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let post = try await ForumPost.findFromParameter(postIDParam, on: req) { query in
			query.with(\.$forum) { forum in
				forum.with(\.$category)
			}
		}
		try guardUserCanAccessCategory(cacheUser, category: post.forum.category)
		// Only forum creator and moderators can pin posts within a forum.
		try cacheUser.guardCanModifyContent(post, customErrorString: "User cannot pin posts in this forum.")
		// But it becomes moderators only if the forum is locked.
		if (post.forum.moderationStatus == .locked && !cacheUser.accessLevel.hasAccess(.moderator)) {
			throw Abort(.forbidden, reason: "Only moderators can perform pin actions on a locked forum.")
		}

		if post.pinned != true {
			return .ok
		}
		post.pinned = false;
		try await req.db.transaction { db in
			try await post.save(on: db)
			try await post.logIfModeratorAction(.unpin, moderatorID: cacheUser.userID, on: db)
		}
		return .noContent
	}
}

// Utilities for route methods
extension ForumController {

	/// Ensures the given user's images array doesn't exceed the allowed limit for forum posts.
	/// Shutternauts are allowed up to 8 images, other users are limited by the `maxForumPostImages` setting.
	func guardForumPostImages(_ images: [ImageUploadData], for user: UserCacheData) throws {
		let maxImages = Settings.shared.getMaxForumPostImages(for: user)
		guard images.count <= maxImages else {
			throw Abort(.badRequest, reason: "posts are limited to \(maxImages) image attachments")
		}
	}

	/// Ensures the given user has appropriate access to create or edit posts in the given forum. If editing a post, you must pass the post in the `editingPost` parameter.
	func guardUserCanPostInForum(_ user: UserCacheData, in forum: Forum, editingPost: ForumPost? = nil) throws {
		if let post = editingPost {
			try user.guardCanModifyContent(post)
		}
		else {
			try user.guardCanCreateContent()
		}
		guard
			user.accessLevel.canEditOthersContent()
				|| (forum.moderationStatus == .normal || forum.moderationStatus == .modReviewed)
		else {
			throw Abort(.forbidden, reason: "Forum is locked.")
		}
	}

	/// Ensures the given user has the required access to view forums and posts in the given category.
	func guardUserCanAccessCategory(_ user: UserCacheData, category: Category) throws {
		guard user.accessLevel.hasAccess(category.accessLevelToView) else {
			throw Abort(.forbidden, reason: "User cannot view this forum category.")
		}
		if !user.accessLevel.hasAccess(.moderator), let requiredRole = category.requiredRole {
			guard user.userRoles.contains(requiredRole) else {
				throw Abort(.forbidden, reason: "User does not have role to view this forum category.")
			}
		}
	}

	/// Returns a dictionary mapping ForumIDs to ForumPosts, where each ForumPost is the last post made in its Forum by a user who isn't blocked or muted.
	/// The code in the guard works by running a query for each Forum in the array; for 50 forums it takes ~82ms to resolve. The code in the bottom half of the fn
	/// uses SQLKit to make a more complicated query, returning answers for all forums in one result set. Takes ~9ms.
	///
	/// The resulting dictionary may not contain all forum IDs from the input array--a forum with no posts or for which all posts are blocked/muted will have no 'last post'.
	func forumListGetLastPosts(_ forums: [Forum], on req: Request, user: UserCacheData) async throws -> [UUID:
		ForumPost]
	{
		if forums.isEmpty {
			return [:]
		}
		guard let sql = req.db as? SQLDatabase else {
			// Use Fluent to get the result if SQL database isn't available. This is likely much slower.
			let lastPosts = try await withThrowingTaskGroup(of: (UUID, ForumPost?).self) { group -> [UUID: ForumPost] in
				for forum in forums {
					group.addTask {
						try await (
							forum.requireID(),
							forum.$posts.query(on: req.db).sort(\.$createdAt, .descending)
								.filter(\.$author.$id !~ user.getBlocks()).filter(\.$author.$id !~ user.getMutes())
								.first()
						)
					}
				}
				var resultDict = [UUID: ForumPost]()
				for try await postTuple in group {
					if let post = postTuple.1 {
						resultDict[postTuple.0] = post
					}
				}
				return resultDict
			}
			return lastPosts
		}
		let forumUUIDArray = try forums.map { try $0.requireID() }
		let forumFieldName = SQLIdentifier(ForumPost().$forum.$id.key.description)
		let idFieldName = SQLIdentifier(ForumPost().$id.key.description)
		let authorFieldName = SQLIdentifier(ForumPost().$author.$id.key.description)
		let subSelect = sql.select()
			.columns(SQLColumn(forumFieldName), SQLAlias(SQLFunction("MAX", args: "id"), as: SQLColumn("latestpostid")))
			.from(ForumPost.schema)
			.where(forumFieldName, .in, forumUUIDArray)
			.where(SQLColumn("deleted_at"), .is, SQLLiteral.null)
			.groupBy(forumFieldName)
		if !user.getBlocks().isEmpty || !user.getMutes().isEmpty {
			subSelect.where(authorFieldName, .notIn, Array(user.getBlocks().union(user.getMutes())))
		}
		let rows = try await sql.select()
			.column("*")
			.from(SQLGroupExpression(subSelect.query), as: SQLRaw("latestposts"))
			.join(SQLIdentifier(ForumPost.schema), on: idFieldName, .equal, SQLRaw("latestposts.latestpostid"))
			.all()
		let posts: [UUID: ForumPost] = try rows.reduce(into: [:]) { dict, row in
			let post = try row.decode(fluentModel: ForumPost.self)
			dict[post.$forum.id] = post
		}
		return posts
	}

	// Very useful snippet for debugging SQL statement builders.
	//		var s = SQLSerializer(database: sql)
	//		subSelect.query.serialize(to: &s)
	//		print(s.sql)

	/// The single definition of a forum's "read count", shared by `ForumListData.readCount` and `ForumData.readCount`.
	///
	/// For each forum in `lastReadPostIDs`, counts the posts in that forum with `id <= lastReadPostID`, excluding soft-deleted posts and posts
	/// by users the given user has blocked or muted. The comparison is inclusive, so the last-read post itself is counted: a user who has read
	/// `k` visible posts in order gets a read count of `k`, and the first unread post is at index `k`.
	///
	/// Forums that aren't in `lastReadPostIDs` (the user has no `ForumReaders` pivot, or the pivot's `lastPostReadID` is nil) have no entry in the
	/// returned dictionary; callers should treat that as 0.
	///
	/// - Parameters:
	///   - lastReadPostIDs: Maps a forum ID to the user's `lastPostReadID` for that forum. Callers that want a value from before they update
	///     the read marker must capture it before updating.
	///   - user: The user whose blocks and mutes are excluded.
	func forumReadCounts(lastReadPostIDs: [UUID: Int], user: UserCacheData, on db: Database) async throws -> [UUID: Int] {
		if lastReadPostIDs.isEmpty {
			return [:]
		}
		guard let sql = db as? SQLDatabase else {
			throw Abort(.internalServerError, reason: "Forum read counts require an SQL database.")
		}
		let forumColumn = SQLColumn(ForumPost().$forum.$id.key.description, table: ForumPost.schema)
		let idColumn = SQLColumn(ForumPost().$id.key.description, table: ForumPost.schema)
		let authorColumn = SQLColumn(ForumPost().$author.$id.key.description, table: ForumPost.schema)
		let deletedColumn = SQLColumn("deleted_at", table: ForumPost.schema)
		// One `(forum = X AND id <= lastRead)` term per forum, OR'd together.
		let forumTerms: [SQLExpression] = lastReadPostIDs.map { forumID, lastReadID in
			SQLGroupExpression(
				SQLBinaryExpression(
					SQLBinaryExpression(forumColumn, .equal, SQLBind(forumID)),
					.and,
					SQLBinaryExpression(idColumn, .lessThanOrEqual, SQLBind(lastReadID))
				)
			)
		}
		let anyForumTerm = forumTerms.dropFirst().reduce(forumTerms[0]) { SQLBinaryExpression($0, .or, $1) }
		let query = sql.select()
			.columns(forumColumn, SQLFunction("COUNT", args: SQLLiteral.all))
			.from(ForumPost.schema)
			.where(SQLGroupExpression(anyForumTerm))
			.where(deletedColumn, .is, SQLLiteral.null)
			.groupBy(forumColumn)
		let hideAuthors = user.getBlocks().union(user.getMutes())
		if !hideAuthors.isEmpty {
			query.where(authorColumn, .notIn, SQLBind.group(Array(hideAuthors)))
		}
		let rows = try await query.all()
		var counts: [UUID: Int] = [:]
		for row in rows {
			let forumID = try row.decode(column: ForumPost().$forum.$id.key.description, as: UUID.self)
			counts[forumID] = try row.decode(column: "count", as: Int.self)
		}
		return counts
	}

	/// Builds an array of `ForumListData` from the given `Forums`.
	/// `ForumListData` does not return post content, but does return post counts.
	/// `eventTime` and `timeZone` only get filled in if there's a Event join attached to the Forum, which should only happen for forums in Event categories.
	func buildForumListData(
		_ forums: [Forum],
		on req: Request,
		user: UserCacheData,
		forceIsFavorite: Bool? = nil,
		forceIsMuted: Bool? = nil
	) async throws -> [ForumListData] {
		// get forum metadata
		let forumIDs = try forums.map { try $0.requireID() }
		let postCounts = try await forums.childCountsPerModel(
			atPath: \.$posts,
			on: req.db,
			fluentFilter: { builder in
				// Deleted_at filter not required as Fluent will automatically filter soft-deleted posts.
				builder.filter(\.$author.$id !~ user.getBlocks()).filter(\.$author.$id !~ user.getMutes())
			},
			sqlFilter: { builder in
				builder.where(SQLColumn("deleted_at"), .is, SQLLiteral.null)
				let hideAuthors = user.getBlocks().union(user.getMutes())
				if !hideAuthors.isEmpty {
					builder.where("author", .notIn, Array(hideAuthors))
				}
			}
		)
		let readerPivots = try await ForumReaders.query(on: req.db).filter(\.$user.$id == user.userID)
			.filter(\.$forum.$id ~~ forumIDs).all()
		let readerPivotsDict = readerPivots.reduce(into: [:]) { $0[$1.$forum.id] = $1 }
		let lastReadPostIDs: [UUID: Int] = readerPivots.reduce(into: [:]) { dict, pivot in
			if let lastReadID = pivot.lastPostReadID {
				dict[pivot.$forum.id] = lastReadID
			}
		}
		let readCounts = try await forumReadCounts(lastReadPostIDs: lastReadPostIDs, user: user, on: req.db)
		let lastPostsDict = try await forumListGetLastPosts(forums, on: req, user: user)

		let returnListData: [ForumListData] = try forums.map { forum in
			let forumID = try forum.requireID()
			let creatorHeader = try req.userCache.getHeader(forum.$creator.id)
			var lastPosterHeader: UserHeader?
			var lastPostTime: Date?
			if let lastPost = lastPostsDict[forumID] {
				lastPosterHeader = try req.userCache.getHeader(lastPost.$author.id)
				lastPostTime = lastPost.createdAt
			}
			let thisForumReaderPivot = readerPivotsDict[forumID]
			let joinedEvent = try? forum.joined(Event.self)
			return try ForumListData(
				forum: forum,
				creator: creatorHeader,
				postCount: postCounts[forumID] ?? 0,
				readCount: readCounts[forumID] ?? 0,
				lastPostAt: lastPostTime,
				lastPoster: lastPosterHeader,
				isFavorite: forceIsFavorite ?? thisForumReaderPivot?.isFavorite ?? false,
				isMuted: forceIsMuted ?? thisForumReaderPivot?.isMuted ?? false,
				// https://github.com/jocosocial/swiftarr/issues/314
				// If the joined event has been deleted, we do not want to include its ID in the forum list data.
				event: joinedEvent?.deletedAt == nil ? joinedEvent : nil
			)
		}
		return returnListData
	}

	/// Builds a `ForumData` with the contents of the given `Forum`. Uses the requests' "limit" and "start" query parameters
	/// to return only a subset of the forums' posts (for forums where postCount > limit).
	func buildForumData(_ forum: Forum, on req: Request, startPostID: Int? = nil) async throws -> ForumData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		var readerPivot = try await forum.$readers.$pivots.query(on: req.db).filter(\.$user.$id == cacheUser.userID)
			.first()
		// Capture the read marker before this request advances it, so the response reports the user's position from before.
		let lastReadBefore = readerPivot?.lastPostReadID
		let requestedPagination = Pagination(on: req, maxPageSize: Settings.shared.maximumForumPosts)
		let query = forum.$posts.query(on: req.db)
			.filter(\.$author.$id !~ cacheUser.getBlocks())
			.filter(\.$author.$id !~ cacheUser.getMutes())
			.sort(\.$createdAt, .ascending)
		let postCount = try await query.count()

		// Determine the start offset into the posts array.
		var start = requestedPagination.start
		if req.query[Int.self, at: "start"] == nil, let startPostIDParam = req.query[Int.self, at: "startPost"] {
			start = try await forum.$posts.query(on: req.db).filter(\.$id < startPostIDParam)
				.filter(\.$author.$id !~ cacheUser.getBlocks()).filter(\.$author.$id !~ cacheUser.getMutes()).count()
		}
		else if req.query[Int.self, at: "start"] == nil, let directStartPostID = startPostID {
			start = try await forum.$posts.query(on: req.db).filter(\.$id < directStartPostID)
				.filter(\.$author.$id !~ cacheUser.getBlocks()).filter(\.$author.$id !~ cacheUser.getMutes()).count()
		}
		else if req.query[Int.self, at: "start"] == nil, let lastReadPost = readerPivot?.lastPostReadID {
			start = try await forum.$posts.query(on: req.db).filter(\.$id < lastReadPost)
				.filter(\.$author.$id !~ cacheUser.getBlocks()).filter(\.$author.$id !~ cacheUser.getMutes()).count()
			start = max((start / requestedPagination.limit) * requestedPagination.limit, 0)
		}
		let pagination = Pagination(
			start: start,
			limit: requestedPagination.limit,
			maxPageSize: Settings.shared.maximumForumPosts
		)
		let posts = try await query.range(pagination.range).all()
		if let lastPostID = posts.last?.id {
			if readerPivot == nil {
				readerPivot = try ForumReaders(cacheUser.userID, forum)
			}
			if let pivot = readerPivot, lastPostID > (pivot.lastPostReadID ?? 0) {
				pivot.lastPostReadID = lastPostID
				try await pivot.save(on: req.db)
			}
		}
		let flattenedPosts = try await buildPostData(
			posts,
			userID: cacheUser.userID,
			on: req,
			mutewords: cacheUser.mutewords
		)
		let creatorHeader = try req.userCache.getHeader(forum.$creator.id)
		let pager = Paginator(total: postCount, start: pagination.start, limit: pagination.limit)
		var readCount = 0
		if let lastReadBefore = lastReadBefore {
			let forumID = try forum.requireID()
			readCount = try await forumReadCounts(lastReadPostIDs: [forumID: lastReadBefore], user: cacheUser, on: req.db)[forumID] ?? 0
		}
		// For event forums
		var event: Event? = nil
		if forum.category.isEventCategory {
			event = try await forum.$scheduleEvent.query(on: req.db).first()
		}
		return try ForumData(
			forum: forum,
			creator: creatorHeader,
			isFavorite: readerPivot?.isFavorite ?? false,
			isMuted: readerPivot?.isMuted ?? false,
			posts: flattenedPosts,
			pager: pager,
			readCount: readCount,
			event: event
		)
	}

	// Builds an array of PostData structures from the given posts, adding the user's bookmarks and likes
	// for the post, as well as the total count of likes. The optional parameters are for callers that
	// only need some of the functionality, or for whom some of the values are known in advance e.g.
	// the method that returns a user's bookmarked posts can assume all the posts it finds are in fact bookmarked.
	func buildPostData(
		_ posts: [ForumPost],
		userID: UUID,
		on req: Request,
		mutewords: [String]? = nil,
		assumeBookmarked: Bool? = nil,
		matchHashtag: String? = nil
	) async throws -> [PostData] {
		// remove muteword posts
		var filteredPosts = posts
		if let mutes = mutewords {
			filteredPosts = posts.compactMap { $0.filterOutStrings(using: mutes) }
		}
		// get exact hashtag if we're matching on hashtag
		if let hashtag = matchHashtag {
			filteredPosts = filteredPosts.compactMap { filteredPost in
				let text = filteredPost.text.lowercased()
				let words = text.components(separatedBy: .whitespacesAndNewlines + .contentSeparators)
				return words.contains(hashtag) ? filteredPost : nil
			}
		}

		let postIDs = try filteredPosts.map { try $0.requireID() }
		let userLikes = try await PostLikes.query(on: req.db).filter(\.$post.$id ~~ postIDs)
			.filter(\.$user.$id == userID).all()
		let postReactionMap = try await PostReactionBuilder.forum(postIDs: postIDs,
			hiding: req.userCache.getBlocks(userID), on: req)
		let userLikeDict = Dictionary(userLikes.map { ($0.$post.id, $0) }, uniquingKeysWith: { (first, _) in first })
		let postDataArray = try filteredPosts.map { post -> PostData in
			let postID = try post.requireID()
			let author = try req.userCache.getHeader(post.$author.id)
			let bookmarked = assumeBookmarked ?? userLikeDict[postID]?.isFavorite ?? false
			let snapshot = postReactionMap[postID] ?? .init()
			let reactions = snapshot.reactions
			let userLike = ReactionData.legacyLikeType(in: reactions, for: userID)
			let likeCount = ReactionData.legacyLikeCount(in: reactions)
			return try PostData(
				post: post,
				author: author,
				bookmarked: bookmarked,
				userLike: userLike,
				likeCount: likeCount,
				reactions: reactions,
				reactionRevision: snapshot.revision
			)
		}
		return postDataArray
	}

	// Scans the text of forum posts as they are created/edited/deleted, finds @mentions, updates mention counts for
	// mentioned `User`s.
	func processForumMentions(post: ForumPost, editedText: String?, isCreate: Bool = false, on req: Request)
		async throws
	{
		let postID = post.id ?? 0
		let forumID = post.$forum.id.uuidString
		try await withThrowingTaskGroup(of: Void.self) { group in
			// Load the forum and category for this post, if we don't have it already. Usually these values are already loaded in.
			if post.$forum.value == nil {
				try await post.$forum.load(on: req.db)
			}
			if post.forum.$category.value == nil {
				try await post.forum.$category.load(on: req.db)
			}
			let accessLevelToView = post.forum.category.accessLevelToView
			let role = post.forum.category.requiredRole
			let canUserAccessCategory = { @Sendable (user: UserCacheData) -> UUID? in
				if !user.accessLevel.hasAccess(accessLevelToView) {
					return nil
				}
				if !user.accessLevel.hasAccess(.moderator), let role = role, !user.userRoles.contains(role) {
					return nil
				}
				return user.userID
			}
			let userDidntMentionSelf = { (userID: UUID) -> Bool in
				post.authorUUID != userID 
			}
			// Mentions
			let cacheUser = try req.auth.require(UserCacheData.self)
			let (subtracts, adds) = post.getMentionsDiffs(editedString: editedText, isCreate: isCreate)
			if !subtracts.isEmpty {
				let subtractUUIDs = req.userCache.getUsers(usernames: subtracts).compactMap(canUserAccessCategory).filter(userDidntMentionSelf)
				group.addTask {
					try await subtractNotifications(users: subtractUUIDs, type: .forumMention(postID), on: req)
				}
				// Group mentions (@moderator, @twitarrteam, @communitysupport) notify every member of the mailbox.
				let lowercasedSubtracts = subtracts.map { $0.lowercased() }
				for mailbox in PrivilegedMailbox.all where lowercasedSubtracts.contains(mailbox.user.queryParam) {
					let members = mailbox.members(on: req).filter { $0.userID != cacheUser.userID }.map { $0.userID }
					group.addTask {
						try await subtractNotifications(users: members, type: mailbox.forumMentionType(postID, nil), on: req)
					}
				}
			}
			if !adds.isEmpty {
				let addUUIDs = req.userCache.getUsers(usernames: adds).compactMap(canUserAccessCategory).filter(userDidntMentionSelf)
				var authorText = "A user"
				let authorHeader = req.userCache.getUser(post.$author.id)?.makeHeader()
				if let authorName = authorHeader?.username {
					authorText = "User @\(authorName)"
				}
				let infoStr = "\(authorText) wrote a forum post that @mentioned you."
				group.addTask {
					try await addNotifications(users: addUUIDs, type: .forumMention(postID, forumID), info: infoStr,
							author: authorHeader, on: req)
				}
				let lowercasedAdds = adds.map { $0.lowercased() }
				for mailbox in PrivilegedMailbox.all where lowercasedAdds.contains(mailbox.user.queryParam) {
					let members = mailbox.members(on: req).filter { $0.userID != cacheUser.userID }.map { $0.userID }
					let infoStr = "\(authorText) wrote a forum post that @mentioned \(mailbox.user.queryParam)."
					group.addTask {
						try await addNotifications(users: members, type: mailbox.forumMentionType(postID, forumID), info: infoStr,
								author: authorHeader, on: req)
					}
				}
			}
			// Alertwords
			let (alertSubtracts, alertAdds) = post.getAlertwordDiffs(editedString: editedText, isCreate: isCreate)
			let alertSet = try await req.redis.getAllAlertwords()
			let subtractingAlertWords = alertSubtracts.intersection(alertSet)
			let addingAlertWords = alertAdds.intersection(alertSet)
			subtractingAlertWords.forEach { word in
				group.addTask {
					let userIDs = try await req.redis.getUsersForAlertword(word)
					let validUserIDs = req.userCache.getUsers(userIDs).compactMap(canUserAccessCategory)
					try await subtractNotifications(users: validUserIDs, type: .alertwordPost(word, postID), on: req)
				}
			}
			if addingAlertWords.count > 0 {
				var authorText = "A user"
				let authorHeader = req.userCache.getUser(post.$author.id)?.makeHeader()
				if let authorName = authorHeader?.username {
					authorText = "User @\(authorName)"
				}
				addingAlertWords.forEach { word in
					let infoStr = "\(authorText) wrote a forum post containing your alert word '\(word)'."
					group.addTask {
						let userIDs = try await req.redis.getUsersForAlertword(word)
						let validUserIDs = req.userCache.getUsers(userIDs).compactMap(canUserAccessCategory)
						try await addNotifications(
							users: validUserIDs,
							type: .alertwordPost(word, postID, forumID),
							info: infoStr,
							creatorID: post.$author.id,
							author: authorHeader,
							on: req
						)
					}
				}
			}

			// Hashtags. The hashtag autocomplete set is global and served without authentication, so tags from posts in
			// role-gated categories must never enter it.
			let hashtags = post.getHashtags()
			if !hashtags.isEmpty, role == nil {
				group.addTask { try await req.redis.addHashtags(hashtags) }
			}
			// I believe this line is required to let subtasks propagate thrown errors by rethrowing.
			try await group.waitForAll()
		}
	}

	// Deleting a forum thread means we delete a bunch of posts at once. This fn coalesces the updates to User models
	// so that each User is updated at most one time for a thread deletion.
	func processThreadDeleteMentions(posts: [ForumPost], on req: Request) async throws {
		var mentionAdjustCounts = [String: Int]()
		posts.forEach { post in
			let (subtracts, _) = post.getMentionsDiffs(editedString: nil, isCreate: false)
			subtracts.forEach { username in
				var entry = mentionAdjustCounts[username] ?? 0
				entry += 1
				mentionAdjustCounts[username] = entry
			}
		}
		_ = try await withThrowingTaskGroup(of: Void.self) { group in
			mentionAdjustCounts.forEach { username, value in
				if let userID = req.userCache.getHeader(username)?.userID {
					group.addTask {
						try await subtractNotifications(
							users: [userID],
							type: .forumMention(0),
							subtractCount: value,
							on: req
						)
					}
				}
			}
			for try await _ in group {}
		}
		// FIXME: I believe this fn should also adjust alertword counts, but need to test first to prove it doesn't do the right thing.
	}
}

extension QueryBuilder {

	/// Given a `ForumPost`, `Forum`, or `Category` query, adds filters to the query to filter out entities in categories the current user cannot see.
	/// Joins the Category (and the Forum, if necessary) to the query to do this.
	@discardableResult func categoryAccessFilter(for possibleUser: UserCacheData?) -> Self {
		switch Model.self {
		case is ForumPost.Type:
			self.join(Forum.self, on: \Forum.$id == \ForumPost.$forum.$id)
			self.join(Category.self, on: \Category.$id == \Forum.$category.$id)
		case is Forum.Type:
			self.join(Category.self, on: \Category.$id == \Forum.$category.$id)
		case is Category.Type:
			break
		default: break
		}
		guard let user = possibleUser else {
			return self.filter(Category.self, \.$accessLevelToView <= .quarantined)
				.filter(Category.self, \.$requiredRole == nil)
		}
		self.filter(Category.self, \Category.$accessLevelToView <= user.accessLevel)
		if user.accessLevel >= .moderator {
			return self
		}
		if user.userRoles.isEmpty {
			return self.filter(Category.self, \.$requiredRole == nil)
		}

		return self.group(.or) { group in
			group.filter(Category.self, \.$requiredRole == nil).filter(Category.self, \.$requiredRole ~~ user.userRoles)
		}
	}

}
