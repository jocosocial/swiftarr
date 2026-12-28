import Fluent
import Vapor

/// structs in this file should only be used by Admin APIs, that is: API calls that require administrator access.

/// For admins to create and edit Annoucements.
public struct AnnouncementCreateData: Content, Authorable {
	/// The text of the announcement
	var text: String
	/// How long to display the announcement to users. User-level API route methods will only return this Announcement until this time. Either the real
	/// instant the announcement expires, as returned in `AnnouncementData.displayUntil`, or an ISO 8601 local date-time with no offset
	/// (`2027-02-24T17:00`), meaning ship wall clock time on that day.
	@ShipTime var displayUntil: Date
	/// Author the announcement as this privileged account: "TwitarrTeam", "THO", or "admin".
	/// nil, "", "self", or the caller's own username means the caller. Checked server-side
	/// against the caller's access level.
	var postAsUser: String? = nil
}

extension AnnouncementCreateData {
	/// `displayUntil` as a real time, the form announcements are stored in. An instant already is one; a wall clock is placed using
	/// the time zone table as it is now. That's intended: once saved, the expiry is a fixed instant and doesn't move if the table
	/// changes later.
	///
	/// A wall clock in an hour the ship's clocks repeat means the next time the clocks will read it: the first pass, or the second
	/// once the first has gone by at `now`. Nobody sets an announcement to expire in the past.
	func realDisplayUntil(using timeZoneChanges: TimeZoneChangeSet, now: Date = Date()) -> Date {
		guard $displayUntil == .wallClock else {
			return displayUntil
		}
		return timeZoneChanges.occurrences(ofPortTime: displayUntil).first { $0 > now }
				?? timeZoneChanges.portTimeToDisplayTime(displayUntil)
	}
}

extension AnnouncementCreateData: RCFValidatable {
	func runValidations(using decoder: ValidatingDecoder) throws {
		let tester = try decoder.validator(keyedBy: CodingKeys.self)
		tester.validate(!text.isEmpty, forKey: .text, or: "Text cannot be empty")
		tester.validate(text.count < 2000, forKey: .text, or: "Announcement text has a 2000 char limit")
		tester.validate(
			realDisplayUntil(using: Settings.shared.timeZoneChanges) > Date(),
			forKey: .displayUntil,
			or: "Announcement DisplayUntil date must be in the future."
		)
	}
}

/// Used during bulk import of `User` information. Reports the result of merging the new User data into the database, or for the Verify operation, previews
/// what that result will be.Purposefully does not report specific regCodes that are in conflict.
/// 
/// The idea behind this struct is to split out cases where we might get 1000+ errors under certain import conditions, so we don't just return an array of `Error`s
/// where there's one important error buried in a thousand 'duplicate name and regcode' errors.
public struct BulkUserUpdateVerificationData: Content {
	/// If TRUE, this structure is returned as the result of the 'apply' method, and the values in this struct reflect changes actually made to the db.
	/// If FALSE, this structure shows the result of the validation pass and no database changes were saved.
	var changesApplied: Bool

	public struct BulkUserUpdateCounts: Content {
		/// Number of  records found in the file
		var totalRecordsProcessed: Int
		/// The number of records that were successfully imported.
		var importedCount: Int
		/// Number of records that we didn't import because it appars the record is already in the DB.
		/// For Users, this means the same reg code and same username. Doesn't check the other fields in the user object.
		/// For Performers, this means a Performer record with the same name.
		/// These cases are almost certainly true duplicates--either a previous bulk import, or the same user managed to create accounts on both servers.
		var duplicateCount: Int
		/// Number of records that we couldn't import due to errors. 
		var errorCount: Int
	}
	/// Counts for User import. 
	var userCounts: BulkUserUpdateCounts
	/// Counts for Performer import. Includes both official and shadow performers.
	var performerCounts: BulkUserUpdateCounts
	/// Counts for Events that were marked as needing photographers by the Shutternaut Manager.
	var needsPhotographerCounts: BulkUserUpdateCounts
	/// Counts for Daily Theme import.
	var dailyThemeCounts: BulkUserUpdateCounts
	/// Counts for Hunt import. Includes Hunts and their child Puzzles as a single unit.
	var huntCounts: BulkUserUpdateCounts
	/// Counts for LFGs and Personal/Private Events created by users. Seamail is never imported.
	var fezCounts: BulkUserUpdateCounts
	/// Counts for Location import.
	var locationCounts: BulkUserUpdateCounts

	/// Cases where the server has a registered user with the same regcode as the update file, but the usernames differ.
	/// This may mean the user preregistered and then (somehow) registered on-boat with a different username before the bulk import happened.
	var regCodeConflicts: [String]		
	/// Cases where a username already exists on the server, tied to a different regcode. 
	/// This indicates someone else took the username on the server, and we can't import this user from the preregistration file.
	/// These are actual merge conflicts where someone who expects to have an account on-boat on embark day won't have one (but they can still create one with their regcode).
	var usernameConflicts: [String]
	/// Cases where the import threw an error.
	var errorNotImported: [String]
	/// Errors that occurred while processing non-critical user data. These errors did not prevent import, but some data tied to the user (like favorite events/songs/boardgames) may not have imported.
	var otherErrors: [String]
}

extension BulkUserUpdateVerificationData {
	init(forVerification: Bool) {
		changesApplied = !forVerification
		userCounts = BulkUserUpdateCounts(totalRecordsProcessed: 0, importedCount: 0, duplicateCount: 0, errorCount: 0)
		performerCounts = BulkUserUpdateCounts(totalRecordsProcessed: 0, importedCount: 0, duplicateCount: 0, errorCount: 0)
		needsPhotographerCounts = BulkUserUpdateCounts(totalRecordsProcessed: 0, importedCount: 0, duplicateCount: 0, errorCount: 0)
		dailyThemeCounts = BulkUserUpdateCounts(totalRecordsProcessed: 0, importedCount: 0, duplicateCount: 0, errorCount: 0)
		huntCounts = BulkUserUpdateCounts(totalRecordsProcessed: 0, importedCount: 0, duplicateCount: 0, errorCount: 0)
		fezCounts = BulkUserUpdateCounts(totalRecordsProcessed: 0, importedCount: 0, duplicateCount: 0, errorCount: 0)
		locationCounts = BulkUserUpdateCounts(totalRecordsProcessed: 0, importedCount: 0, duplicateCount: 0, errorCount: 0)
		regCodeConflicts = []
		usernameConflicts = []
		errorNotImported = []
		otherErrors = []
	}
}

/// For admins to upload new daily themes, or edit existing ones.
public struct DailyThemeUploadData: Content {
	/// A short string describing the day's theme. e.g. "Cosplay Day", or "Pajamas Day", or "Science Day".
	var title: String
	/// A longer string describing the theme, possibly with a call to action for users to participate.
	var info: String
	/// An optional image that relates to the theme.
	var image: ImageUploadData?
	/// Day of cruise, counted from `Settings.shared.cruiseStartDate`. 0 is embarkation day. Values could be negative (e.g. Day -1 is "Anticipation Day")
	var cruiseDay: Int
}

/// A daily theme as derived from the schedule. Not yet stored in the database.
public struct DailyThemeProposedData: Content {
	var title: String
	var info: String
	/// Day of cruise, counted from `Settings.shared.cruiseStartDate`. 0 is embarkation day.
	var cruiseDay: Int
}

/// A daily theme whose title or info would change when loaded from the schedule.
public struct DailyThemeModifiedData: Content {
	/// The theme as it currently exists in the database.
	var existing: DailyThemeData
	/// The values that would be applied from the schedule. The existing image is kept.
	var proposed: DailyThemeProposedData
}

/// Shows the differences between the current `DailyTheme`s and the theme days found in the `Event` schedule.
///
/// Returned by: `GET /api/v3/admin/dailytheme/schedule/verify`
public struct DailyThemeUpdateDifferenceData: Content {
	/// Themes in the schedule with no matching `DailyTheme` for that day.
	var createdThemes: [DailyThemeProposedData] = []
	/// Themes whose title or info differ between the database and the schedule.
	var modifiedThemes: [DailyThemeModifiedData] = []
	/// `DailyTheme`s for days with no theme event in the schedule.
	var deletedThemes: [DailyThemeData] = []
}

/// Used to update the `Event` database.
///
/// Required by: `POST /api/v3/events/update`
///
/// See `EventController.eventsUpdateHandler(_:data:)`.
public struct EventsUpdateData: Content {
	/// The `.ics` event schedule file.
	var schedule: String
}

/// Used to validate changes to the `Event` database. This public struct shows the differrences between the current schedule and the
/// (already uploaded but not processed) updated schedule. Event identity is based on the `uid` field--two events with the same
/// `uid` are the same event, and if they show different times, we conclude the event's time changed. Two events with different `uid`s
/// are different events, even if all other fields are exactly the same.
///
/// Events that are added or deleted will only appear in deleted or created event arrays. Modified events could appear in any or all of the 3 modification arrays.
/// Deleted events take their contents from the database. All other arrays take content from the update.
///
/// Required by: `POST /api/v3/admin/schedule/verify`
///
/// See `EventController.eventsUpdateHandler(_:data:)`.
public struct EventUpdateDifferenceData: Content {
	/// Events in db but not in update. EventData is based on the current db values.
	var deletedEvents: [EventData] = []
	/// Events in update but not in db.
	var createdEvents: [EventData] = []
	/// Events that will change their time as part of the update. Items here can also show up in `locationChangeEvents` and `minorChangeEvents`.
	var timeChangeEvents: [EventData] = []
	var locationChangeEvents: [EventData] = []
	var minorChangeEvents: [EventData] = []
	/// The same events as `minorChangeEvents`, each with the fields that changed and their old and new values.
	/// Nil in schedule log entries saved before this field existed.
	var minorChanges: [EventMinorChangeData]? = []
}

/// One event's minor (title, description, type, age rating) changes in a schedule update.
///
/// Part of: `EventUpdateDifferenceData`
public struct EventMinorChangeData: Content {
	/// The event, with its updated values.
	var event: EventData
	/// The fields that changed.
	var changedFields: [EventFieldChangeData]
}

public struct EventFieldChangeData: Content {
	/// Human-readable field label, e.g. "Description".
	var fieldName: String
	/// The value currently in the database.
	var oldValue: String
	/// The value in the schedule update.
	var newValue: String
}

/// Used to return the results of comparing a bulk-scraped set of performers against the performers already in the database.
/// The diff groups performers into categories based on whether they need to be created, updated, or are unchanged.
///
/// Returned by: `GET /api/v3/admin/performer/bulk/verify`
public struct PerformerEventLinkPreviewData: Content {
	/// The matched performer that would receive the event link.
	var performerName: String
	/// The title of the matched or scraped event.
	var eventTitle: String
	/// Human-readable start time for the event.
	var eventStartTime: String
	/// Optional location for matched DB events.
	var eventLocation: String?
}

public struct PerformerProfileFieldChangeData: Content {
	/// Human-readable field label shown in bulk verify.
	var fieldName: String
	/// Existing value currently in the database.
	var oldValue: String
	/// Replacement value scraped from the source.
	var newValue: String
}

public struct UpdatedPerformerData: Content {
	/// The canonical performer that will be updated if changes are applied.
	var header: PerformerHeaderData
	/// The set of profile fields that changed for this performer.
	var changedFields: [PerformerProfileFieldChangeData]
}

public struct PerformerUpdateDifferenceData: Content {
	/// Performers scraped from web that don't exist in the database. Will be created on apply.
	var newPerformers: [PerformerData] = []
	/// Performers that exist in both source and DB but have profile changes. Updated on apply unless "ignore updates" is checked.
	var updatedPerformers: [UpdatedPerformerData] = []
	/// Count of performers that matched and had no changes.
	var unchangedCount: Int = 0
	/// Matched or new performer-event links that would be added if event linking is enabled on apply.
	var eventLinksToAdd: [PerformerEventLinkPreviewData] = []
	/// Scraped performer-event references that could not be matched to any DB event.
	var unmatchedScrapedEvents: [PerformerEventLinkPreviewData] = []
	/// Performers in DB but not found in the scraped source. Only deleted on apply if "process deletes" is checked.
	var notInSourcePerformers: [PerformerHeaderData] = []
}

public struct EventUpdateLogData: Content {
	/// The ID of this log entry
	var entryID: Int
	/// TRUE if this was an automatic, scheduled update.
	var automaticUpdate: Bool
	/// How many changes were made to the db as a result of this schedule update. 0 if the update resulted in an error; may also be zero if no changes detected.
	var changeCount: Int
	/// When the update was processed.
	var timestamp: Date
	/// If the update failed, the reason why.
	var error: String?
}

extension EventUpdateLogData {
	init(_ logEntry: ScheduleLog) throws{
		self.entryID = try logEntry.requireID()
		self.automaticUpdate = logEntry.automaticUpdate
		self.changeCount = logEntry.changeCount
		self.timestamp = logEntry.createdAt ?? Date()
		self.error = logEntry.errorResult
	}
}

/// Used to report  what the results of applying an update to the Event-Performer pivots is going to do. The uploaded source information
/// is an Excel spreadsheet containing all the published events, with information on which official performers (if any) will be performing at each event.
/// 
/// When uploading a new performer links spreadsheet, it's important that both Events and Performers are fully updated first. This operation doesn't create
/// performers or events, just links them with a pivot.
///
/// Returned  by: `POST /api/v3/admin/schedule/verify`
public struct EventPerformerValidationData: Content {
	/// The number of performers in the database
	var oldPerformerCount: Int
	/// The number of performers found in the Excel spreadsheet.
	var newPerformerCount: Int
	/// The number of performers in the spreadsheet that aren't in the db.
	var missingPerformerCount: Int
	/// The number of performers in the db but not in the spreadsheet
	var noEventsPerformerCount: Int
	/// The number of Events in the spreadsheet that list official performers and were matched with db events.
	var eventsWithPerformerCount: Int
	/// Number of events in spreadsheet that we couldn't match with any database event.
	var unmatchedEventCount: Int
	/// Errors detected while processing. Most errors won't prevent the update (although "Couldn't Open Worksheet" will).
	var errors: [String]
}

/// Used to create a hunt including all puzzles.
/// Required by `POST /api/v3/hunts/create`
public struct HuntCreateData: Content, Sendable {
	var title: String
	var description: String
	var puzzles: [HuntPuzzleCreateData]
}

public struct HuntPuzzleCreateData: Content, Sendable {
	var title: String
	var body: String
	var unlockTime: Date?
	var answer: String
	var hints: [String:String]
	/// An image of the sticker the player gets for solving this puzzle, if applicable.
	var sticker: Data?
}

extension HuntCreateData: RCFValidatable {
	func runValidations(using decoder: ValidatingDecoder) throws {
		let tester = try decoder.validator(keyedBy: CodingKeys.self)
		tester.validate(!puzzles.isEmpty, forKey: .puzzles, or: "Puzzles cannot be empty")
	}
}

/// Used to edit a hunt.
/// nil fields are not modified.
/// Required by: `PATCH /api/v3/hunts/:huntID`
public struct HuntPatchData: Content, Sendable {
	var title: String?
	var description: String?
}

/// A twist on Optional that, in a KeyedValueContainer, can distinguish between being
/// unset entirely and being explicitly set to the nil value.
public enum ExplicitNull<C: Codable & Sendable>: Codable, Sendable {
	case absent
	case null
	case present(C)

	public init(from decoder: any Decoder) throws {
		let single = try decoder.singleValueContainer()
		if single.decodeNil() {
			self = .null
		} else {
			self = .present(try single.decode(C.self))
		}
	}

	public func encode(to encoder: any Encoder) throws {
		switch self {
			case .absent:
				return
			case .null:
        		var container = encoder.singleValueContainer()
				try container.encodeNil()
			case .present(let value):
        		try value.encode(to: encoder)
		}
	}
}

extension KeyedDecodingContainer {
  	func decode<T>(_ type: ExplicitNull<T>.Type, forKey key: Key) throws -> ExplicitNull<T> {
		if !contains(key) {
			return .absent
		}
		if try decodeNil(forKey: key) {
			return .null
		}
		return .present(try decode(T.self, forKey: key))
 	}
}

extension KeyedEncodingContainer {
	mutating func encode<T>(_ explicit: ExplicitNull<T>, forKey key: Key) throws {
		switch explicit {
			case .absent:
				return
			case .null:
				try encodeNil(forKey: key)
			case .present(let value):
				try encode(value, forKey: key)
		}
	}
}

/// Used to modify a puzzle.
/// Optional fields in this are required fields in Puzzle;
/// if not nil, the value in the puzzle will be modified.
/// ExplicitNull fields in this are optional in Puzzle.
/// If absent in the JSON, not affected.
/// If present and null, will unset the field.
/// Required by: `PATCH /api/v3/hunts/puzzle/:puzzleID`
public struct HuntPuzzlePatchData: Content, Sendable {
	var title: String?
	var body: String?
	var answer: String?
	var unlockTime: ExplicitNull<Date>
	/// If present, any hints here will be added if nor already present, or updated.
	/// There is no way to delete an existing hint.
	var hints: [String: String]?
}

/// Returns the registration code associated with a user. Not all users have registration codes; e.g. asking for the reg code for 'admin' will return an error.
public struct RegistrationCodeUserData: Content {
	// User accounts associated with the reg code. First item in the array is the primary account.
	var users: [UserHeader]
	/// The registration code associated with this account. If this account doesn't have an associated regcode, will be the empty string.
	var regCode: String
	/// TRUE if this reg code was created to get allocated to a user on Discord for the purpose of creating an account on the pre-prod server.
	var isForDiscordUser: Bool
	/// If this reg code has been allocated to a Discord user, the name of the user. Nil if not a Discord regcode or if not yet allocated.
	var discordUsername: String?
	/// TRUE if this account already used its registration code for password recovery
	/// (stored as a '*' prefix on User.verification; see AuthController.recoveryHandler).
	var hasUsedRegCodeForPasswordRecovery: Bool
	/// Account creation time of the primary user. Nil if the code has not been used to create an account.
	var accountCreatedAt: Date?
}

/// Returns general info about registration codes.
///
/// Each passenger gets sent an email with a unique registration code; the reg code allows them to create verified accounts.
/// This struct lets the admins quickly view some basic stats on account usage.
public struct RegistrationCodeStatsData: Content {
	/// How many 'normal' reg codes are in the database.
	var allocatedCodes: Int
	/// How many codes have been used to create verified accounts.
	var usedCodes: Int
	/// How many codes have not yet been used.
	var unusedCodes: Int
	/// The total number of Registration codes alloced for the purpose of offering to users on Discord to create accounts on the pre-prod server.
	/// Will be 0 on producation.
	var allocatedDiscordCodes: Int
	/// The number of codes that have been assigend to Discord users.
	var assignedDiscordCodes: Int
	/// The number of Discord codes that have been used to create Twitarr accounts on the pre-prod server.
	var usedDiscordCodes: Int
	/// This exists so that if admins create new reg codes for people who lost theirs, we can track it.
	/// There isn't yet any API for admins to do this; the number will be 0.
	var adminCodes: Int
}

/// The Bulk User Download file is a serialization of this object, plus a bunch of image files, all zipped up.
public struct SaveRestoreData: Content {
	/// Array of users to save and restore.
	var users: [UserSaveRestoreData]
	/// Array of official performers to save and restore.
	var performers: [PerformerUploadData]
	/// Array of event UIDs that need photographers.
	var needsPhotographer: [String]
	/// Array of Daily Themes to save and restore.
	var dailyThemes: [DailyThemeSaveRestoreData]
	/// Array of Hunts (with their Puzzles) to save and restore.
	var hunts: [HuntSaveRestoreData]
	/// Array of Locations to save and restore. Nil in archives from servers that predate Locations.
	var locations: [LocationSaveRestoreData]?
}

/// Used during bulk export/import to save and restore `Location` records, including their hidden state.
struct LocationSaveRestoreData: Content, Sendable {
	let schedID: String?
	let name: String
	let address: String
	let isHidden: Bool
}

extension LocationSaveRestoreData {
	init(_ location: Location) {
		schedID = location.schedID
		name = location.name
		address = location.address
		isHidden = location.isHidden
	}
}

/// Used during bulk export/import to save and restore `DailyTheme` records. Unlike `DailyThemeData` (the API-facing DTO),
/// this is only ever used for Admin-to-Admin server transfer, so it carries the raw image filename rather than an upload/URL.
struct DailyThemeSaveRestoreData: Content, Sendable {
	let title: String
	let info: String
	let image: String?
	let cruiseDay: Int
}

extension DailyThemeSaveRestoreData {
	init(_ theme: DailyTheme) {
		title = theme.title
		info = theme.info
		image = theme.image
		cruiseDay = theme.cruiseDay
	}
}

/// Describes a client app that users may want to download. Includes the links to get it on each platform it's available on.
///
/// Returned by: `GET /api/v3/admin/clients`, `GET /api/v3/admin/clients/:client_app_id`
public struct ClientAppData: Content, Sendable {
	var clientAppID: UUID
	var name: String
	var description: String
	/// Filename of the app's icon. Get it from `/api/v3/image/full/ID` or `/api/v3/image/thumb/ID`. May be nil.
	var image: String?
	var developer: String
	/// Clients should sort apps by this field.
	var sortName: String
	/// One entry for each platform the app is available on. A `url` that begins with "/" refers to this server.
	var links: [ClientAppLink]
	/// The platforms the app is available on, derived from `links`.
	var platforms: [ClientAppPlatform]
	/// If this app is one of the known Swiftarr clients, which one. Not intended to be shown to users.
	var swiftarrClient: SwiftarrClientApp?
}

extension ClientAppData {
	init(_ app: ClientApp) throws {
		clientAppID = try app.requireID()
		name = app.name
		description = app.appDescription
		image = app.image
		developer = app.developer
		sortName = app.sortName
		links = app.links
		platforms = app.platforms
		swiftarrClient = app.swiftarrClient
	}
}

/// For TwitarrTeam to create or edit client apps.
///
/// Required by: `POST /api/v3/admin/clients/create`, `POST /api/v3/admin/clients/:client_app_id/update`
public struct ClientAppUploadData: Content, Sendable {
	var name: String
	var description: String
	var developer: String
	/// If nil or empty, `name` is used.
	var sortName: String?
	/// An optional icon. On edit, passing nil removes an existing image; pass the existing filename to keep it.
	var image: ImageUploadData?
	/// At least one link is required, and each platform may appear only once.
	var links: [ClientAppLink]
	var swiftarrClient: SwiftarrClientApp?
}

extension ClientAppUploadData: RCFValidatable {
	func runValidations(using decoder: ValidatingDecoder) throws {
		let tester = try decoder.validator(keyedBy: CodingKeys.self)
		tester.validate(!name.trimmingCharacters(in: .whitespaces).isEmpty, forKey: .name, or: "Name cannot be empty")
		tester.validate(!links.isEmpty, forKey: .links, or: "At least one link is required")
		tester.validate(Set(links.map { $0.platform }).count == links.count, forKey: .links,
				or: "Each platform may only have one link")
		tester.validate(links.allSatisfy { !$0.url.trimmingCharacters(in: .whitespaces).isEmpty }, forKey: .links,
				or: "Link URLs cannot be empty")
	}
}

/// Used during bulk export/import to save and restore a `Hunt` and its child `Puzzle`s as a single unit.
struct HuntSaveRestoreData: Content, Sendable {
	let title: String
	let description: String
	let puzzles: [HuntPuzzleSaveRestoreData]
}

extension HuntSaveRestoreData {
	init(_ hunt: Hunt, _ puzzles: [Puzzle]) {
		title = hunt.title
		description = hunt.description
		self.puzzles = puzzles.map { HuntPuzzleSaveRestoreData($0) }
	}
}

/// Used during bulk export/import to save and restore a `Puzzle`, including its answer and hints. This is purposefully full-fidelity,
/// unlike the redacted `HuntPuzzleData` DTO returned by the public API, since this is only ever used for Admin-to-Admin server transfer.
struct HuntPuzzleSaveRestoreData: Content, Sendable {
	let title: String
	let body: String
	let answer: String
	let hints: [String: String]
	let unlockTime: Date?
	let stickerFilename: String?
}

extension HuntPuzzleSaveRestoreData {
	init(_ puzzle: Puzzle) {
		title = puzzle.title
		body = puzzle.body
		answer = puzzle.answer
		hints = puzzle.hints
		unlockTime = puzzle.unlockTime
		stickerFilename = puzzle.stickerFilename
	}
}

/// An array of totals for various database entities. Each value in the array is essentially a `SQL SELECT COUNT() FROM <table>`,
/// although some values apply filters to the counted rows. 
/// 
/// The `CountType` enum defines what each value in the counts array means, so `counts[0]` is a count of the Users in the database.
/// 
/// Used by: `GET /api/v3/admin/rollup`
struct ServerRollupData: Content {
	///  An array with `CountType.allCases.count` values.
	var counts: [Int32]
	
	/// An int-valued enum that defines what each value in the counts array means. For API staibility it's best if we only add values to the 
	/// end of the list; causing existing elements to change threir index could cause confusion.
	enum CountType: Int, CaseIterable {
		// User
		case user = 0
		case profileEdit 
		case userNote 
		case alertword 
		case muteword 
		case photoStream 

		// LFGs and Seamails
		case lfg 
		case lfgParticipant 
		case lfgPost
		case seamail
		case seamailPost
		case privateEvent
		case personalEvent

		// Forums
		case forum 
		case forumPost 
		case forumPostEdit 
		case forumPostLike 

		// Games and Karaoke
		case karaokePlayedSong 
		case microKaraokeSnippet
		
		// Favorites
		case userFavorite 
		case eventFavorite 
		case forumFavorite 
		case forumPostFavorite
		case boardgameFavorite
		case karaokeFavorite
		
		// Moderation
		case report
		case moderationAction			// Note that 'moderationAction' includes instances of Mods using the 'Post as Moderator' option.

		// Quartermaster
		case quartermasterItem
		case quartermasterItemEdit

		/// A short, stable, snake_case name for this count type, suitable for use as a Prometheus label value.
		var metricName: String {
			switch self {
			case .user: return "user"
			case .profileEdit: return "profile_edit"
			case .userNote: return "user_note"
			case .alertword: return "alert_word"
			case .muteword: return "mute_word"
			case .photoStream: return "photo_stream"
			case .lfg: return "lfg"
			case .lfgParticipant: return "lfg_participant"
			case .lfgPost: return "lfg_post"
			case .seamail: return "seamail"
			case .seamailPost: return "seamail_post"
			case .privateEvent: return "private_event"
			case .personalEvent: return "personal_event"
			case .forum: return "forum"
			case .forumPost: return "forum_post"
			case .forumPostEdit: return "forum_post_edit"
			case .forumPostLike: return "forum_post_like"
			case .karaokePlayedSong: return "karaoke_played_song"
			case .microKaraokeSnippet: return "micro_karaoke_snippet"
			case .userFavorite: return "user_favorite"
			case .eventFavorite: return "event_favorite"
			case .forumFavorite: return "forum_favorite"
			case .forumPostFavorite: return "forum_post_favorite"
			case .boardgameFavorite: return "boardgame_favorite"
			case .karaokeFavorite: return "karaoke_favorite"
			case .report: return "report"
			case .moderationAction: return "moderation_action"
			case .quartermasterItem: return "quartermaster_item"
			case .quartermasterItemEdit: return "quartermaster_item_edit"
			}
		}
	}

	/// Runs the full set of table-count queries and returns a `ServerRollupData`. Shared by the
	/// on-demand `GET /api/v3/admin/rollup` endpoint and `TableCountsJob`, which caches the results
	/// as Prometheus gauges on a timer so the counts don't need to be recomputed on every metrics scrape.
	static func computeRollupCounts(on db: Database) async throws -> ServerRollupData {
		let counts = try await withThrowingTaskGroup(of: (countType: CountType, value: Int32).self) { group in
			let tasks: [CountType: EventLoopFuture<Int>] = [
				// User
				.user: User.query(on: db).count(),
				.profileEdit: ProfileEdit.query(on: db).count(),
				.userNote: UserNote.query(on: db).count(),
				.alertword: AlertWord.query(on: db).count(),
				.muteword: MuteWord.query(on: db).count(),
				.photoStream: StreamPhoto.query(on: db).count(),

				// LFGs and Seamails
				.lfg: FriendlyFez.query(on: db).filter(\.$fezType ~~ FezType.lfgTypes).count(),
				.lfgParticipant: FezParticipant.query(on: db)
					.join(FriendlyFez.self, on: \FezParticipant.$fez.$id == \FriendlyFez.$id)
					.filter(FriendlyFez.self, \.$fezType ~~ FezType.lfgTypes).count(),
				.lfgPost: FezPost.query(on: db).join(FriendlyFez.self, on: \FezPost.$fez.$id == \FriendlyFez.$id)
					.filter(FriendlyFez.self, \.$fezType ~~ FezType.lfgTypes).count(),
				.seamail: FriendlyFez.query(on: db).filter(\.$fezType ~~ FezType.seamailTypes).count(),
				.seamailPost: FezPost.query(on: db).join(FriendlyFez.self, on: \FezPost.$fez.$id == \FriendlyFez.$id)
					.filter(FriendlyFez.self, \.$fezType ~~ FezType.seamailTypes).count(),
				.privateEvent: FriendlyFez.query(on: db).filter(\.$fezType == FezType.privateEvent).count(),
				.personalEvent: FriendlyFez.query(on: db).filter(\.$fezType == FezType.personalEvent).count(),

				// Forums
				.forum: Forum.query(on: db).count(),
				.forumPost: ForumPost.query(on: db).count(),
				.forumPostEdit: ForumPostEdit.query(on: db).count(),
				.forumPostLike: ForumPostReaction.query(on: db).count(),

				// Games and Karaoke
				.karaokePlayedSong: KaraokePlayedSong.query(on: db).count(),
				.microKaraokeSnippet: MKSnippet.query(on: db).count(),

				// Favorites
				.userFavorite: UserFavorite.query(on: db).count(),
				.eventFavorite: EventFavorite.query(on: db).count(),
				.forumFavorite: ForumReaders.query(on: db).filter(\.$isFavorite == true).count(),
				.forumPostFavorite: PostLikes.query(on: db).filter(\.$isFavorite == true).count(),
				.boardgameFavorite: BoardgameFavorite.query(on: db).count(),
				.karaokeFavorite: KaraokeFavorite.query(on: db).count(),

				// Moderation
				.report: Report.query(on: db).count(),
				.moderationAction: ModeratorAction.query(on: db).count(),

				// Quartermaster
				.quartermasterItem: QuartermasterItem.query(on: db).count(),
				.quartermasterItemEdit: QuartermasterItemEdit.query(on: db).count(),
			]

			for (key, task) in tasks {
				group.addTask {
					return try await (key, Int32(task.get()))
				}
			}
			var result = [Int32](repeating: 0, count: tasks.count)
			for try await (key, value) in group {
				result[key.rawValue] = value
			}
			return result
		}
		return ServerRollupData(counts: counts)
	}
}

/// Used to enable/disable features. A featurePair with name: "kraken" and feature: "schedule" indicates the Schedule feature of the Kraken app.
/// When the server indicates this app:feature pair is disabled, the client app should not show the feature to users, and should avoid calling API calls
/// related to that feature. Either the app or feature field could be 'all'.
///
/// Used in: `SettingsAdminData`, `SettingsUpdateData`
public struct SettingsAppFeaturePair: Content {
	/// Should match a SwiftarrClientApp.rawValue
	var app: String
	/// Should match a SwiftarrFeature.rawValue
	var feature: String
}

/// Returned by: `POST /api/v3/admin/authratelimits/clear`
///
/// See `AdminController.clearAuthRateLimitsHandler()`.
public struct AuthRateLimitClearData: Content {
	/// The number of rate limit lockouts that were cleared.
	var clearedCount: Int
}

/// Used to return the current `Settings` values. 
///
/// Required by: `GET /api/v3/events/update`
///
/// See `AdminController.settingsHandler()`.
public struct SettingsAdminData: Content {
	var minAccessUserLevel: String
	var enablePreregistration: Bool
	var maxAlternateAccounts: Int
	var maximumTwarrts: Int
	var maximumForums: Int
	var maximumForumPosts: Int
	/// Max Image size in bytes. Images larger than this are rejected. The server separately enforces maximum x and y image dimensions, downsizing the
	/// image if possible. Mostly this option is designed to reject very large gif images.
	var maxImageSize: Int
	/// Maximum number of images allowed per forum post.
	var maxForumPostImages: Int
	/// Minimum seconds a user must wait between photostream uploads. `0` disables the limit.
	var photostreamUploadRateLimit: Int
	/// The oldest a photo may be, by capture time, to be uploaded to the photostream, in seconds. `0` disables the limit.
	var photostreamMaxCaptureAge: Int
	/// Hour (0-23) and minute (0-59), in ship time, at which the daily report's default 24-hour reporting period ends.
	var dailyReportEndHour: Int
	var dailyReportEndMinute: Int
	/// Whether failed logins, password changes, recoveries, username lookups, and registration code attempts are rate limited.
	var authRateLimitEnabled: Bool
	/// Failed logins (or password changes) allowed per username, per client IP, in 15 minutes. `0` disables this limit.
	var authRateLimitLoginFailures: Int
	/// Failed logins (or password changes) allowed per username from all IPs combined, in an hour. `0` disables this limit.
	var authRateLimitUsernameFailures: Int
	/// Failed auth attempts of any kind allowed per client IP, in 15 minutes. `0` disables this limit.
	var authRateLimitIPFailures: Int
	/// Failed password recoveries allowed per username, and failed username lookups per registration code, in an hour.
	/// `0` disables this limit.
	var authRateLimitRecoveryFailures: Int
	var forumAutoQuarantineThreshold: Int
	var postAutoQuarantineThreshold: Int
	var userAutoQuarantineThreshold: Int
	var allowAnimatedImages: Bool
	/// Currently disabled app:feature pairs.
	var disabledFeatures: [SettingsAppFeaturePair]
	var shipWifiSSID: String?
	var upcomingEventNotificationSeconds: Int
	var upcomingEventNotificationSetting: EventNotificationSetting
	var upcomingLFGNotificationSetting: EventNotificationSetting
	var enableSiteNotificationDataCaching: Bool
}

extension SettingsAdminData {
	/// Every setting in this DTO as a string keyed by field name, for diffing before and after a settings update in the audit log. It reads the
	/// DTO's own fields, so a setting added to `SettingsAdminData` is audited without anyone having to list it a second time.
	/// Feature flags are left out; they're diffed separately.
	func auditSnapshot() -> [String: String] {
		var result: [String: String] = [:]
		for child in Mirror(reflecting: self).children {
			guard let label = child.label, label != "disabledFeatures" else {
				continue
			}
			var value = child.value
			// Unwrap optionals so a value prints as itself rather than "Optional(...)", and nil prints as "".
			let mirror = Mirror(reflecting: value)
			if mirror.displayStyle == .optional {
				guard let wrapped = mirror.children.first?.value else {
					result[label] = ""
					continue
				}
				value = wrapped
			}
			result[label] = "\(value)"
		}
		return result
	}

	init(_ settings: Settings) {
		self.minAccessUserLevel = settings.minAccessLevel.rawValue
		self.enablePreregistration = settings.enablePreregistration
		self.maxAlternateAccounts = settings.maxAlternateAccounts
		self.maximumTwarrts = settings.maximumTwarrts
		self.maximumForums = settings.maximumForums
		self.maximumForumPosts = settings.maximumForumPosts
		self.maxImageSize = settings.maxImageSize
		self.maxForumPostImages = settings.maxForumPostImages
		self.photostreamUploadRateLimit = settings.photostreamUploadRateLimit
		self.photostreamMaxCaptureAge = settings.photostreamMaxCaptureAge
		self.dailyReportEndHour = settings.dailyReportEndHour
		self.dailyReportEndMinute = settings.dailyReportEndMinute
		self.authRateLimitEnabled = settings.authRateLimitEnabled
		self.authRateLimitLoginFailures = settings.authRateLimitLoginFailures
		self.authRateLimitUsernameFailures = settings.authRateLimitUsernameFailures
		self.authRateLimitIPFailures = settings.authRateLimitIPFailures
		self.authRateLimitRecoveryFailures = settings.authRateLimitRecoveryFailures
		self.forumAutoQuarantineThreshold = settings.forumAutoQuarantineThreshold
		self.postAutoQuarantineThreshold = settings.postAutoQuarantineThreshold
		self.userAutoQuarantineThreshold = settings.userAutoQuarantineThreshold
		self.allowAnimatedImages = settings.allowAnimatedImages
		disabledFeatures = []
		for (app, features) in settings.disabledFeatures.value {
			for feature in features {
				disabledFeatures.append(SettingsAppFeaturePair(app: app.rawValue, feature: feature.rawValue))
			}
		}
		self.shipWifiSSID = settings.shipWifiSSID
		self.upcomingEventNotificationSeconds = Int(settings.upcomingEventNotificationSeconds)
		self.upcomingEventNotificationSetting = settings.upcomingEventNotificationSetting
		self.upcomingLFGNotificationSetting = settings.upcomingLFGNotificationSetting
		self.enableSiteNotificationDataCaching = settings.enableSiteNotificationDataCaching
	}
}

/// Used to update the `Settings` values. Doesn't update everything--some values aren't meant to be updated live. The updated values are saved so
/// that they'll persist through app launches. Any optional values set to nil are not used to update Settings values.
///
/// Required by: `POST /api/v3/events/update`
///
/// See `AdminController.settingsUpdateHandler()`.
public struct SettingsUpdateData: Content {
	var minUserAccessLevel: String?
	var enablePreregistration: Bool?
	var maxAlternateAccounts: Int?
	var maximumTwarrts: Int?
	var maximumForums: Int?
	var maximumForumPosts: Int?
	var maxImageSize: Int?
	var maxForumPostImages: Int?
	/// Minimum seconds a user must wait between photostream uploads. `0` disables the limit.
	var photostreamUploadRateLimit: Int?
	/// The oldest a photo may be, by capture time, to be uploaded to the photostream, in seconds. `0` disables the limit.
	var photostreamMaxCaptureAge: Int?
	/// Hour (0-23) and minute (0-59), in ship time, at which the daily report's default reporting period ends. Out-of-range values are rejected with 400.
	var dailyReportEndHour: Int?
	var dailyReportEndMinute: Int?
	var authRateLimitEnabled: Bool?
	var authRateLimitLoginFailures: Int?
	var authRateLimitUsernameFailures: Int?
	var authRateLimitIPFailures: Int?
	var authRateLimitRecoveryFailures: Int?
	var forumAutoQuarantineThreshold: Int?
	var postAutoQuarantineThreshold: Int?
	var userAutoQuarantineThreshold: Int?
	var allowAnimatedImages: Bool?
	/// Currently disabled app:feature pairs to enable. Note that `all` is treated as just another value here; you can't disable `all:forums` and then
	/// enable `swiftarr:forums` to disable forums everywhere but swiftarr. Only list deltas here; don't add every possible app:feature pair to this array.
	var enableFeatures: [SettingsAppFeaturePair]
	/// App:feature pairs to disable. Only list deltas here; no need to re-list currently disabled app:feature pairs..
	var disableFeatures: [SettingsAppFeaturePair]
	/// The wifi name of the onboard wifi network
	var shipWifiSSID: String?
	/// Number of seconds before an event to trigger the Soon notifications.
	var upcomingEventNotificationSeconds: Int?
	/// Upcoming event notification setting
	var upcomingEventNotificationSetting: EventNotificationSetting?
	/// Upcoming joined LFG notification setting
	var upcomingLFGNotificationSetting: EventNotificationSetting?
	/// Enable site UI notification data caching
	var enableSiteNotificationDataCaching: Bool?
}

/// Used to return information about the time zone changes scheduled to occur during the cruise.
///
/// Returned by: `GET /api/v3/admin/timezonechanges`
public struct TimeZoneChangeData: Content {
	public struct Record: Content {
		/// When the new time zone becomes active.
		var activeDate: Date
		/// The 3 letter abbreviation for the timezone that becomes active at `activeDate`
		var timeZoneAbbrev: String
		/// The Foundation ID for the timezone that becomes active at `activeDate`. Prefer using this to make TimeZone objects over the abbreviation.
		/// There is a list of all Foundation TimeZone names at `seeds/TimeZoneNames.txt`
		var timeZoneID: String
	}

	/// All the timezone changes that will occur during the cruise, sorted by activeDate.
	var records: [Record]
	/// The 3 letter abbreviation for the timezone the ship is currently observing.
	var currentTimeZoneAbbrev: String
	/// The Foundation ID of the current time zone.
	var currentTimeZoneID: String
	/// The number of seconds between the current timezone and GMT. Generally a negative number in the western hemisphere.
	var currentOffsetSeconds: Int
}

extension TimeZoneChangeData {
	init(_ changeSet: TimeZoneChangeSet) {
		records = changeSet.changePoints.map {
			Record(activeDate: $0.startTime, timeZoneAbbrev: $0.timeZoneName, timeZoneID: $0.timeZoneID)
		}
		let current = changeSet.tzAtTime(Date())
		currentTimeZoneAbbrev = changeSet.abbrevAtTime(Date())
		currentTimeZoneID = current.identifier
		currentOffsetSeconds = current.secondsFromGMT(for: Date())
	}
}

/// Used to bulk save/restore user accounts. This was created to allow us to download an archive of all registered users from the staging server just before 
/// embarkation, and then load the archived users onto the prod server as soon as we get on the boat.
/// 
/// Just archiving `User`s directly would work, but using a DTO gives us better control in the case of schema changes between staging and prod, or if
/// we need to massage the data to get the restore to work correctly. Also, this method tries whenever possible to put data from related tables we want
/// to save/restore right in the User object; otherwise we'd have to export `RegistrationCode` and `EventFavorite`(and maybe a bunch of other tables)
/// and match everything up as part of import.
/// 
/// Also: This DTO contains sensitive data and should only be used for Admin routes.
struct UserSaveRestoreData: Content, Sendable {
	let username: String
	let displayName: String?
	let realName: String?
	// BCrypt hashed.
	let password: String					
	// BCrypt hashed.
	let recoveryKey: String					
	// Registration code - 6 letters, lowercased
	let verification: String				
	let accessLevel: UserAccessLevel
	let userImage: String?
	let about: String?
	let email: String?
	let homeLocation: String?
	let message: String?
	let preferredPronoun: String?
	let roomNumber: String?
	let dinnerTeam: DinnerTeam?
	let discordUsername: String?
	let parentUsername: String?
	let roles: [UserRoleType]
	/// Event UIDs, the thing in the ICS file spec--NOT database IDs!
	let favoriteEvents: [String]
	/// Event UIDs the user has signed up to photograph
	let photographerEvents: [String]
	/// Usernames of users this user has favorited
	let favoriteUsers: [String]
	/// For shadow event organizers, their associated Performer data (which contains the event UIDs for the events 'they're running).
	let performer: PerformerUploadData?
	/// LFGs and Personal/Private Events this user created. Optional so that userfiles made before this field existed still decode.
	let fezzes: [FezSaveRestoreData]?
	// karaoke, game favorites?
}

/// An LFG or Personal/Private Event, stored under the user that owns it. Seamail, cancelled, and deleted fezzes are never saved. Times are the raw database values (port time),
/// so no time conversion happens on import. Imported fezzes keep their IDs so links to them work on both servers; the owner is always the sole participant.
struct FezSaveRestoreData: Content, Sendable {
	/// The fez's ID on the exporting server. Optional so that userfiles made before this field existed still decode; those fezzes get new IDs.
	let id: UUID?
	let fezType: FezType
	let visibility: FezVisibility
	let title: String
	let info: String
	let location: String?
	let startTime: Date?
	/// See `FriendlyFez.startSecondPass`. Nil in exports from before it existed.
	let startSecondPass: Bool?
	let endTime: Date?
	let minCapacity: Int
	let maxCapacity: Int
}

extension FezSaveRestoreData {
	init(_ fez: FriendlyFez) {
		id = fez.id
		fezType = fez.fezType
		visibility = fez.visibility
		title = fez.title
		info = fez.info
		location = fez.location
		startTime = fez.startTime
		startSecondPass = fez.startSecondPass
		endTime = fez.endTime
		minCapacity = fez.minCapacity
		maxCapacity = fez.maxCapacity
	}
}

extension UserSaveRestoreData {
	/// For this to work: Must use `.with(\.$roles).with(\.$favoriteEvents).with(\.$favorites).with(\.$performer).with(\.$performer.events)` in query
	init?(user: User, fezzes: [FriendlyFez] = []) {
		guard let regCode = user.unspentVerification else {
			return nil
		}
		// Stuff that's important to get right for security reasons
		username = user.username
		parentUsername = user.parent?.username
		password = user.password
		recoveryKey = user.recoveryKey
		verification = regCode
		accessLevel = user.accessLevel
		roles = user.roles.map { $0.role }

		// User Profile stuff
		displayName = user.displayName
		realName = user.realName
		userImage = user.userImage
		about = user.about
		email = user.email
		homeLocation = user.homeLocation
		message = user.message
		preferredPronoun = user.preferredPronoun
		roomNumber = user.roomNumber
		dinnerTeam = user.dinnerTeam
		discordUsername = user.discordUsername
		favoriteEvents = user.$favoriteEvents.pivots.compactMap { $0.favorite ? $0.event.uid : nil }
		photographerEvents = user.$favoriteEvents.pivots.compactMap { $0.photographer ? $0.event.uid : nil }
		favoriteUsers = user.favorites.compactMap { $0.favorite.username }
		self.fezzes = fezzes.map { FezSaveRestoreData($0) }
		if let perf = user.performer {
			performer = try? PerformerUploadData(perf)
		}
		else {
			performer = nil
		}
	}
}


/// One entry from the server's audit log. Returned by: `GET /api/v3/admin/auditlog`
public struct AuditLogEntryData: Content {
	/// The ID of this log entry.
	var id: UUID
	/// What happened.
	var eventType: AuditEventType
	/// Human-readable name for `eventType`.
	var eventLabel: String
	/// What it happened to, e.g. `settings`, `twarrt:1234`, `role:communitysupport`.
	var subject: String
	/// Event-specific details; the keys depend on `eventType`.
	var details: [String: String]
	/// When it happened.
	var timestamp: Date
	/// The user who did it. Nil for events the server initiated itself, like auto-quarantine (or if the user's account no longer exists).
	var actor: UserHeader?
	/// The user the event was about, if any.
	var targetUser: UserHeader?
}

extension AuditLogEntryData {
	init(_ entry: AuditLogEntry, on req: Request) throws {
		id = try entry.requireID()
		eventType = entry.eventType
		eventLabel = entry.eventType.visibleName()
		subject = entry.subject
		details = entry.details
		timestamp = entry.createdAt ?? Date()
		actor = try entry.$actor.id.map { try req.userCache.getHeader($0) }
		targetUser = try entry.$targetUser.id.map { try req.userCache.getHeader($0) }
	}
}
