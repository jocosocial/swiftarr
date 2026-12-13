import Fluent
import Vapor

/// A `Migration` that seeds the `location` table from `seeds/venues.json`, a dump of Sched's `GET /api/venue/list?format=json`:
/// an array of objects with `id`, `name` and `address`. To refresh the dump, replace the file with a new response. A running
/// server picks up venue changes through the admin Locations page instead.
///
/// A missing or malformed seed file fails the migration.
struct ImportLocations: AsyncMigration {
	static let seedFileName = "venues.json"

	static func loadSeedVenues(from seedsDirectory: URL) throws -> [SchedVenue] {
		let path = seedsDirectory.appendingPathComponent(seedFileName)
		guard let data = FileManager.default.contents(atPath: path.path) else {
			throw Abort(.internalServerError, reason: "Could not read locations seed file \(path.path).")
		}
		do {
			return try JSONDecoder().decode([SchedVenue].self, from: data)
		}
		catch {
			throw Abort(.internalServerError, reason: "Could not parse locations seed file \(seedFileName): \(error)")
		}
	}

	func prepare(on database: Database) async throws {
		for venue in try Self.loadSeedVenues(from: Settings.shared.seedsDirectoryPath) {
			try await Location(schedID: venue.id, name: venue.name, address: venue.address).save(on: database)
		}
	}

	func revert(on database: Database) async throws {
		try await Location.query(on: database).filter(\.$schedID != nil).delete()
	}
}
