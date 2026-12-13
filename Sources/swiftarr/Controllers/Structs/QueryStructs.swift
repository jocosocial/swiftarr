import Vapor

// Structs describing URL query parameters. Handlers decode these with `Request.decodeQuery(_:)`, so each struct
// is the contract for the parameters its routes accept. A value that can't be parsed as its field's type is
// rejected with a 400.

/// Direction to sort a list.
///
/// Used by the `order` URL query parameter.
public enum SortDirection: String, Codable, CaseIterable, Sendable {
	case ascending
	case descending
}

/// Selects a single category.
///
/// Required by (as URL query): `GET /api/v3/forum/categories`
public struct ForumCategoriesQuery: Content {
	/// Only return information about the category with this ID. Still returns an array of `CategoryData`.
	var cat: UUID?
}

/// Sorting, paging, and date anchoring for the forums in a category.
///
/// Required by (as URL query): `GET /api/v3/forum/categories/ID`
///
/// With no `sort`, uses the category's default sort, or `event` for event categories and `update` otherwise.
/// `event` sorting is only valid for event categories.
///
/// `beforedate` and `afterdate` set the anchor point for returning threads. By default the anchor is 'newest create date'.
/// When sorting on update time they operate on the threads' update time; otherwise they use create time.
/// The two are mutually exclusive: if both are present, `beforedate` is used. A value that isn't a number is rejected.
public struct ForumCategoryForumsQuery: Content, PaginatedQuery {
	/// How to sort the forums.
	var sort: ForumSort?
	/// Overrides the default direction for the chosen sort.
	var order: SortDirection?
	/// The index into the sorted list of forums to start returning results. 0 for the first item, which is the default.
	var start: Int?
	/// The max number of entries to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
	/// Only return threads before this time, as an ISO 8601 date.
	var beforedate: Date?
	/// Only return threads after this time, as an ISO 8601 date.
	var afterdate: Date?
}

/// Filters, sorting, and paging for searching forums across all categories the user can access.
///
/// Required by (as URL query): `GET /api/v3/forum/search`
///
/// At least one of `search`, `category`, `creatorself`, `creator`, `creatorid`, `favorite`, `mute`, `searchposts`,
/// `unread`, or `posted` must be given; a request with none of them is rejected. `search` and `searchposts` must not be
/// empty if present. Results are sorted by most recent post time unless `sort` says otherwise.
///
/// Array parameters repeat the key (`?category=A&category=B`) and match any of the given values.
public struct ForumSearchQuery: Content, PaginatedQuery {
	/// Matches forums with this text in their title.
	var search: String?
	/// Limit results to forums in these categories.
	var category: [UUID]?
	/// Matches forums created by the current user.
	var creatorself: Bool?
	/// Matches forums created by these usernames. A username that doesn't exist is rejected.
	var creator: [String]?
	/// Matches forums created by these user IDs.
	var creatorid: [UUID]?
	/// Limit results to forums the current user has favorited.
	var favorite: Bool?
	/// Limit results to forums the current user has muted.
	var mute: Bool?
	/// Matches forums where any post contains this text.
	var searchposts: String?
	/// Limit results to forums with posts the current user hasn't read.
	var unread: Bool?
	/// Matches forums where the current user has posted.
	var posted: Bool?
	/// The index into the list of forums to start returning results. 0 for the first forum, which is the default.
	var start: Int?
	/// The max number of entries to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
	/// How to sort the forums.
	var sort: ForumListSort?
	/// Overrides the default direction for the chosen sort.
	var order: SortDirection?
}

/// Sort keys for lists of forums that span categories. The `event` sort only applies within an event category.
public enum ForumListSort: String, Codable, Sendable {
	case create
	case title
	case update
}

/// Category filter, sorting, and paging for lists of the current user's forums.
///
/// Required by (as URL query):
/// * `GET /api/v3/forum/owner`
/// * `GET /api/v3/forum/favorites`
/// * `GET /api/v3/forum/mutes`
/// * `GET /api/v3/forum/unread`
///
/// `sort` accepts `create`, `update`, and `title`; with no `sort` the route's default sort is used, which is
/// `title` for `owner` and `update` for the others.
public struct ForumListQuery: Content, PaginatedQuery {
	/// Limit results to forums in this category.
	var cat: UUID?
	/// How to sort the forums.
	var sort: ForumListSort?
	/// Overrides the default direction for the chosen sort.
	var order: SortDirection?
	/// The index into the sorted list of forums to start returning results. 0 for the first item, which is the default.
	var start: Int?
	/// The max number of entries to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
}

/// Paging for the forums the user has recently visited.
///
/// Required by (as URL query): `GET /api/v3/forum/recent`
public struct ForumRecentQuery: Content, PaginatedQuery {
	/// The index into the sorted list of forums to start returning results. 0 for the first item, which is the default.
	var start: Int?
	/// The max number of entries to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
}

/// Filters and paging for searching forum posts.
///
/// Required by (as URL query): `GET /api/v3/forum/post/search`
///
/// `forum` and `category` confine the search to one forum or category; if both are given, `forum` is ignored.
/// A `category` that isn't a valid UUID is rejected. `creatorid` is for moderators only; anyone else who sends the
/// ID of an existing user is rejected.
///
/// `mentionid`, `mentionname`, and `mentionself` are mutually exclusive. If more than one is given, `mentionid` takes
/// precedence over `mentionname`, which takes precedence over `mentionself`. A `mentionid` that doesn't match a user is
/// skipped in favor of the next one. `mentionname` does not check that the name matches a user.
///
public struct ForumPostSearchQuery: Content, PaginatedQuery {
	/// Matches posts whose text contains this string.
	var search: String?
	/// Matches posts whose text contains this #hashtag. The leading # is optional.
	var hashtag: String?
	/// Matches posts whose text contains an @mention of this username. The leading @ is optional.
	var mentionname: String?
	/// Matches posts whose text contains an @mention of the user with this ID.
	var mentionid: UUID?
	/// Matches posts whose text contains an @mention of the current user.
	var mentionself: Bool?
	/// Matches posts the current user has reacted to.
	var ownreacts: Bool?
	/// Matches posts the current user authored.
	var byself: Bool?
	/// Matches posts the current user has bookmarked.
	var bookmarked: Bool?
	/// Confines the search to posts in this forum.
	var forum: UUID?
	/// Confines the search to posts in the forum category with this ID.
	var category: UUID?
	/// Matches posts created by this user ID. Moderators only.
	var creatorid: UUID?
	/// The index into the list of posts to start returning results. 0 for the first item, which is the default.
	var start: Int?
	/// The max number of entries to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
}

/// Selects which posts of a forum thread to return.
///
/// Required by (as URL query):
/// * `GET /api/v3/forum/ID`
/// * `GET /api/v3/forum/post/ID/forum`
/// * `GET /api/v3/forum/forevent/ID`
///
/// The first post returned is, in priority order: the `start`-th post in the thread; the post with ID `startPost`; for
/// `post/ID/forum`, the post in the path; the page of the thread containing the last post the user read; the first post.
/// `start` and `startPost` are not compatible: if `start` is given, `startPost` is ignored.
public struct ForumThreadQuery: Content, PaginatedQuery {
	/// The index into the array of posts to start returning results. 0 for the first post.
	var start: Int?
	/// The ID of a post in the thread. Acts as if `start` had been given the index of this post within the thread.
	var startPost: Int?
	/// The max number of entries to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
}

/// Filters and paging for the list of open LFGs.
///
/// Required by (as URL query): `GET /api/v3/fez/open`
///
/// `type` takes `FezType` strings (see `GET /api/v3/fez/types`); repeat the key for several. `lfgtypes=true` adds all the LFG types to `type`.
public struct FezOpenQuery: Content, PaginatedQuery, FezTypeFilterQuery {
	/// Only return chats of these types.
	var type: [FezType] = []
	/// Shorthand to include all the LFG types.
	var lfgtypes: Bool?
	/// The offset to the first result to return in the filtered and sorted array of results.
	var start: Int?
	/// The maximum number of chats to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
	/// Only return chats occurring on this day of the cruise. Embarkation day is day 0.
	var cruiseday: Int?
	/// Only return chats whose title or info contains this string.
	var search: String?
	/// Hide chats that started more than one hour in the past. Defaults to true.
	var hidePast: Bool?
}

/// Filters and paging for the lists of chats the user joined or created.
///
/// Required by (as URL query):
/// * `GET /api/v3/fez/joined`
/// * `GET /api/v3/fez/owner`
///
/// `type` and `excludetype` take `FezType` strings (see `GET /api/v3/fez/types`); repeat the key for several. `type` takes precedence
/// if both are given. `lfgtypes` is shorthand for adding all the LFG types to `type` (when true) or `excludetype` (when false).
public struct FezJoinedQuery: Content, PaginatedQuery, FezTypeExclusionQuery {
	/// Only return chats of these types.
	var type: [FezType] = []
	/// Don't return chats of these types.
	var excludetype: [FezType] = []
	/// Shorthand to include (true) or exclude (false) all the LFG types.
	var lfgtypes: Bool?
	/// Only return chats with unread messages (true), or only chats without (false).
	var onlynew: Bool?
	/// Only return chats the user has favorited.
	var favorite: Bool?
	/// The offset to the first result to return in the filtered and sorted array of results.
	var start: Int?
	/// The maximum number of chats to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
	/// Only return chats occurring on this day of the cruise. Embarkation day is day 0.
	var cruiseday: Int?
	/// Only return chats whose title, info, or any post contains this string.
	var search: String?
	/// Hide chats that started more than one hour in the past. Defaults to false.
	var hidePast: Bool?
	/// Only return the chat with this ID.
	var matchID: UUID?
	/// Moderators and above can name a pseudo-account (such as the moderator or twitarrteam mailbox) to access its Seamail.
	var foruser: String?
}

/// Paging for the list of chats the user was previously a member of.
///
/// Required by (as URL query): `GET /api/v3/fez/former`
public struct FezFormerQuery: Content, PaginatedQuery {
	/// The offset to the first result to return.
	var start: Int?
	/// The maximum number of chats to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
	/// Moderators and above can name a pseudo-account (such as the moderator or twitarrteam mailbox) to access its Seamail.
	var foruser: String?
}

/// Paging within a single chat's posts.
///
/// Required by (as URL query): `GET /api/v3/fez/ID`
///
/// With no `start`, begins at the page containing the user's last read post.
public struct FezPostsQuery: Content, PaginatedQuery {
	/// The index of the first post to return.
	var start: Int?
	/// The maximum number of posts to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
}

/// Filters and paging for the user's Private Events.
///
/// Required by (as URL query): `GET /api/v3/personalevents`
///
/// `owned` and `joined` are mutually exclusive.
public struct PersonalEventListQuery: Content, PaginatedQuery {
	/// Only return events on this day of the cruise. Embarkation day is day 0.
	var cruiseday: Int?
	/// Only return events whose title or description contains this string.
	var search: String?
	/// Only return events the user created.
	var owned: Bool?
	/// Only return events the user joined.
	var joined: Bool?
	/// The offset to the first result to return.
	var start: Int?
	/// The maximum number of events to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
}

/// Sort order for user name matches.
///
/// Used by the `sort` URL query parameter of `GET /api/v3/users/match/allnames/STRING`.
public enum UserMatchSort: String, Content, Sendable {
	/// Users the requester has favorited first, then the remaining matches.
	case favorites
}

/// Paging only.
///
/// Required by (as URL query):
/// * `POST /api/v3/boardgames/recommend`
/// * `GET /api/v3/notification/log`
public struct PaginationQuery: Content, PaginatedQuery {
	/// The index of the first item to return. 0 for the first item, which is the default.
	var start: Int?
	/// The maximum number of items to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
}

/// Search, favorite filter, and paging for the karaoke song library.
///
/// Required by (as URL query): `GET /api/v3/karaoke`
///
/// Requires either a `search` string of more than 2 characters or `favorite=true`.
public struct KaraokeSongsQuery: Content, PaginatedQuery {
	/// Only show songs whose artist or title contains this string. A single letter, or `#`, returns songs whose artist
	/// starts with that letter, or a number.
	var search: String?
	/// Send `true` to only return songs favorited by the current user. Requires being logged in.
	var favorite: Bool?
	/// Offset from the start of the results.
	var start: Int?
	/// The maximum number of songs to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
}

/// Search and paging for songs that have been performed.
///
/// Required by (as URL query): `GET /api/v3/karaoke/latest`
public struct KaraokePerformedQuery: Content, PaginatedQuery {
	/// Only show songs whose artist, title, or performers contain this string.
	var search: String?
	/// Offset from the start of the results.
	var start: Int?
	/// The maximum number of songs to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
}

/// Search, favorite filter, and paging for boardgames.
///
/// Required by (as URL query): `GET /api/v3/boardgames`
public struct BoardgameListQuery: Content, PaginatedQuery {
	/// Only show boardgames whose title contains this string.
	var search: String?
	/// Send `true` to only return games favorited by the current user.
	var favorite: Bool?
	/// Offset from the start of the results.
	var start: Int?
	/// The maximum number of games to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
}

/// Filters and paging for the Quartermaster item list.
///
/// Required by (as URL query): `GET /api/v3/quartermaster`
///
/// A `category` that isn't a recognized value is rejected.
public struct QuartermasterListQuery: Content, PaginatedQuery {
	/// Filter to items in this category. Case-insensitive; `have` or `need`.
	var category: QuartermasterCategory?
	/// Full-text search string. Matches item name, description, and location.
	var search: String?
	/// If true, only return items owned by the current user.
	var mine: Bool?
	/// The index of the first item to return.
	var start: Int?
	/// The maximum number of items to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
}

/// Whether to include expired and deleted announcements.
///
/// Required by (as URL query): `GET /api/v3/notification/announcements`
public struct AnnouncementsQuery: Content {
	/// Also return expired and deleted announcements. Honored for TwitarrTeam and above; ignored for others.
	var inactives: Bool?
}

/// Options for matching users by name.
///
/// Required by (as URL query): `GET /api/v3/users/match/allnames/STRING`
public struct UserMatchQuery: Content {
	/// Only return users who have favorited the requester.
	var favorers: Bool?
	/// How to sort the matches, applied before the 10-result cap. An unrecognized value is rejected.
	var sort: UserMatchSort?
}

/// Filters for the event schedule.
///
/// Required by (as URL query): `GET /api/v3/events`
///
/// Only one of `day`, `cruiseday`, `date`, and `time` is used, in that order of precedence. `day`, `cruiseday`, and `date`
/// return events from 3AM on the given day until 3AM the next day. The photographer
/// filters are only honored for Shutternauts, Shutternaut Managers, and TwitarrTeam and above.
public struct EventsQuery: Content {
	/// Day of the cruise. Embarkation day is day 1.
	var cruiseday: Int?
	/// A day of the week name such as `sun` or `1sa`; only the first three characters are significant.
	var day: String?
	/// An ISO 8601 date. Returns events on that day in the ship's time zone.
	var date: Date?
	/// An ISO 8601 date and time. Returns events in progress at that time.
	var time: Date?
	/// Pass `shadow` to only return shadow events; any other value excludes them.
	var type: String?
	/// Only return events whose title or info contains this string.
	var search: String?
	/// Only return events at locations containing this string. Pass a `LocationData.displayName` to get the events at that place.
	var location: String?
	/// Only return events with this age rating, or `unrated` for events with none.
	var ageRating: String?
	/// Only return events the user has favorited.
	var following: Bool?
	/// Only return events in the user's day planner.
	var dayplanner: Bool?
	/// Return events marked as needing a photographer (true) or not (false).
	var needsPhotographer: Bool?
	/// Return events that have a photographer assigned (true), or events that need one but have none (false).
	var hasPhotographer: Bool?
}

/// Filter and paging for the photographer coverage report.
///
/// Required by (as URL query): `GET /api/v3/events/photographerreport`
public struct PhotographerReportQuery: Content, PaginatedQuery {
	/// Only include events on this day of the cruise. Embarkation day is day 1.
	var cruiseday: Int?
	/// The index of the first row to return.
	var start: Int?
	/// The maximum number of rows to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
}

/// Filter for the photographer coverage report download.
///
/// Required by (as URL query): `GET /api/v3/events/photographerreport/download`
public struct PhotographerReportDownloadQuery: Content {
	/// Only include events on this day of the cruise. Embarkation day is day 1.
	var cruiseday: Int?
}

/// Filters and paging for the photostream.
///
/// Required by (as URL query): `GET /api/v3/photostream`
///
/// At most one of `eventID`, `locationName`, and `byUser` may be given. `start` and `limit` are only honored for
/// moderators, who get 30 results by default; everyone else always gets the latest 30.
public struct PhotostreamQuery: Content, PaginatedQuery, Sendable {
	/// The index of the first photo to return.
	var start: Int? = nil
	/// The maximum number of photos to return.
	var limit: Int? = nil
	/// Only return photos tagged with this event.
	var eventID: UUID? = nil
	/// Only return photos tagged with this location name.
	var locationName: String? = nil
	/// Only return photos uploaded by this user.
	var byUser: UUID? = nil
}

/// Search and paging for lists of performers.
///
/// Required by (as URL query):
/// * `GET /api/v3/performer/official`
/// * `GET /api/v3/performer/shadow`
///
/// `limit` defaults to 50 for official performers and 100 for shadow performers.
public struct PerformerListQuery: Content, PaginatedQuery {
	/// Full-text search across name, organization, title, and bio.
	var search: String?
	/// Offset from the start of the results.
	var start: Int?
	/// The maximum number of performers to return. Clamped to a max value set in Settings.
	var limit: Int?
}

/// Options for comparing an uploaded performer list against the database.
///
/// Required by (as URL query): `GET /api/v3/admin/performer/bulk/verify`
public struct BulkPerformerVerifyQuery: Content {
	/// Show the changes an overwrite-mode apply would make instead of a merge-mode one.
	var overwrite: Bool?
}

/// Options for applying an uploaded performer list.
///
/// Required by (as URL query): `POST /api/v3/admin/performer/bulk/apply`
public struct BulkPerformerApplyQuery: Content {
	/// Replace every profile field with the upload's, instead of merging.
	var overwrite: Bool?
	/// Delete performers not in the upload.
	var processDeletes: Bool?
	/// Update existing performers. Defaults to true.
	var processUpdates: Bool?
	/// Link performers to events. Defaults to true.
	var linkEvents: Bool?
}

/// Platforms accepted by the client app list filter.
public enum ClientAppPlatformFilter: String, Codable, CaseIterable, Sendable {
	/// Every app, regardless of platform.
	case all
	case web
	case ios
	case android
	case other
}

/// Platform filter for the client app list.
///
/// Required by (as URL query): `GET /api/v3/admin/clients`
public struct ClientAppListQuery: Content {
	/// Only return apps available on this platform. Omitting it is the same as `all`.
	var platform: ClientAppPlatformFilter?
}

/// Cruise day shift for comparing daily themes against the schedule.
///
/// Required by (as URL query): `GET /api/v3/admin/dailytheme/schedule/verify`
public struct DailyThemeScheduleQuery: Content {
	/// Added to each theme's computed cruise day; useful for testing outside the cruise week. Defaults to 0.
	var cruiseDayOffset: Int?
}

/// Options for applying schedule theme days to the daily themes.
///
/// Required by (as URL query): `POST /api/v3/admin/dailytheme/schedule/apply`
public struct DailyThemeScheduleApplyQuery: Content {
	/// Don't create themes.
	var skipNew: Bool?
	/// Don't modify existing themes.
	var skipDiff: Bool?
	/// Don't delete themes.
	var skipDelete: Bool?
	/// Added to each theme's computed cruise day. Defaults to 0.
	var cruiseDayOffset: Int?
}

/// Filters and paging for the audit log.
///
/// Required by (as URL query): `GET /api/v3/admin/auditlog`
///
/// An unknown `type` value is rejected.
public struct AuditLogQuery: Content, PaginatedQuery {
	/// Only entries at or after this time, as an ISO 8601 date.
	var since: Date?
	/// Only entries before this time, as an ISO 8601 date.
	var until: Date?
	/// Only entries of these `AuditEventType`s. Repeat the key for several.
	var type: [AuditEventType]?
	/// The index of the first entry to return.
	var start: Int?
	/// The maximum number of entries to return. Defaults to 50, up to 200.
	var limit: Int?
}

/// Options for applying a staged schedule update.
///
/// Required by (as URL query): `POST /api/v3/admin/schedule/update/apply`
public struct ScheduleChangeApplyQuery: Content {
	/// Delete events that are no longer in the schedule.
	var processDeletes: Bool?
	/// Create forum posts announcing changes.
	var forumPosts: Bool?
}

/// Status filter and paging for Community Support reports.
///
/// Required by (as URL query): `GET /api/v3/communitysupport/reports`
///
/// An unknown status is rejected.
public struct CommunitySupportReportsQuery: Content, PaginatedQuery {
	/// Only reports with these statuses: `new`, `inProgress`, `resolved`, or `infoOnly`. Repeat the key for several.
	var status: [CommunitySupportReportStatus]?
	/// The index of the first report to return.
	var start: Int?
	/// The maximum number of reports to return. Defaults to 50, up to 200.
	var limit: Int?
}

/// Whether to download a daily report's HTML as a file.
///
/// Required by (as URL query): `GET /api/v3/admin/dailyreport/ID/html`
public struct DailyReportHTMLQuery: Content {
	/// Send the page as a file attachment instead of displaying it.
	var download: Bool?
}

/// Room filter for the event feedback event list.
///
/// Required by (as URL query): `GET /api/v3/feedback/eventlist`
public struct EventListFeedbackQuery: Content {
	/// If present, fills in the `matchingRoom` member of the response with events whose room name starts with this string.
	var room: String?
}

/// The text to render as a QR code.
///
/// Required by (as URL query): `GET /api/v3/image/qrcode`
public struct QRCodeQuery: Content {
	/// The string to encode. Required; the request is rejected without it.
	var string: String?
}

/// Which groups of changes to leave out when applying a venue list update from Sched.
///
/// Required by (as URL query): `POST /api/v3/admin/locations/sched/apply`
public struct LocationSchedApplyQuery: Content {
	/// Don't create locations for new Sched venues.
	var skipNew: Bool?
	/// Don't update locations whose name or address changed in Sched.
	var skipDiff: Bool?
	/// Don't delete locations Sched no longer lists.
	var skipDelete: Bool?
}
