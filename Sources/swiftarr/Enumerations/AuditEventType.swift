/// The kinds of events recorded in the `AuditLogEntry` table. The audit log covers administrative and system events that don't already have
/// a log of their own--moderator actions live in `ModeratorAction`, and Community Support reports in `CommunitySupportAction`.
///
/// Stored as a string, so adding cases doesn't require a migration. Don't rename existing cases.
enum AuditEventType: String, Codable, CaseIterable {
	/// An admin changed server settings and/or enabled or disabled features. `details` holds the changes.
	case settingsChanged
	/// The report threshold was reached and the server quarantined a piece of content on its own. There's no actor.
	case contentAutoQuarantined
	/// A user was given a role (e.g. `communitysupport`). `details["role"]` names it.
	case roleGranted
	/// A user's role was removed. `details["role"]` names it.
	case roleRevoked
	/// A user's access level was changed by promoting them to, or demoting them from, a staff level (moderator, TwitarrTeam, THO).
	/// `details["from"]` and `details["to"]` hold the old and new access levels.
	case accessLevelChanged
	/// A TwitarrTeam member cleared all the auth rate limit lockouts. `details["cleared"]` is the number cleared.
	case authRateLimitsCleared
	/// A TwitarrTeam member applied a venue list update from Sched. `details` holds the number of locations created, modified and deleted.
	case locationsSynced

	/// A human-readable name for this event, e.g. for display in a report.
	func visibleName() -> String {
		switch self {
		case .settingsChanged: return "Settings Changed"
		case .contentAutoQuarantined: return "Content Auto-Quarantined"
		case .roleGranted: return "Role Granted"
		case .roleRevoked: return "Role Revoked"
		case .accessLevelChanged: return "Access Level Changed"
		case .authRateLimitsCleared: return "Auth Rate Limits Cleared"
		case .locationsSynced: return "Locations Synced from Sched"
		}
	}
}
