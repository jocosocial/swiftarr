import Fluent
import Foundation
import Vapor

/// 	A FriendlyFez (Fez for short) is a multi person chat facilty.
///
/// 	Broadly speaking, Fezzes may be open or closed, chosen at creation time.
/// 	- Open fezzes generally have a publicly stated purpose, and may be for an event at a specific time and place. Open fezzes allow users to join and leave
/// 	the fez at any time. Open fezzes may have posts with images, and can get moderated by mods. There is a search API for finding and joining public fezzes.
/// 	- Closed fezzes have a membership set at creation time (by the fez creator), and cannot have images in posts. Closed fezzes are very similar to V2's Seamail facility.
///
/// 	Considered but not yet built are semi-open fezzes:
///
/// 	- A semi-open fez would allow users to join after creation, but either the creator would have to invite new members or perhaps users could join via an invite link.
/// 	Semi-open fezzes would not be searchable, would not be moderated, could not have images. Importantly, semi-open fezzes would indicate their semi-open state
/// 	to their members, so that current members would know the membership list could change. New members to a semi-open fez would be able to read all past messages.
///
/// 	- See Also: [FezData](FezData) the DTO for returning basic data on Fezzes.
/// 	- See Also: [FezContentData](FezContentData) the DTO for creating or editing Fezzes.
/// 	- See Also: [CreateFriendlyFezSchema](CreateFriendlyFezSchema) the Migration for creating the Fez table in the database.
final class FriendlyFez: Model, Searchable, @unchecked Sendable {
	static let schema = "friendlyfez"

	// MARK: Properties
	/// Unique ID for this Fez.
	@ID(key: .id) var id: UUID?

	/// The type of fez; what its purpose is..
	@Field(key: "fezType") var fezType: FezType

	/// Who besides the fez's members can view (and, for `.privateEvent`, join) the fez.
	@Field(key: "visibility") var visibility: FezVisibility

	/// The title of the fez.
	@Field(key: "title") var title: String

	/// A longer description of what the fez is about? Seems like this info could just go in the first post.
	@Field(key: "info") var info: String

	/// Where the fez is happening.
	@OptionalField(key: "location") var location: String?

	/// Moderators can set several statuses on fezPosts that modify editability and visibility.
	@Enum(key: "mod_status") var moderationStatus: ContentModerationStatus

	/// Start time for the fez, in port time (see `TimeZoneChangeSet`). Only meaningful for public fezzes that are organizing an activity.
	@OptionalField(key: "start_time") var startTime: Date?

	/// TRUE if `startTime` is in an hour the ship's clocks repeat, and means the second time through it, after the clocks go back.
	/// FALSE everywhere else.
	@Field(key: "start_second_pass") var startSecondPass: Bool

	/// End time for the fez, in port time. `endTime - startTime` is the length the fez lasts, even if the clocks change during it.
	@OptionalField(key: "end_time") var endTime: Date?

	/// When the fez really starts: `startTime` as a display time, on the pass `startSecondPass` says. Derived from the stored times and
	/// the time zone table; see `ScheduleDisplayTimes`. Compare with the real time, never with `startTime`. Nil without a `startTime`.
	@OptionalField(key: "start_display_time") var startDisplayTime: Date?

	/// When the fez really ends: `startDisplayTime` plus the fez's length. See `startDisplayTime`.
	@OptionalField(key: "end_display_time") var endDisplayTime: Date?

	/// A minimum headcount needed for the fez to happen. Clients may want to highlight fezzes that are below min capacity in order to
	/// encourage users to join.
	@Field(key: "min_capacity") var minCapacity: Int

	/// The max numbert of participants. The first `max_capacity` members of `participantArray`are the current participants; the rest
	/// of the array is the waitlist.
	@Field(key: "max_capacity") var maxCapacity: Int

	/// The number of posts in the fez. Should be equal to fezPosts.count. Value is cached here for quick access. When returning this value to a user,
	/// we subtrract the `hiddenCount` from the user's `FezParticipant` structure. Thus, different users could see differnt counts for the same fez.
	@Field(key: "post_count") var postCount: Int

	// TRUE if the fez has been cancelled. Currently only the owner may cancel a fez. We may implement
	// code to auto-cancel fezzes that don't meet min-capacity a few minutes before start time. Cancelled
	// fezzes should probably only be shown to participants, and be left out of searches.
	@Field(key: "cancelled") var cancelled: Bool

	/// An ordered list of participants in the fez. Newly joined members are appended to the array, meaning this array stays sorted by join time. List includes the creator.
	@Field(key: "participant_array") var participantArray: [UUID]

	// MARK: Relationships
	/// The creator of the fez.
	@Parent(key: "owner") var owner: User
	static let creatorKeyPath: CreatorKeyPath = \.$owner

	/// Client-supplied key that lets a retried create request return the original fez instead of making a duplicate.
	@OptionalField(key: "idempotency_key") var idempotencyKey: UUID?
	static let idempotencyKeyKeyPath: IdempotencyKeyKeyPath = \.$idempotencyKey

	/// The participants in the fez. The pivot `FezParticipant` also maintains the read count for each participant.
	@Siblings(through: FezParticipant.self, from: \.$fez, to: \.$user) var participants: [User]

	/// The posts participants have made in the fez.
	@Children(for: \.$fez) var fezPosts: [FezPost]

	/// The child `FriendlyFezEdit` accountability records of the fez.
	@Children(for: \.$fez) var edits: [FriendlyFezEdit]

	// MARK: Record-keeping
	/// Timestamp of the model's creation, set automatically.
	@Timestamp(key: "created_at", on: .create) var createdAt: Date?

	/// Timestamp of the model's last update, set automatically.
	@Timestamp(key: "updated_at", on: .update) var updatedAt: Date?

	/// Timestamp of the model's soft-deletion, set automatically.
	@Timestamp(key: "deleted_at", on: .delete) var deletedAt: Date?

	// MARK: Initialization
	// Used by Fluent
	init() {}

	/// Initializes a new FriendlyFez.
	///
	/// - Parameters:
	///   - owner: The ID of the owning entity.
	///   - fezType: The type of fez being created.
	///   - title: The title of the Fez.
	///   - location: Where the Fez is being held.
	///   - startTime: When participants should arrive, in port time (see `TimeZoneChangeSet`).
	///   - endTime: Estimated time the fez will complete, in port time.
	///   - minCapacity: How many people are needed make a quorum.
	///   - maxCapactiy: The max # of people who can attend. Users who join past this number are waitlisted.
	init(
		owner: UUID,
		fezType: FezType,
		visibility: FezVisibility? = nil,
		title: String = "",
		info: String = "",
		location: String?,
		startTime: Date?,
		endTime: Date?,
		minCapacity: Int = 0,
		maxCapacity: Int = 0,
		idempotencyKey: UUID? = nil
	) {
		self.idempotencyKey = idempotencyKey
		self.$owner.id = owner
		self.fezType = fezType
		self.visibility = visibility ?? FezVisibility.defaultVisibility(for: fezType)
		self.title = title
		self.info = info
		self.location = location
		self.moderationStatus = .normal
		self.startTime = startTime
		self.startSecondPass = false
		self.endTime = endTime
		self.minCapacity = minCapacity
		self.maxCapacity = maxCapacity
		self.postCount = 0
		self.cancelled = false
	}

	/// Initializes a closed FriendlyFez, also known as a Chat session.
	init(owner: UUID) {
		self.$owner.id = owner
		self.fezType = .closed
		self.visibility = .private
		self.title = ""
		self.info = ""
		self.location = nil
		self.moderationStatus = .normal
		self.startSecondPass = false
		self.minCapacity = 0
		self.maxCapacity = 0
		self.postCount = 0
		self.cancelled = false
	}
}

extension FriendlyFez: Debouncable {
	func hasSamePostContent(as other: FriendlyFez) -> Bool {
		return other.fezType == self.fezType && other.title == self.title && other.info == self.info
	}
}

// Fezzes can be reported
extension FriendlyFez: Reportable {
	/// The report type for `FriendlyFez` reports. Private Events get their own report type; everything else
	/// reportable at the container level is an LFG (Seamails and Personal Events are blocked from container-level
	/// reports entirely--see `FezController.reportFezHandler`).
	var reportType: ReportType { fezType == .privateEvent ? .privateEvent : .fez }
	/// Standardizes how to get the author ID of a Reportable object.
	var authorUUID: UUID { $owner.id }

	/// No auto quarantine for fezzes.
	var autoQuarantineThreshold: Int { Int.max }
}

struct CreateFriendlyFezSchema: AsyncMigration {
	func prepare(on database: Database) async throws {
		let modStatusEnum = try await database.enum("moderation_status").read()
		try await database.schema("friendlyfez")
			.id()
			.field("fezType", .string, .required)
			.field("title", .string, .required)
			.field("info", .string, .required)
			.field("location", .string)
			.field("mod_status", modStatusEnum, .required)
			.field("start_time", .datetime)
			.field("end_time", .datetime)
			.field("min_capacity", .int, .required)
			.field("max_capacity", .int, .required)
			.field("post_count", .int, .required)
			.field("cancelled", .bool, .required)
			.field("participant_array", .array(of: .uuid), .required)
			.field("owner", .uuid, .required, .references("user", "id", onDelete: .cascade))
			.field("created_at", .datetime)
			.field("updated_at", .datetime)
			.field("deleted_at", .datetime)
			.create()
	}

	func revert(on database: Database) async throws {
		try await database.schema("friendlyfez").delete()
	}
}

struct AddVisibilityFieldToFriendlyFezSchema: AsyncMigration {
	func prepare(on database: Database) async throws {
		try await database.schema("friendlyfez")
			.field("visibility", .string, .required, .sql(.default("private")))
			.update()
		// Backfill: existing LFGs become .public (their correct default); everything else
		// (seamail, personalEvent, privateEvent) is already correctly defaulted to .private.
		// This is a column-limited update rather than loading models: loading would select every column on the current model,
		// including ones that later migrations add, which don't exist yet when this runs on a fresh database.
		try await FriendlyFez.query(on: database)
			.filter(\.$fezType ~~ FezType.lfgTypes)
			.set(\.$visibility, to: .public)
			.update()
	}

	func revert(on database: Database) async throws {
		try await database.schema("friendlyfez").deleteField("visibility").update()
	}
}
