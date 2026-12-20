import Fluent
import Vapor

/// The collection of `/api/v3/locations` and `/api/v3/admin/locations` route endpoints and handler functions.
///
/// Locations are the venues events and LFGs happen at. Clients fetch and cache the public list to suggest locations; the
/// admin routes let TwitarrTeam and above add custom locations, hide locations, and sync the list with Sched.
struct LocationController: APIRouteCollection {

	/// Required. Registers routes to the incoming router.
	func registerRoutes(_ app: Application) throws {
		// Open to everyone, logged in or not. Not tied to a feature flag since the schedule, LFG, private events,
		// and Quartermaster all use it.
		let locationRoutes = app.grouped("api", "v3", "locations").addFlexAuth()
		locationRoutes.get(use: locationListHandler).setUsedForPreregistration()

		// TwitarrTeam and above. Admin passes since it outranks TwitarrTeam.
		let ttAuthGroup = app.grouped("api", "v3", "admin", "locations").tokenRoutes(minAccess: .twitarrteam)
		ttAuthGroup.get(use: adminLocationListHandler)
		ttAuthGroup.post("create", use: locationCreateHandler)
		ttAuthGroup.post(locationIDParam, "update", use: locationUpdateHandler)
		ttAuthGroup.post(locationIDParam, "delete", use: locationDeleteHandler)
		ttAuthGroup.delete(locationIDParam, use: locationDeleteHandler)
		ttAuthGroup.post("upload", use: schedUploadHandler)
		ttAuthGroup.post("fetch", use: schedFetchHandler)
		ttAuthGroup.get("verify", use: schedVerifyHandler)
		ttAuthGroup.post("apply", use: schedApplyHandler)
	}

	// MARK: - Public

	/// Orders locations by address, comparing embedded numbers numerically ("Deck 2" before "Deck 10"), then by name.
	private func sortedLocations(_ locations: [Location]) -> [Location] {
		return locations.sorted {
			let addressOrder = $0.address.compare($1.address, options: [.numeric, .caseInsensitive])
			if addressOrder != .orderedSame {
				return addressOrder == .orderedAscending
			}
			return $0.name.compare($1.name, options: [.numeric, .caseInsensitive]) == .orderedAscending
		}
	}

	/// `GET /api/v3/locations`
	///
	/// Returns the visible locations, sorted by address (so "Deck 2" comes before "Deck 10") and then by name. Use `displayName` as the suggested value for an LFG or event
	/// location field, and as the `location` filter of `GET /api/v3/events` to get the events at one place.
	///
	/// - Returns: `[LocationData]`
	func locationListHandler(_ req: Request) async throws -> [LocationData] {
		let locations = try await Location.query(on: req.db).filter(\.$isHidden == false).all()
		return try sortedLocations(locations).map { try LocationData($0) }
	}

	// MARK: - TwitarrTeam

	/// `GET /api/v3/admin/locations`
	///
	/// Returns every location, including hidden ones. TwitarrTeam and above.
	///
	/// - Returns: `[LocationData]`
	func adminLocationListHandler(_ req: Request) async throws -> [LocationData] {
		let locations = try await Location.query(on: req.db).all()
		return try sortedLocations(locations).map { try LocationData($0) }
	}

	/// `POST /api/v3/admin/locations/create`
	///
	/// Adds a custom location. TwitarrTeam and above.
	///
	/// - Parameter requestBody: `LocationUploadData`
	/// - Throws: 409 if another location already has the same name and address, ignoring case.
	/// - Returns: `HTTP 201 Created` with the new `LocationData`.
	func locationCreateHandler(_ req: Request) async throws -> Response {
		let data = try ValidatingJSONDecoder().decode(LocationUploadData.self, fromBodyOf: req)
		let name = data.name.trimmingCharacters(in: .whitespaces)
		let address = data.address.trimmingCharacters(in: .whitespaces)
		try await requireUnusedDisplayName(name: name, address: address, excluding: nil, on: req.db)
		let location = Location(name: name, address: address, isHidden: data.isHidden)
		try await location.save(on: req.db)
		let response = Response(status: .created)
		try response.content.encode(try LocationData(location), as: .json)
		return response
	}

	/// `POST /api/v3/admin/locations/:location_id/update`
	///
	/// Edits a location. The name and address of a location that came from Sched can't be changed, since the next Sched
	/// update would put them back; only `isHidden` can. TwitarrTeam and above.
	///
	/// - Parameter requestBody: `LocationUploadData`
	/// - Throws: 400 if the name or address of a Sched location differs from its current value. 409 if the new name and
	///   address match another location, ignoring case.
	/// - Returns: `HTTP 201 Created` with the updated `LocationData`.
	func locationUpdateHandler(_ req: Request) async throws -> Response {
		let data = try ValidatingJSONDecoder().decode(LocationUploadData.self, fromBodyOf: req)
		let location = try await Location.findFromParameter(locationIDParam, on: req)
		let name = data.name.trimmingCharacters(in: .whitespaces)
		let address = data.address.trimmingCharacters(in: .whitespaces)
		if location.schedID != nil {
			guard name == location.name, address == location.address else {
				throw Abort(.badRequest, reason: "The name and address of a Sched location can't be changed. You can hide it instead.")
			}
		}
		else if name != location.name || address != location.address {
			try await requireUnusedDisplayName(name: name, address: address, excluding: location.id, on: req.db)
			location.name = name
			location.address = address
		}
		location.isHidden = data.isHidden
		try await location.save(on: req.db)
		let response = Response(status: .created)
		try response.content.encode(try LocationData(location), as: .json)
		return response
	}

	/// `POST /api/v3/admin/locations/:location_id/delete`
	/// `DELETE /api/v3/admin/locations/:location_id`
	///
	/// Deletes a location. TwitarrTeam and above.
	///
	/// A deleted Sched location comes back as a new location the next time the venue list is loaded from Sched, unless
	/// that update skips new locations. Hide a location to keep it out of the suggestions for good.
	///
	/// - Returns: `HTTP 204 No Content`
	func locationDeleteHandler(_ req: Request) async throws -> HTTPStatus {
		let location = try await Location.findFromParameter(locationIDParam, on: req)
		try await location.delete(on: req.db)
		return .noContent
	}

	/// `POST /api/v3/admin/locations/upload`
	///
	/// Receives the raw JSON response from sched.com's `GET /api/venue/list?format=json` endpoint and stages it, replacing any
	/// venue list staged before. For servers that can't reach sched.com themselves. `verify` and `apply` use the
	/// staged list until an apply consumes it. TwitarrTeam and above.
	///
	/// - Parameter requestBody: JSON array of Sched venues.
	/// - Throws: 400 if the body isn't valid Sched venue data, or lists no venues.
	/// - Returns: `HTTP 200 OK`
	func schedUploadHandler(_ req: Request) async throws -> HTTPStatus {
		guard let body = req.body.data else {
			throw Abort(.badRequest, reason: "No venue data in request.")
		}
		try await stageVenues(try SchedVenue.decodeVenues(from: body), on: req)
		return .ok
	}

	/// `POST /api/v3/admin/locations/fetch`
	///
	/// Gets the venue list from the sched.com API and stages it, as if it had been uploaded with
	/// `POST /api/v3/admin/locations/upload`. Requires the server to have a Sched API key and access to sched.com.
	/// TwitarrTeam and above.
	///
	/// - Throws: 400 if the server has no Sched API key; 400 or 5xx error if the Sched API couldn't be reached or returned bad data.
	/// - Returns: `HTTP 200 OK`
	func schedFetchHandler(_ req: Request) async throws -> HTTPStatus {
		try await stageVenues(try await fetchSchedVenues(req), on: req)
		return .ok
	}

	/// `GET /api/v3/admin/locations/verify`
	///
	/// Returns what applying Sched's venue list would create, modify and delete. Nothing is changed. Uses the venue list staged by
	/// `upload` or `fetch` if there is one; otherwise fetches it from Sched, which requires the server to have a Sched
	/// API key and access to sched.com. TwitarrTeam and above.
	///
	/// - Throws: 400 if there is no staged list and the server has no Sched API key; 400 or 5xx error if the Sched API couldn't be reached or returned bad data.
	/// - Returns: `LocationUpdateDifferenceData`
	func schedVerifyHandler(_ req: Request) async throws -> LocationUpdateDifferenceData {
		return try await fetchSync(req).differenceData()
	}

	/// `POST /api/v3/admin/locations/apply`
	///
	/// Applies Sched's venue list, using the staged list if there is one (which it then discards) and fetching it from Sched
	/// otherwise. Custom locations and the hidden state of every location are kept.
	/// Without a staged list, requires the server to have a Sched API key. TwitarrTeam and above.
	///
	/// - Throws: 400 if there is no staged list and the server has no Sched API key.
	/// - Parameter skipNew: Query parameter, `true` to not create locations. Defaults to false.
	/// - Parameter skipDiff: Query parameter, `true` to not modify existing locations. Defaults to false.
	/// - Parameter skipDelete: Query parameter, `true` to not delete locations. Defaults to false.
	/// - Returns: `HTTP 200 OK` if the changes were applied.
	func schedApplyHandler(_ req: Request) async throws -> HTTPStatus {
		let user = try req.auth.require(UserCacheData.self)
		let options = try req.decodeQuery(LocationSchedApplyQuery.self)
		let sync = try await fetchSync(req)
		try await sync.apply(skipNew: options.skipNew ?? false, skipDiff: options.skipDiff ?? false,
				skipDelete: options.skipDelete ?? false, on: req.db)
		try? FileManager.default.removeItem(at: stagedVenuesPath())
		try await AuditLogEntry.record(.locationsSynced, subject: "locations", actor: user.userID,
				details: ["created": String(options.skipNew == true ? 0 : sync.created.count),
						"modified": String(options.skipDiff == true ? 0 : sync.modified.count),
						"deleted": String(options.skipDelete == true ? 0 : sync.deleted.count)], on: req.db)
		return .ok
	}

	/// Throws 409 if another location already has this name and address, ignoring case. The table is small, so this compares
	/// in Swift rather than with a database constraint, which would also make a Sched update fail whenever it collided
	/// with a custom location.
	private func requireUnusedDisplayName(name: String, address: String, excluding id: UUID?, on db: Database) async throws {
		let wanted = Location.displayName(name: name, address: address).lowercased()
		let existing = try await Location.query(on: db).all()
		if existing.contains(where: { $0.id != id && $0.displayName.lowercased() == wanted }) {
			throw Abort(.conflict, reason: "A location named \"\(Location.displayName(name: name, address: address))\" already exists.")
		}
	}

	/// Compares the staged venue list to the database, or Sched's list if nothing is staged.
	private func fetchSync(_ req: Request) async throws -> LocationSchedSync {
		var venues = try await readStagedVenues(on: req)
		if venues == nil {
			venues = try await fetchSchedVenues(req)
		}
		return try await LocationSchedSync.compute(venues: venues ?? [], on: req.db)
	}

	/// Gets Sched's venues. Fails if the server has no Sched API key. An empty venue list is treated as a Sched error, since
	/// applying it would delete every Sched location.
	private func fetchSchedVenues(_ req: Request) async throws -> [SchedVenue] {
		guard !Settings.shared.schedApiKey.isEmpty else {
			throw Abort(.badRequest, reason: "The Sched API isn't available: this server has no Sched API key.")
		}
		let venues = try await SchedClient(client: req.client).exportVenues()
		guard !venues.isEmpty else {
			throw Abort(.badGateway, reason: "Sched returned no venues.")
		}
		return venues
	}

	private func stagedVenuesPath() -> URL {
		return Settings.shared.adminDirectoryPath.appendingPathComponent("uploadvenues.json")
	}

	/// Saves the venue list to disk for verify and apply, replacing any previous one. An empty list is rejected, since applying it
	/// would delete every Sched location.
	private func stageVenues(_ venues: [SchedVenue], on req: Request) async throws {
		guard !venues.isEmpty else {
			throw Abort(.badRequest, reason: "The Sched venue data didn't contain any venues.")
		}
		let path = stagedVenuesPath()
		try? FileManager.default.removeItem(at: path)
		try await req.fileio.writeFile(ByteBuffer(data: try JSONEncoder().encode(venues)), at: path.path)
	}

	/// The staged venue list, or nil if nothing is staged.
	private func readStagedVenues(on req: Request) async throws -> [SchedVenue]? {
		let path = stagedVenuesPath()
		guard FileManager.default.fileExists(atPath: path.path) else {
			return nil
		}
		let buffer = try await req.fileio.collectFile(at: path.path)
		return try JSONDecoder().decode([SchedVenue].self, from: Data(buffer.readableBytesView))
	}
}
