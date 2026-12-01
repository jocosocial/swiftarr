import Fluent
import SQLKit
import FluentSQL
import Vapor

/// The collection of `/api/v3/fez/*` route endpoints and handler functions related to Looking For Group and Seamail chats.
struct FezController: APIRouteCollection {

	// A struct with common URL query parameters for routes in the Fez Controller.
	// Most route handlers don't actually use all these options; each handler's header comment
	// specifies what URL options it uses.
	// The decode() call decodes the URL Query into this struct; trying to decode keys the the handler doesn't use
	// doesn't matter; whether or not the URL Query contains the option or not. However, it is possible a malformed
	// but unused query parameter would result in an error for the call.
	struct FezURLQueryStruct: Content {
		var type: [String] = []
		var excludetype: [String] = []
		var lfgtypes: Bool?
		var onlynew: Bool?
		var favorite: Bool?
		var start: Int?
		var limit: Int?
		var cruiseday: Int?
		var search: String?
		var hidePast: Bool?
		var matchID: UUID?

		func getTypes() throws -> [FezType]? {
			var includeTypes = try type.map { try FezType.fromAPIString($0) }
			if lfgtypes == true { 
				includeTypes.append(contentsOf: FezType.lfgTypes) 
			}
			includeTypes = Array(Set(includeTypes))
			return includeTypes.count > 0 ? includeTypes : nil
		}

		func getExcludeTypes() throws -> [FezType]? {
			var excludeTypes = try excludetype.map { try FezType.fromAPIString($0) }
			if lfgtypes == false { 
				excludeTypes.append(contentsOf: FezType.lfgTypes) 
			}
			excludeTypes = Array(Set(excludeTypes))
			return excludeTypes.count > 0 ? excludeTypes : nil
		}

		var pagination: Pagination {
			return Pagination(start: start, limit: limit, maxPageSize: Settings.shared.maximumTwarrts)
		}
	}

	/// Required. Registers routes to the incoming router.
	func registerRoutes(_ app: Application) throws {

		// convenience route group for all /api/v3/fez endpoints
		let fezRoutes = app.grouped("api", "v3", "fez")

		// Open access routes
		let flexAuthGroup = fezRoutes.flexRoutes(feature: .friendlyfez)
		flexAuthGroup.get("types", use: typesHandler).setUsedForPreregistration()

		// endpoints available only when logged in
		let tokenAuthGroup = fezRoutes.tokenRoutes(feature: .friendlyfez)
		tokenAuthGroup.get("open", use: openHandler)
		tokenAuthGroup.get("joined", use: joinedHandler)
		tokenAuthGroup.get("owner", use: ownerHandler).setUsedForPreregistration()
		tokenAuthGroup.get(fezIDParam, use: fezHandler).setUsedForPreregistration()
		tokenAuthGroup.on(.POST, "create", body: .collect(maxSize: ByteCount(value: Settings.shared.imageMaxBodySize)), use: createHandler)
			.setUsedForPreregistration()
		tokenAuthGroup.on(.POST, fezIDParam, "post", body: .collect(maxSize: ByteCount(value: Settings.shared.imageMaxBodySize)), use: postAddHandler)
		tokenAuthGroup.webSocket(fezIDParam, "socket", onUpgrade: createFezSocket)
		tokenAuthGroup.post(fezIDParam, "markRead", use: fezMarkReadHandler)
		tokenAuthGroup.post(fezIDParam, "cancel", use: cancelHandler).setUsedForPreregistration()
		tokenAuthGroup.post(fezIDParam, "join", use: joinHandler)
		tokenAuthGroup.post(fezIDParam, "unjoin", use: unjoinHandler)
		tokenAuthGroup.post("post", fezPostIDParam, "delete", use: postDeleteHandler)
		tokenAuthGroup.delete("post", fezPostIDParam, use: postDeleteHandler)
		// Reactions use the post's actual feature rather than treating all chats as LFGs.
		let reactionRoutes = fezRoutes.tokenRoutes()
		reactionRoutes.post("post", fezPostIDParam, "react", use: fezPostReactHandler)
		reactionRoutes.post("post", fezPostIDParam, "unreact", use: fezPostUnreactHandler)
		tokenAuthGroup.post(fezIDParam, "user", userIDParam, "add", use: userAddHandler)
		tokenAuthGroup.post(fezIDParam, "user", userIDParam, "remove", use: userRemoveHandler)
		tokenAuthGroup.post(fezIDParam, "update", use: updateHandler).setUsedForPreregistration()
		tokenAuthGroup.post(fezIDParam, "delete", use: fezDeleteHandler).setUsedForPreregistration()
		tokenAuthGroup.delete(fezIDParam, use: fezDeleteHandler).setUsedForPreregistration()
		tokenAuthGroup.post(fezIDParam, "report", use: reportFezHandler)
		tokenAuthGroup.get("former", use: formerlyJoinedFezHandler)
		tokenAuthGroup.post("post", fezPostIDParam, "report", use: reportFezPostHandler)
		tokenAuthGroup.post(fezIDParam, "mute", use: muteAddHandler)
		tokenAuthGroup.delete(fezIDParam, "mute", use: muteRemoveHandler)
		tokenAuthGroup.post(fezIDParam, "mute", "remove", use: muteRemoveHandler)
		tokenAuthGroup.post(fezIDParam, "favorite", use: favoriteAddHandler)
		tokenAuthGroup.delete(fezIDParam, "favorite", use: favoriteRemoveHandler)
		tokenAuthGroup.post(fezIDParam, "favorite", "remove", use: favoriteRemoveHandler)
	}

	// MARK: - tokenAuthGroup Handlers (logged in)
	// All handlers in this route group require a valid HTTP Bearer Authentication
	// header in the request.

	// MARK: Retrieving Fezzes

	/// `/GET /api/v3/fez/types`
	///
	/// Retrieve a list of all values for `FezType` as strings.
	///
	/// - Returns: An array of `String` containing the `.label` value for each type.
	func typesHandler(_ req: Request) throws -> [String] {
		return FezType.allCases.map { $0.label }
	}

	/// `GET /api/v3/fez/open`
	///
	/// Retrieve FriendlyFezzes with open slots and a startTime of no earlier than one hour ago. Results are returned sorted by start time, then by title.
	///
	/// **URL Query Parameters:**
	///
	/// * `?cruiseday=INT` - Only return fezzes occuring on this day of the cruise. Embarkation Day is day 0.
	/// * `?type=STRING` - Only return fezzes of this type, there STRING is a `FezType.fromAPIString()` string.
	/// * `?start=INT` - The offset to the first result to return in the filtered + sorted array of results.
	/// * `?limit=INT` - The maximum number of fezzes to return; defaults to 50.
	/// - `?hidepast=BOOLEAN` - Show fezzes that started more than one hour in the past. For this endpoint, this defaults to TRUE.
	///
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: An array of `FezData` containing current fezzes with open slots.
	func openHandler(_ req: Request) async throws -> FezListData {
		let urlQuery = try req.query.decode(FezURLQueryStruct.self)
		let pagination = urlQuery.pagination
		let cacheUser = try req.auth.require(UserCacheData.self)

		let fezQuery = FriendlyFez.query(on: req.db)
			.filter(\.$fezType ~~ FezType.lfgTypes)
			.filter(\.$owner.$id !~ cacheUser.getBlocks())
			.filter(\.$cancelled == false)

		if urlQuery.hidePast ?? true {
			let searchStartTime = Settings.shared.timeZoneChanges.displayTimeToPortTime().addingTimeInterval(-3600)
			fezQuery.filter(\.$startTime > searchStartTime)
		}

		if let typeFilter = try urlQuery.getTypes() {
			fezQuery.filter(\.$fezType ~~ typeFilter)
		}
		if let dayFilter = req.query[Int.self, at: "cruiseday"] {
			let portCalendar = Settings.shared.getPortCalendar()
			let threeAMCutoff =
				portCalendar.date(byAdding: .hour, value: 3, to: Settings.shared.cruiseStartDate())
				?? Settings.shared.cruiseStartDate()
			let dayStart = portCalendar.date(byAdding: .day, value: dayFilter, to: threeAMCutoff) ?? threeAMCutoff
			let dayEnd = portCalendar.date(byAdding: .day, value: 1, to: dayStart) ?? Date()
			fezQuery.filter(\.$startTime >= dayStart).filter(\.$startTime < dayEnd)
		}
		if var searchStr = urlQuery.search {
			searchStr = searchStr.escapedForSQLWildcards()
			fezQuery.group(.or) { group in
				group.fullTextFilter(FriendlyFez.self, \.$title, searchStr)
					.fullTextFilter(FriendlyFez.self, \.$info, searchStr)
			}
		}
		// Fezzes are only 'open' if their waitlist is < 1/2 the size of their capacity. A fez with a max of 10 people
		// could have a waitlist of 5, then it stops showing up in 'open' searches. Eligibility is applied before the
		// count and page range so the total and page contents only reflect fezzes the user could join.
		let openFezzes = try await fezQuery.sort(\.$startTime, .ascending).sort(\.$title, .ascending).all()
			.filter { fez in
				(fez.maxCapacity == 0 || fez.participantArray.count < Int(Double(fez.maxCapacity) * 1.5))
					&& !fez.participantArray.contains(cacheUser.userID)
			}
		let fezCount = openFezzes.count
		let pageFezzes = openFezzes.dropFirst(pagination.start).prefix(pagination.limit)
		let fezDataArray: [FezData] = try pageFezzes.map { try buildFezData(from: $0, with: nil, for: cacheUser, on: req) }
		return FezListData(
			paginator: Paginator(total: fezCount, start: pagination.start, limit: pagination.limit),
			fezzes: fezDataArray
		)
	}

	/// `GET /api/v3/fez/joined`
	///
	/// Retrieve all the FriendlyFez chats that the user has joined. Results are sorted by descending fez update time.
	///
	/// **Query Parameters:**
	/// * `?cruiseday=INT` - Only return fezzes occuring on this day of the cruise. Embarkation Day is day 0.
	/// - `?type=STRING` - Only return fezzes of the given fezType. See `FezType` for a list.
	/// - `?excludetype=STRING` - Don't return fezzes of the given type. See `FezType` for a list.
	/// - `?onlynew=TRUE` - Only return fezzes with unread messages.
	/// - `?favorite=TRUE` - Only return fezzes the user has favorited.
	/// - `?start=INT` - The offset to the first result to return in the filtered + sorted array of results.
	/// - `?limit=INT` - The maximum number of fezzes to return; defaults to 50.
	/// - `?search=STRING` - Only show fezzes whose title, info, or any post contains the given string.
	/// - `?hidepast=BOOLEAN` - Hide fezzes that started more than one hour in the past. For this endpoint, this defaults to FALSE.
	/// - `?matchID=UUID` - Returns a single LFG with the given ID.
	/// - `?lfgtypes=BOOLEAN` - Shorthand to include/exliude all the LFG types (Activity, Gaming, Dining, etc.) Acts the same as using multiple `type=` or `exludetype=` params.
	///
	/// Moderators and above can use the `foruser` query parameter to access pseudo-accounts:
	///
	/// - `?foruser=NAME` - Access the "moderator" or "twitarrteam" seamail accounts.
	///
	/// `/GET /api/v3/fez/types` is  the canonical way to get the list of acceptable values. Type and excludetype are exclusive options, obv.
	///
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: An array of `FezData` containing all the fezzes joined by the user.
	func joinedHandler(_ req: Request) async throws -> FezListData {
		let urlQuery = try req.query.decode(FezURLQueryStruct.self)
		return try await getJoinedChats(req, urlQuery: urlQuery)
	}
	
	/// `GET /api/v3/fez/owner`
	///
	/// Retrieve the FriendlyFez chats created by the user.
	///
	/// - Note: There is no block filtering on this endpoint. In theory, a block could only
	///   apply if it were set *after* the fez had been joined by the second party. The
	///   owner of the fez has the ability to remove users if desired, and the fez itself is no
	///   longer visible to the non-owning party.
	///
	/// **Query Parameters:**
	/// * `?cruiseday=INT` - Only return fezzes occuring on this day of the cruise. Embarkation Day is day 0.
	/// - `?type=STRING` - Only return fezzes of the given fezType. See `FezType` for a list.
	/// - `?excludetype=STRING` - Don't return fezzes of the given type. See `FezType` for a list.
	/// - `?onlynew=TRUE` - Only return fezzes with unread messages.
	/// - `?favorite=TRUE` - Only return fezzes the user has favorited.
	/// * `?start=INT` - The offset to the first result to return in the filtered + sorted array of results.
	/// * `?limit=INT` - The maximum number of fezzes to return; defaults to 50.
	/// - `?search=STRING` - Only show fezzes whose title, info, or any post contains the given string.
	/// - `?hidepast=BOOLEAN` - Hide fezzes that started more than one hour in the past. For this endpoint, this defaults to FALSE.
	/// - `?matchID=UUID` - Returns a single LFG with the given ID.
	/// - `?lfgtypes=BOOLEAN` - Shorthand to include/exliude all the LFG types (Activity, Gaming, Dining, etc.) Acts the same as using multiple `type=` or `exludetype=` params.
	///
	/// Moderators and above can use the `foruser` query parameter to access pseudo-accounts:
	///
	/// - `?foruser=NAME` - Access the "moderator" or "twitarrteam" seamail accounts.
	///
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: An array of `FezData` containing all the fezzes created by the user.
	func ownerHandler(_ req: Request) async throws -> FezListData {
		let urlQuery = try req.query.decode(FezURLQueryStruct.self)
		return try await getOwnedChats(req, urlQuery: urlQuery)
	}

	// The bulk of ownerHandler, pulled out so callers can adjust the urlQuery arguments first.
	func getOwnedChats(_ req: Request, urlQuery: FezURLQueryStruct) async throws -> FezListData {
		let pagination = urlQuery.pagination
		let cacheUser = try req.auth.require(UserCacheData.self)
		let user = try getEffectiveUser(user: cacheUser, req: req)
		let query = FriendlyFez.query(on: req.db).filter(\.$owner.$id == user.userID)
			.join(FezParticipant.self, on: \FezParticipant.$fez.$id == \FriendlyFez.$id)
			.filter(FezParticipant.self, \.$user.$id == user.userID)
		// During preregistration restricted users only ever see their own LFGs and Personal/Private Events, never Seamail.
		if cacheUser.preregistrationApplies {
			query.filter(\.$fezType ~~ FezType.preregistrationTypes)
		}
		if let includeTypes = try urlQuery.getTypes() {
			query.filter(\.$fezType ~~ includeTypes)
		}
		else if let excludeTypes = try urlQuery.getExcludeTypes() {
			query.filter(\.$fezType !~ excludeTypes)
		}
		if urlQuery.favorite == true {
			query.filter(FezParticipant.self, \.$isFavorite == true)
		}
		if let onlyNew = urlQuery.onlynew {
			// Uses a custom filter to test "readCount + hiddenCount < FriendlyFez.postCount". If true, there's unread messages
			// in this chat. Also includes chats where addedTo == true (user was recently added to the chat).
			// Because it uses a custom filter for parameter 1, the other params use the weird long-form notation.
			if onlyNew {
				// Include fezzes with unread messages OR where user was recently added
				query.group(.or) { group in
					group.filter(
						DatabaseQuery.Field.custom("\(FezParticipant().$readCount.key) + \(FezParticipant().$hiddenCount.key)"),
						DatabaseQuery.Filter.Method.lessThan,
						DatabaseQuery.Field.path(FriendlyFez.path(for: \.$postCount), schema: FriendlyFez.schema)
					)
					group.filter(FezParticipant.self, \.$addedTo == true)
				}
			} else {
				// Only include fezzes with no unread messages AND not recently added
				query.filter(
					DatabaseQuery.Field.custom("\(FezParticipant().$readCount.key) + \(FezParticipant().$hiddenCount.key)"),
					DatabaseQuery.Filter.Method.equal,
					DatabaseQuery.Field.path(FriendlyFez.path(for: \.$postCount), schema: FriendlyFez.schema)
				)
				query.filter(FezParticipant.self, \.$addedTo == false)
			}
		}
		if let matchID = urlQuery.matchID {
			query.filter(\.$id == matchID)
		}

		if let dayFilter = req.query[Int.self, at: "cruiseday"] {
			let portCalendar = Settings.shared.getPortCalendar()
			let threeAMCutoff =
				portCalendar.date(byAdding: .hour, value: 3, to: Settings.shared.cruiseStartDate())
				?? Settings.shared.cruiseStartDate()
			let dayStart = portCalendar.date(byAdding: .day, value: dayFilter, to: threeAMCutoff) ?? threeAMCutoff
			let dayEnd = portCalendar.date(byAdding: .day, value: 1, to: dayStart) ?? Date()
			query.filter(\.$startTime >= dayStart).filter(\.$startTime < dayEnd)
		}

		if urlQuery.hidePast ?? false {
			let searchStartTime = Settings.shared.timeZoneChanges.displayTimeToPortTime().addingTimeInterval(-3600)
			query.filter(\.$startTime > searchStartTime)
		}

		if var searchStr = urlQuery.search {
			searchStr = searchStr.escapedForSQLWildcards()
			query.group(.or) { group in
				group.fullTextFilter(FriendlyFez.self, \.$title, searchStr)
					.fullTextFilter(FriendlyFez.self, \.$info, searchStr)
			}
		}

		// get owned fezzes
		let fezCount = try await query.count()
		let fezzes = try await query.range(pagination.range).sort(\.$createdAt, .descending).all()
		// convert to FezData
		let fezDataArray = try fezzes.map { (fez) -> FezData in
			let userParticipant = try fez.joined(FezParticipant.self)
			return try buildFezData(from: fez, with: userParticipant, for: user, on: req)
		}
		return FezListData(
			paginator: Paginator(total: fezCount, start: pagination.start, limit: pagination.limit),
			fezzes: fezDataArray
		)
	}

	/// `GET /api/v3/fez/:fez_ID`
	///
	/// Retrieve information about the specified FriendlyFez. For users that aren't members of the fez, this info will be the same as
	/// the info returned for `GET /api/v3/fez/open`. For users that have joined the fez the `FezData.MembersOnlyData` will be populated, as will
	/// the `FezPost`s.
	///
	/// **Query Parameters:**
	/// * `?start=INT` - The offset to the first post to return in the array of posts.
	/// * `?limit=INT` - The maximum number of posts to return; defaults to 50.
	///
	/// Start and limit only have an effect when the user is a member of the Fez. Limit defaults to 50 and start defaults to `(readCount / limit) * limit`,
	/// where readCount is how many posts the user has read already.
	///
	/// Moderators and above can use the `foruser` query parameter to access pseudo-accounts:
	///
	/// - `?foruser=NAME` - Access the "moderator" or "twitarrteam" seamail accounts.
	///
	/// When a member calls this method, it updates the member's `readCount`, marking all posts read up to `start + limit`.
	/// However, the returned readCount is the value before updating. If there's 5 posts in the chat, and the member has read 3 of them, the returned
	/// `FezData` has 5 posts, we return 3 in `FezData.readCount`field, and update the pivot's readCount to 5.
	///
	/// `FezPost`s are ordered by creation time.
	///
	/// - Note: Posts are subject to block and mute user filtering, but mutewords are ignored
	///   in order to not suppress potentially important information.
	///
	/// - Parameter fezID: in the URL path.
	/// - Throws: 404 error if a block between the user and fez owner applies. A 5xx response
	///   should be reported as a likely bug, please and thank you.
	/// - Returns: `FezData` with fez info and all discussion posts.
	func fezHandler(_ req: Request) async throws -> FezData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req)
		let effectiveUser = getEffectiveUser(user: cacheUser, req: req, fez: fez)
		guard !cacheUser.getBlocks().contains(fez.$owner.id) else {
			throw Abort(.notFound, reason: "this \(fez.fezType.lfgLabel) is not available")
		}
		// During preregistration restricted users can only view their own fezzes.
		if cacheUser.preregistrationApplies, fez.$owner.id != cacheUser.userID || !fez.fezType.isPreregistrationType {
			throw Abort(.notFound, reason: "this \(fez.fezType.lfgLabel) is not available")
		}
		if fez.fezType.isPrivateEventType, !userCanViewMemberData(user: cacheUser, fez: fez, on: req) {
			throw Abort(.notFound, reason: "this \(fez.fezType.lfgLabel) is not available")
		}

		// For privileged mailboxes, use the actual user's ID to query/ensure per-user FezParticipant
		// This ensures each user has their own read tracking for privileged mailbox conversations
		let pivot: FezParticipant?
		if effectiveUser.userID != cacheUser.userID {
			// For privileged mailboxes, ensure a pivot exists for the actual user
			// This will query and create if needed, avoiding redundant queries
			pivot = try await ensureFezParticipantForUser(fez: fez, user: cacheUser, on: req, isPrivilegedMailbox: true)
		} else {
			// For normal cases, just query for existing pivot (don't create if missing)
			pivot = try await fez.$participants.$pivots.query(on: req.db).filter(\.$user.$id == cacheUser.userID).first()
			// A pivot made while the user could read a shared mailbox outlives their access to it (role revoked, demoted). It isn't membership.
			if pivot != nil, hasStaleMailboxPivot(user: cacheUser, fez: fez, on: req) {
				throw Abort(.notFound, reason: "this \(fez.fezType.lfgLabel) is not available")
			}
		}

		// Clear the addedTo flag when the user views the fez
		if let pivot = pivot, pivot.addedTo == true {
			pivot.addedTo = false
			try await pivot.save(on: req.db)
		}
 
		var fezData = try buildFezData(from: fez, with: pivot, for: cacheUser, on: req)
		if let _ = fezData.members {
			let (posts, paginator) = try await buildPostsForFez(fez, pivot: pivot, on: req, user: cacheUser, as: effectiveUser)
			fezData.members?.paginator = paginator
			fezData.members?.posts = posts
		}
		return fezData
	}

	/// `POST /api/v3/fez/ID/markRead`
	///
	/// Mark the specified `FriendlyFez` (Seamail, LFG, or Private Event chat) as read for the current user.
	/// This sets the user's read count to the fez's current post count, effectively marking all posts as
	/// read without requiring the user to re-fetch them. Intended for chats whose latest post(s) were
	/// already rendered live via websocket, so the caller doesn't have to re-request the thread just to
	/// clear its unread state.
	///
	/// - Parameter fezID: in URL path
	/// - Throws: 404 error if the fez is not available, or if the user is not a member.
	/// - Returns: 201 Created if the read count advanced; 200 OK if already marked as read.
	func fezMarkReadHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req)
		guard let pivot = try await getUserPivot(lfg: fez, userID: cacheUser.userID, on: req.db) else {
			throw Abort(.notFound, reason: "user is not member of \(fez.fezType.lfgLabel)")
		}
		if pivot.readCount + pivot.hiddenCount >= fez.postCount {
			return .ok
		}
		pivot.readCount = fez.postCount - pivot.hiddenCount
		try await pivot.save(on: req.db)
		try await markNotificationViewed(user: cacheUser, type: .chatUnreadMsg(fez.requireID(), fez.fezType), on: req)
		return .created
	}

	/// `GET /api/v3/fez/former`
	/// 
	/// **Query Parameters:**
	/// * `?start=INT` - The offset to the first post to return in the array of posts.
	/// * `?limit=INT` - The maximum number of posts to return; defaults to 50.
	///
	/// Retrieve information about (open) Seamails, Private Events, and LFGs  the user was previously a member of, but no longer.  Won't return info on 
	/// closed Seamails or Personal Events as their member lists cannot change.
	func formerlyJoinedFezHandler(_ req: Request) async throws -> FezListData {
		let urlQuery = try req.query.decode(FezURLQueryStruct.self)
		let pagination = urlQuery.pagination
		let cacheUser = try req.auth.require(UserCacheData.self)
		let effectiveUser = try getEffectiveUser(user: cacheUser, req: req)
		// .withDeleted keeps Fluent from filtering out soft-deleted FriendlyFezzes and FezParticipants. The deletedAt filter then matches
		// FezParticipants that have been soft-deleted only. We want fezzes that have been soft-deleted to be in the found set.
		let query = FezParticipant.query(on: req.db).join(FriendlyFez.self, on: \FezParticipant.$fez.$id == \FriendlyFez.$id)
				.filter(\.$user.$id == effectiveUser.userID)
				.filter(FriendlyFez.self, \.$fezType !~ [.closed, .personalEvent])
				.withDeleted().filter(\.$deletedAt < Date())
		let fezCount = try await query.count()
		let pivots = try await query.copy().sort(FriendlyFez.self, \.$createdAt, .descending).range(pagination.range).all()
		let fezDataArray = try pivots.map { pivot -> FezData in
			let fez = try pivot.joined(FriendlyFez.self)
			return try buildFezData(from: fez, with: nil, for: effectiveUser, on: req, formerMember: true)
		}
		return FezListData(
			paginator: Paginator(total: fezCount, start: pagination.start, limit: pagination.limit),
			fezzes: fezDataArray
		)
	}

	// MARK: Membership

	/// `POST /api/v3/fez/ID/join`
	///
	/// Add the current user to the FriendlyFez. If the `.maxCapacity` of the fez has been
	/// reached, the user is added to the waiting list.
	///
	/// - Note: A user cannot join a fez that is owned by a blocked or blocking user. If any
	///   current participating or waitList user is in the user's blocks, their identity is
	///   replaced by a placeholder in the returned data. It is the user's responsibility to
	///   examine the participant list for conflicts prior to joining or attending.
	///
	/// - Parameter fezID: in the URL path.
	/// - Throws: 400 error if the supplied ID is not a fez barrel or user is already in fez.
	///   404 error if a block between the user and fez owner applies. A 5xx response should be
	///   reported as a likely bug, please and thank you.
	/// - Returns: `FezData` containing the updated fez data.
	func joinHandler(_ req: Request) async throws -> Response {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let (fez, newParticipant) = try await req.db.transaction { db -> (FriendlyFez, FezParticipant) in 
			let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req, inTransaction: db)
			switch fez.fezType {
				case .closed: throw Abort(.badRequest, reason: "Cannot add members to a closed chat")
				case .open: throw Abort(.badRequest, reason: "Cannot add yourself to a Seamail chat. Ask the chat creator to add you.")
				case .personalEvent: throw Abort(.badRequest, reason: "Cannot add members to a personal event")
				case .privateEvent:
					guard fez.visibility == .unlisted else {
						throw Abort(.badRequest, reason: "Cannot add yourself to a Private Event. Ask the event creator to add you.")
					}
				default: break
			}
			guard !fez.participantArray.contains(cacheUser.userID) else {
				throw Abort(.notFound, reason: "user is already a member of this \(fez.fezType.lfgLabel)")
			}
			// respect blocks
			guard !cacheUser.getBlocks().contains(fez.$owner.id) else {
				throw Abort(.notFound, reason: "This \(fez.fezType.lfgLabel) is not available")
			}
			// add user to both the participantArray and attach a pivot for them.
			let blocksAndMutes = cacheUser.getBlocks().union(cacheUser.getMutes())
			fez.participantArray.append(cacheUser.userID)
			try await fez.save(on: db)
			let newParticipant = try await getUserPivotForAdd(lfg: fez, userID: cacheUser.userID, on: db)
			newParticipant.readCount = 0
			newParticipant.addedTo = false  // Clear addedTo for voluntary joins (user wasn't added by someone else)
			newParticipant.hiddenCount = try await fez.$fezPosts.query(on: db).filter(\.$author.$id ~~ blocksAndMutes).count()
			try await newParticipant.save(on: db)
			return (fez, newParticipant)
		}
		await dispatchEffects(
			on: req,
			{ try await forwardMembershipChangeToSockets(fez, participantID: cacheUser.userID, joined: true, on: req) },
			{ try await storeNextJoinedAppointment(userID: cacheUser.userID, on: req) }
		)
		let fezData = try buildFezData(from: fez, with: newParticipant, for: cacheUser, on: req)
		// return with 201 status
		let response = Response(status: .created)
		try response.content.encode(fezData)
		return response
	}

	/// `POST /api/v3/fez/ID/unjoin`
	///
	/// Remove the current user from the FriendlyFez. If the `.maxCapacity` of the fez had
	/// previously been reached, the first user from the waiting list, if any, is moved to the
	/// participant list.
	///
	/// - Parameter fezID: in the URL path.
	/// - Throws: 400 error if the supplied ID is not a fez barrel. A 5xx response should be
	///   reported as a likely bug, please and thank you.
	/// - Returns: `FezData` containing the updated fez data.
	func unjoinHandler(_ req: Request) async throws -> FezData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let fez = try await req.db.transaction { db in
			let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req, inTransaction: db)
			guard fez.fezType != .closed else {
				throw Abort(.badRequest, reason: "Cannot remove members to a closed chat")
			}
			// Don't allow privileged users looking at a privileged mailbox to attempt to remove
			// the privileged user from a Chat. Without this check their removal action will silently
			// be a no-op.
			if cacheUser.accessLevel.hasAccess(.moderator), !fez.participantArray.contains(cacheUser.userID) {
				throw Abort(.badRequest, reason: "Privileged users cannot leave a chat they are not part of themselves")
			}
			// Save a FezEditRecord containing the participant list before removal
			let fezEdit = try FriendlyFezEdit(fez: fez, editorID: cacheUser.userID)
			// remove user from participantArray and also remove the pivot.
			try await fezEdit.save(on: db)
			if let index = fez.participantArray.firstIndex(of: cacheUser.userID) {
				fez.participantArray.remove(at: index)
			}
			try await fez.save(on: db)
			try await fez.$participants.$pivots.query(on: db).filter(\.$user.$id == cacheUser.userID).delete()
			return fez
		}
		await dispatchEffects(
			on: req,
			{ try await deleteFezNotifications(userIDs: [cacheUser.userID], fez: fez, on: req) },
			{ try await forwardMembershipChangeToSockets(fez, participantID: cacheUser.userID, joined: false, on: req) },
			{ try await storeNextJoinedAppointment(userID: cacheUser.userID, on: req) }
		)
		return try buildFezData(from: fez, with: nil, for: cacheUser, on: req, formerMember: true)
	}

	// MARK: Posts

	/// `POST /api/v3/fez/ID/post`
	///
	/// Add a `FezPost` to the specified `FriendlyFez`.
	///
	/// Open fez types are only permitted to have 1 image per post. Private fezzes (aka Seamail) cannot have any images.
	///
	/// - Parameter fezID: in URL path
	/// - Parameter requestBody: `PostContentData`
	/// - Throws: 404 error if the fez is not available. A 5xx response should be reported
	///   as a likely bug, please and thank you.
	/// - Returns: `FezPostData` containing the user's new post.
	func postAddHandler(_ req: Request) async throws -> Response {
		let cacheUser = try req.auth.require(UserCacheData.self)
		try cacheUser.guardCanCreateContent()
		// see PostContentData.validations()
		let data = try ValidatingJSONDecoder().decode(PostContentData.self, fromBodyOf: req)
		let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req)
		guard fez.fezType != .personalEvent else {
			throw Abort(.badRequest, reason: "Personal Events don't have posts.")
		}
		// Same rule as reading the chat's members: participants, moderators, and the members of a shared mailbox the chat is addressed to.
		guard userCanViewMemberData(user: cacheUser, fez: fez, on: req) else {
			throw Abort(.forbidden, reason: "user is not member of \(fez.fezType.lfgLabel); cannot post")
		}
		guard !cacheUser.getBlocks().contains(fez.$owner.id) else {
			throw Abort(.notFound, reason: "\(fez.fezType.lfgLabel) is not available")
		}
		guard fez.moderationStatus != .locked else {
			// Note: Users should still be able to post in a quarantined LFG so they can figure out what (else) to do.
			throw Abort(.badRequest, reason: "\(fez.fezType.lfgLabel) is locked; cannot post.")
		}
		return try await addFezPost(to: fez, data: data, cacheUser: cacheUser, on: req)
	}

	// This is the bulk of postAddHandler, pulled out into a separate fn so other callers can create a post using the same
	// rules (image limits, notifications, hidden-post bookkeeping) as posting to an existing Fez. Callers are responsible for
	// any membership/lock/personalEvent guards. (createChat doesn't call this; it inserts its optional initial post inside the
	// same transaction that creates the Fez, using the same `guardFezPostContent`, `insertFezPost` and `publishFezPost` pieces.)
	func addFezPost(to fez: FriendlyFez, data: PostContentData, cacheUser: UserCacheData, on req: Request) async throws -> Response {
		try guardFezPostContent(data, fezType: fez.fezType)
		do {
			// The post, the fez's post count, and all the pivot bookkeeping go in one transaction; nothing outside the database is touched until it commits.
			let inserted = try await withProcessedImages(data.images, usage: .fezPost, on: req) { filenames in
				try await req.db.transaction { db in
					try await insertFezPost(to: fez, data: data, imageFilename: filenames.first, idempotencyKey: data.idempotencyKey, cacheUser: cacheUser, on: req, db: db)
				}
			}
			await publishFezPost(inserted, in: fez, cacheUser: cacheUser, on: req)
			let response = Response(status: .created)
			try response.content.encode(try FezPostData(post: inserted.post, author: inserted.author.makeHeader()))
			return response
		} catch let error as AlreadyExistsError<FezPost> {
			let response = Response(status: .ok)
			try response.content.encode(try FezPostData(post: error.existing, author: req.userCache.getHeader(error.existing.$author.id)))
			return response
		}
	}

	/// Image-count rules for a post's content. Seamail types can't have photos, and nothing can have more than one.
	func guardFezPostContent(_ data: PostContentData, fezType: FezType) throws {
		guard ![.closed, .open].contains(fezType) || data.images.count == 0 else {
			throw Abort(.badRequest, reason: "Private conversations can't contain photos.")
		}
		guard data.images.count <= 1 else {
			throw Abort(.badRequest, reason: "posts may only have one image")
		}
	}

	/// Adds `delta` to the fez's cached `postCount` with a single `UPDATE ... SET post_count = post_count + delta`, rather than writing back
	/// a value computed in Swift, so concurrent posts and deletes can't overwrite each other's change. The updated row stays locked until the
	/// surrounding transaction commits, which also serializes writers of the same fez. `fez.postCount` is set to the value the database now holds.
	func adjustPostCount(of fez: FriendlyFez, by delta: Int, on db: Database) async throws {
		guard let sql = db as? SQLDatabase else {
			fez.postCount += delta
			return
		}
		struct PostCountRow: Decodable {
			let post_count: Int
		}
		let fezID = try fez.requireID()
		let row = try await sql.raw(
			"UPDATE \(ident: FriendlyFez.schema) SET post_count = post_count + \(bind: delta) WHERE id = \(bind: fezID) RETURNING post_count"
		).first(decoding: PostCountRow.self)
		guard let row = row else {
			throw Abort(.notFound, reason: "chat not found")
		}
		fez.postCount = row.post_count
	}

	/// What `insertFezPost` decided that `publishFezPost` needs to tell people about once the transaction commits.
	struct InsertedFezPost {
		let post: FezPost
		let author: UserCacheData
		let notifyList: [UUID]
	}

	/// The database half of adding a post to a fez. Creates the post, bumps the fez's cached post count, adjusts the pivots of members who
	/// block/mute the author (hidden count) and the author (read count), and logs a moderator action. Every write goes through `db`, so call
	/// this inside a transaction. Nothing here touches Redis or sockets; pass the result to `publishFezPost` after the transaction commits.
	func insertFezPost(to fez: FriendlyFez, data: PostContentData, imageFilename: String?, idempotencyKey: UUID? = nil, cacheUser: UserCacheData, on req: Request,
			db: Database) async throws -> InsertedFezPost {
		// create and save the new post, update fezzes' cached post count
		let effectiveAuthor = data.effectiveAuthor(actualAuthor: cacheUser, on: req)
		let post = try FezPost(fez: fez, authorID: effectiveAuthor.userID, text: data.text, image: imageFilename, idempotencyKey: idempotencyKey)
		try await post.createDebounced(on: db)
		try await adjustPostCount(of: fez, by: 1, on: db)
		try await fez.save(on: db)  // Also bumps updatedAt, which the chat lists sort on.
		// If any participants block or mute this user, increase their hidden post count as they won't see this post.
		// The nice thing about doing it this way is most of the time there will be no blocks and nothing to do.
		var participantNotifyList: [UUID] = []
		for participantUserID in fez.participantArray {
			guard let participantCacheUser = req.userCache.getUser(participantUserID) else {
				continue
			}
			if participantCacheUser.getBlocks().contains(effectiveAuthor.userID)
				|| participantCacheUser.getMutes().contains(effectiveAuthor.userID)
			{
				if let pivot = try await getUserPivot(lfg: fez, userID: participantUserID, on: db) {
					pivot.hiddenCount += 1
					try await pivot.save(on: db)
				}
			}
			else if participantUserID != cacheUser.userID {
				if let pivot = try await getUserPivot(lfg: fez, userID: participantUserID, on: db), pivot.isMuted == true {
					continue
				}
				participantNotifyList.append(participantUserID)
			}
		}
		try await post.logIfModeratorAction(.post, moderatorID: cacheUser.userID, on: db)
		// A user posting is assumed to have read all prev posts. (even if this proves untrue, we should increment
		// readCount as they've read the post they just wrote!)
		if let pivot = try await getUserPivot(lfg: fez, userID: cacheUser.userID, on: db) {
			pivot.readCount = fez.postCount - pivot.hiddenCount
			try await pivot.save(on: db)
		}
		return InsertedFezPost(post: post, author: effectiveAuthor, notifyList: participantNotifyList)
	}

	/// The side-effect half of adding a post to a fez: unread-message notifications and the websocket push. Call after the transaction
	/// that ran `insertFezPost` has committed.
	func publishFezPost(_ inserted: InsertedFezPost, in fez: FriendlyFez, cacheUser: UserCacheData, on req: Request) async {
		var infoStr = "@\(inserted.author.username) wrote, \"\(inserted.post.text)\""
		if fez.fezType != .closed {
			infoStr.append(" in \(fez.fezType.lfgLabel) \"\(fez.title)\".")
		}
		await dispatchEffects(
			on: req,
			{
				try await addNotifications(users: inserted.notifyList, type: .chatUnreadMsg(fez.requireID(), fez.fezType), info: infoStr,
						creatorID: cacheUser.userID, author: inserted.author.makeHeader(), on: req)
			},
			{ try await forwardPostToSockets(fez, inserted.post, on: req) }
		)
	}

	/// `POST /api/v3/fez/post/ID/delete`
	/// `DELETE /api/v3/fez/post/ID`
	///
	/// Delete a `FezPost`. Must be author of post.
	///
	/// - Parameter fezID: in URL path
	/// - Throws: 403 error if user is not the post author. 404 error if the fez is not
	///   available. A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: HTTP 204 No Content
	func postDeleteHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let post = try await FezPost.findFromParameter(fezPostIDParam, on: req)
		try cacheUser.guardCanModifyContent(post)
		// get fez and all its participant pivots. Also get count of posts before the one we're deleting.
		guard let fez = try await post.$fez.query(on: req.db).with(\.$participants.$pivots).first() else {
			throw Abort(.internalServerError, reason: "On delete: container for post not found")
		}
		guard !cacheUser.getBlocks().contains(fez.$owner.id) else {
			throw Abort(.notFound, reason: "\(fez.fezType.lfgLabel) is not available")
		}
		let postIndex = try await fez.$fezPosts.query(on: req.db).filter(\.$id < post.requireID()).count()
		let adjustNotificationCountForUsers = try await req.db.transaction { db -> [UUID] in
			// delete post, reduce post count cached in fez
			try await adjustPostCount(of: fez, by: -1, on: db)
			try await fez.save(on: db)  // Also bumps updatedAt, which the chat lists sort on.
			try await post.delete(on: db)
			var adjustNotificationCountForUsers: [UUID] = []
			for participantPivot in fez.$participants.pivots {
				// If this user was hiding this post, reduce their hidden count as the post is gone.
				var pivotNeedsSave = false
				if let participantCacheUser = req.userCache.getUser(participantPivot.$user.id),
					participantCacheUser.getBlocks().contains(cacheUser.userID)
						|| participantCacheUser.getMutes().contains(cacheUser.userID)
				{
					participantPivot.hiddenCount = max(participantPivot.hiddenCount - 1, 0)
					pivotNeedsSave = true
				}
				// If the user has read the post being deleted, reduce their read count by 1.
				if participantPivot.readCount > postIndex {
					participantPivot.readCount -= 1
					pivotNeedsSave = true
				}
				if pivotNeedsSave {
					try await participantPivot.save(on: db)
				}
				else if participantPivot.$user.id != cacheUser.userID {
					adjustNotificationCountForUsers.append(participantPivot.$user.id)
				}
			}
			try await post.logIfModeratorAction(.delete, moderatorID: cacheUser.userID, on: db)
			return adjustNotificationCountForUsers
		}
		await dispatchEffect(on: req) {
			_ = try await subtractNotifications(users: adjustNotificationCountForUsers, type: .chatUnreadMsg(fez.requireID(), fez.fezType), on: req)
		}
		return .noContent
	}

	/// `POST /api/v3/fez/post/ID/react`
	///
	/// Adds the `PostReactionData` reaction to a chat post. This endpoint is idempotent.
	///
	/// - Throws: 400 error if the reaction is not a single emoji or a custom emoji token, or if the user already has
	///   `PostReactionData.maxReactionsPerUserPerPost` different reactions on the post. 403 error if user is the post's creator.
	func fezPostReactHandler(_ req: Request) async throws -> FezPostData {
		return try await fezPostReactionHandler(req, addsReaction: true) { post, userID, reaction, db in
			let ownReactions = try await FezPostReaction.query(on: db)
				.filter(\.$user.$id == userID)
				.filter(\.$post.$id == post.requireID())
				.all()
			guard !ownReactions.contains(where: { $0.emoji == reaction }) else {
				return false
			}
			try PostReactionData.guardBelowReactionLimit(ownReactions.count)
			let newReaction = try FezPostReaction(userID, post, emoji: reaction)
			try await newReaction.adoptChipPosition(on: db)
			try await newReaction.save(on: db)
			return true
		}
	}

	/// `POST /api/v3/fez/post/ID/unreact`
	///
	/// Removes the `PostReactionData` reaction from a chat post. This endpoint is idempotent.
	func fezPostUnreactHandler(_ req: Request) async throws -> FezPostData {
		return try await fezPostReactionHandler(req, addsReaction: false) { post, userID, reaction, db in
			guard let existing = try await FezPostReaction.query(on: db)
				.filter(\.$user.$id == userID)
				.filter(\.$post.$id == post.requireID())
				.filter(\.$emoji == reaction)
				.first()
			else {
				return false
			}
			try await existing.delete(on: db)
			return true
		}
	}

	/// Checks that the user may react to the post, applies `change` under the post's reaction lock, and returns the post
	/// with its current reactions. `change` returns whether it altered the reactions; members viewing the chat are only
	/// sent an update when it did. Only users who may post can add reactions, and not to posts by users they block or
	/// who block them, but anyone can remove their own.
	private func fezPostReactionHandler(
		_ req: Request,
		addsReaction: Bool,
		_ change: @escaping @Sendable (FezPost, UUID, String, Database) async throws -> Bool
	) async throws -> FezPostData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		if addsReaction {
			try cacheUser.guardCanCreateContent(customErrorString: "user cannot add reactions")
		}
		let reaction = try req.content.decode(PostReactionData.self).validatedReaction()
		let post = try await FezPost.findFromParameter(fezPostIDParam, on: req)
		let fez = try await post.$fez.get(on: req.db)
		try guardReactionFeature(fez, user: cacheUser)
		guard userCanViewMemberData(user: cacheUser, fez: fez, on: req) else {
			throw Abort(.forbidden, reason: "user cannot view this \(fez.fezType.lfgLabel)")
		}
		guard post.$author.id != cacheUser.userID else {
			throw Abort(.forbidden, reason: "user cannot react to own post")
		}
		if addsReaction, cacheUser.getBlocks().contains(post.$author.id) {
			throw Abort(.notFound, reason: "post is not available")
		}
		let userID = cacheUser.userID
		let changed = try await PostReactionTransaction(post).run(on: req.db) { db in
			try await change(post, userID, reaction, db)
		}
		// Each member sees these reactions minus those of the users they block, so the broadcast starts from all
		// of them.
		let postID = try post.requireID()
		let snapshot = try await PostReactionBuilder.fez(postIDs: [postID], hiding: [], on: req)[postID] ?? .init()
		let visible = snapshot.hiding(cacheUser.getBlocks())
		let postData = try FezPostData(post: post, author: req.userCache.getHeader(post.$author.id),
			reactions: visible.reactions, reactionRevision: visible.revision)
		if changed {
			await dispatchEffect(on: req) {
				try await forwardReactionChangeToSockets(fez, post: post, snapshot: snapshot, on: req)
			}
		}
		return postData
	}

	/// Applies the correct chat feature gate while preserving the existing THO/admin bypass.
	private func guardReactionFeature(_ fez: FriendlyFez, user: UserCacheData) throws {
		let feature: SwiftarrFeature = fez.fezType == .closed ? .seamail : (fez.fezType.isPrivateEventType ? .personalevents : .friendlyfez)
		if Settings.shared.disabledFeatures.isFeatureDisabled(feature), !["THO", "admin"].contains(user.username) {
			throw Abort(.unavailableForLegalReasons, reason: "This feature has been disabled by the server admins.")
		}
	}

	/// `POST /api/v3/fez/post/ID/report`
	///
	/// Creates a `Report` regarding the specified `FezPost`.
	///
	/// - Note: The accompanying report message is optional on the part of the submitting user,
	///   but the `ReportData` is mandatory in order to allow one. If there is no message,
	///   send an empty string in the `.message` field.
	///
	/// - Parameter postID: in URL path, the ID of the post being reported.
	/// - Parameter requestBody: `ReportData` payload in the HTTP body.
	/// - Throws: 400 error if the post is private.
	/// - Throws: 404 error if the parent fez of the post could not be found.
	/// - Returns: 201 Created on success.
	func reportFezPostHandler(_ req: Request) async throws -> HTTPStatus {
		let submitter = try req.auth.require(UserCacheData.self)
		let data = try req.content.decode(ReportData.self)
		let reportedPost = try await FezPost.findFromParameter(fezPostIDParam, on: req)
		guard let reportedFriendlyFez = try await FriendlyFez.find(reportedPost.$fez.id, on: req.db) else {
			throw Abort(.notFound, reason: "While trying to file report: could not find container for post")
		}
		guard reportedFriendlyFez.fezType != FezType.closed else {
			throw Abort(.badRequest, reason: "cannot report private (closed) posts")
		}
		return try await reportedPost.fileReport(submitter: submitter, submitterMessage: data.message, on: req)
	}

	// MARK: Fez Management

	/// `POST /api/v3/fez/create`
	///
	/// Create a `FriendlyFez`. The creating user is automatically added to the participant list.
	///
	/// The list of recognized values for use in the `.fezType` field is obtained from
	/// `GET /api/v3/fez/types`.
	///
	/// The `startTime`, `endTime`, and `location` fields are optional. Pass nil for these fields if the
	/// values are unknown/not applicable. Clients should convert nils in these fields to "TBD" for display.
	///
	/// - Important: Do **not** pass "0" as the date value. Unless you really are scheduling
	///   something for the first stroke of midnight in 1970.
	///
	/// A value of 0 in either the `.minCapacity` or `.maxCapacity` fields indicates an undefined
	/// limit: "there is no minimum", "there is no maximum".
	///
	/// `FezContentData` may optionally include a `firstPost`, which creates the fez's opening post
	/// in the same call--similar to how `POST /api/v3/forum/categories/ID/create` takes a `firstPost`.
	/// This is ignored for `.personalEvent` fez types, which don't support posts. The same image-count
	/// rules that apply to `POST /api/v3/fez/ID/post` apply here (0 images for Seamail types, 1 image
	/// otherwise). `firstPost`'s own `postAsModerator`/`postAsTwitarrTeam` flags govern the post's
	/// author independently of this call's `createdByModerator`/`createdByTwitarrTeam` flags; set both
	/// if the fez owner and post author should match.
	///
	/// - Parameter requestBody: `FezContentData` payload in the HTTP body.
	/// - Throws: 400 error if the supplied data does not validate.
	/// - Returns: 201 Created; `FezData` containing the newly created fez.
	func createHandler(_ req: Request) async throws -> Response {
		let data: FezContentData = try ValidatingJSONDecoder().decode(FezContentData.self, fromBodyOf: req)
		let apptData =  try await createChat(req, data: data)
		let response = Response(status: .created)
		try response.content.encode(apptData)
		return response
	}
	
	/// `POST /api/v3/fez/ID/cancel`
	///
	/// Cancel a FriendlyFez. Owner only. Cancelling a Fez is different from deleting it. A canceled fez is still visible; members may still post to it.
	/// But, a cenceled fez does not show up in searches for open fezzes, and should be clearly marked in UI to indicate that it's been canceled.
	///
	/// - Parameter fezID: in URL path.
	/// - Throws: 403 error if user is not the fez owner. A 5xx response should be
	///   reported as a likely bug, please and thank you.
	/// - Returns: `FezData` with the updated fez info.
	func cancelHandler(_ req: Request) async throws -> FezData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req)
		guard fez.$owner.id == cacheUser.userID else {
			throw Abort(.forbidden, reason: "user does not own this \(fez.fezType.lfgLabel)")
		}
		guard !cacheUser.preregistrationApplies || fez.fezType.isPreregistrationType else {
			throw Abort(.forbidden, reason: "Seamail is not available during preregistration.")
		}
		fez.cancelled = true
		try await fez.save(on: req.db)
		for fezParticipant in fez.participantArray {
			try await storeNextJoinedAppointment(userID: fezParticipant, on: req)
		}
		let cancelNotifyTargets = fez.participantArray.filter { $0 != cacheUser.userID }
			try await addNotifications(users: cancelNotifyTargets, type: .chatCanceled(fez.requireID(), fez.fezType), info: "\(fez.title) has been canceled", on: req)
		let pivot = try await fez.$participants.$pivots.query(on: req.db).filter(\.$user.$id == cacheUser.userID)
			.first()
		return try buildFezData(from: fez, with: pivot, for: cacheUser, on: req)
	}

	/// `POST /api/v3/fez/ID/delete`
	/// `DELETE /api/v3/fez/ID`
	///
	/// Delete the specified `FriendlyFez`. This soft-deletes the fez. Posts are left as-is.
	///
	/// To delete, the user must have an access level allowing them to delete the fez. Currently this means moderators and above.
	/// The owner of a fez may Cancel the fez, which tells the members the fez was cancelled, but does not delete it.
	/// However, a Personal Event can be deleted by its creator, as that LFG type doesn't allow participants to be added to it.
	///
	/// - Parameter fezID: in URL path.
	/// - Throws: 403 error if the user is not permitted to delete.
	/// - Returns: 204 No Content on success.
	func fezDeleteHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req)
		if cacheUser.preregistrationApplies, fez.$owner.id != cacheUser.userID {
			throw Abort(.forbidden, reason: "User does not own this \(fez.fezType.lfgLabel).")
		}
		guard fez.fezType == .personalEvent || cacheUser.accessLevel.canEditOthersContent() else {
			throw Abort(.forbidden, reason: "User does not have access to delete an \(fez.fezType.lfgLabel).")
		}
		try cacheUser.guardCanModifyContent(fez)
		try await req.db.transaction { db in
			try await fez.logIfModeratorAction(.delete, moderatorID: cacheUser.userID, on: db)
			try await fez.$participants.detachAll(on: db).get()
			try await fez.delete(on: db)
		}
		await dispatchEffects(
			on: req,
			{ try await deleteFezNotifications(userIDs: fez.participantArray, fez: fez, on: req) },
			{ try await storeNextJoinedAppointment(userID: cacheUser.userID, on: req) }
		)
		return .noContent
	}

	/// `POST /api/v3/fez/ID/update`
	///
	/// Update the specified FriendlyFez with the supplied data. Updating a cancelled fez will un-cancel it.
	/// Does not process the initialUsers field; use the user add/remove routes to change the participants.
	///
	/// - Note: All fields in the supplied `FezContentData` must be filled, just as if the fez
	///   were being created from scratch. If there is demand, using a set of more efficient
	///   endpoints instead of this single monolith can be considered.
	///
	/// - Parameter fezID: in URL path.
	/// - Parameter requestBody: `FezContentData` payload in the HTTP body.
	/// - Throws: 400 error if the data is not valid. 403 error if user is not fez owner.
	///   A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `FezData` containing the updated fez info.
	func updateHandler(_ req: Request) async throws -> FezData {
		// see FezContentData.validations()
		let data = try ValidatingJSONDecoder().decode(FezContentData.self, fromBodyOf: req)
		return try await updateChat(req, data: data)
	}

	/// `POST /api/v3/fez/ID/user/ID/add`
	///
	/// Add the specified `User` to the specified LFG or open chat. This lets the owner invite others.
	///
	/// - Parameter fezID: in URL path.
	/// - Parameter userID: in URL path.
	/// - Throws: 400 error if user is already in barrel. 403 error if requester is not fez
	///   owner. A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `FezData` containing the updated fez info.
	func userAddHandler(_ req: Request) async throws -> FezData {
		let requester = try req.auth.require(UserCacheData.self)
		// get fez and user to add
		let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req)
		guard fez.fezType != .closed else {
			throw Abort(.forbidden, reason: "Cannot add users to closed chat")
		}
		guard fez.fezType != .personalEvent else {
			throw Abort(.forbidden, reason: "Cannot add users to personal events.")
		}
		guard let addingUserID = req.parameters.get(userIDParam.paramString, as: UUID.self),
			let cacheUser = req.userCache.getUser(addingUserID)
		else {
			throw Abort(.forbidden, reason: "invalid user ID in request parameter")
		}
		guard fez.$owner.id == requester.userID else {
			throw Abort(.forbidden, reason: "requester does not own \(fez.fezType.lfgLabel)")
		}
		guard !fez.participantArray.contains(addingUserID) else {
			throw Abort(.badRequest, reason: "user is already in \(fez.fezType.lfgLabel)")
		}
		guard !requester.getBlocks().contains(addingUserID) else {
			throw Abort(.badRequest, reason: "user is not available")
		}
		let blocksAndMutes = cacheUser.getBlocks().union(cacheUser.getMutes())
		let newParticipant = try await req.db.transaction { db -> FezParticipant in
			fez.participantArray.append(addingUserID)
			let hiddenPostCount = try await fez.$fezPosts.query(on: db).filter(\.$author.$id ~~ blocksAndMutes).count()
			let newParticipant = try await getUserPivotForAdd(lfg: fez, userID: addingUserID, on: db)
			newParticipant.readCount = 0
			newParticipant.hiddenCount = hiddenPostCount
			newParticipant.addedTo = true
			try await fez.save(on: db)
			try await newParticipant.save(on: db)
			return newParticipant
		}
		await dispatchEffects(
			on: req,
			// Tell chat members listening on chat sockets about the new member
			{ try await forwardMembershipChangeToSockets(fez, participantID: addingUserID, joined: true, on: req) },
			// Notify the new member they've been added
			{ try await notifyAddedToFez(fez, for: newParticipant, by: requester, on: req) }
		)
		let effectiveUser = getEffectiveUser(user: requester, req: req, fez: fez)
		let requesterPivot = try await fez.$participants.$pivots.query(on: req.db).filter(\.$user.$id == effectiveUser.userID).first()
		await dispatchEffect(on: req) {
			try await storeNextJoinedAppointment(userID: addingUserID, on: req)
		}
		return try buildFezData(from: fez, with: requesterPivot, for: requester, on: req)
	}

	/// `POST /api/v3/fez/:fezID/user/:userID/remove`
	///
	/// Remove the specified `User` from the specified FriendlyFez. This lets a fez owner remove others.
	/// Moderators may also remove users from a fez they don't own; this is logged in the moderator action log.
	///
	/// - Parameter fezID: in URL path.
	/// - Parameter userID: in URL path.
	/// - Throws: 400 error if user is not in the barrel. 403 error if requester is not fez
	///   owner or a moderator, or if the target user is the fez's owner. A 5xx response should
	///   be reported as a likely bug, please and thank you.
	/// - Returns: `FezData` containing the updated fez info.
	func userRemoveHandler(_ req: Request) async throws -> FezData {
		let requester = try req.auth.require(UserCacheData.self)
		// get fez and user to remove
		let removeUser = try await User.findFromParameter(userIDParam, on: req)
		let removeUserID = try removeUser.requireID()
		let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req)
		guard fez.fezType != .closed else {
			throw Abort(.forbidden, reason: "Cannot remove users from closed chat")
		}
		try requester.guardCanModifyContent(fez, customErrorString: "requester does not own \(fez.fezType.lfgLabel)")
		guard removeUserID != fez.$owner.id else {
			throw Abort(.forbidden, reason: "Cannot remove the owner from \(fez.fezType.lfgLabel)")
		}
		guard let index = fez.participantArray.firstIndex(of: removeUserID) else {
			throw Abort(.badRequest, reason: "user is not a member of this \(fez.fezType.lfgLabel)")
		}
		// Save a FezEditRecord containing the participant list before removal
		let fezEdit = try FriendlyFezEdit(fez: fez, editorID: requester.userID)
		// remove user
		fez.participantArray.remove(at: index)
		try await req.db.transaction { db in
			try await fezEdit.save(on: db)
			try await fez.logIfModeratorAction(.edit, moderatorID: requester.userID, on: db)
			try await fez.save(on: db)
			try await fez.$participants.detach(removeUser, on: db)
		}
		await dispatchEffects(
			on: req,
			{ try await deleteFezNotifications(userIDs: [removeUserID], fez: fez, on: req) },
			{ try await forwardMembershipChangeToSockets(fez, participantID: removeUserID, joined: false, on: req) }
		)
		let effectiveUser = getEffectiveUser(user: requester, req: req, fez: fez)
		let pivot = try await fez.$participants.$pivots.query(on: req.db).filter(\.$user.$id == effectiveUser.userID).first()
		return try buildFezData(from: fez, with: pivot, for: requester, on: req)
	}

	/// `POST /api/v3/fez/ID/report`
	///
	/// Creates a `Report` regarding the specified `Fez`. This reports on the Fez itself, not any of its posts in particular. This could mean a
	/// Fez with reportable content in its Title, Info, or Location fields, or a bunch of reportable posts in the fez.
	///
	/// Only LFGs and Private Events can be reported at the container level this way; the resulting report's type
	/// will be `.fez` for an LFG or `.privateEvent` for a Private Event. Seamail chats (open or closed) can't be
	/// reported as a whole--report individual messages instead. Personal Events can't be reported at all, since
	/// they're visible only to their owner.
	///
	/// - Note: The accompanying report message is optional on the part of the submitting user,
	///   but the `ReportData` is mandatory in order to allow one. If there is no message,
	///   send an empty string in the `.message` field.
	///
	/// - Parameter fezID: in URL path, the Fez ID to report.
	/// - Parameter requestBody: `ReportData`
	/// - Throws: 403 error if the Fez is a Seamail chat or a Personal Event.
	/// - Returns: 201 Created on success.
	func reportFezHandler(_ req: Request) async throws -> HTTPStatus {
		let submitter = try req.auth.require(UserCacheData.self)
		let data = try req.content.decode(ReportData.self)
		let reportedFez = try await FriendlyFez.findFromParameter(fezIDParam, on: req)
		guard !reportedFez.fezType.isSeamailType else {
			throw Abort(.forbidden, reason: "Cannot file reports on Seamail chats. Report individual messages instead.")
		}
		guard reportedFez.fezType != .personalEvent else {
			throw Abort(.forbidden, reason: "Cannot file reports on your own personal event")
		}
		return try await reportedFez.fileReport(submitter: submitter, submitterMessage: data.message, on: req)
	}

	// MARK: - Socket Functions

	/// `WS /api/v3/fez/:fezID/socket`
	///
	/// Opens a websocket to receive post, reaction, and membership updates for the given fez.
	/// - `SocketFezPostData` - sent when a post is added to the fez.
	/// - `SocketFezReactionData` - sent when reactions on a post change.
	/// - `SocketMemberChangeData` - sent when a member joins/leaves the fez.
	///
	/// Note that there's a bunch of other state change that can happen with a fez; I haven't built out code to send socket updates for them.
	/// The socket returned by this call is only intended for receiving updates; there are no client-initiated messages defined for this socket.
	/// Posting messages, leaving the fez, updating or canceling the fez and any other state changes should be performed using the various
	/// POST methods of this controller.
	///
	/// The server validates membership before sending out each socket message, but be sure to close the socket if the user leaves the fez.
	/// This method is designed to provide updates only while a user is viewing the fez in your app--don't open one of these sockets for each
	/// fez a user joins and keep them open continually. Use `WS /api/v3/notification/socket` for long-term status updates.
	func createFezSocket(_ req: Request, _ ws: WebSocket) async {
		do {
			let user = try req.auth.require(UserCacheData.self)
			let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req)
			guard userCanViewMemberData(user: user, fez: fez, on: req), let fezID = try? fez.requireID() else {
				throw Abort(.badRequest, reason: "User can't vew messages in this LFG")
			}
			let userSocket = UserSocket(userID: user.userID, socket: ws, fezID: fezID, htmlOutput: false)
			try await req.webSocketStore.storeChatSocket(userSocket)

			ws.onClose.whenComplete { result in
				try? req.webSocketStore.removeChatSocket(userSocket)
			}
		}
		catch {
			try? await ws.close()
		}
	}

	// Checks for sockets open on this fez, and sends the post to each of them.
	func forwardPostToSockets(_ fez: FriendlyFez, _ post: FezPost, on req: Request) async throws {
		let postAuthor = try req.userCache.getHeader(post.$author.id)
		let sockets = try await req.webSocketStore.getChatSockets(fez.requireID())
		for userSocket in sockets {
			guard let socketOwner = req.userCache.getUser(userSocket.userID),
					userCanViewMemberData(user: socketOwner, fez: fez, on: req),
					!(socketOwner.getBlocks().contains(postAuthor.userID) || socketOwner.getMutes().contains(postAuthor.userID)) else {
				// Skip only this socket; returning here would drop the post for every remaining socket.
				continue
			}
			var leafPost = try SocketFezPostData(post: post, author: postAuthor)
			if userSocket.htmlOutput {
				struct FezPostContext: Encodable {
					struct ThreadContext: Encodable {
						var fezType: FezType
					}
					var fez: ThreadContext
					var userID: UUID
					var fezPost: SocketFezPostData
					var showModButton: Bool
					var reactionActionPrefix: String
				}
				let ctx = FezPostContext(fez: .init(fezType: fez.fezType), userID: userSocket.userID, fezPost: leafPost,
						showModButton: socketOwner.accessLevel.hasAccess(.moderator) && fez.fezType != .closed,
						reactionActionPrefix: fez.fezType == .closed ? "/seamail/post" : (fez.fezType.isPrivateEventType ? "/privateevent/post" : "/lfg/post"))
				leafPost.html = try await req.view.render("Fez/fezPost", ctx) .flatMapThrowing { postBuffer -> String? in
					if let data = postBuffer.data.getData(at: 0, length: postBuffer.data.readableBytes),
							let htmlString = String(data: data, encoding: .utf8) {
						return htmlString
					}
					return nil 
				}.get()
			}
			let data = try JSONEncoder().encode(leafPost)
			if let dataString = String(data: data, encoding: .utf8) {
				try await userSocket.socket.send(dataString)
			}
		}
	}

	/// Sends a post's reactions to members currently viewing the chat, each without the reactions of users they block.
	func forwardReactionChangeToSockets(_ fez: FriendlyFez, post: FezPost, snapshot: PostReactionBuilder.Snapshot,
		on req: Request) async throws
	{
		let postID = try post.requireID()
		let author = try req.userCache.getHeader(post.$author.id)
		let sockets = try await req.webSocketStore.getChatSockets(fez.requireID())
		for userSocket in sockets {
			guard let socketOwner = req.userCache.getUser(userSocket.userID),
				userCanViewMemberData(user: socketOwner, fez: fez, on: req),
				!(socketOwner.getBlocks().contains(author.userID) || socketOwner.getMutes().contains(author.userID))
			else { continue }
			let visible = snapshot.hiding(socketOwner.getBlocks())
			var payload = SocketFezReactionData(postID: postID, reactions: visible.reactions,
				reactionRevision: visible.revision)
			if userSocket.htmlOutput {
				struct ReactionFragmentContext: Encodable {
					var reactions: [ReactionData]
					var userID: UUID
					var author: UserHeader
					var postID: Int
					var reactionActionPrefix: String
				}
				payload.html = try await req.view.render(
					"Fez/fezPostReactions",
					ReactionFragmentContext(reactions: visible.reactions, userID: userSocket.userID,
						author: author, postID: postID,
						reactionActionPrefix: fez.fezType == .closed ? "/seamail/post" : (fez.fezType.isPrivateEventType ? "/privateevent/post" : "/lfg/post"))
				).flatMapThrowing { rendered -> String in
					guard let data = rendered.data.getData(at: 0, length: rendered.data.readableBytes),
						let html = String(data: data, encoding: .utf8)
					else {
						throw Abort(.internalServerError, reason: "Unable to render reaction fragment")
					}
					return html
				}.get()
			}
			let data = try JSONEncoder().encode(payload)
			guard let dataString = String(data: data, encoding: .utf8) else { continue }
			try await userSocket.socket.send(dataString)
		}
	}

	// Checks for sockets open on this fez, and sends the membership change info to each of them.
	func forwardMembershipChangeToSockets(_ fez: FriendlyFez, participantID: UUID, joined: Bool, on req: Request) async throws
	{
		try await req.webSocketStore.getChatSockets(fez.requireID()).forEach { userSocket in
			let participantHeader = try req.userCache.getHeader(participantID)
			guard let socketOwner = req.userCache.getUser(userSocket.userID),
				userCanViewMemberData(user: socketOwner, fez: fez, on: req),
				!socketOwner.getBlocks().contains(participantHeader.userID)
			else {
				return
			}
			var change = SocketFezMemberChangeData(user: participantHeader, joined: joined)
			if userSocket.htmlOutput {
				change.html = "<i>\(participantHeader.username) has \(joined ? "entered" : "left") the chat</i>"
			}
			let data = try JSONEncoder().encode(change)
			if let dataString = String(data: data, encoding: .utf8) {
				userSocket.socket.send(dataString)
			}
		}
	}

	/// `POST /api/v3/fez/:fez_ID/mute`
	///
	/// Mute the specified `Fez` for the current user.
	///
	/// - Parameter fez_ID: In the URL path.
	/// - Returns: 201 Created on success; 200 OK if already muted.
	func muteAddHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req)
		guard !cacheUser.getBlocks().contains(fez.$owner.id) else {
			throw Abort(.notFound, reason: "this \(fez.fezType.lfgLabel) is not available")
		}
		let fezParticipant = try await getOwnFezParticipant(fez: fez, cacheUser: cacheUser, req: req)

		if fezParticipant.isFavorite {
			throw Abort(.badRequest, reason: "Cannot mute a favorited \(fez.fezType.lfgLabel).")
		}
		if fezParticipant.isMuted == true {
			return .ok
		}
		fezParticipant.isMuted = true
		try await fezParticipant.save(on: req.db)
		try await storeNextJoinedAppointment(userID: cacheUser.userID, on: req)
		return .created
	}

	/// `POST /api/v3/fez/:fez_ID/mute/remove`
	/// `DELETE /api/v3/fez/:fez_ID/mute`
	///
	/// Unmute the specified `Fez` for the current user.
	///
	/// - Parameter fez_ID: In the URL path.
	/// - Throws: 400 error if the forum was not muted.
	/// - Returns: 204 No Content on success; 200 OK if already not muted.
	func muteRemoveHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req)
		guard !cacheUser.getBlocks().contains(fez.$owner.id) else {
			throw Abort(.notFound, reason: "this \(fez.fezType.lfgLabel) is not available")
		}
		let fezParticipant = try await getOwnFezParticipant(fez: fez, cacheUser: cacheUser, req: req)

		if fezParticipant.isMuted != true {
			return .ok
		}
		fezParticipant.isMuted = nil
		try await fezParticipant.save(on: req.db)
		try await storeNextJoinedAppointment(userID: cacheUser.userID, on: req)
		return .noContent
	}

	/// `POST /api/v3/fez/:fez_ID/favorite`
	///
	/// Favorite the specified `Fez` for the current user. Lets the user flag a chat (Seamail, LFG, or
	/// Private Event) they intend to come back to later; offers a filter criteria similar to `onlynew`.
	/// Only members of the fez may favorite it. Unjoining a fez implies unfavoriting it, as the favorite
	/// flag is stored on the per-user membership pivot, which is deleted on unjoin.
	///
	/// For privileged mailboxes (the shared `@moderator`/`@TwitarrTeam` seamail), favoriting uses the
	/// requesting user's own `FezParticipant` pivot, not a pivot shared by the whole team, so favoriting
	/// a privileged-mailbox chat only affects the user who favorited it.
	///
	/// - Parameter fez_ID: In the URL path.
	/// - Returns: 201 Created on success; 200 OK if already favorited.
	func favoriteAddHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req)
		guard !cacheUser.getBlocks().contains(fez.$owner.id) else {
			throw Abort(.notFound, reason: "this \(fez.fezType.lfgLabel) is not available")
		}
		let fezParticipant = try await getOwnFezParticipant(fez: fez, cacheUser: cacheUser, req: req)

		if fezParticipant.isMuted == true {
			throw Abort(.badRequest, reason: "Cannot favorite a muted \(fez.fezType.lfgLabel).")
		}
		if fezParticipant.isFavorite {
			return .ok
		}
		fezParticipant.isFavorite = true
		try await fezParticipant.save(on: req.db)
		return .created
	}

	/// `POST /api/v3/fez/:fez_ID/favorite/remove`
	/// `DELETE /api/v3/fez/:fez_ID/favorite`
	///
	/// Unfavorite the specified `Fez` for the current user.
	///
	/// - Parameter fez_ID: In the URL path.
	/// - Returns: 204 No Content on success; 200 OK if already not favorited.
	func favoriteRemoveHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req)
		guard !cacheUser.getBlocks().contains(fez.$owner.id) else {
			throw Abort(.notFound, reason: "this \(fez.fezType.lfgLabel) is not available")
		}
		let fezParticipant = try await getOwnFezParticipant(fez: fez, cacheUser: cacheUser, req: req)

		if !fezParticipant.isFavorite {
			return .ok
		}
		fezParticipant.isFavorite = false
		try await fezParticipant.save(on: req.db)
		return .noContent
	}
}

// MARK: - Helper Functions

extension FezController {

	// This is the bulk of the joinedHandler, pulled out into a separate fn. This allows us to modify the urlQuery arguments
	// before calling.
	func getJoinedChats(_ req: Request, urlQuery: FezURLQueryStruct) async throws -> FezListData {
		let pagination = urlQuery.pagination
		let cacheUser = try req.auth.require(UserCacheData.self)
		let effectiveUser = try getEffectiveUser(user: cacheUser, req: req)

		// If accessing a privileged mailbox, we need to include fezzes where the privileged mailbox user is a participant
		// and ensure FezParticipants exist for the actual user
		if effectiveUser.userID != cacheUser.userID {
			// Find all FezParticipants where the privileged mailbox user is the participant
			// This gives us all fezzes where the privileged mailbox user is a member
			let privilegedPivots = try await FezParticipant.query(on: req.db)
				.filter(\.$user.$id == effectiveUser.userID)
				.join(FriendlyFez.self, on: \FezParticipant.$fez.$id == \FriendlyFez.$id)
				.all()
			
			// Ensure FezParticipants exist for the actual user for these privileged mailbox conversations
			for privilegedPivot in privilegedPivots {
				let fez = try privilegedPivot.joined(FriendlyFez.self)
				_ = try await ensureFezParticipantForUser(fez: fez, user: cacheUser, on: req, isPrivilegedMailbox: true)
			}
		}
		
		// We just also need to do a particiation check against the effective user
		// now that we build pivots for privileged mailboxes.
		let query = FezParticipant.query(on: req.db)
			.join(FriendlyFez.self, on: \FezParticipant.$fez.$id == \FriendlyFez.$id)
			// Use the actual user's ID because we always track particiation now.
			.filter(\.$user.$id == cacheUser.userID)
			// This next part is hideous but seems to be the only schema-safe way to do a
			// "FIELD contains VALUE" filter when what we want is "VALUE in FIELD".
			// This uses the effective user because that dictates whether you're coming in as
			// actual user or privileged mailbox user. Simply filtering on actual shows privileged
			// chats in the personal seamail.
			.filter(
				DatabaseQuery.Field.path(FriendlyFez.path(for: \.$participantArray), schema: FriendlyFez.schema),
				.custom("@>"),
				DatabaseQuery.Value.custom("ARRAY['\(unsafeRaw: effectiveUser.userID.uuidString)']::uuid[]" as SQLQueryString)
			)
		if let includeTypes = try urlQuery.getTypes() {
			query.filter(FriendlyFez.self, \.$fezType ~~ includeTypes)
		}
		else if let excludeTypes = try urlQuery.getExcludeTypes() {
			query.filter(FriendlyFez.self, \.$fezType !~ excludeTypes)
		}

		if let dayFilter = req.query[Int.self, at: "cruiseday"] {
			let portCalendar = Settings.shared.getPortCalendar()
			if let dayStart = portCalendar.date(byAdding: .day, value: dayFilter, to: Settings.shared.cruiseStartDate()),
					let dayEnd = portCalendar.date(byAdding: DateComponents(day: 1, hour: 3), to: dayStart) {
				query.filter(FriendlyFez.self, \.$endTime >= dayStart).filter(FriendlyFez.self, \.$startTime < dayEnd)
			}
		}

		if urlQuery.hidePast ?? false {
			let searchStartTime = Settings.shared.timeZoneChanges.displayTimeToPortTime().addingTimeInterval(-3600)
			query.filter(FriendlyFez.self, \.$startTime > searchStartTime)
		}

		if let onlyNew = urlQuery.onlynew {
			// Uses a custom filter to test "readCount + hiddenCount < FriendlyFez.postCount". If true, there's unread messages
			// in this chat. Also includes chats where addedTo == true (user was recently added to the chat).
			// Because it uses a custom filter for parameter 1, the other params use the weird long-form notation.
			if onlyNew {
				// Include fezzes with unread messages OR where user was recently added
				query.group(.or) { group in
					group.filter(
						DatabaseQuery.Field.custom("\(FezParticipant().$readCount.key) + \(FezParticipant().$hiddenCount.key)"),
						DatabaseQuery.Filter.Method.lessThan,
						DatabaseQuery.Field.path(FriendlyFez.path(for: \.$postCount), schema: FriendlyFez.schema)
					)
					group.filter(FezParticipant.self, \.$addedTo == true)
				}
			} else {
				// Only include fezzes with no unread messages AND not recently added
				query.filter(
					DatabaseQuery.Field.custom("\(FezParticipant().$readCount.key) + \(FezParticipant().$hiddenCount.key)"),
					DatabaseQuery.Filter.Method.equal,
					DatabaseQuery.Field.path(FriendlyFez.path(for: \.$postCount), schema: FriendlyFez.schema)
				)
				query.filter(FezParticipant.self, \.$addedTo == false)
			}
		}
		if urlQuery.favorite == true {
			query.filter(FezParticipant.self, \.$isFavorite == true)
		}
		if var searchStr = urlQuery.search {
			searchStr = searchStr.escapedForSQLWildcards()
			query.join(FezPost.self, on: \FezPost.$fez.$id == \FriendlyFez.$id, method: .left)
			query.group(.or) { group in
				group.fullTextFilter(FezPost.self, \.$text, searchStr)
					.fullTextFilter(FriendlyFez.self, \.$title, searchStr)
					.fullTextFilter(FriendlyFez.self, \.$info, searchStr)
			}
			// We joined FezPost above, but we need to exclude its fields from the result set to prevent duplicates
			query.fields(for: FezParticipant.self).fields(for: FriendlyFez.self).unique()
		}
		if let matchID = urlQuery.matchID {
			query.filter(\.$id == matchID)
		}
		let fezCount = try await query.count()
		let pivots = try await query.copy().sort(FezParticipant.self, \.$isMuted, .descending)
			.sort(FriendlyFez.self, \.$updatedAt, .descending).range(pagination.range).all()
		let fezDataArray = try pivots.map { pivot -> FezData in
			let fez = try pivot.joined(FriendlyFez.self)
			return try buildFezData(from: fez, with: pivot, for: cacheUser, on: req)
		}
		return FezListData(paginator: Paginator(total: fezCount, start: pagination.start, limit: pagination.limit),
				fezzes: fezDataArray)
	}

	// This is the bulk of the createHandler, pulled out into a separate fn so we can pass in a custom FezContentData.
	func createChat(_ req: Request, data: FezContentData) async throws -> FezData {
		let user = try req.auth.require(UserCacheData.self)
		try user.guardCanCreateContent(customErrorString: "User cannot create LFGs/Seamails.")
		// see `FezContentData.validations()`
		if user.preregistrationApplies {
			guard data.fezType.isPreregistrationType else {
				throw Abort(.forbidden, reason: "Seamail is not available during preregistration.")
			}
			guard data.firstPost == nil else {
				throw Abort(.forbidden, reason: "Posts are not available during preregistration.")
			}
			guard data.initialUsers.allSatisfy({ $0 == user.userID }) else {
				throw Abort(.forbidden, reason: "Other users cannot be added during preregistration.")
			}
			guard data.createdByModerator != true, data.createdByTwitarrTeam != true, data.createdByCommunitySupport != true else {
				throw Abort(.forbidden, reason: "Cannot create as a privileged account during preregistration.")
			}
		}
		var creator = user
		if data.createdByCommunitySupport == true {
			guard user.canAccessCommunitySupport else {
				throw Abort(.badRequest, reason: "Must be on the Community Support team to post as @CommunitySupport")
			}
			guard let csUser = PrivilegedUser.CommunitySupport.cachedUser(on: req) else {
				throw Abort(.internalServerError, reason: "Cannot find @CommunitySupport user")
			}
			creator = csUser
		}
		else if data.createdByTwitarrTeam == true {
			guard user.accessLevel >= .twitarrteam else {
				throw Abort(.badRequest, reason: "Must have TwitarrTeam access to post as @TwitarrTeam")
			}
			guard let ttUser = req.userCache.getUser(username: PrivilegedUser.TwitarrTeam.rawValue) else {
				throw Abort(.internalServerError, reason: "Cannot find @TwitarrTeam user")
			}
			creator = ttUser
		}
		else if data.createdByModerator == true {
			guard user.accessLevel >= .moderator else {
				throw Abort(.badRequest, reason: "Must have moderator access to post as @moderator")
			}
			guard let modUser = req.userCache.getUser(username: PrivilegedUser.moderator.rawValue) else {
				throw Abort(.internalServerError, reason: "Cannot find @moderator user")
			}
			creator = modUser
		}
		// This filters out anyone on the creator's blocklist and any duplicate IDs.
		var creatorBlocks = creator.getBlocks()
		var initialUsers = ([creator.userID] + data.initialUsers).filter { creatorBlocks.insert($0).inserted }
		if creator.userID != user.userID {
			initialUsers = initialUsers.filter { $0 != user.userID }
		}
		guard data.fezType != .closed || initialUsers.count >= 2 else {
			throw Abort(.badRequest, reason: "Fewer than 2 users in seamail after applying user filters")
		}
		guard initialUsers.count >= 1 else {
			throw Abort(.badRequest, reason: "Cannot create \(data.fezType.lfgLabel) with 0 participants")
		}
		let visibility = try resolveVisibilityForCreate(fezType: data.fezType, requested: data.visibility)
		let fez = FriendlyFez(owner: creator.userID, fezType: data.fezType, visibility: visibility, title: data.title, info: data.info,
				location: data.location, startTime: data.startTime, endTime: data.endTime, minCapacity: data.minCapacity,
				maxCapacity: data.maxCapacity)
		fez.participantArray = initialUsers
		let participantIDs = initialUsers
		if let firstPost = data.firstPost {
			guard fez.fezType != .personalEvent else {
				throw Abort(.badRequest, reason: "Personal Events don't have posts.")
			}
			try guardFezPostContent(firstPost, fezType: fez.fezType)
		}
		// Users added by someone else (everyone except the user making the request and the creator persona) get an 'added to chat' flag and notification.
		let addedInitialUsers = Set(initialUsers).subtracting([user.userID, creator.userID])
		// The fez, its participants, and the optional first post all go in one transaction, so a failure part way can't leave behind a fez with no
		// members or no first post (which a client retry would then duplicate).
		let insertedFirstPost = try await withProcessedImages(data.firstPost?.images ?? [], usage: .fezPost, on: req) { filenames in
			try await req.db.transaction { db -> InsertedFezPost? in
				try await fez.save(on: db)
				let participants = try await User.query(on: db).filter(\.$id ~~ participantIDs).all()
				try await fez.$participants.attach(participants, on: db,
						{
							$0.readCount = 0
							$0.hiddenCount = 0
							$0.addedTo = addedInitialUsers.contains($0.$user.id)
						})
				guard let firstPost = data.firstPost else {
					return nil
				}
				return try await insertFezPost(to: fez, data: firstPost, imageFilename: filenames.first, cacheUser: user, on: req, db: db)
			}
		}
		// Everything past this point happens after the commit.
		for fezParticipant in fez.participantArray {
			await dispatchEffect(on: req) {
				try await storeNextJoinedAppointment(userID: fezParticipant, on: req)
			}
		}
		// Notify users who were added (does not include the creator)
		if !addedInitialUsers.isEmpty {
			await dispatchEffect(on: req) {
				try await redisNotifyAddedToFez(fez, users: Array(addedInitialUsers), by: creator, on: req)
			}
		}
		var posts: [FezPostData] = []
		if let insertedFirstPost = insertedFirstPost {
			await publishFezPost(insertedFirstPost, in: fez, cacheUser: user, on: req)
			posts = [try FezPostData(post: insertedFirstPost.post, author: insertedFirstPost.author.makeHeader())]
		}
		let creatorPivot = try await fez.$participants.$pivots.query(on: req.db).filter(\.$user.$id == creator.userID).first()
		let fezData = try buildFezData(from: fez, with: creatorPivot, posts: posts, for: user, on: req)
		return fezData
	}
	
	// This is the bulk of updateHandler, which the creator of a chat uses to update the chat's details.
	// For Seamail chats, only the title can be edited after creation. 
	// For all chat types, the particpant list can't be changed with this method; use the add/remove user routes instead.
	// Updating a chat always sets cancelled to false.
	// LFG-type chats can change their type to other LFG types (e.g. "Activity" to "Gaming"). Other chats can't change type.
	func updateChat(_ req: Request, data: FezContentData) async throws -> FezData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		// get fez
		let fez = try await FriendlyFez.findFromParameter(fezIDParam, on: req)
		try cacheUser.guardCanModifyContent(fez, customErrorString: "User cannot modify chat")
		if cacheUser.preregistrationApplies {
			guard fez.$owner.id == cacheUser.userID, fez.fezType.isPreregistrationType else {
				throw Abort(.forbidden, reason: "User cannot modify this \(fez.fezType.lfgLabel) during preregistration.")
			}
		}
		// A Personal Event can be converted into a Private Event, once, so that others can be invited. Nothing converts back.
		let isPersonalToPrivate = fez.fezType == .personalEvent && data.fezType == .privateEvent
		if isPersonalToPrivate {
			guard fez.$owner.id == cacheUser.userID else {
				throw Abort(.forbidden, reason: "Only the owner can convert a Personal Event to a Private Event.")
			}
		}
		guard data.fezType == fez.fezType || (fez.fezType.isLFGType && data.fezType.isLFGType) || isPersonalToPrivate else {
			throw Abort(.forbidden, reason: "Cannot change the type of a \(fez.fezType.lfgLabel) to \(data.fezType.label)")
		}
		if data.fezType == .personalEvent && !data.initialUsers.isEmpty {
			throw Abort(.forbidden, reason: "Personal Events cannot have other users.")
		}
		
		// For seamail types (closed/open), only allow editing the title
		if fez.fezType.isSeamailType {
			try guardEditSeamail(fez: fez, data: data)
		}
		let visibility = try resolveVisibilityForUpdate(fez: fez, newType: data.fezType, requested: data.visibility, cacheUser: cacheUser)

		// The edit record captures the fez's current contents, so build it before applying the changes.
		let fezEdit: FriendlyFezEdit? =
			data.title != fez.title || data.location != fez.location || data.info != fez.info
			? try FriendlyFezEdit(fez: fez, editorID: cacheUser.userID) : nil
		fez.fezType = data.fezType
		fez.visibility = visibility
		fez.title = data.title
		fez.info = data.info
		fez.startTime = Settings.shared.timeZoneChanges.serverTimeToPortTime(data.startTime)
		fez.endTime = Settings.shared.timeZoneChanges.serverTimeToPortTime(data.endTime)
		fez.location = data.location
		fez.minCapacity = data.minCapacity
		fez.maxCapacity = data.maxCapacity
		fez.cancelled = false
		try await req.db.transaction { db in
			if let fezEdit = fezEdit {
				try await fez.logIfModeratorAction(.edit, moderatorID: cacheUser.userID, on: db)
				try await fezEdit.save(on: db)
			}
			try await fez.save(on: db)
		}
		for fezParticipant in fez.participantArray {
			await dispatchEffect(on: req) {
				try await storeNextJoinedAppointment(userID: fezParticipant, on: req)
			}
		}
		let pivot = try await getUserPivot(lfg: fez, userID: cacheUser.userID, on: req.db)
		return try buildFezData(from: fez, with: pivot, for: cacheUser, on: req)
	}

	// MembersOnlyData is only filled in if:
	//	* The user is a member of the fez (pivot is not nil) OR
	//  * The user is a moderator and the fez is not private
	//
	// Pivot should always be nil if the current user is not a member of the fez.
	// To read the 'moderator' or 'twitarrteam' seamail, verify the requestor has access and call this fn with
	// the effective user's account.
	func buildFezData(from fez: FriendlyFez, with pivot: FezParticipant? = nil, posts: [FezPostData]? = nil,
			for cacheUser: UserCacheData, on req: Request, formerMember: Bool = false) throws -> FezData {
		let userBlocks = cacheUser.getBlocks()
		// init return struct
		let ownerHeader = try req.userCache.getHeader(fez.$owner.id)
		var fezData: FezData = try FezData(fez: fez, owner: ownerHeader)
		let userIsMember = pivot != nil && pivot?.deletedAt == nil
		if userIsMember || (cacheUser.accessLevel.hasAccess(.moderator) && fez.fezType != .closed) {
			let allParticipantHeaders = req.userCache.getHeaders(fez.participantArray)

			// masquerade blocked users
			let valids = allParticipantHeaders.map { (member: UserHeader) -> UserHeader in
				if userBlocks.contains(member.userID) {
					return UserHeader.Blocked
				}
				return member
			}
			// populate fezData's participant list and waiting list
			var participants: [UserHeader]
			var waitingList: [UserHeader]
			if valids.count > fez.maxCapacity && fez.maxCapacity > 0 {
				participants = Array(valids[valids.startIndex..<fez.maxCapacity])
				waitingList = Array(valids[fez.maxCapacity..<valids.endIndex])
			}
			else {
				participants = valids
				waitingList = []
			}

			// https://github.com/jocosocial/swiftarr/issues/240
			// Moderators can see postCount and readCount regardless of whether they've joined
			// or not. If they have joined, they should get their personal pivot data. If they
			// haven't joined, they shouldn't default to readCount=0 because then every LFG
			// appears with unread messages that cannot be cleared.
			let postCount = fez.postCount - (pivot?.hiddenCount ?? 0)
			fezData.members = FezData.MembersOnlyData(participants: participants, waitingList: waitingList, postCount: postCount,
					readCount: pivot?.readCount ?? postCount, posts: posts, isMuted: pivot?.isMuted ?? false,
					isFavorite: pivot?.isFavorite ?? false)
		} else {
			switch fez.visibility {
			case .private:
				// Former members retain the ability to see the (limited) data returned here, even though
				// they're not currently members--e.g. `/fez/former`. Everyone else is denied outright.
				guard formerMember else {
					throw Abort(.forbidden, reason: "You do not have access to this \(fez.fezType.lfgLabel)")
				}
			case .public, .unlisted:
				// fezData already has full title/info/location/times; .members stays nil.
				break
			}
		}
		return fezData
	}

	/// Builds one chat post response with the reactions `user` can see.
	private func buildFezPostData(_ post: FezPost, for user: UserCacheData, on req: Request) async throws -> FezPostData {
		let postID = try post.requireID()
		let reactionData =
			try await PostReactionBuilder.fez(postIDs: [postID], hiding: user.getBlocks(), on: req)[postID] ?? .init()
		return try FezPostData(
			post: post,
			author: req.userCache.getHeader(post.$author.id),
			reactions: reactionData.reactions,
			reactionRevision: reactionData.revision
		)
	}

	// Remember that there can be posts by authors who are not currently participants.
	func buildPostsForFez(_ fez: FriendlyFez, pivot: FezParticipant?, on req: Request, 
		user: UserCacheData, as effectiveUser: UserCacheData) async throws -> ([FezPostData], Paginator)
	{
		let readCount = pivot?.readCount ?? 0
		let hiddenCount = pivot?.hiddenCount ?? 0
		let requestedPagination = Pagination(on: req, maxPageSize: Settings.shared.maximumTwarrts)
		let defaultStart = ((readCount - 1) / requestedPagination.limit) * requestedPagination.limit
		let pagination = Pagination(
			start: req.query[Int.self, at: "start"],
			limit: requestedPagination.limit,
			defaultStart: defaultStart,
			maxPageSize: Settings.shared.maximumTwarrts
		)
		let boundedPagination = Pagination(
			start: pagination.start.clamped(to: 0...fez.postCount),
			limit: pagination.limit,
			maxPageSize: Settings.shared.maximumTwarrts
		)
		// get posts
		let posts = try await FezPost.query(on: req.db)
			.filter(\.$fez.$id == fez.requireID())
			.filter(\.$author.$id !~ user.getBlocks())
			.filter(\.$author.$id !~ user.getMutes())
			.sort(\.$createdAt, .ascending)
			.range(boundedPagination.range)
			.all()
		let postIDs = try posts.map { try $0.requireID() }
		let postReactionMap = try await PostReactionBuilder.fez(postIDs: postIDs, hiding: user.getBlocks(), on: req)
		let postDatas = try posts.map { post in
			let postID = try post.requireID()
			let reactionData = postReactionMap[postID] ?? .init()
			return try FezPostData(
				post: post,
				author: req.userCache.getHeader(post.$author.id),
				reactions: reactionData.reactions,
				reactionRevision: reactionData.revision
			)
		}
		let paginator = Paginator(
			total: fez.postCount - hiddenCount,
			start: boundedPagination.start,
			limit: boundedPagination.limit
		)

		// If this batch of posts is farther into the thread than the user has previously read, increase
		// the user's read count.
		if let pivot = pivot, boundedPagination.range.upperBound > pivot.readCount {
			pivot.readCount = min(boundedPagination.range.upperBound, fez.postCount - pivot.hiddenCount)
			try await pivot.save(on: req.db)
			// If the user has now read all the posts (except those hidden from them) mark this notification as viewed.
			// Only mark as read for the current user, not all users in the privileged mailbox group.
			if pivot.readCount + pivot.hiddenCount >= fez.postCount {
				try await markNotificationViewed(user: user, type: .chatUnreadMsg(fez.requireID(), fez.fezType), on: req)
			}
		}
		return (postDatas, paginator)
	}

	// Finds the FezParticipant for the given fez and user.
	func getUserPivot(lfg: FriendlyFez, userID: UUID, on db: Database) async throws -> FezParticipant? {
		return try await lfg.$participants.$pivots.query(on: db).filter(\.$user.$id == userID).first()
	}
	
	// Finds or creates a FezParticipant. FezParticipants are soft-deleted and uniqued on user+fez, so we need to check for an existing
	// (soft-deleted) pivot before re-adding a user to an lfg.
	func getUserPivotForAdd(lfg: FriendlyFez, userID: UUID, on db: Database) async throws -> FezParticipant {
		if let result = try await lfg.$participants.$pivots.query(on: db).filter(\.$user.$id == userID).withDeleted().first() {
			try await result.restore(on: db)
			return result
		}
		return try FezParticipant(userID, lfg)
	}

	/// Resolves the `FezParticipant` pivot to use for per-user chat settings (mute, favorite) actions.
	/// These settings are always tracked per actual user, even when the fez is a privileged mailbox chat
	/// (`@moderator`/`@TwitarrTeam` seamail) that multiple real users share access to--each real user gets
	/// their own pivot for it (see `ensureFezParticipantForUser`), so muting/favoriting a privileged-mailbox
	/// chat only affects the user who did it. We don't want `getEffectiveUser(user:req:fez:)`'s persona
	/// substitution here, only its "is this a privileged mailbox chat" signal, to decide whether to
	/// auto-create the calling user's own pivot if they haven't got one yet.
	///
	/// - Parameters:
	///   - fez: The FriendlyFez being muted/favorited.
	///   - cacheUser: The actual requesting user (never a moderator/TwitarrTeam persona).
	///   - req: The Request for database access.
	/// - Throws: 403 error if the fez isn't a privileged mailbox chat and the user has no existing pivot (isn't a member).
	/// - Returns: The requesting user's own `FezParticipant` pivot for this fez.
	func getOwnFezParticipant(fez: FriendlyFez, cacheUser: UserCacheData, req: Request) async throws -> FezParticipant {
		let effectiveUser = getEffectiveUser(user: cacheUser, req: req, fez: fez)
		if effectiveUser.userID != cacheUser.userID {
			return try await ensureFezParticipantForUser(fez: fez, user: cacheUser, on: req, isPrivilegedMailbox: true)
		}
		guard let pivot = try await fez.$participants.$pivots.query(on: req.db)
				.filter(\.$user.$id == cacheUser.userID).first() else {
			throw Abort(.forbidden, reason: "user is not a member of this fez")
		}
		return pivot
	}

	/// Ensures a FezParticipant exists for the given user and fez, creating and initializing it if needed.
	/// This is used when accessing privileged mailbox conversations to ensure per-user read tracking.
	///
	/// - Parameters:
	///   - fez: The FriendlyFez to ensure participation for
	///   - user: The UserCacheData for the actual user (not the effective/privileged mailbox user)
	///   - req: The Request for database access
	///   - isPrivilegedMailbox: Whether this is for a privileged mailbox context (effectiveUser != cacheUser)
	/// - Returns: The FezParticipant for the user, either existing or newly created
	func ensureFezParticipantForUser(fez: FriendlyFez, user: UserCacheData, on req: Request, isPrivilegedMailbox: Bool = false) async throws -> FezParticipant {
		// Check if a FezParticipant already exists
		if let existingPivot = try await getUserPivot(lfg: fez, userID: user.userID, on: req.db) {
			return existingPivot
		}
		
		// Create a new FezParticipant for the user
		let pivot = try await getUserPivotForAdd(lfg: fez, userID: user.userID, on: req.db)
		
		// Initialize readCount and hiddenCount
		let blocksAndMutes = user.getBlocks().union(user.getMutes())
		pivot.hiddenCount = try await fez.$fezPosts.query(on: req.db).filter(\.$author.$id ~~ blocksAndMutes).count()
		
		// Initialize readCount based on context
		if isPrivilegedMailbox {
			// For privileged mailbox conversations, check Redis for existing unread notifications
			// This ensures the readCount matches the Redis notification state
			// Exception: If the user is the owner of the fez, they created it, so start as all read
			if fez.$owner.id == user.userID {
				// User created this conversation, initialize as all read
				pivot.readCount = fez.postCount - pivot.hiddenCount
			} else if let mailbox = getPrivilegedMailboxForFez(fez: fez, on: req) {
				// Check Redis for unread count
				let fezID = try fez.requireID()
				if let redisUnreadCount = try await req.redis.getChatUnreadCount(fezID, for: user.userID, in: mailbox) {
					// Redis has unread notifications, initialize readCount to reflect unread state
					// readCount should be: postCount - redisUnreadCount - hiddenCount
					// This ensures readCount + hiddenCount < postCount when there are unreads
					pivot.readCount = max(0, fez.postCount - redisUnreadCount - pivot.hiddenCount)
				} else {
					// No Redis notification, initialize as all read
					pivot.readCount = fez.postCount - pivot.hiddenCount
				}
			} else {
				// Couldn't determine mailbox, default to all read
				pivot.readCount = fez.postCount - pivot.hiddenCount
			}
		} else {
			// For regular conversations, initialize as all read
			pivot.readCount = fez.postCount - pivot.hiddenCount
		}
		
		try await pivot.save(on: req.db)
		return pivot
	}

	/// Determines the appropriate MailInbox for a fez based on privileged mailbox participants.
	/// Returns the privileged mailbox inbox if TwitarrTeam or moderator is a participant, otherwise returns nil.
	/// - Parameters:
	///   - fez: The FriendlyFez to check
	///   - req: The Request for userCache access
	/// - Returns: The MailInbox if a privileged mailbox user is a participant, nil otherwise
	func getPrivilegedMailboxForFez(fez: FriendlyFez, on req: Request) -> MailInbox? {
		return PrivilegedMailbox.forChat(participantArray: fez.participantArray, on: req)?.inbox
	}

	/// Whether the user has a per-user pivot on a shared-mailbox chat that they no longer have any right to. Opening a chat as a mailbox member
	/// creates a pivot (for per-user read tracking) but doesn't add the user to `participantArray`, so a user who loses the mailbox's role or
	/// access level would otherwise keep reading the chat through the pivot.
	func hasStaleMailboxPivot(user: UserCacheData, fez: FriendlyFez, on req: Request) -> Bool {
		guard !fez.participantArray.contains(user.userID),
			PrivilegedMailbox.forChat(participantArray: fez.participantArray, on: req) != nil
		else {
			return false
		}
		return PrivilegedMailbox.forChat(participantArray: fez.participantArray, satisfiedBy: user, on: req) == nil
	}

	/// Removes a user's pivots on shared-mailbox chats they can no longer read. Call after anything that can take away mailbox access: removing a
	/// role, or lowering an access level. The user cache must already reflect the change. This keeps the chats out of the user's joined list and
	/// stops every per-pivot endpoint (read-state, mute, favorite) from treating them as a member.
	func removeStaleMailboxPivots(for userID: UUID, on req: Request) async throws {
		guard let user = req.userCache.getUser(userID) else {
			return
		}
		let pivots = try await FezParticipant.query(on: req.db).filter(\.$user.$id == userID).with(\.$fez).all()
		for pivot in pivots where hasStaleMailboxPivot(user: user, fez: pivot.fez, on: req) {
			try await pivot.delete(on: req.db)
		}
	}

	/// Whether the user may see a chat's messages and members: they're a participant or a moderator, or they belong to a shared mailbox the
	/// chat is addressed to (a Community Support role holder isn't a moderator).
	func userCanViewMemberData(user: UserCacheData, fez: FriendlyFez, on req: Request) -> Bool {
		return user.accessLevel.hasAccess(.moderator) || fez.participantArray.contains(user.userID)
			|| PrivilegedMailbox.forChat(participantArray: fez.participantArray, satisfiedBy: user, on: req) != nil
	}

	/// Resolves and validates the `visibility` to use for a newly-created fez.
	///
	/// Every fez type other than `.privateEvent` has a fixed visibility (its `FezVisibility.defaultVisibility(for:)`);
	/// requesting anything else for those types is a 400. `.privateEvent` may additionally be `.unlisted`, but never `.public`.
	func resolveVisibilityForCreate(fezType: FezType, requested: FezVisibility?) throws -> FezVisibility {
		let visibility = requested ?? FezVisibility.defaultVisibility(for: fezType)
		guard fezType == .privateEvent else {
			guard visibility == FezVisibility.defaultVisibility(for: fezType) else {
				throw Abort(.badRequest, reason: "Cannot set visibility on a \(fezType.lfgLabel)")
			}
			return visibility
		}
		guard visibility != .public else {
			throw Abort(.badRequest, reason: "Private Events cannot be set to public visibility")
		}
		return visibility
	}

	/// Resolves and validates the `visibility` to use when updating a fez.
	///
	/// Omitting `requested` leaves the fez's current visibility unchanged. Changing visibility is a 400 for
	/// every resulting fez type (`newType`) other than `.privateEvent` (it's fixed even for moderators), never allows `.public` on
	/// a `.privateEvent`, and is otherwise owner-only.
	func resolveVisibilityForUpdate(fez: FriendlyFez, newType: FezType, requested: FezVisibility?, cacheUser: UserCacheData) throws -> FezVisibility {
		let newVisibility = requested ?? fez.visibility
		guard newVisibility != fez.visibility else {
			return fez.visibility
		}
		guard newType == .privateEvent else {
			throw Abort(.badRequest, reason: "Cannot change visibility of a \(fez.fezType.lfgLabel)")
		}
		guard newVisibility != .public else {
			throw Abort(.badRequest, reason: "Private Events cannot be set to public visibility")
		}
		guard cacheUser.userID == fez.$owner.id else {
			throw Abort(.forbidden, reason: "Only the owner can change this Private Event's visibility")
		}
		return newVisibility
	}

	/// Validates edits against a seamail.
	/// 
	/// For seamail types (closed/open), only the title can be edited. All other fields must remain unchanged.
	///
	/// - Throws: Abort(.forbidden) if any field other than title is being modified
	func guardEditSeamail(fez: FriendlyFez, data: FezContentData) throws {
		if data.info != fez.info {
			throw Abort(.badRequest, reason: "Cannot change this field of a seamail chat.")
		}
		if data.location != fez.location {
			throw Abort(.badRequest, reason: "Cannot change this field of a seamail chat.")
		}
		// Seamail types should not have start/end times
		if data.startTime != nil {
			throw Abort(.badRequest, reason: "Cannot change this field of a seamail chat.")
		}
		if data.endTime != nil {
			throw Abort(.badRequest, reason: "Cannot change this field of a seamail chat.")
		}
		if data.minCapacity != fez.minCapacity {
			throw Abort(.badRequest, reason: "Cannot change this field of a seamail chat.")
		}
		if data.maxCapacity != fez.maxCapacity {
			throw Abort(.badRequest, reason: "Cannot change this field of a seamail chat.")
		}
	}

	// For both Moderator and TwittarTeam access levels, there's a special user account with the same name.
	// Seamail to @moderator and @TwitarrTeam may be read by any user with the respective access levels.
	// Instead of designing a new entity for these group inboxes, they're just users that can't log in.
	func getEffectiveUser(user: UserCacheData, req: Request) throws -> UserCacheData {
		guard let effectiveUserParam = req.query[String.self, at: "foruser"],
			let mailbox = PrivilegedMailbox.matching(queryParam: effectiveUserParam),
			let phantom = mailbox.phantomUser(on: req)
		else {
			return user
		}
		guard mailbox.isSatisfied(by: user) else {
			throw Abort(.forbidden, reason: mailbox.accessDeniedReason)
		}
		return phantom
	}

	// This version of getEffectiveUser checks the user against the fez's membership, and also checks whether
	// user 'moderator' or user 'TwitarrTeam' is a member of the fez and the user has the appropriate access level.
	//
	// Returns `user` unless: @moderator or @TwitarrTeam is a member of the fez and the user has mod (or TT) access.
	func getEffectiveUser(user: UserCacheData, req: Request, fez: FriendlyFez) -> UserCacheData {
		// If one of the privileged mailbox phantoms is a fez member and the user has high enough access, we can
		// see the members-only values of the fez as the 'special' user.
		guard let mailbox = PrivilegedMailbox.forChat(participantArray: fez.participantArray, satisfiedBy: user, on: req),
			let phantom = mailbox.phantomUser(on: req)
		else {
			// User is or is not a member of the fez. But they are themself and not anyone special.
			return user
		}
		return phantom
	}

	// Sends an .addedToChat notification to the user a FezParticipant pivot belongs to.
	//
	// This only does the notification. Callers set `addedTo = true` on the pivot themselves, in the database transaction that
	// adds the user, and call this after it commits.
	func notifyAddedToFez(_ fez: FriendlyFez, for participant: FezParticipant, by adder: UserCacheData, on req: Request) async throws {
		try await redisNotifyAddedToFez(fez, users: [participant.$user.id], by: adder, on: req)
	}

	// Helper function to send a .addedToChat notification to a list of users.
	func redisNotifyAddedToFez(_ fez: FriendlyFez, users: [UUID], by adder: UserCacheData, on req: Request) async throws {
		let infoStr = "@\(adder.username) added you to their \(fez.fezType.lfgLabel) titled \"\(fez.title)\""
		try await addNotifications(users: users, type: .addedToChat(fez.requireID(), fez.fezType), info: infoStr, on: req)
	}
}
