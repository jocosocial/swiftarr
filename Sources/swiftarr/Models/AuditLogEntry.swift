import Fluent
import FluentSQL
import Foundation
import Vapor

/// One entry in the server's audit log: an administrative or system event that doesn't already have a log of its own, such as a settings change, an
/// auto-quarantine, or a role grant. The log is append-only--there are no update or delete routes.
///
/// `actor` is nil for events the server initiates itself (auto-quarantine). Both user relations are set to null if the user is deleted, so deleting an
/// account never removes the history.
///
/// - See Also: `AuditEventType` for the events recorded. `ModeratorAction` and `CommunitySupportAction` are separate, domain-specific logs.
final class AuditLogEntry: Model, @unchecked Sendable {
	static let schema = "audit_log"

	// MARK: Properties

	@ID(key: .id) var id: UUID?

	/// What happened. Stored as a string.
	@Field(key: "event_type") var eventType: AuditEventType

	/// What it happened to, as a short string, e.g. `"settings"`, `"twarrt:1234"`, `"role:communitysupport"`.
	@Field(key: "subject") var subject: String

	/// Event-specific details. Keys and values are plain strings so the shape can change without a migration.
	@Field(key: "details") var details: [String: String]

	@Timestamp(key: "created_at", on: .create) var createdAt: Date?

	// MARK: Relations

	/// The user who did it. Nil for system events.
	@OptionalParent(key: "actor") var actor: User?

	/// The user the event was done to or about, if any (the author of auto-quarantined content, the user receiving a role).
	@OptionalParent(key: "target_user") var targetUser: User?

	// MARK: Initialization

	// Used by Fluent
	init() {}

	init(
		_ type: AuditEventType,
		subject: String,
		actor: UUID? = nil,
		target: UUID? = nil,
		details: [String: String] = [:]
	) {
		self.eventType = type
		self.subject = subject
		self.$actor.id = actor
		self.$targetUser.id = target
		self.details = details
	}

	/// Records an audit event. Pass the transaction's `Database` when the event belongs with other writes, so they commit or fail together.
	static func record(
		_ type: AuditEventType,
		subject: String,
		actor: UUID? = nil,
		target: UUID? = nil,
		details: [String: String] = [:],
		on db: Database
	) async throws {
		try await AuditLogEntry(type, subject: subject, actor: actor, target: target, details: details).save(on: db)
	}
}

struct CreateAuditLogSchema: AsyncMigration {
	func prepare(on database: Database) async throws {
		try await database.schema("audit_log")
			.id()
			.field("event_type", .string, .required)
			.field("subject", .string, .required)
			.field("details", .json, .required)
			.field("created_at", .datetime)
			.field("actor", .uuid, .references("user", "id", onDelete: .setNull))
			.field("target_user", .uuid, .references("user", "id", onDelete: .setNull))
			.create()
		// Reports and the log endpoint filter on time windows.
		if let sql = database as? SQLDatabase {
			try await sql.raw("CREATE INDEX \"idx_audit_log_created_at\" ON \"audit_log\" (\"created_at\")").run()
		}
	}

	func revert(on database: Database) async throws {
		try await database.schema("audit_log").delete()
	}
}
