import Fluent
import FluentSQL

/// Adds the stored display times that schedule queries compare with the real time, and the LFG second-pass flag. The display
/// times start out null; `ScheduleDisplayTimes.refresh` fills them at startup.
struct AddScheduleDisplayTimes: AsyncMigration {
	func prepare(on database: Database) async throws {
		try await database.schema(Event.schema)
			.field("start_display_time", .datetime)
			.field("end_display_time", .datetime)
			.update()
		try await database.schema(FriendlyFez.schema)
			.field("start_second_pass", .bool, .required, .sql(.default(SQLRaw("false"))))
			.field("start_display_time", .datetime)
			.field("end_display_time", .datetime)
			.update()
	}

	func revert(on database: Database) async throws {
		try await database.schema(Event.schema)
			.deleteField("start_display_time")
			.deleteField("end_display_time")
			.update()
		try await database.schema(FriendlyFez.schema)
			.deleteField("start_second_pass")
			.deleteField("start_display_time")
			.deleteField("end_display_time")
			.update()
	}
}
