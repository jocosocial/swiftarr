import Fluent
import Vapor

/// A place on the ship (or ashore) that events and LFGs can happen at. Used to suggest locations in forms and to filter the schedule.
///
/// Most locations are Sched venues, matched to Sched by `schedID`. TwitarrTeam can also add custom locations (no `schedID`)
/// and hide any location from the public list. `Event.location` and `FriendlyFez.location` remain freeform strings; this table
/// only drives suggestions and filtering.
///
/// - See Also: [LocationData](LocationData) the DTO for returning info on Locations.
/// - See Also: [CreateLocationSchema](CreateLocationSchema) the Migration for creating the Location table in the database.
final class Location: Model, @unchecked Sendable {
	static let schema = "location"

	// MARK: Properties

	/// The location's ID.
	@ID(key: .id) var id: UUID?

	/// The Sched venue ID. Nil for locations added by TwitarrTeam.
	@OptionalField(key: "sched_id") var schedID: String?

	/// Display name of the location, e.g. "Explorer's Lounge".
	@Field(key: "name") var name: String

	/// Where the location is, e.g. "Deck 2, Aft". Empty if there's nothing useful to say, such as for ports.
	@Field(key: "address") var address: String

	/// Hidden locations aren't returned by the public list.
	@Field(key: "hidden") var isHidden: Bool

	@Timestamp(key: "created_at", on: .create) var createdAt: Date?
	@Timestamp(key: "updated_at", on: .update) var updatedAt: Date?

	// MARK: Initialization

	// Used by Fluent
	init() {}

	init(schedID: String? = nil, name: String, address: String, isHidden: Bool = false) {
		self.schedID = schedID
		self.name = name
		self.address = address
		self.isHidden = isHidden
	}

	/// The name and address in the form Sched puts in an event's location: "Name, Address", or just "Name" if there's no address.
	var displayName: String {
		return Location.displayName(name: name, address: address)
	}

	static func displayName(name: String, address: String) -> String {
		return address.isEmpty ? name : "\(name), \(address)"
	}
}

struct CreateLocationSchema: AsyncMigration {
	func prepare(on database: Database) async throws {
		try await database.schema("location")
			.id()
			.field("sched_id", .string)
			.field("name", .string, .required)
			.field("address", .string, .required)
			.field("hidden", .bool, .required)
			.field("created_at", .datetime)
			.field("updated_at", .datetime)
			.unique(on: "sched_id")
			.create()
	}

	func revert(on database: Database) async throws {
		try await database.schema("location").delete()
	}
}
