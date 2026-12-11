import Fluent
import Foundation
import Vapor

/// 	 An `Event` on the official schedule, imported from sched.com's `.ics` format.
///
/// 	 - See Also: [EventData](EventData) the DTO for returning info on Events.
/// 	 - See Also: [CreateEventSchema](CreateEventSchema) the Migration for creating the Event table in the database.
/// 	 - See Also: [EventType](EventType)
final class Event: Model, Searchable, @unchecked Sendable {
	static let schema = "event"

	// MARK: Properties

	/// The event's ID.
	@ID(key: .id) var id: UUID?

	/// The event's official identifier. (sched.com "UID")
	@Field(key: "uid") var uid: String

	/// The start time of the event. (sched.com "DTSTART")
	@Field(key: "startTime") var startTime: Date

	/// The end time of the event. (sched.com "DTEND")
	@Field(key: "endTime") var endTime: Date

	/// When the event really starts: `startTime` as a display time. Derived from `startTime` and the time zone table; see
	/// `ScheduleDisplayTimes`. Compare with the real time, never with `startTime`. Nil only until it's first computed.
	@OptionalField(key: "start_display_time") var startDisplayTime: Date?

	/// When the event really ends: `endTime` as a display time. See `startDisplayTime`.
	@OptionalField(key: "end_display_time") var endDisplayTime: Date?

	/// The title of the event. (sched.com "SUMMARY")
	@Field(key: "title") var title: String

	/// A description of the event. (sched.com "DESCRIPTION")
	@Field(key: "info") var info: String

	/// The location of the event. (sched.com "LOCATION")
	@Field(key: "location") var location: String

	/// The type of event. (sched.com "CATEGORIES")
	@Field(key: "eventType") var eventType: EventType
	
	/// The age appropriateness of the event, if known.
	@OptionalField(key: "ageRating") var ageRating: AgeRating?

	/// The Shutternaut Manager can set this flag to indicate to Shutternauts that this event ought to be photographed.
	/// Shutternauts can filter for this and self-assign to cover the event.
	@Field(key: "needsPhotographer") var needsPhotographer: Bool

	/// Timestamp of the model's creation, set automatically.
	@Timestamp(key: "created_at", on: .create) var createdAt: Date?

	/// Timestamp of the model's last update, set automatically.
	@Timestamp(key: "updated_at", on: .update) var updatedAt: Date?

	/// Timestamp of the model's soft-deletion, set automatically.
	@Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

	// MARK: Relations

	/// The ID of a forum associated with the event. I believe we want the forum to be the parent of the event
	/// so the forum can keep existing even if the event is deleted.
	@OptionalParent(key: "forum_id") var forum: Forum?

	/// The users that have favorited this event.
	@Siblings(through: EventFavorite.self, from: \.$event, to: \.$user) var favorites: [User]

	/// The organizers or performers for the event
	@Siblings(through: EventPerformer.self, from: \.$event, to: \.$performer) var performers: [Performer]
	
	/// Results from feedback forms that hosts of shadow events fill out after running their event
	@Children(for: \.$event) var feedback: [EventFeedback]

	// MARK: Initialization

	// Used by Fluent
	init() {}

	/// Initializes a new Event.
	///
	/// - Parameters:
	///   - startTime: The start time of the event.
	///   - endTime: The end time of the event.
	///   - title: The title of the event.
	///   - description: A description of the event.
	///   - location: The location of the event.
	///   - eventType: The designated type of event.
	///   - uid: The event's sched.com identifier.
	init(
		startTime: Date,
		endTime: Date,
		title: String,
		description: String,
		location: String,
		eventType: EventType,
		uid: String
	) {
		self.startTime = startTime
		self.endTime = endTime
		self.title = title
		self.info = description
		self.location = location
		self.eventType = eventType
		self.uid = uid
		self.needsPhotographer = false
		self.$forum.id = nil
		self.$forum.value = nil
	}
}

// events can be filtered by creator
extension Event: ContentFilterable {

	func contentTextStrings() -> [String] {
		return [self.title, self.info, self.location]
	}
}

/// Migration to create the Event table
struct CreateEventSchema: AsyncMigration {
	func prepare(on database: Database) async throws {
		try await database.schema("event")
			.id()
			.field("uid", .string, .required)
			.unique(on: "uid")
			.field("startTime", .datetime, .required)
			.field("endTime", .datetime, .required)
			.field("title", .string, .required)
			.field("info", .string, .required)
			.field("location", .string, .required)
			.field("eventType", .string, .required)
			.field("created_at", .datetime)
			.field("updated_at", .datetime)
			.field("deleted_at", .datetime)
			.field("forum_id", .uuid, .references("forum", "id", onDelete: .setNull))
			.create()
	}

	func revert(on database: Database) async throws {
		try await database.schema("event").delete()
	}
}

/// Migration to add the 'needsPhotographer' bool to Event records.
struct UpdateEventSchema_NeedsPhotographer: AsyncMigration {
	func prepare(on database: Database) async throws {
		try await database.schema("event")
			.field("needsPhotographer", .bool, .required, .sql(.default(false)))
			.update()
	}

	func revert(on database: Database) async throws {
		try await database.schema("event").deleteField("needsPhotographer").update()
	}
}

/// Migration to add the optional 'ageRating' to Event records.
struct UpdateEventSchema_AgeRating: AsyncMigration {
	func prepare(on database: Database) async throws {
		try await database.schema("event")
			.field("ageRating", .string)
			.update()
	}

	func revert(on database: Database) async throws {
		try await database.schema("event").deleteField("ageRating").update()
	}
}
