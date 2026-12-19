import FluentSQL
import Redis
import Vapor

// only API routes should use the RoutesBuilder extensions. Site routes have different requirements.
extension RoutesBuilder {
	/// Adds Flexible Auth to a route. This route can be accessed without a token (while not logged in), but `req.auth.get(User.self)` will still
	/// return a user if one is logged in. Route handlers for these routes should not call `req.auth.require(User.self)`. A route with no auth
	/// middleware will not auth any user and `.get(User.self)` will always return nil. The Basic and Token auth groups will throw an error if
	/// no user gets authenticated (specifically:` User.guardMiddleware` throws).
	///
	/// So, use this auth group for routes that can be accessed while not logged in, but which provide more (or different) data when a logged-in user
	/// accesses the route.
	func addFlexAuth() -> RoutesBuilder {
		return self.grouped([UserCacheData.TokenAuthenticator()])
	}

	/// For routes that require HTTP Basic Auth. Tokens won't work. Generally, this is only for the login route.
	func addBasicAuthRequirement() -> RoutesBuilder {
		return self.grouped([
			UserCacheData.BasicAuth(),
			MinUserAccessLevelMiddleware(requireAuth: true),
		])
	}

	/// For routes that require HTTP Basic Auth for builtin service accounts only (admin, prometheus, THO).
	/// Only these service accounts can authenticate using passwords. Regular users cannot access these routes.
	/// Tokens are not accepted. This is useful for administrative endpoints that should only be accessible
	/// to service accounts.
	func addServiceAccountBasicAuthRequirement() -> RoutesBuilder {
		return self.grouped([
			UserCacheData.ServiceAccountBasicAuth(),
			UserCacheData.guardMiddleware(
				throwing: Abort(.unauthorized, reason: "Service account authentication required.")
			),
		])
	}

	/// For routes that require a logged-in user. Applying this auth group to a route will make requests that don't have a valid token fail with a HTTP 401 error.
	func addTokenAuthRequirement() -> RoutesBuilder {
		return self.grouped([
			UserCacheData.TokenAuthenticator(),
			UserCacheData.guardMiddleware(throwing: Abort(.unauthorized, reason: "User not authenticated.")),
		])
	}

	func flexRoutes(feature: SwiftarrFeature? = nil, path: PathComponent...) -> RoutesBuilder {
		var builder = self.addFlexAuth().grouped(path)
			.grouped([
				MinUserAccessLevelMiddleware(requireAuth: false)
			])
		if let feature = feature {
			builder = builder.grouped(DisabledAPISectionMiddleware(feature: feature))
		}
		return builder
	}

	func tokenRoutes(feature: SwiftarrFeature? = nil, minAccess: UserAccessLevel = .banned, allowedRoles: [UserRoleType] = [], path: PathComponent...)
		-> RoutesBuilder
	{
		var builder = self.grouped(path)
			.grouped([
				UserCacheData.TokenAuthenticator(),
				MinUserAccessLevelMiddleware(requireAuth: true, requireAccessLevel: minAccess, allowedUserRoles: allowedRoles),
			])
		if let feature = feature {
			builder = builder.grouped(DisabledAPISectionMiddleware(feature: feature))
		}
		return builder
	}
}

protocol APIRouteCollection: APICollection {
	func registerRoutes(_ app: Application) throws
}

extension APIRouteCollection {

	var categoryIDParam: PathComponent { PathComponent(":category_id") }
	var forumIDParam: PathComponent { PathComponent(":forum_id") }
	var postIDParam: PathComponent { PathComponent(":post_id") }
	var fezIDParam: PathComponent { PathComponent(":fez_id") }
	var fezPostIDParam: PathComponent { PathComponent(":fezPost_id") }
	var userIDParam: PathComponent { PathComponent(":user_id") }
	var eventIDParam: PathComponent { PathComponent(":event_id") }
	var reportIDParam: PathComponent { PathComponent(":report_id") }
	var modStateParam: PathComponent { PathComponent(":mod_state") }
	var announcementIDParam: PathComponent { PathComponent(":announcement_id") }
	var alertwordParam: PathComponent { PathComponent(":alert_word") }
	var mutewordParam: PathComponent { PathComponent(":mute_word") }
	var searchStringParam: PathComponent { PathComponent(":search_string") }
	var dailyThemeIDParam: PathComponent { PathComponent(":daily_theme_id") }
	var clientAppIDParam: PathComponent { PathComponent(":client_app_id") }
	var locationIDParam: PathComponent { PathComponent(":location_id") }
	var accessLevelParam: PathComponent { PathComponent(":access_level") }
	var boardgameIDParam: PathComponent { PathComponent(":boardgame_id") }
	var songIDParam: PathComponent { PathComponent(":karaoke_song+id") }
	var mkSongIDParam: PathComponent { PathComponent(":micro_karaoke_song_id") }
	var mkSnippetIDParam: PathComponent { PathComponent(":micro_karaoke_snippet_id") }
	var userRoleParam: PathComponent { PathComponent(":user_role") }
	var phonecallParam: PathComponent { PathComponent(":phone_call") }
	var scheduleLogIDParam: PathComponent { PathComponent(":schedule_log_id") }
	var filenameParam: PathComponent { PathComponent(":filename") }
	var imageFilenameParam: PathComponent { PathComponent(":image_filename") }
	var streamPhotoIDParam: PathComponent { PathComponent(":stream_photoID") }
	var performerIDParam: PathComponent { PathComponent(":performer_id") }
	var personalEventIDParam: PathComponent { PathComponent(":personal_event_id") }
	var huntIDParam: PathComponent { PathComponent(":hunt_id") }
	var puzzleIDParam: PathComponent { PathComponent(":puzzle_id") }
	var eventUIDParam: PathComponent { PathComponent(":event_uid") }
	var feedbackIDParam: PathComponent { PathComponent(":feedback_id") }
	var dailyReportIDParam: PathComponent { PathComponent(":daily_report_id") }
	var quartermasterIDParam: PathComponent { PathComponent(":quartermaster_id") }

	/// Transforms a string that might represent a date (either a `Double` or an ISO 8601
	/// representation) into a `Date`, if possible.
	///
	/// - Note: The representation is expected to be either a string literal `Double`, or a
	///   string in UTC `yyyy-MM-dd'T'HH:mm:ssZ` format.
	///
	/// - Parameter string: The string to be transformed.
	/// - Returns: A `Date` if the conversion was successful, otherwise `nil`.
	static func dateFromParameter(string: String) -> Date? {
		var date: Date?
		if let timeInterval = TimeInterval(string) {
			date = Date(timeIntervalSince1970: timeInterval)
		}
		else {
			if #available(OSX 10.13, *) {
				if let msDate = string.iso8601ms {
					date = msDate
					//				if let dateFromISO8601ms = ISO8601DateFormatter().date(from: string) {
					//					date = dateFromISO8601ms
				}
			}
			else {
				let dateFormatter = DateFormatter()
				dateFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX"
				dateFormatter.locale = Locale(identifier: "en_US_POSIX")
				dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
				if let dateFromDateFormatter = dateFormatter.date(from: string) {
					date = dateFromDateFormatter
				}
			}
		}
		return date
	}

	// MARK: - Guards
	// Throws an error if the given user is a 'special' account that cannot have its username or userAccessLevel changed.
	func guardNotSpecialAccount(_ targetUser: User) throws {
		guard targetUser.username != "moderator" else {
			throw Abort(.forbidden, reason: "Cannot change name or access level of @moderator account.")
		}
		guard targetUser.username != "TwitarrTeam" else {
			throw Abort(.forbidden, reason: "Cannot change name or  access level of @TwitarrTeam account.")
		}
		guard targetUser.username != "THO" else {
			throw Abort(.forbidden, reason: "Cannot change name or  access level of @THO account.")
		}
		guard targetUser.username != PrivilegedUser.CommunitySupport.rawValue else {
			throw Abort(.forbidden, reason: "Cannot change name or access level of @CommunitySupport account.")
		}
		guard targetUser.username != "admin" else {
			throw Abort(.forbidden, reason: "Cannot change name or  access level of @admin account.")
		}
		// Can't change access level of Clients
		guard targetUser.accessLevel != .client else {
			throw Abort(.forbidden, reason: "Cannot change name or  access level of Client accounts.")
		}
	}

	/// Throws forbidden unless `actor` may promote someone to `level`, or demote someone from `level`. See `UserAccessLevel.canManageStaffLevel`.
	func guardCanManageStaffLevel(_ actor: UserCacheData, _ level: UserAccessLevel) throws {
		guard actor.accessLevel.canManageStaffLevel(level) else {
			throw Abort(
				.forbidden,
				reason: "Your access level doesn't allow you to promote to or demote from \(level.visibleName())."
			)
		}
	}

	/// Sets `targetUser`'s access level as part of promoting to, or demoting from, a staff level (moderator, TwitarrTeam, THO), and records the
	/// change in the audit log. Callers are responsible for checking that the acting user may make this change.
	func setStaffAccessLevel(_ level: UserAccessLevel, for targetUser: User, by actor: UserCacheData, on req: Request) async throws {
		let targetUserID = try targetUser.requireID()
		let previousLevel = targetUser.accessLevel
		targetUser.accessLevel = level
		try await req.db.transaction { db in
			try await targetUser.save(on: db)
			try await AuditLogEntry.record(.accessLevelChanged, subject: "accessLevel:\(level.rawValue)", actor: actor.userID,
					target: targetUserID, details: ["from": previousLevel.rawValue, "to": level.rawValue], on: db)
		}
		try await req.userCache.updateUser(targetUserID)
	}

	// MARK: - User Roles

	/// Parses the `:user_role` path parameter of the current route.
	///
	/// - Throws: badRequest if the parameter is missing or isn't a known role.
	func userRoleFromParameter(_ req: Request) throws -> UserRoleType {
		guard let roleString = req.parameters.get(userRoleParam.paramString) else {
			throw Abort(.badRequest, reason: "No UserRoleType found in request.")
		}
		return try UserRoleType(fromAPIString: roleString)
	}

	/// Adds `role` to `targetUser`'s role list and records the change in the moderator action log. Callers are responsible for checking that
	/// the acting user may assign this role.
	///
	/// - Throws: badRequest if the target isn't a verified (or higher) user account, or already has the role.
	func addUserRole(_ role: UserRoleType, to targetUser: User, by actor: UserCacheData, on req: Request) async throws {
		let targetUserID = try targetUser.requireID()
		guard targetUser.accessLevel >= .verified, targetUser.accessLevel != .client else {
			throw Abort(.badRequest, reason: "User \(targetUser.username) must be a verified user to be given a role.")
		}
		if try await UserRole.query(on: req.db).filter(\.$role == role).filter(\.$user.$id == targetUserID).first() != nil {
			throw Abort(.badRequest, reason: "User \(targetUser.username) already has role of \(role.label)")
		}
		try await req.db.transaction { db in
			try await UserRole(user: targetUserID, role: role).create(on: db)
			try await AuditLogEntry.record(.roleGranted, subject: "role:\(role.rawValue)", actor: actor.userID, target: targetUserID,
					details: ["role": role.rawValue], on: db)
		}
		try await req.userCache.updateUser(targetUserID)
		req.logger.notice("\(actor.username) added role \(role.rawValue) to \(targetUser.username).")
	}

	/// Removes `role` from `targetUser`'s role list and records the change in the moderator action log. Does nothing if the user doesn't have
	/// the role. Callers are responsible for checking that the acting user may remove this role.
	func removeUserRole(_ role: UserRoleType, from targetUser: User, by actor: UserCacheData, on req: Request) async throws {
		let targetUserID = try targetUser.requireID()
		guard let userRole = try await UserRole.query(on: req.db).filter(\.$role == role).filter(\.$user.$id == targetUserID).first()
		else {
			return
		}
		try await req.db.transaction { db in
			try await userRole.delete(on: db)
			try await AuditLogEntry.record(.roleRevoked, subject: "role:\(role.rawValue)", actor: actor.userID, target: targetUserID,
					details: ["role": role.rawValue], on: db)
		}
		try await req.userCache.updateUser(targetUserID)
		// The role may have been what let them read a shared mailbox (Community Support).
		try await FezController().removeStaleMailboxPivots(for: targetUserID, on: req)
		req.logger.notice("\(actor.username) removed role \(role.rawValue) from \(targetUser.username).")
	}

	// MARK: - Post-commit Side Effects

	/// Runs work that can't be rolled back (Redis notifications, socket pushes, cache refreshes, appointment bookkeeping) for a change that has
	/// already been committed. A failure is logged, not thrown: throwing would give the client an error for a request that succeeded, and a retry
	/// would then duplicate the content.
	///
	/// Claude got cute with the fileID and line stuff. Until we see how this pattern goes,
	/// I'll allow it. It's better than the long form descriptions of everything it was doing.
	func dispatchEffect(on req: Request, fileID: String = #fileID, line: Int = #line, _ work: () async throws -> Void) async {
		do {
			try await work()
		}
		catch {
			req.logger.error("Post-commit work failed: \(error)", metadata: ["source": "\(fileID):\(line)"])
		}
	}

	/// Runs several independent effects in order, each with its own failure handling (see `dispatchEffect`): one failing doesn't skip the rest.
	func dispatchEffects(on req: Request, fileID: String = #fileID, line: Int = #line, _ effects: (() async throws -> Void)...) async {
		for effect in effects {
			await dispatchEffect(on: req, fileID: fileID, line: line, effect)
		}
	}

	// MARK: - Notification Management

	// When an event happens that could change notification counts for someone (e.g. a user posts a forum post with an @mention)
	// call this method to do the notification bookkeeping.
	//
	// The users array should be pre-filtered to include only those who can actually see the new content (that is, not
	// blocking or muting it, or not in the group that receives the content).
	// The only exception to this should be when determining whether to addNotifications for privileged
	// users. Example: the list of all mods/twitarrteam are calculated deeper within this function.
	// There are situations where it is inappropriate to generate a notification for the user that
	// did something. In that situation, the creatorID can be used to avoid notifying one person.
	//
	// Adding a new notification will also send out an update to all relevant users who are listening on notification sockets.
	//
	// `users` vs `stateChangeUsers`:
	// `users` is the caller-supplied recipient list. For most notification types it's just the list of real users to
	// notify, and that's also who gets the Redis count bump and the socket push.
	// Seamail is the exception. "moderator" and "TwitarrTeam" are non-loginable phantom `User` rows (see
	// `PrivilegedUser`) used as a single shared addressee/author identity for a privileged mailbox thread. Nobody can
	// ever hold an open notification socket under a phantom account's UUID, and a single shared unread count
	// wouldn't let each mod/TT member track their own read state independently. So for `.addedToChat` and
	// `.chatUnreadMsg`, `bookkeepUserAddedToChat`/`bookkeepNewChatMessage` detect a phantom account in `users` and
	// expand it to every real user who satisfies that mailbox's `PrivilegedMailboxRequirement` (see
	// `PrivilegedMailbox`), returning that expanded list as `stateChangeUsers`. Each real team member then gets their
	// own Redis unread count under that mailbox's `MailInbox`, and — since `stateChangeUsers` is also what socket
	// forwarding uses below — their own live socket push, exactly as if they'd each been mentioned individually
	// (mirroring how forum `@moderator`/`@TwitarrTeam` mentions expand to real members before ever calling this
	// function; see `ForumController.processForumMentions`). For every other notification type, `stateChangeUsers`
	// is left equal to `users`, so this has no effect outside the privileged-mailbox case.
	//
	// `author` is the user who wrote the content that triggered the notification, if there is one. It's sent to
	// socket clients as `SocketNotificationData.author`; it isn't written to the notification log.
	func addNotifications(users: [UUID], type: NotificationType, info: String, creatorID: UUID? = nil,
			author: UserHeader? = nil, on req: Request)
		async throws
	{
		try await withThrowingTaskGroup(of: Void.self) { group -> Void in
			var forwardToSockets = true
			// Defaults to `users`; `.addedToChat`/`.chatUnreadMsg` may expand this to include real members of a
			// privileged mailbox (see the doc comment on this function) — that expanded set drives both the Redis
			// state-change bookkeeping below and, as of `socketUsers` below, the live socket push.
			var stateChangeUsers = users
			switch type {
			case .announcement:
				// Force cache of active announcementIDs to get rebuilt
				group.addTask { try await req.redis.resetActiveAnnouncementIDs() }

			case .addedToChat(let msgID, let chatType):
				stateChangeUsers = bookkeepUserAddedToChat(
					req: req,
					msgID: msgID,
					chatType: chatType,
					users: users,
					group: &group
				)

			case .chatUnreadMsg(let msgID, let chatType):
				stateChangeUsers = bookkeepNewChatMessage(
					req: req,
					msgID: msgID,
					chatType: chatType,
					users: users,
					group: &group,
					creatorID: creatorID
				)

			case .nextFollowedEventTime(let date, let id):
				for userID in users {
					group.addTask {
						try await req.redis.setNextEventInUserHash(date: date, eventID: id, userID: userID)
					}
				}
				forwardToSockets = false
			case .nextJoinedLFGTime(let date, let id):
				for userID in users {
					group.addTask {
						try await req.redis.setNextLFGInUserHash(date: date, lfgID: id, userID: userID)
					}
				}
				forwardToSockets = false
			case .alertwordPost(let alertword, let postID, _):
				for userID in users {
					group.addTask {
						// Treat alertword notifications for the creator as read by incrementing both the
						// "total" and "new" counts in Redis. See `getNewAlertWordCounts` in AlertController.swift
						// for what we do with those numbers.
						if userID == creatorID {
							try await req.redis.incrementAlertwordPostViewedInUserHash(
								for: .alertwordPost(alertword, postID),
								userID: userID
							)
						}
						try await req.redis.incrementAlertwordPostInUserHash(word: alertword, userID: userID)
					}
				}
			case .forumMention, .twitarrTeamForumMention, .moderatorForumMention, .communitySupportForumMention:
				for userID in users {
					group.addTask { try await req.redis.incrementIntInUserHash(field: type, userID: userID) }
				}
			case .followedEventStarting(_), .joinedLFGStarting(_), .personalEventStarting(_), .chatCanceled(_, _):
				break
			case .microKaraokeSongReady(_):
				for userID in users {
					group.addTask { try await req.redis.incrementIntInUserHash(field: type, userID: userID) }
				}
			}

			if forwardToSockets {
				// Send a message to all involved users with open websockets.
				// Under certain circumstances it may be desirable to not send a websocket
				// message of the event to it's creator. We do this by filtering out that user
				// from the list of socket receivers. There is likely still some Redis
				// updates to occur above so in effect the filtering has to happen twice.
				//
				// Base this on `stateChangeUsers`, not `users`: for privileged-mailbox seamail
				// (`.addedToChat`/`.chatUnreadMsg` addressed to "moderator"/"TwitarrTeam"), `users` still contains
				// only the phantom account's UUID, which never has a live socket — `stateChangeUsers` is the
				// expanded list of real mod/TT members computed above, and they're who actually needs the push.
				// For every other notification type `stateChangeUsers == users`, so this is a no-op change there.
				var socketUsers = stateChangeUsers
				switch type {
				case .alertwordPost: socketUsers = users.filter { $0 != creatorID }
				default: break
				}
				let notificationID = await logNotification(
					type: type,
					info: info,
					recipients: socketUsers,
					db: req.db,
					logger: req.logger
				)
				await req.application.notificationSockets.forwardToSockets(
					app: req.application,
					idList: socketUsers,
					type: type,
					info: info,
					notificationID: notificationID,
					author: author
				)
			}

			let stateChangeUsersCopy = stateChangeUsers
			group.addTask { try await req.redis.addUsersWithStateChange(stateChangeUsersCopy) }

			// I believe this line is required to let subtasks propagate thrown errors by rethrowing.
			for try await _ in group {}
		}
	}

	func bookkeepUserAddedToChat(
		req: Request,
		msgID: UUID,
		chatType: FezType,
		users: [UUID],
		group: inout ThrowingTaskGroup<Void, Error>
	) -> [UUID] {
		var updateCountsUsers = users
		// For seamail msgs with a privileged mailbox phantom in the memberlist, add all of that mailbox's
		// real members to the update counts list. This is so all team members have individual read counts.
		for mailbox in PrivilegedMailbox.all {
			guard let phantom = mailbox.phantomUser(on: req), users.contains(phantom.userID) else { continue }
			let memberIDs = mailbox.members(on: req).map { $0.userID }
			updateCountsUsers.append(contentsOf: memberIDs)
			for memberID in memberIDs {
				group.addTask {
					try await req.redis.userAddedToChat(chatID: msgID, userID: memberID, inbox: mailbox.inbox)
				}
			}
		}
		// Users who aren't "moderator" and are in the thread see it as a normal thread.
		let inbox = MailInbox.mailboxForChatType(type: chatType)
		for userID in users {
			group.addTask { try await req.redis.userAddedToChat(chatID: msgID, userID: userID, inbox: inbox) }
		}
		return updateCountsUsers
	}

	func bookkeepNewChatMessage(
		req: Request,
		msgID: UUID,
		chatType: FezType,
		users: [UUID],
		group: inout ThrowingTaskGroup<Void, Error>,
		creatorID: UUID? = nil
	) -> [UUID] {
		var updateCountsUsers = users
		// For seamail msgs with a privileged mailbox phantom in the memberlist, add all of that mailbox's
		// real members to the update counts list. This is so all team members have individual read counts.
		//
		// To avoid generating notifications for the user who created the new chat message,
		// pass their ID in via the creatorID to omit them from generating the messages.
		for mailbox in PrivilegedMailbox.all {
			guard let phantom = mailbox.phantomUser(on: req), users.contains(phantom.userID) else { continue }
			let memberIDs = mailbox.members(on: req).filter({ $0.userID != creatorID }).map { $0.userID }
			updateCountsUsers.append(contentsOf: memberIDs)
			for memberID in memberIDs {
				group.addTask {
					try await req.redis.newUnreadMessage(chatID: msgID, userID: memberID, inbox: mailbox.inbox)
				}
			}
		}
		// Users who aren't "moderator" and are in the thread see it as a normal thread.
		let inbox = MailInbox.mailboxForChatType(type: chatType)
		let actualUsers = users.filter({ $0 != creatorID })
		for userID in actualUsers {
			group.addTask { try await req.redis.newUnreadMessage(chatID: msgID, userID: userID, inbox: inbox) }
		}
		return updateCountsUsers
	}

	// When an event happens that could reduce notification counts for someone (e.g. a user deletes a forum post with an @mention)
	// call this method to do the notification bookkeeping. DON'T call this to mark notifications as "seen".
	func subtractNotifications(users: [UUID], type: NotificationType, subtractCount: Int = 1, on req: Request)
		async throws
	{
		try await withThrowingTaskGroup(of: Void.self) { group -> Void in
			switch type {
			case .announcement:
				// Force cache of active announcementIDs to get rebuilt
				group.addTask { try await req.redis.resetActiveAnnouncementIDs() }

			case .addedToChat(let msgID, _), .chatUnreadMsg(let msgID, _):
				// For chat msgs with a privileged mailbox phantom in the memberlist, add all of that mailbox's
				// real members to the notify list. This is so all team members have individual read counts.
				for mailbox in PrivilegedMailbox.all {
					guard let phantom = mailbox.phantomUser(on: req), users.contains(phantom.userID) else { continue }
					for memberID in mailbox.members(on: req).map({ $0.userID }) {
						group.addTask {
							try await req.redis.deletedUnreadMessage(
								msgID: msgID,
								userID: memberID,
								inbox: mailbox.inbox
							)
						}
					}
				}
				// Users who aren't "moderator" and are in the thread see it as a normal thread.
				for userID in users {
					group.addTask {
						try await req.redis.deletedUnreadMessage(msgID: msgID, userID: userID, inbox: .seamail)
					}
				}

			case .forumMention, .twitarrTeamForumMention, .moderatorForumMention, .communitySupportForumMention:
				for userID in users {
					group.addTask {
						try await req.redis.incrementIntInUserHash(
							field: type,
							userID: userID,
							incAmount: 0 - subtractCount
						)
					}
				}
			case .alertwordPost(let word, _, _):
				for userID in users {
					try await req.redis.incrementAlertwordPostInUserHash(
						word: word,
						userID: userID,
						incAmount: 0 - subtractCount
					)
				}
			case .nextFollowedEventTime, .followedEventStarting, .nextJoinedLFGTime, .joinedLFGStarting,
				.personalEventStarting, .chatCanceled:
				break
			case .microKaraokeSongReady(_):
				// There is currently no method by which songs become not-ready. But,
				for userID in users {
					group.addTask {
						try await req.redis.incrementIntInUserHash(
							field: type,
							userID: userID,
							incAmount: 0 - subtractCount
						)
					}
				}
			}
			group.addTask { try await req.redis.addUsersWithStateChange(users) }

			// I believe this line is required to let subtasks propagate thrown errors by rethrowing.
			try await group.waitForAll()
		}
	}

	// When a user leaves a fez or the fez is deleted, delete the unread count for that fez for all participants; it no longer applies.
	// Also recalculate the next joined LFG for each former participant.
	func deleteFezNotifications(userIDs: [UUID], fez: FriendlyFez, on req: Request) async throws {
		for userID in userIDs {
			try await req.redis.markLFGDeleted(msgID: fez.requireID(), userID: userID)
			try await storeNextJoinedAppointment(userID: userID, on: req)
		}
	}

	// When a user does an action that might clear a notification call this to handle bookkeeping.
	// Actions that could clear notifications: Viewing their @mentions (clears @mention notifications), viewing alert word hits,
	// viewing announcements, reading seamails.
	func markNotificationViewed(user: UserCacheData, type: NotificationType, on req: Request) async throws {
		switch type {
		case .announcement(let id):
			try await req.redis.setIntInUserHash(to: id, field: type, userID: user.userID)
		case .addedToChat, .chatUnreadMsg:
			try await req.redis.markChatRead(type: type, userID: user.userID)
			// It's possible this is a mod viewing mail to @moderator, not their own. We can't tell from here.
			// But, we can just clear the privileged mailbox hash(es) this user has access to for this thread ID.
			for mailbox in PrivilegedMailbox.all where mailbox.isSatisfied(by: user) {
				try await req.redis.markChatRead(type: type, in: mailbox.inbox, userID: user.userID)
			}

		case .forumMention, .alertwordPost:
			try await req.redis.markAllViewedInUserHash(field: type, userID: user.userID)
		case .moderatorForumMention:
			if user.accessLevel.hasAccess(.moderator) {
				try await req.redis.markAllViewedInUserHash(field: type, userID: user.userID)
			}
		case .twitarrTeamForumMention:
			if user.accessLevel.hasAccess(.twitarrteam) {
				try await req.redis.markAllViewedInUserHash(field: type, userID: user.userID)
			}
		case .communitySupportForumMention:
			if user.canAccessCommunitySupport {
				try await req.redis.markAllViewedInUserHash(field: type, userID: user.userID)
			}
		case .nextFollowedEventTime, .followedEventStarting, .nextJoinedLFGTime, .joinedLFGStarting,
			.personalEventStarting, .chatCanceled:
			return  // Can't be cleared
		case .microKaraokeSongReady:
			try await req.redis.markAllViewedInUserHash(field: type, userID: user.userID)
		}
		try await req.redis.addUsersWithStateChange([user.userID])
	}

	// Alternative version for doing the same action across a large number of users.
	func markNotificationViewed(for users: [UserCacheData], type: NotificationType, on req: Request) async throws {
		for user in users {
			try await markNotificationViewed(user: user, type: type, on: req)
		}
	}

	// Calculates the start time of the earliest future followed event. Caches the value in Redis for quick access.
	// The "current" reference date depends on a setting whether to operate in "real time" (aka what you the human
	// reading this comment right now experience as the current date), or "cruise time" (aka what someone experienced)
	// on board in the past or in the future.
	func storeNextFollowedEvent(userID: UUID, on req: Request) async throws -> (Date, UUID)? {
		let nextFavoriteEvent = try await getNextFollowedEvent(userID: userID, db: req.db)
		// This will "clear" the next Event values of the UserNotificationData if no Events match the
		// query (which is to say there is no next Event). Thought about using subtractNotifications()
		// but this just seems easier for now.
		try await addNotifications(
			users: [userID],
			type: .nextFollowedEventTime(nextFavoriteEvent.map { ScheduleDisplayTimes.displayTimes(of: $0, using: Settings.shared.timeZoneChanges).start },
					nextFavoriteEvent?.id),
			info: "",
			on: req
		)
		if let event = nextFavoriteEvent, let id = event.id {
			return (ScheduleDisplayTimes.displayTimes(of: event, using: Settings.shared.timeZoneChanges).start, id)
		}
		return nil
	}

	// Calculates the start time of the earliest future joined LFG. Caches the value in Redis for quick access.
	@discardableResult
	func storeNextJoinedAppointment(userID: UUID, on req: Request) async throws -> (Date, UUID)? {
		let nextJoinedLFG = try await getNextAppointment(userID: userID, db: req.db)
		// This will "clear" the next LFG values of the UserNotificationData if no LFGs match the
		// query (which is to say there is no next LFG). Thought about using subtractNotifications()
		// but this just seems easier for now.
		try await addNotifications(
			users: [userID],
			type: .nextJoinedLFGTime(nextJoinedLFG.flatMap { ScheduleDisplayTimes.displayTimes(of: $0, using: Settings.shared.timeZoneChanges).start },
					nextJoinedLFG?.id),
			info: "",
			on: req
		)
		if let lfg = nextJoinedLFG, let lfgID = lfg.id,
				let lfgStartTime = ScheduleDisplayTimes.displayTimes(of: lfg, using: Settings.shared.timeZoneChanges).start {
			return (lfgStartTime, lfgID)
		}
		return nil
	}
}
