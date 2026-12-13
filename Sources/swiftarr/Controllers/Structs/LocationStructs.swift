import Vapor

/// A place events and LFGs happen at. Clients use these to suggest locations when creating an LFG and to filter the schedule.
/// `Event.location` and LFG `location` are freeform strings; use `displayName` as the suggested value so it matches what Sched
/// puts in an event's location.
///
/// Returned by: `GET /api/v3/locations`, `GET /api/v3/admin/locations`
public struct LocationData: Content, Sendable {
	var locationID: UUID
	/// The Sched venue ID. Nil for locations added by TwitarrTeam.
	var schedID: String?
	var name: String
	/// Where the location is, e.g. "Deck 2, Aft". May be empty.
	var address: String
	/// "Name, Address", or just the name if there's no address.
	var displayName: String
	/// Hidden locations are only returned to TwitarrTeam and above.
	var isHidden: Bool
}

extension LocationData {
	init(_ location: Location) throws {
		locationID = try location.requireID()
		schedID = location.schedID
		name = location.name
		address = location.address
		displayName = location.displayName
		isHidden = location.isHidden
	}
}

/// For TwitarrTeam to create or edit locations. Locations that came from Sched can only have `isHidden` changed.
///
/// Required by: `POST /api/v3/admin/locations/create`, `POST /api/v3/admin/locations/:location_id/update`
public struct LocationUploadData: Content, Sendable {
	var name: String
	var address: String
	var isHidden: Bool
}

extension LocationUploadData: RCFValidatable {
	func runValidations(using decoder: ValidatingDecoder) throws {
		let tester = try decoder.validator(keyedBy: CodingKeys.self)
		tester.validate(!name.trimmingCharacters(in: .whitespaces).isEmpty, forKey: .name, or: "Name cannot be empty")
	}
}

/// A location whose name or address would change when loaded from Sched.
public struct LocationModifiedData: Content, Sendable {
	/// The location as it currently exists in the database.
	var existing: LocationData
	/// The name and address that would be applied from Sched. `isHidden` is kept.
	var proposed: LocationSchedProposedData
}

/// A location as Sched describes it. Not yet stored in the database.
public struct LocationSchedProposedData: Content, Sendable {
	var schedID: String
	var name: String
	var address: String
}

/// Shows the differences between the `Location`s in the database and Sched's venue list.
///
/// Returned by: `GET /api/v3/admin/locations/sched/verify`
public struct LocationUpdateDifferenceData: Content, Sendable {
	/// Sched venues with no matching `Location`.
	var createdLocations: [LocationSchedProposedData] = []
	/// Locations whose name or address differ from Sched.
	var modifiedLocations: [LocationModifiedData] = []
	/// Sched-sourced `Location`s that Sched no longer lists. Custom locations are never listed here.
	var deletedLocations: [LocationData] = []
}
