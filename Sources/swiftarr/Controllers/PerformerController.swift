import Fluent
import Vapor
import CoreXLSX

/// The collection of `/api/v3/performer/*` route endpoints and handler functions related to the official performers and shadow event organizers..
struct PerformerController: APIRouteCollection {

	// Returned by the Excel spreadsheet parser. Used to match events from the spreadsheet to events in the db, and then
	// link those events to performers.
	struct PerformerLinksData {
		var eventTime: Date
		var eventName: String
		var performerNames: [String]
	}
	
	/// Required. Registers routes to the incoming router.
	func registerRoutes(_ app: Application) throws {

		// convenience route group for all /api/v3/users endpoints
		let performerRoutes = app.grouped("api", "v3", "performer")

		// Flexible access endpoints that behave differently for logged-in users
		let optionalAuthGroup = performerRoutes.flexRoutes(feature: .performers)
		optionalAuthGroup.get("official", use: getOfficialPerformers).setUsedForPreregistration()
		optionalAuthGroup.get("shadow", use: getShadowPerformers).setUsedForPreregistration()
		optionalAuthGroup.get(performerIDParam, use: getPerformer).setUsedForPreregistration()

		// endpoints available only when logged in
		let tokenAuthGroup = performerRoutes.tokenRoutes(feature: .performers)
		tokenAuthGroup.get("self", use: getSelfPerformer).setUsedForPreregistration()
		tokenAuthGroup.post("forevent", eventIDParam, use: addSelfPerformerForEvent).setUsedForPreregistration()
		tokenAuthGroup.post("self", use: upsertSelfPerformer).setUsedForPreregistration()
		tokenAuthGroup.post("self", "delete", use: deleteSelfPerformer).setUsedForPreregistration()
		tokenAuthGroup.delete("self", use: deleteSelfPerformer).setUsedForPreregistration()

		// Endpoints available to TT and up
		let ttAuthGroup = app.tokenRoutes(feature: .performers, minAccess: .twitarrteam, path: "api", "v3", "admin")
		ttAuthGroup.post("performer", "upsert", use: upsertPerformer)
		ttAuthGroup.post("performer", "link", "upload", use: uploadPerformerLinkSpreadsheet)
		ttAuthGroup.get("performer", "link", "verify", use: performerLinkVerificationHandler)
		ttAuthGroup.post("performer", "link", "apply", use: performerLinkApplyHandler)
		ttAuthGroup.post("performer", "bulk", "upload", use: bulkPerformerUploadHandler)
		ttAuthGroup.post("performer", "bulk", "sched", "upload", use: bulkSchedSpeakerUploadHandler)
		ttAuthGroup.post("performer", "bulk", "sched", "fetch", use: bulkSchedSpeakerFetchHandler)
		ttAuthGroup.get("performer", "bulk", "verify", use: bulkPerformerVerifyHandler)
		ttAuthGroup.post("performer", "bulk", "apply", use: bulkPerformerApplyHandler)
		ttAuthGroup.delete("performer", performerIDParam, use: deletePerformerHandler).setUsedForPreregistration()
		ttAuthGroup.post("performer", performerIDParam, "event", eventIDParam, use: linkPerformerToEventHandler)
		ttAuthGroup.delete("performer", performerIDParam, "event", eventIDParam, use: unlinkPerformerFromEventHandler)
	}
	
// MARK: Getting Performer Data
	
	/// `GET /api/v3/performer/official`
	///
	///  Gets the list of official performers. Should match what's on jococruise.com and on Sched.com when deployed; for the rest of the year, data should be loaded that
	///  matches the schedule data. That is, we move to next year's performers when next year's schedule comes out, even though performer info is iusually released long
	///  before the schedule.
	///
	/// **URL Query Parameters:**
	/// * `?search=STRING` - Full-text search across name, organization, title, and bio.
	///	* `?start=INT` - Offset from start of results set
	/// * `?limit=INT` - the maximum number of games to retrieve: 1-200, default is 50.
	func getOfficialPerformers(_ req: Request) async throws -> PerformerResponseData {
		let urlQuery = try req.decodeQuery(PerformerListQuery.self)
		let pagination = urlQuery.pagination(maxPageSize: Settings.shared.maximumTwarrts)
		let query = Performer.query(on: req.db).filter(\.$officialPerformer == true).sort(\.$sortOrder)
		try applyPerformerSearchFilter(search: urlQuery.search, to: query)
		let performerCount = try await query.count()
		let performers = try await query.copy().range(pagination.range).all()
		let performerDataArray = try performers.map { try PerformerHeaderData($0) }
		return PerformerResponseData(
			performers: performerDataArray,
			paginator: Paginator(total: performerCount, start: pagination.start, limit: pagination.limit)
		)
	}
	
	/// `GET /api/v3/performer/shadow`
	///
	/// Gets the list of shadow event organizers. We haven't been told that we need to keep the official performer list separate from the shadow performers list, but if 
	/// someone puts them in the same list it in their UI, we probably will get told to separate them.
	/// 
	/// Currently shadow cruise organizers can fill in their Performer form themselves during pre-registration (before cruise embarks, after shadow events are put on the schedule).
	/// The form doesn't include years attended or social media links; those fields will be empty.
	///
	/// **URL Query Parameters:**
	/// * `?search=STRING` - Full-text search across name, organization, title, and bio.
	///	* `?start=INT` - Offset from start of results set
	/// * `?limit=INT` - the maximum number of games to retrieve: 1-200, default is 50.
	func getShadowPerformers(_ req: Request) async throws -> PerformerResponseData {
		let urlQuery = try req.decodeQuery(PerformerListQuery.self)
		let pagination = urlQuery.pagination(maxPageSize: Settings.shared.maximumTwarrts, defaultLimit: 100)
		let query = Performer.query(on: req.db).filter(\.$officialPerformer == false).sort(\.$sortOrder)
				.join(User.self, on: \Performer.$user.$id == \User.$id)
				.filter(User.self, \.$accessLevel != .banned)
		try applyPerformerSearchFilter(search: urlQuery.search, to: query)
		let performerCount = try await query.count()
		let performers = try await query.copy().range(pagination.range).with(\.$events).all()
		let performerDataArray = try performers.map { try PerformerHeaderData($0) }
		return PerformerResponseData(
			performers: performerDataArray,
			paginator: Paginator(total: performerCount, start: pagination.start, limit: pagination.limit)
		)
	}
		
	/// `GET /api/v3/performer/self`
	///
	/// Returns the Performer data for the current user. Only Shadow Event organizers have their Performer data associated with their Twitarr user.
	func getSelfPerformer(_ req: Request) async throws -> PerformerData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		guard let performer = try await Performer.query(on: req.db).filter(\.$user.$id == cacheUser.userID)
				.with(\.$events, { event in event.with(\.$performers) }).first() else {
			return PerformerData()
		}
		let favorites = try await getFavorites(in: req, from: performer.events)
		return try PerformerData(performer, favoriteEventIDs: favorites, user: cacheUser.makeHeader())
	}
	
	/// `GET /api/v3/performer/:performer_id`
	///
	/// Returns the Performer data for the given performer ID. Performer ID is separate from userID,
	func getPerformer(_ req: Request) async throws -> PerformerData {
		guard let performerID = req.parameters.get(performerIDParam.paramString, as: UUID.self) else {
			throw Abort(.badRequest, reason: "Request parameter identifying Performer is missing.")
		}
		guard let performer = try await Performer.query(on: req.db).filter(\.$id == performerID)
			.with(\.$events, { event in event.with(\.$performers) }).first()  else {
			throw Abort(.badRequest, reason: "No Performer profile found with given ID ")
		}
		let favorites = try await getFavorites(in: req, from: performer.events)
		var result = try PerformerData(performer, favoriteEventIDs: favorites)
		// Mods and above can identify the Twitarr user who made the Performer, as can themselves.
		if let currentUser = req.auth.get(UserCacheData.self), let userID = performer.$user.id, currentUser.accessLevel.hasAccess(.moderator) || currentUser.userID == userID {
			result.user = try req.userCache.getHeader(userID)
		}
		return result
	}
	
// MARK: Modifying Performer Data
		
	/// `POST /api/v3/performer/forevent/:event_id`
	///
	/// Creates or updates a Performer profile for the current user, associating them with the given event if they're not already associated with it. This method is only for
	/// shadow events, but can be called by any verified user. Each user may only have one Performer associated with it, so if this user already has a Perfomer profile
	/// the new data updates it.
	/// 
	/// When associating a shadow event organizer a new event, callers should take care to call `/api/v3/performer/self` to check if this user
	/// has a profile already and if so, return their existing Performer fields--unless the user wants to edit them.
	/// 
	/// Does not currently use the `eventUIDs'`array in `PerformerUploadData`. This method could be modified to use this field, allowing multiple events to be 
	/// set for a performer at once.
	///
	/// - Parameter eventID: in URL path
	/// - Parameter PerformerUploadData: JSON POST content.
	/// - Returns: HTTP status.
	func addSelfPerformerForEvent(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		guard let userReg = try await RegistrationCode.query(on: req.db).filter(\.$user.$id == cacheUser.userID).first() else {
			throw Abort(.badRequest, reason: "No registration code found for this user. Only users created with registration codes may make Performer profiles.")
		}
		// Discord-linked accounts *can* create Performer profiles, they just won't get transferred to the boat. Anyone with a Discord-linked account
		// should eventually get a JoCo reg code to use for their 'real' account. If someone wants to try making a Performer profile early, they
		// can get the UserRole, and we'll remind them it's just for testing.
		guard !userReg.isDiscordUser || cacheUser.userRoles.contains(.performerselfeditor) else {
			throw Abort(.badRequest, reason: "This account is linked to a Discord user and won't be transferred to the ship when we sail. You should get a registration code from JoCo that will work.")
		}
		guard Settings.shared.enablePreregistration || cacheUser.userRoles.contains(.performerselfeditor) else {
			throw Abort(.forbidden, reason: "Editing your Performer profile is limited to pre-registration; see the Help Desk if you need to change something.")
		}
		guard let eventID = req.parameters.get(eventIDParam.paramString, as: UUID.self) else {
			throw Abort(.badRequest, reason: "Request parameter identifying Event is missing.")
		}
		guard let event = try await Event.find(eventID, on: req.db) else {
			throw Abort(.badRequest, reason: "Event ID doesn't match any event in database.")
		}
		guard event.eventType == .shadow || event.eventType == .workshop else {
			throw Abort(.badRequest, reason: "Shadow Cruise Organizers can only claim Shadow or Workshop events.")
		}
		let currentPerformers = try await event.$performers.get(on: req.db)
		guard !currentPerformers.contains(where: { $0.officialPerformer == true }) else {
			throw Abort(.badRequest, reason: "Shadow Cruise Organizers can't claim events that already have an official Performer.")
		}
		let eventCount = try await EventPerformer.query(on: req.db)
				.join(Performer.self, on: \EventPerformer.$performer.$id == \Performer.$id)
				.filter(Performer.self, \.$user.$id == cacheUser.userID)
				.filter(\.$manuallyLinked == false).count()
		guard eventCount <= 5 else {
			throw Abort(.badRequest, reason: "Twitarr doesn't let a single person be the organizer for more than 5 Shadow Events as an anti-brigading defense. If you're actually the organizer for all these events (not ATTENDING them, ORGANIZING them) let us know.")
		}
		let uploadData = try req.content.decode(PerformerUploadData.self)
		try await saveSelfPerformer(uploadData, eventID: eventID, for: cacheUser, on: req)
		return .ok
	}
	
	/// `POST /api/v3/performer/self`
	///
	/// Creates or updates the current user's Performer profile without attaching it to any event. Only available to users with the `performerselfeditor` role, and to TwitarrTeam and above.
	/// The profile can later be attached to an event by TwitarrTeam, or by the user via `/api/v3/performer/forevent/:event_ID` for Shadow and Workshop events.
	///
	/// - Parameter PerformerUploadData: JSON POST content.
	/// - Returns: HTTP status.
	func upsertSelfPerformer(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		guard cacheUser.userRoles.contains(.performerselfeditor) || cacheUser.accessLevel.hasAccess(.twitarrteam) else {
			throw Abort(.forbidden, reason: "Creating a Performer profile without an event requires the Shadow Event Performer role or TwitarrTeam access.")
		}
		let uploadData = try req.content.decode(PerformerUploadData.self)
		try await saveSelfPerformer(uploadData, eventID: nil, for: cacheUser, on: req)
		return .ok
	}
	
	/// Creates or updates the Performer for the given user, attaching it to the event if one is given. 
	func saveSelfPerformer(_ uploadData: PerformerUploadData, eventID: UUID?, for cacheUser: UserCacheData, on req: Request) async throws {
		// This will attempt to look up the callers existing Performer record, even if it is deleted.
		// If they have none then a blank one is created. This is to ensure that there is only ever
		// one Performer per User.
		var performer = try await Performer.query(on: req.db).filter(\.$user.$id == cacheUser.userID).withDeleted().first() ?? Performer()
		if (performer.deletedAt != nil) {
			try await performer.restore(on: req.db)
		}
		try await buildPerformerFromUploadData(performer: &performer, uploadData: uploadData, on: req)
		performer.officialPerformer = false
		performer.$user.id = cacheUser.userID
		let performerForCapture = performer
		try await req.db.transaction { database in
			try await performerForCapture.save(on: database)			// Updates or creates
			guard let eventID = eventID else {
				return
			}
			let attachedEvent = try await EventPerformer.query(on: database).filter(\.$performer.$id == performerForCapture.requireID())
					.filter(\.$event.$id == eventID).first() 
			if attachedEvent == nil {
				let newEventPerformer = EventPerformer()
				newEventPerformer.$performer.id = try performerForCapture.requireID()
				newEventPerformer.$event.id = eventID
				try await newEventPerformer.save(on: database)
			}
		}
	}
	
	/// `POST /api/v3/performer/self/delete`
	/// `DELETE /api/v3/performer/self/performer`
	/// 
	///  Deletes a shadow event organizer's Performer record and any of their EventPerformer records (linking their Performer to their Events).
	///  We haven't created a way to delete individual EventPerformer pivots. If a user signs up as an organizer of an event they're not organizing (wrong event, or
	///  a non-organizer didn't know what they were doing, or a troll), just have them delete the Performer (which also deletes all the pivots) and recreate it if necessary,
	///  attaching it to the right event(s).
	/// 
	func deleteSelfPerformer(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		guard let performer = try await Performer.query(on: req.db).filter(\.$user.$id == cacheUser.userID).first() else {
			throw Abort(.badRequest, reason: "User does not have a performer profile.")
		}
		guard Settings.shared.enablePreregistration || cacheUser.userRoles.contains(.performerselfeditor) || cacheUser.accessLevel.hasAccess(.moderator) else {
			throw Abort(.forbidden, reason: "Editing your Performer profile is limited to pre-registration; see the Help Desk if you need to change something.")
		}
		try await req.db.transaction { db in
			try await EventPerformer.query(on: db).filter(\.$performer.$id == performer.requireID()).delete()
			try await performer.delete(on: db)
		}
		return .ok
	}
	
// MARK: TwitarrTeam methods
	
	/// `POST /api/v3/admin/performer/upsert`
	///
	/// Creates or updates a Performer profile. This method may create official Performer models, and may edit Official or Shadow performers.
	/// This method does not associate the performer with any events. 
	/// 
	/// The idea behind this method is that we'll be using a bulk import method to associate events with performers, but may not end up using bulk import for performers. 
	/// 
	/// - Parameter PerformerUploadData: JSON POST content.
	/// - Returns: HTTP status.
	func upsertPerformer(_ req: Request) async throws -> HTTPStatus {
		let uploadData = try req.content.decode(PerformerUploadData.self)
		if uploadData.name == "" {
			throw Abort(.badRequest, reason: "Name field cannot be empty.")
		}
		var existingPerformer: Performer?
		if let performerID = uploadData.performerID {
			existingPerformer = try await Performer.query(on: req.db).filter(\.$id == performerID).first() 
			guard existingPerformer != nil else {
				throw Abort(.badRequest, reason: "No performer found with id \(performerID)")
			}
		}
		else {
			// As a backup, in an attempt to prevent duplicate entries, check for name match if no performerID was provided
			// This could happen if a user does an 'add' of a performer that already exists.
			existingPerformer = try await Performer.query(on: req.db).filter(\.$name == uploadData.name).first()
		}
		var performer = existingPerformer ?? Performer()
		try await buildPerformerFromUploadData(performer: &performer, uploadData: uploadData, on: req)
		try await performer.save(on: req.db)			// Updates or creates
		return .ok
	}
	
	/// `GET /api/v3/performer/link/upload`
	///
	/// Uploads a Excel spreadsheet containing a list of events and which performers (by name) that will be performing at each event.
	/// 
	/// - Returns:`EventPerformerValidationData`
	func uploadPerformerLinkSpreadsheet(_ req: Request) async throws -> HTTPStatus {
		let fileData = try req.content.decode(Data.self)
		let filepath = try uploadedPerformerLinksPath()
		// If we attempt an upload, it's important we end up with the uploaded file or nothing at the filepath.
		// Leaving the previous file there would be bad.
		try? FileManager.default.removeItem(at: filepath)
		try await req.fileio.writeFile(ByteBuffer(data: fileData), at: filepath.path)
		return .ok
	}
	
	/// `GET /api/v3/performer/link/verify`
	///
	/// Parses the Excel file uploaded in `uploadPerformerLinkSpreadsheet()`, matches events listed in the spreadsheet to database Events,
	/// matches performer names in the spread sheet to Performers in the db.
	/// 
	/// This method doesn't modify the db, it just does all the matching and reports any errors.
	/// 
	/// - Returns:`EventPerformerValidationData`
	func performerLinkVerificationHandler(_ req: Request) async throws -> EventPerformerValidationData {
		let filepath = try uploadedPerformerLinksPath()
		let buffer = try await req.fileio.collectFile(at: filepath.path)
		guard let fileData = buffer.getData(at: 0, length: buffer.readableBytes) else {
			throw Abort(.badRequest, reason: "Could not read performer/event links file.")
		}
		var (events, errors) = try parsePerformerLinksExcelDoc(from: fileData)
		let performers = events.reduce(Set<String>()) { $0.union($1.performerNames) }
		let dbEvents = try await Event.query(on: req.db).all()
		let dbPerformers = try await Performer.query(on: req.db).filter(\.$officialPerformer == true).all()
		var matchedEventCount = 0
		var unmatchedEventCount = 0
		for event in events {
			if let _ = findPerformerLinkEventMatch(for: event, in: dbEvents) {
				matchedEventCount += 1
			}
			else {
				let dateFormatter = DateFormatter()
				dateFormatter.dateStyle = .short
				dateFormatter.timeStyle = .short
				dateFormatter.locale = Locale(identifier: "en_US")
				dateFormatter.timeZone = Settings.shared.timeZoneChanges.tzAtTime(event.eventTime)
				let startTimeString = "\(dateFormatter.string(from: event.eventTime)) \(dateFormatter.timeZone.abbreviation() ?? "")"
				errors.append("Excel event '\(event.eventName)' starting at \(startTimeString) didn't match any event in DB.")
				unmatchedEventCount += 1
			}
		}
		// Validations using the performer and event lists; includes alternative names for matching
		let dbAllMatchableNames = Set(dbPerformers.flatMap { [$0.name] + ($0.alternativeNames ?? []) })
		let excelPerformerNames = Set(performers)
		let missingPerformerNames = excelPerformerNames.subtracting(dbAllMatchableNames)
		let noEventPerformerNames = Set(dbPerformers.filter { performer in
			!excelPerformerNames.contains(performer.name) &&
			!(performer.alternativeNames ?? []).contains(where: { excelPerformerNames.contains($0) })
		}.map { $0.name })
		if missingPerformerNames.count > 0 {
			errors.append("\(missingPerformerNames.count) performers mentioned in the spreadsheet didn't match up to any Performer name in the DB: \(missingPerformerNames)")
		}
		if noEventPerformerNames.count > 0 {
			errors.append("\(noEventPerformerNames.count) performers in the DB don't seem to be performing at any event: \(noEventPerformerNames)")
		}
		// We don't check the EventPerformer pivots here because the spreadsheet is always supposed to be definitive and complete for these.
		// When we execute the update, we'll delete all existing non-manual EventPerformer pivots for official performers and then create updated ones.
		// Pivots that TwitarrTeam linked by hand are left alone.
		// The idea is that, on verify, telling the user that the operation will create 5 more pivots and delete one isn't useful.
		return EventPerformerValidationData(oldPerformerCount: dbPerformers.count, newPerformerCount: performers.count,
				missingPerformerCount: missingPerformerNames.count, noEventsPerformerCount: noEventPerformerNames.count, 
				eventsWithPerformerCount: matchedEventCount, unmatchedEventCount: unmatchedEventCount, errors: errors)
	}
	
	/// `GET /api/v3/performer/link/apply`
	///
	///	Parses the Excel file uploaded in `uploadPerformerLinkSpreadsheet()`, matches events listed in the spreadsheet to database Events,
	/// matches performer names in the spread sheet to Performers in the db, creates EventPerformer pivots linking Events and their Performers.
	/// 
	/// This method deletes all existing EventPerformer pivots for official performers before saving the new ones; the assumption is that the Excel spreadsheet is the new 
	/// definitive (and complete) source for which performers are at which events. Pivots that were linked manually (`manuallyLinked == true`) are not deleted,
	/// and a spreadsheet row that duplicates a manual link is ignored.
	/// 
	/// - Returns:HTTP status.
	func performerLinkApplyHandler(_ req: Request) async throws -> HTTPStatus {
		let filepath = try uploadedPerformerLinksPath()
		let buffer = try await req.fileio.collectFile(at: filepath.path)
		guard let fileData = buffer.getData(at: 0, length: buffer.readableBytes) else {
			throw Abort(.badRequest, reason: "Could not read performer/event links file.")
		}
		let (events, _) = try parsePerformerLinksExcelDoc(from: fileData)
		let dbEvents = try await Event.query(on: req.db).all()
		let dbPerformers = try await Performer.query(on: req.db).filter(\.$officialPerformer == true).all()
		var builtPerformerPivots = [EventPerformer]()
		var seenPivotKeys = Set<String>()
		var duplicatePairCount = 0
		for event in events {
			if let foundEvent = findPerformerLinkEventMatch(for: event, in: dbEvents) {
				let eventID = try foundEvent.requireID()
				for performerName in event.performerNames {
					if let foundPerformer = dbPerformers.first(where: { $0.name == performerName || ($0.alternativeNames ?? []).contains(performerName) }) {
						let performerID = try foundPerformer.requireID()
						let pivotKey = eventPerformerLookupKey(performerID: performerID, eventID: eventID)
						// Duplicate spreadsheet rows are treated as idempotent no-ops.
						if seenPivotKeys.insert(pivotKey).inserted {
							builtPerformerPivots.append(try EventPerformer(event: foundEvent, performer: foundPerformer))
						}
						else {
							duplicatePairCount += 1
						}
					}
				}
			}
		}
		if duplicatePairCount > 0 {
			req.logger.warning("Performer link spreadsheet contained \(duplicatePairCount) duplicate performer/event pair(s); duplicates were ignored.")
		}
		try await replaceOfficialPerformerPivots(with: builtPerformerPivots, on: req.db)
		return .ok
	}
	
	/// Replaces the non-manual EventPerformer pivots for official performers with the given pivots. Manually linked pivots are kept, and any
	/// given pivot that duplicates a manual pivot is skipped to avoid violating the unique(performer, event) constraint.
	func replaceOfficialPerformerPivots(with newPivots: [EventPerformer], on database: Database) async throws {
		let officialPivots = try await EventPerformer.query(on: database).join(Performer.self, on: \EventPerformer.$performer.$id == \Performer.$id)
				.filter(Performer.self, \.$officialPerformer == true).all()
		let manualKeys = Set(officialPivots.filter { $0.manuallyLinked }.map {
			eventPerformerLookupKey(performerID: $0.$performer.id, eventID: $0.$event.id)
		})
		let pivotsToCreate = newPivots.filter {
			!manualKeys.contains(eventPerformerLookupKey(performerID: $0.$performer.id, eventID: $0.$event.id))
		}
		let pivotsToDelete = officialPivots.filter { !$0.manuallyLinked }
		try await database.transaction { transaction in
			try await pivotsToDelete.delete(on: transaction)
			try await pivotsToCreate.create(on: transaction)
		}
	}
	
	/// `POST /api/v3/admin/performer/:performer_ID/event/:event_ID`
	///
	/// Links any Performer (official or shadow) to any Event. The link is marked as manual, so the spreadsheet link import won't remove it.
	/// If the pair is already linked (for example, by the spreadsheet), the existing link is marked as manual.
	///
	/// - Returns: `.created` if a new link was made, `.ok` if the link already existed.
	func linkPerformerToEventHandler(_ req: Request) async throws -> HTTPStatus {
		guard let performerID = req.parameters.get(performerIDParam.paramString, as: UUID.self),
				let eventID = req.parameters.get(eventIDParam.paramString, as: UUID.self) else {
			throw Abort(.badRequest, reason: "Request parameters identifying Performer and Event are required.")
		}
		guard let performer = try await Performer.find(performerID, on: req.db) else {
			throw Abort(.badRequest, reason: "No Performer found with given ID.")
		}
		guard let event = try await Event.find(eventID, on: req.db) else {
			throw Abort(.badRequest, reason: "No Event found with given ID.")
		}
		if let existing = try await EventPerformer.query(on: req.db).filter(\.$performer.$id == performerID)
				.filter(\.$event.$id == eventID).first() {
			if !existing.manuallyLinked {
				existing.manuallyLinked = true
				try await existing.save(on: req.db)
			}
			return .ok
		}
		try await EventPerformer(event: event, performer: performer, manuallyLinked: true).save(on: req.db)
		return .created
	}
	
	/// `DELETE /api/v3/admin/performer/:performer_ID/event/:event_ID`
	///
	/// Removes the link between a Performer and an Event, whether it was made manually or by import.
	///
	/// - Returns: `.ok` if a link was removed, `.noContent` if there was no such link.
	func unlinkPerformerFromEventHandler(_ req: Request) async throws -> HTTPStatus {
		guard let performerID = req.parameters.get(performerIDParam.paramString, as: UUID.self),
				let eventID = req.parameters.get(eventIDParam.paramString, as: UUID.self) else {
			throw Abort(.badRequest, reason: "Request parameters identifying Performer and Event are required.")
		}
		guard let pivot = try await EventPerformer.query(on: req.db).filter(\.$performer.$id == performerID)
				.filter(\.$event.$id == eventID).first() else {
			return .noContent
		}
		try await pivot.delete(on: req.db)
		return .ok
	}

// MARK: Bulk Performer Import

	/// `POST /api/v3/admin/performer/bulk/upload`
	///
	/// Receives a JSON array of `PerformerData` objects (scraped from a performer listing page) and saves them to disk
	/// for later verification and application. Only one bulk import file can be "in the hopper" at a time.
	///
	/// - Returns: HTTP status.
	func bulkPerformerUploadHandler(_ req: Request) async throws -> HTTPStatus {
		try await stageBulkPerformers(try req.content.decode([PerformerData].self), on: req)
		return .ok
	}

	/// `POST /api/v3/admin/performer/bulk/sched/upload`
	///
	/// Receives the raw JSON response from sched.com's `GET /api/role/export?role=speaker&format=json` endpoint, requested with
	/// `fields=username,name,about,url,avatar,company,position,sessions`, converts the speakers to performers, and stages them
	/// like `POST /api/v3/admin/performer/bulk/upload`. For servers that can't reach sched.com themselves.
	///
	/// The Sched API has no pronouns, social media links, or years attended; in the default merge mode, verify and apply leave
	/// those fields alone for existing performers.
	///
	/// - Parameter requestBody: JSON array of Sched speakers.
	/// - Throws: 400 error if the body isn't valid Sched speaker data.
	/// - Returns: HTTP status.
	func bulkSchedSpeakerUploadHandler(_ req: Request) async throws -> HTTPStatus {
		guard let body = req.body.data else {
			throw Abort(.badRequest, reason: "No speaker data in request.")
		}
		try await stageSchedSpeakers(try SchedSpeaker.decodeSpeakers(from: body), on: req)
		return .ok
	}

	/// `POST /api/v3/admin/performer/bulk/sched/fetch`
	///
	/// Gets the speakers from the sched.com API and stages them, as if they had been uploaded with
	/// `POST /api/v3/admin/performer/bulk/sched/upload`. Requires the server to have a Sched API key and access to sched.com.
	///
	/// - Throws: 400 or 5xx error if the Sched API couldn't be reached or returned bad data.
	/// - Returns: HTTP status.
	func bulkSchedSpeakerFetchHandler(_ req: Request) async throws -> HTTPStatus {
		try await stageSchedSpeakers(try await SchedClient(client: req.client).exportSpeakers(), on: req)
		return .ok
	}

	/// `GET /api/v3/admin/performer/bulk/verify`
	///
	/// Reads the saved bulk performer JSON file, loads all official performers from the database, and compares them
	/// by name (case-insensitive) to produce a diff. Does not modify the database.
	///
	/// **URL Query Parameters:**
	/// - `?overwrite=true` to show the changes an overwrite-mode apply would make. By default, the diff is for merge mode.
	///
	/// - Returns: `PerformerUpdateDifferenceData` with new, updated, unchanged, and not-in-source performers.
	func bulkPerformerVerifyHandler(_ req: Request) async throws -> PerformerUpdateDifferenceData {
		let overwrite = try req.decodeQuery(BulkPerformerVerifyQuery.self, flags: ["overwrite": .trueIgnoringCase]).overwrite == true
		let scrapedPerformers = try await readSavedBulkPerformers(on: req)
		let dbPerformers = try await Performer.query(on: req.db).filter(\.$officialPerformer == true).all()
		let dbPerformersByName = Dictionary(dbPerformers.map { ($0.name.lowercased(), $0) }) { first, _ in first }
		let dbEvents = try await Event.query(on: req.db).all()
		let dbEventsByUID = Dictionary(dbEvents.map { ($0.uid, $0) }) { first, _ in first }
		let dbEventsByTitleAndStartTime = Dictionary(dbEvents.map { (eventLookupKey(title: $0.title, startTime: $0.startTime), $0) }) { first, _ in first }
		let existingPivots = try await EventPerformer.query(on: req.db).all()
		let existingPivotKeys = Set<String>(existingPivots.map { pivot in
			eventPerformerLookupKey(performerID: pivot.$performer.id, eventID: pivot.$event.id)
		})
		var dbPerformersByAltName = [String: Performer]()
		for performer in dbPerformers {
			for altName in performer.alternativeNames ?? [] {
				dbPerformersByAltName[altName.lowercased()] = performer
			}
		}
		let scrapedNames = Set(scrapedPerformers.map { $0.header.name.lowercased() })
		var result = PerformerUpdateDifferenceData()
		var previewedAddedLinks = Set<String>()
		var previewedUnmatchedEvents = Set<String>()
		for scraped in scrapedPerformers {
			let key = scraped.header.name.lowercased()
			let existing = dbPerformersByName[key]
					?? dbPerformersByAltName[key]
			if let existing = existing {
				let changedFields = performerProfileChanges(scraped: scraped, existing: existing, overwrite: overwrite)
				if !changedFields.isEmpty {
					result.updatedPerformers.append(
						try UpdatedPerformerData(
							header: PerformerHeaderData(existing),
							changedFields: changedFields
						)
					)
				}
				else {
					result.unchangedCount += 1
				}
				previewScrapedEventLinks(
					scraped.scrapedEventRefs,
					forPerformerNamed: existing.name,
					existingPerformerID: try existing.requireID(),
					dbEventsByUID: dbEventsByUID,
					dbEventsByTitleAndStartTime: dbEventsByTitleAndStartTime,
					existingPivotKeys: existingPivotKeys,
					addedLinks: &result.eventLinksToAdd,
					unmatchedEvents: &result.unmatchedScrapedEvents,
					previewedAddedLinks: &previewedAddedLinks,
					previewedUnmatchedEvents: &previewedUnmatchedEvents
				)
			}
			else {
				result.newPerformers.append(scraped)
				previewScrapedEventLinks(
					scraped.scrapedEventRefs,
					forPerformerNamed: scraped.header.name,
					existingPerformerID: nil,
					dbEventsByUID: dbEventsByUID,
					dbEventsByTitleAndStartTime: dbEventsByTitleAndStartTime,
					existingPivotKeys: existingPivotKeys,
					addedLinks: &result.eventLinksToAdd,
					unmatchedEvents: &result.unmatchedScrapedEvents,
					previewedAddedLinks: &previewedAddedLinks,
					previewedUnmatchedEvents: &previewedUnmatchedEvents
				)
			}
		}
		for dbPerformer in dbPerformers {
			let nameMatches = scrapedNames.contains(dbPerformer.name.lowercased())
			let altNameMatches = (dbPerformer.alternativeNames ?? []).contains { scrapedNames.contains($0.lowercased()) }
			if !nameMatches && !altNameMatches {
				result.notInSourcePerformers.append(try PerformerHeaderData(dbPerformer))
			}
		}
		return result
	}

	/// `POST /api/v3/admin/performer/bulk/apply`
	///
	/// Reads the saved bulk performer JSON file and applies changes to the database.
	/// - New performers are created with their photo fetched from the scraped URL.
	/// - Existing performers have their profile fields updated (photo is intentionally skipped to avoid image diffing).
	/// - Optionally deletes performers not in source if `processDeletes=true` query param is set.
	/// - Optionally skips updates to existing performers if `processUpdates=false` query param is set.
	/// - By default, merges: a field that's nil or blank in the upload keeps the existing performer's value, and years attended
	///   are added to the existing years. With the `overwrite=true` query param, the upload replaces every profile field.
	///
	/// - Returns: HTTP status.
	func bulkPerformerApplyHandler(_ req: Request) async throws -> HTTPStatus {
		let applyQuery = try req.decodeQuery(
			BulkPerformerApplyQuery.self,
			flags: [
				"overwrite": .trueIgnoringCase, "processDeletes": .trueIgnoringCase,
				"processUpdates": .falseIgnoringCase, "linkEvents": .falseIgnoringCase,
			]
		)
		let overwrite = applyQuery.overwrite == true
		let processDeletes = applyQuery.processDeletes == true
		let processUpdates = applyQuery.processUpdates != false
		let linkEvents = applyQuery.linkEvents != false
		let scrapedPerformers = try await readSavedBulkPerformers(on: req)
		let dbPerformers = try await Performer.query(on: req.db).filter(\.$officialPerformer == true).all()
		let dbPerformersByName = Dictionary(dbPerformers.map { ($0.name.lowercased(), $0) }) { first, _ in first }
		let dbEvents = linkEvents ? try await Event.query(on: req.db).all() : []
		let dbEventsByUID = linkEvents ? Dictionary(dbEvents.map { ($0.uid, $0) }) { first, _ in first } : [:]
		let dbEventsByTitleAndStartTime = linkEvents ? Dictionary(dbEvents.map { (eventLookupKey(title: $0.title, startTime: $0.startTime), $0) }) { first, _ in first } : [:]
		let existingPivots = linkEvents ? try await EventPerformer.query(on: req.db).all() : []
		var existingPivotKeys = Set<String>(existingPivots.map { pivot in
			eventPerformerLookupKey(performerID: pivot.$performer.id, eventID: pivot.$event.id)
		})
		var dbPerformersByAltName = [String: Performer]()
		for performer in dbPerformers {
			for altName in performer.alternativeNames ?? [] {
				dbPerformersByAltName[altName.lowercased()] = performer
			}
		}
		let scrapedNames = Set(scrapedPerformers.map { $0.header.name.lowercased() })
		let currentYear = Settings.shared.cruiseStartDateComponents.year ?? 2025
		for scraped in scrapedPerformers {
			let key = scraped.header.name.lowercased()
			let existing = dbPerformersByName[key]
					?? dbPerformersByAltName[key]
			let performerForLinks: Performer
			if let existing = existing {
				let changedFields = performerProfileChanges(scraped: scraped, existing: existing, overwrite: overwrite)
				if processUpdates && !changedFields.isEmpty {
					existing.pronouns = mergedValue(scraped.pronouns, existing: existing.pronouns, overwrite: overwrite)
					existing.bio = mergedValue(scraped.bio, existing: existing.bio, overwrite: overwrite)
					existing.organization = mergedValue(scraped.organization, existing: existing.organization, overwrite: overwrite)
					existing.title = mergedValue(scraped.title, existing: existing.title, overwrite: overwrite)
					existing.website = mergedValue(scraped.website, existing: existing.website, overwrite: overwrite)
					existing.facebookURL = mergedValue(scraped.facebookURL, existing: existing.facebookURL, overwrite: overwrite)
					existing.xURL = mergedValue(scraped.xURL, existing: existing.xURL, overwrite: overwrite)
					existing.instagramURL = mergedValue(scraped.instagramURL, existing: existing.instagramURL, overwrite: overwrite)
					existing.youtubeURL = mergedValue(scraped.youtubeURL, existing: existing.youtubeURL, overwrite: overwrite)
					var years = Set(scraped.yearsAttended)
					if !overwrite {
						years.formUnion(existing.yearsAttended)
					}
					years.insert(currentYear)
					existing.yearsAttended = years.sorted()
					try await existing.save(on: req.db)
				}
				performerForLinks = existing
			}
			else {
				let performer = Performer()
				performer.name = scraped.header.name.trimmingCharacters(in: .whitespaces)
				performer.sortOrder = (performer.name.split(separator: " ").last?.string ?? performer.name).uppercased()
				performer.pronouns = scraped.pronouns
				performer.bio = scraped.bio
				performer.organization = scraped.organization
				performer.title = scraped.title
				performer.website = scraped.website
				performer.facebookURL = scraped.facebookURL
				performer.xURL = scraped.xURL
				performer.instagramURL = scraped.instagramURL
				performer.youtubeURL = scraped.youtubeURL
				performer.officialPerformer = true
				var years = scraped.yearsAttended
				if !years.contains(currentYear) {
					years.append(currentYear)
				}
				performer.yearsAttended = years.sorted()
				if let photoURLString = scraped.header.photo, !photoURLString.isEmpty {
					do {
						let response = try await req.client.send(.GET, to: URI(string: photoURLString))
						if let imageData = response.body?.getData(at: 0, length: response.body?.readableBytes ?? 0) {
							performer.photo = try await processImage(data: imageData, usage: .userProfile, on: req)
						}
					}
					catch {
						req.logger.warning("Failed to fetch performer image from \(photoURLString): \(error)")
					}
				}
				try await performer.save(on: req.db)
				performerForLinks = performer
			}
			if linkEvents {
				try await linkScrapedEvents(
					scraped.scrapedEventRefs,
					to: performerForLinks,
					dbEventsByUID: dbEventsByUID,
					dbEventsByTitleAndStartTime: dbEventsByTitleAndStartTime,
					existingPivotKeys: &existingPivotKeys,
					on: req
				)
			}
		}
		if processDeletes {
			for dbPerformer in dbPerformers {
				let nameMatches = scrapedNames.contains(dbPerformer.name.lowercased())
				let altNameMatches = (dbPerformer.alternativeNames ?? []).contains { scrapedNames.contains($0.lowercased()) }
				if !nameMatches && !altNameMatches {
					try await req.db.transaction { db in
						try await EventPerformer.query(on: db).filter(\.$performer.$id == dbPerformer.requireID()).delete()
						try await dbPerformer.delete(on: db)
					}
				}
			}
		}
		return .ok
	}

	// `DELETE /api/v3/performer/:performer_ID`
	//
	// Delete a performer profile.
	func deletePerformerHandler(_ req: Request) async throws -> HTTPStatus {
		guard let performerID = req.parameters.get(performerIDParam.paramString, as: UUID.self) else {
			throw Abort(.badRequest, reason: "Request parameter identifying Performer is missing.")
		}
		if let performer = try await Performer.query(on: req.db).filter(\.$id == performerID).first() {
			try await req.db.transaction { db in
				try await EventPerformer.query(on: db).filter(\.$performer.$id == performer.requireID()).delete()
				try await performer.delete(on: db)
			}
			return .ok
		}
		return .noContent
	}
	
	// MARK: Utilities

	// Applies the `?search=` query param (if present and non-empty after sanitization) to a Performer query,
	// matching against name, organization, title, and bio via full-text search.
	func applyPerformerSearchFilter(search: String?, to query: QueryBuilder<Performer>) throws {
		guard var search = search else {
			return
		}
		search = search.escapedForSQLWildcards()
		guard !search.isEmpty else {
			return
		}
		query.group(.or) { or in
			or.fullTextFilter(\.$name, search)
			or.fullTextFilter(\.$organization, search)
			or.fullTextFilter(\.$title, search)
			or.fullTextFilter(\.$bio, search)
		}
	}

	// Gets the path where the uploaded performer links file is kept. Only one file can be in the hopper at a time.
	func uploadedPerformerLinksPath() throws -> URL {
		let filePath = Settings.shared.adminDirectoryPath.appendingPathComponent("uploadperformerlinks.ics")
		return filePath
	}

	// Gets the path where the bulk-scraped performer JSON is kept. Only one file can be in the hopper at a time.
	func uploadedPerformersBulkPath() throws -> URL {
		let filePath = Settings.shared.adminDirectoryPath.appendingPathComponent("uploadperformers.json")
		return filePath
	}

	// Saves bulk performer data to disk for later verification and application, replacing any previous upload.
	func stageBulkPerformers(_ performers: [PerformerData], on req: Request) async throws {
		let filepath = try uploadedPerformersBulkPath()
		try? FileManager.default.removeItem(at: filepath)
		let jsonData = try JSONEncoder().encode(performers)
		try await req.fileio.writeFile(ByteBuffer(data: jsonData), at: filepath.path)
	}

	// Converts Sched API speakers to performers and stages them.
	func stageSchedSpeakers(_ speakers: [SchedSpeaker], on req: Request) async throws {
		let performers = try speakers.map { try $0.makePerformerData() }.filter { !$0.header.name.isEmpty }
		guard !performers.isEmpty else {
			throw Abort(.badRequest, reason: "The Sched speaker data didn't contain any speakers.")
		}
		try await stageBulkPerformers(performers, on: req)
	}

	// Reads the saved bulk performer JSON from disk and decodes it into an array of PerformerData.
	func readSavedBulkPerformers(on req: Request) async throws -> [PerformerData] {
		let filepath = try uploadedPerformersBulkPath()
		let buffer = try await req.fileio.collectFile(at: filepath.path)
		guard let jsonData = buffer.getData(at: 0, length: buffer.readableBytes) else {
			throw Abort(.badRequest, reason: "Could not read bulk performer upload file.")
		}
		return try JSONDecoder().decode([PerformerData].self, from: jsonData)
	}

	// Builds field-level differences for a scraped performer profile versus the existing DB record, for the given apply mode.
	// In merge mode (`overwrite` false), fields that are nil or blank in the scraped profile aren't changes.
	// Intentionally does NOT compare photo, as we skip image updates for existing performers.
	func performerProfileChanges(scraped: PerformerData, existing: Performer, overwrite: Bool) -> [PerformerProfileFieldChangeData] {
		var changes: [PerformerProfileFieldChangeData] = []
		appendPerformerProfileChange(
			fieldName: "Pronouns",
			oldValue: existing.pronouns,
			newValue: scraped.pronouns,
			overwrite: overwrite,
			to: &changes
		)
		appendPerformerProfileChange(
			fieldName: "Bio",
			oldValue: existing.bio,
			newValue: scraped.bio,
			overwrite: overwrite,
			to: &changes
		)
		appendPerformerProfileChange(
			fieldName: "Organization",
			oldValue: existing.organization,
			newValue: scraped.organization,
			overwrite: overwrite,
			to: &changes
		)
		appendPerformerProfileChange(
			fieldName: "Title",
			oldValue: existing.title,
			newValue: scraped.title,
			overwrite: overwrite,
			to: &changes
		)
		appendPerformerProfileChange(
			fieldName: "Website",
			oldValue: existing.website,
			newValue: scraped.website,
			overwrite: overwrite,
			to: &changes
		)
		appendPerformerProfileChange(
			fieldName: "Facebook",
			oldValue: existing.facebookURL,
			newValue: scraped.facebookURL,
			overwrite: overwrite,
			to: &changes
		)
		appendPerformerProfileChange(
			fieldName: "X",
			oldValue: existing.xURL,
			newValue: scraped.xURL,
			overwrite: overwrite,
			to: &changes
		)
		appendPerformerProfileChange(
			fieldName: "Instagram",
			oldValue: existing.instagramURL,
			newValue: scraped.instagramURL,
			overwrite: overwrite,
			to: &changes
		)
		appendPerformerProfileChange(
			fieldName: "YouTube",
			oldValue: existing.youtubeURL,
			newValue: scraped.youtubeURL,
			overwrite: overwrite,
			to: &changes
		)
		return changes
	}

	func appendPerformerProfileChange(
		fieldName: String,
		oldValue: String?,
		newValue scrapedValue: String?,
		overwrite: Bool,
		to changes: inout [PerformerProfileFieldChangeData]
	) {
		let newValue = mergedValue(scrapedValue, existing: oldValue, overwrite: overwrite)
		guard oldValue != newValue else {
			return
		}
		changes.append(
			PerformerProfileFieldChangeData(
				fieldName: fieldName,
				oldValue: performerProfileDisplayValue(oldValue),
				newValue: performerProfileDisplayValue(newValue)
			)
		)
	}

	// The value a profile field gets when applying a bulk import. In overwrite mode that's the imported value. In merge mode,
	// a nil or blank imported value means the source doesn't have that field, so the existing value is kept.
	func mergedValue(_ newValue: String?, existing: String?, overwrite: Bool) -> String? {
		if overwrite {
			return newValue
		}
		guard let newValue, !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
			return existing
		}
		return newValue
	}

	func performerProfileDisplayValue(_ value: String?) -> String {
		guard let value else {
			return "(none)"
		}
		return value.isEmpty ? "(blank)" : value
	}

	func linkScrapedEvents(
		_ scrapedEventRefs: [ScrapedPerformerEventReferenceData],
		to performer: Performer,
		dbEventsByUID: [String: Event],
		dbEventsByTitleAndStartTime: [String: Event],
		existingPivotKeys: inout Set<String>,
		on req: Request
	) async throws {
		guard !scrapedEventRefs.isEmpty else {
			return
		}
		let performerID = try performer.requireID()
		for scrapedEvent in scrapedEventRefs {
			let matchedEvent = resolveScrapedEvent(
				scrapedEvent,
				dbEventsByUID: dbEventsByUID,
				dbEventsByTitleAndStartTime: dbEventsByTitleAndStartTime
			)
			guard let matchedEvent else {
				req.logger.warning("Couldn't match scraped event '\(scrapedEvent.title)' for performer '\(performer.name)' to any DB event.")
				continue
			}
			let pivotKey = eventPerformerLookupKey(performerID: performerID, eventID: try matchedEvent.requireID())
			if existingPivotKeys.insert(pivotKey).inserted {
				try await EventPerformer(event: matchedEvent, performer: performer).save(on: req.db)
			}
		}
	}

	func previewScrapedEventLinks(
		_ scrapedEventRefs: [ScrapedPerformerEventReferenceData],
		forPerformerNamed performerName: String,
		existingPerformerID: UUID?,
		dbEventsByUID: [String: Event],
		dbEventsByTitleAndStartTime: [String: Event],
		existingPivotKeys: Set<String>,
		addedLinks: inout [PerformerEventLinkPreviewData],
		unmatchedEvents: inout [PerformerEventLinkPreviewData],
		previewedAddedLinks: inout Set<String>,
		previewedUnmatchedEvents: inout Set<String>
	) {
		for scrapedEvent in scrapedEventRefs {
			let matchedEvent = resolveScrapedEvent(
				scrapedEvent,
				dbEventsByUID: dbEventsByUID,
				dbEventsByTitleAndStartTime: dbEventsByTitleAndStartTime
			)
			if let matchedEvent {
				let linkAlreadyExists = existingPerformerID.map {
					existingPivotKeys.contains(eventPerformerLookupKey(performerID: $0, eventID: matchedEvent.id))
				} ?? false
				let matchedEventKey = matchedEvent.id?.uuidString.lowercased() ?? eventLookupKey(title: matchedEvent.title, startTime: matchedEvent.startTime)
				let previewKey = "\(performerName.lowercased())|\(matchedEventKey)"
				if !linkAlreadyExists && previewedAddedLinks.insert(previewKey).inserted {
					addedLinks.append(
						PerformerEventLinkPreviewData(
							performerName: performerName,
							eventTitle: matchedEvent.title,
							eventStartTime: formatBulkPerformerEventPreviewTime(matchedEvent.startTime),
							eventLocation: matchedEvent.location
						)
					)
				}
			}
			else {
				let previewKey = "\(performerName.lowercased())|\(scrapedEvent.uid ?? "")|\(scrapedEvent.startTime.map { eventLookupKey(title: scrapedEvent.title, startTime: $0) } ?? scrapedEvent.title.lowercased())"
				if previewedUnmatchedEvents.insert(previewKey).inserted {
					unmatchedEvents.append(
						PerformerEventLinkPreviewData(
							performerName: performerName,
							eventTitle: scrapedEvent.title,
							eventStartTime: scrapedEvent.startTime.map { formatBulkPerformerEventPreviewTime($0) } ?? "Unknown time",
							eventLocation: nil
						)
					)
				}
			}
		}
	}

	func resolveScrapedEvent(
		_ scrapedEvent: ScrapedPerformerEventReferenceData,
		dbEventsByUID: [String: Event],
		dbEventsByTitleAndStartTime: [String: Event]
	) -> Event? {
		scrapedEvent.uid.flatMap { dbEventsByUID[$0] }
			?? scrapedEvent.startTime.flatMap { dbEventsByTitleAndStartTime[eventLookupKey(title: scrapedEvent.title, startTime: $0)] }
	}

	func formatBulkPerformerEventPreviewTime(_ date: Date) -> String {
		let dateFormatter = DateFormatter()
		dateFormatter.dateStyle = .short
		dateFormatter.timeStyle = .short
		dateFormatter.locale = Locale(identifier: "en_US")
		dateFormatter.timeZone = Settings.shared.timeZoneChanges.tzAtTime(date)
		return "\(dateFormatter.string(from: date)) \(dateFormatter.timeZone.abbreviation() ?? "")"
	}

	func eventLookupKey(title: String, startTime: Date) -> String {
		"\(title.lowercased())|\(startTime.timeIntervalSinceReferenceDate)"
	}

	func eventPerformerLookupKey(performerID: UUID, eventID: UUID) -> String {
		"\(performerID.uuidString.lowercased())|\(eventID.uuidString.lowercased())"
	}

	func eventPerformerLookupKey(performerID: UUID, eventID: UUID?) -> String {
		"\(performerID.uuidString.lowercased())|\(eventID?.uuidString.lowercased() ?? "")"
	}

	func findPerformerLinkEventMatch(for importedEvent: PerformerLinksData, in dbEvents: [Event]) -> Event? {
		if let exactMatch = dbEvents.first(where: {
			$0.startTime == importedEvent.eventTime && $0.title == importedEvent.eventName
		}) {
			return exactMatch
		}
		let exactTimeCandidates = dbEvents.filter { $0.startTime == importedEvent.eventTime }
		let simplifiedMatches = exactTimeCandidates.filter {
			performerLinkComparableEventTitle($0.title) == performerLinkComparableEventTitle(importedEvent.eventName)
		}
		if simplifiedMatches.count == 1 {
			return simplifiedMatches[0]
		}
		return nil
	}

	func normalizedPerformerLinkEventTitle(_ title: String) -> String {
		let quoteNormalized = title
			.precomposedStringWithCompatibilityMapping
			.replacingOccurrences(of: "\u{2018}", with: "'")
			.replacingOccurrences(of: "\u{2019}", with: "'")
			.replacingOccurrences(of: "\u{201C}", with: "\"")
			.replacingOccurrences(of: "\u{201D}", with: "\"")
			.replacingOccurrences(of: "\u{00A0}", with: " ")
			.replacingOccurrences(of: "\u{202F}", with: " ")
		let whitespaceCollapsed = quoteNormalized.replacingOccurrences(
			of: #"\s+"#,
			with: " ",
			options: .regularExpression
		)
		return whitespaceCollapsed
			.trimmingCharacters(in: .whitespacesAndNewlines)
			.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
	}

	func performerLinkComparableEventTitle(_ title: String) -> String {
		let withoutQuotedSections = normalizedPerformerLinkEventTitle(title).replacingOccurrences(
			of: #"\s*"[^"]+"\s*"#,
			with: " ",
			options: .regularExpression
		)
		let whitespaceCollapsed = withoutQuotedSections.replacingOccurrences(
			of: #"\s+"#,
			with: " ",
			options: .regularExpression
		)
		return whitespaceCollapsed.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	// Returns a set of EventIDs indicating which of hte given events are favorited by the current user, or an empty set
	// if no user is logged in. 
	func getFavorites(in req: Request, from events: [Event]? = nil) async throws -> Set<UUID> {
		guard let cacheUser = req.auth.get (UserCacheData.self) else {
			return Set()
		}
		let query = EventFavorite.query(on: req.db).filter(\.$user.$id == cacheUser.userID)
		if let events = events {
			try query.filter(\.$event.$id ~~ events.map { try $0.requireID() })
		}
		return try await Set(query.all().map { $0.$event.id })
	}
	
	// Fills in a Performer from data in a PerformerUploadData object. Not an initializer because this may be used to
	// update an existing Performer model.
	func buildPerformerFromUploadData(performer: inout Performer, uploadData: PerformerUploadData, on req: Request) async throws {
		performer.name = uploadData.name.trimmingCharacters(in: .whitespaces)
		performer.sortOrder = (performer.name.split(separator: " ").last?.string ?? performer.name).uppercased()
		performer.pronouns = uploadData.pronouns
		performer.bio = uploadData.bio
		let photoFilename = uploadData.photo.filename == "" ? nil : uploadData.photo.filename
		let processedPhoto = try await processImage(data: uploadData.photo.image, usage: .userProfile, on: req)
		if processedPhoto == nil, let photoFilename {
			try guardExistingImage(photoFilename, in: [performer.photo])
		}
		performer.photo = processedPhoto ?? photoFilename
		performer.organization = uploadData.organization
		performer.title = uploadData.title
		performer.yearsAttended = uploadData.yearsAttended.sorted()
		performer.website = uploadData.website
		performer.facebookURL = uploadData.facebookURL
		performer.xURL = uploadData.xURL
		performer.instagramURL = uploadData.instagramURL
		performer.youtubeURL = uploadData.youtubeURL
		performer.alternativeNames = uploadData.alternativeNames
		performer.officialPerformer = uploadData.isOfficialPerformer
	}
	
	// Parses a text file that links performers to their events.
	// File should 4 tab-delimited fields; the last field is a list of semicolon-delimited performer names
	// Example input data:
	//		Tue	1:30pm	Anti-Gravity Derby	Storm DiCostanzo; Thera Heller
	func parsePerformerLinksTextFile(from fileData: Data) throws -> ([PerformerLinksData], [String]) {
		var events = [PerformerLinksData]()
		var errors = [String]()
		let fileContents = String(data: fileData, encoding: .utf8)
		let scanner = Scanner(string: fileContents!)
		var lineNum = 0
		while !scanner.isAtEnd, let thisLine = scanner.scanUpToCharacters(from: CharacterSet.newlines) {
			lineNum += 1
			let tabFields = thisLine.split(separator: "\t", maxSplits: 8, omittingEmptySubsequences: false)
			guard tabFields.count >= 4 else {
				errors.append("Line \(lineNum): Expected at least 4 tab-separated fields but found \(tabFields.count)")
				continue
			}
			do {
				let eventTime = try weekdayAndTimeToDate(weekday: tabFields[0].string, startTime: tabFields[1].string)
				let performerNames = tabFields[3].split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
				events.append(PerformerLinksData(eventTime: eventTime, eventName: tabFields[2].string, performerNames: performerNames))
			}
			catch {
				errors.append("Line \(lineNum): \(error) Skipping row.")
			}
			
		}
		return (events, errors)
	}

	// Uses CoreXLSX to parse the given Excel document, returning an array of `PerformerLinksData` containing identifying information
	// for events along with an array of the performers at the event. Does not return all the fields for the Events; this method isn't 
	// set up to be used as a general importer for Event data. 
	//
	// There's a couple of reasons ton not use this file as a source for Event data. 1) This file doesn't have the event UIDs that Sched
	// has; the UIDs make it possible to determine that an event has changed time and title but is still the same event so people following
	// it still follow it. 2) Single Source of Truth--we have hourly automatic updates set up for Sched's info, if we update events manually
	// from the spreadsheet we could end up auto-reverting on the next automatic update.
	func parsePerformerLinksExcelDoc(from fileData: Data) throws -> ([PerformerLinksData], [String]) {
		var events = [PerformerLinksData]()
		var errors = [String]()
		var foundFullScheduleSheet = false
		var sheetCount = 0
		let spreadsheet = try XLSXFile(data: fileData)
		let sharedStrings = try spreadsheet.parseSharedStrings()
		for wbk in try spreadsheet.parseWorkbooks() {
			for (name, path) in try spreadsheet.parseWorksheetPathsAndNames(workbook: wbk) {
				sheetCount += 1
				if name == "Full Schedule" {
					foundFullScheduleSheet = true
				}
	  			let worksheet = try spreadsheet.parseWorksheet(at: path)
	  			guard let row1 = worksheet.data?.rows.first(where: { $0.reference == 1 }) else {
	  				continue
	  			}
	  			let dayCol = findExcelHeaderColumn(named: "Day", in: row1, sharedStrings: sharedStrings, defaultValue: "A", errors: &errors)
	  			let startCol = findExcelHeaderColumn(named: "Start", in: row1, sharedStrings: sharedStrings, defaultValue: "B", errors: &errors)
	  			let eventNameCol = findExcelHeaderColumn(named: "EventName", in: row1, sharedStrings: sharedStrings, defaultValue: "G", errors: &errors)
	  			let featuringCol = findExcelHeaderColumn(named: "Featuring", in: row1, sharedStrings: sharedStrings, defaultValue: "J", errors: &errors)
				for row in worksheet.data?.rows ?? [] {
					if row.reference == 1 {
						continue
					}
					if let featuring = cellValue(in: row, col: featuringCol, sharedStrings: sharedStrings), 
							let day = cellValue(in: row, col: dayCol, sharedStrings: sharedStrings),
							let startTime = cellValue(in: row, col: startCol, sharedStrings: sharedStrings), 
							let eventName = cellValue(in: row, col: eventNameCol, sharedStrings: sharedStrings) {
						do {
							let eventTime = try weekdayAndTimeToDate(weekday: day, startTime: startTime)
							let performerNames = featuring.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
							events.append(PerformerLinksData(eventTime: eventTime, eventName: eventName, performerNames: performerNames))
						}
						catch {
							errors.append("In Row \(row.reference): \(error) Skipping row.")
						}
					}
				}
			}
		}
		if sheetCount > 1 { errors.insert("Document contains multiple worksheets; THO's Full Schedule doc isn't supposed to?", at: 0) }
		if !foundFullScheduleSheet { errors.insert("Didn't find sheet named 'Full Schedule'", at: 0) }
		return (events, errors)
	}
	
	// Converts a day of week and time string into a Date object for a date during the cruise week.
	// For example, "Wed", "11:00am" becomes a date of "March 5, 2025 11:00 AM EST" for the 2025 cruise year.
	// These dates match what's stored for Event times, allowing us to match on Date equality.
	func weekdayAndTimeToDate(weekday day: String, startTime: String) throws -> Date {
		guard var weekday = Calendar.current.shortWeekdaySymbols.firstIndex(of: day) else {
			throw "Couldn't convert '\(day)' into a 0-6 day of week index."
		}
		weekday += 1 // 1...7
		// The "Start" cell can have the value "All Day" instead of a time. These events transform into 7:00AM until Midnight, local time.
		var hours = 7
		var minutes = 0
		if startTime != "All Day" {
			let startTimeComponents = startTime.split(separator: ":")
			guard startTimeComponents.count == 2, let hoursInt = Int(startTimeComponents[0]), (1...12).contains(hoursInt),
					let minutesInt = Int(startTimeComponents[1].prefix(2)),
					(0...59).contains(minutesInt), startTimeComponents[1].lowercased().hasSuffix("am") ||
					startTimeComponents[1].lowercased().hasSuffix("pm") else {
				throw "Couldn't convert '\(startTime)' into ints for hours and minutes."
			}
			hours = (hoursInt % 12) + (startTimeComponents[1].lowercased().hasSuffix("pm") ? 12 : 0)
			minutes = minutesInt
		}
		// Events are stored in the db as if they were occurring in the Port timezone, because that's how Sched manages them
		// and we have to convert the the current TZ on use anyway (the Time Zone Change table could get updated if the boat changes plans).
		// So, to match dates with existing events, evaluate the day and time (e.g. "Mon", "1:00pm") in the Port TZ.
		let portCalendar = Settings.shared.getPortCalendar()
		let timeOfDayComponents = DateComponents(calendar: portCalendar, timeZone: portCalendar.timeZone, 
				hour: hours, minute: minutes, weekday: weekday)
		guard let eventTime = portCalendar.nextDate(after: Settings.shared.cruiseStartDate(), matching: timeOfDayComponents, 
				matchingPolicy: .nextTime) else {
			throw "Couldn't create Date object by offsetting CruiseStartDate by '\(day)' and '\(startTime)'."
		}
		return eventTime
	}
	
	// Returns the worksheet column most likely to contain the data field we're looking for. Examines the header row for a column with the
	// given title. Uses the default column if we can't find a match.
	func findExcelHeaderColumn(named: String, in row: Row, sharedStrings: SharedStrings, defaultValue: String, errors: inout [String]) -> ColumnReference {
		if let defaultCell = row.cells.first(where: { $0.reference.column.value == defaultValue }),
				 let str = defaultCell.stringValue(sharedStrings), str == named {
			return defaultCell.reference.column
		}
		if let foundCell = row.cells.first(where: { $0.stringValue(sharedStrings) == named }) {
			errors.append("Column header '\(named)' not found in default column '\(defaultValue)'. Found it in column '\(foundCell.reference.column.value)' instead; using that.")
			return foundCell.reference.column
		}
		errors.append("Column header '\(named)' not found. Will attempt to use default of '\(defaultValue); hoping this column contains the right data.")
		return ColumnReference(defaultValue)!
	}
	
	// Finds a cell in a row using its column reference.
	func cellValue(in row: Row, col: ColumnReference, sharedStrings: SharedStrings) -> String? {
		return row.cells.first { $0.reference.column == col }?.stringValue(sharedStrings)
	}
}
