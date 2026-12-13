import Fluent
import Vapor

/// Computes the differences between the `Location` table and Sched's venue list, and applies them.
///
/// Locations are matched to Sched venues by `schedID`. Custom locations (no `schedID`) are never modified or deleted,
/// and a location's hidden flag is never changed by a sync.
struct LocationSchedSync {
	/// Sched venues that have no `Location`.
	var created: [SchedVenue] = []
	/// Existing `Location`s whose name or address differ from Sched, paired with Sched's values.
	var modified: [(location: Location, proposed: SchedVenue)] = []
	/// Sched-sourced `Location`s that Sched no longer lists.
	var deleted: [Location] = []

	static func compute(venues: [SchedVenue], on db: Database) async throws -> LocationSchedSync {
		var schedVenues = [String: SchedVenue]()
		for venue in venues {
			schedVenues[venue.id] = venue
		}
		var result = LocationSchedSync()
		var existingIDs = Set<String>()
		let existing = try await Location.query(on: db).filter(\.$schedID != nil).sort(\.$name, .ascending).all()
		for location in existing {
			guard let schedID = location.schedID else {
				continue
			}
			existingIDs.insert(schedID)
			if let venue = schedVenues[schedID] {
				if venue.name != location.name || venue.address != location.address {
					result.modified.append((location: location, proposed: venue))
				}
			}
			else {
				result.deleted.append(location)
			}
		}
		// Preserve Sched's ordering for new venues; first occurrence wins if Sched repeats an ID.
		var seen = Set<String>()
		result.created = venues.filter { !existingIDs.contains($0.id) && seen.insert($0.id).inserted }
		return result
	}

	func differenceData() throws -> LocationUpdateDifferenceData {
		return LocationUpdateDifferenceData(
			createdLocations: created.map { .init(schedID: $0.id, name: $0.name, address: $0.address) },
			modifiedLocations: try modified.map {
				LocationModifiedData(existing: try LocationData($0.location),
						proposed: .init(schedID: $0.proposed.id, name: $0.proposed.name, address: $0.proposed.address))
			},
			deletedLocations: try deleted.map { try LocationData($0) }
		)
	}

	func apply(skipNew: Bool, skipDiff: Bool, skipDelete: Bool, on db: Database) async throws {
		try await db.transaction { transaction in
			if !skipDelete {
				for location in deleted {
					try await location.delete(on: transaction)
				}
			}
			if !skipDiff {
				for (location, proposed) in modified {
					location.name = proposed.name
					location.address = proposed.address
					try await location.save(on: transaction)
				}
			}
			if !skipNew {
				for venue in created {
					try await Location(schedID: venue.id, name: venue.name, address: venue.address).save(on: transaction)
				}
			}
		}
	}
}
