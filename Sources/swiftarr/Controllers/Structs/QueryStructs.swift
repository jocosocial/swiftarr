import Vapor

// Structs describing URL query parameters. Handlers decode these with `Request.decodeQuery(_:)`, so each struct
// is the contract for the parameters its routes accept. Decoding is lenient: a value that can't be parsed as its
// field's type is treated as if the parameter were absent, unless a type's doc comment says otherwise.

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
/// The two are mutually exclusive: if both are present, `beforedate` is used. A value that isn't a number is ignored.
public struct ForumCategoryForumsQuery: Content, PaginatedQuery {
	/// How to sort the forums.
	var sort: ForumSort?
	/// Overrides the default direction for the chosen sort.
	var order: SortDirection?
	/// The index into the sorted list of forums to start returning results. 0 for the first item, which is the default.
	var start: Int?
	/// The max number of entries to return. Defaults to 50. Clamped to a max value set in Settings.
	var limit: Int?
	/// Only return threads before this time, given as seconds since 1970 (fractions allowed).
	var beforedate: String?
	/// Only return threads after this time, given as seconds since 1970 (fractions allowed).
	var afterdate: String?
}

/// Filters, sorting, and paging for searching forums across all categories the user can access.
///
/// Required by (as URL query): `GET /api/v3/forum/search`
///
/// At least one of `search`, `category`, `creatorself`, `creator`, `creatorid`, `favorite`, `mute`, `searchposts`,
/// `unread`, or `posted` must be given; a request with none of them is rejected. `search` and `searchposts` must not be
/// empty if present. Unlike most query types, a malformed `start`, `limit`, boolean, UUID, or `creator` value is
/// rejected rather than ignored. Results are sorted by most recent post time unless `sort` says otherwise.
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
	/// How to sort the forums. `event` is treated as `update`.
	var sort: ForumSort?
	/// Overrides the default direction for the chosen sort.
	var order: SortDirection?
}

/// Category filter, sorting, and paging for lists of the current user's forums.
///
/// Required by (as URL query):
/// * `GET /api/v3/forum/owner`
/// * `GET /api/v3/forum/favorites`
/// * `GET /api/v3/forum/mutes`
/// * `GET /api/v3/forum/unread`
///
/// `sort` accepts `create`, `update`, and `title`; any other value falls back to the route's default sort, which is
/// `title` for `owner` and `update` for the others.
public struct ForumListQuery: Content, PaginatedQuery {
	/// Limit results to forums in this category.
	var cat: UUID?
	/// How to sort the forums.
	var sort: ForumSort?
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
/// precedence over `mentionname`, which takes precedence over `mentionself`. A `mentionid` that isn't a valid UUID or
/// doesn't match a user is skipped in favor of the next one. `mentionname` does not check that the name matches a user.
///
/// `bookmarked`, `ownreacts`, and `mentionself` are only set by the exact value `true`. `byself` also accepts `1`, `on`,
/// and a bare `?byself`.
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
	var category: String?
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

/// Filters and paging for lists of LFGs, Seamails, and Private Events.
///
/// Required by (as URL query):
/// * `GET /api/v3/fez/open`
/// * `GET /api/v3/fez/joined`
/// * `GET /api/v3/fez/owner`
/// * `GET /api/v3/fez/former`
/// * `GET /api/v3/personalevents`
///
/// Routes only use the parameters that make sense for them; the rest are ignored. A malformed value for any parameter
/// other than `cruiseday` is rejected. `type` and `excludetype` take `FezType` strings (see `GET /api/v3/fez/types`);
/// `type` takes precedence if both are given. `lfgtypes` is shorthand for adding all the LFG types to `type` (when true)
/// or `excludetype` (when false). `hidePast` defaults to true for `open` and false elsewhere.
///
/// Array parameters repeat the key (`?type=a&type=b`).
public struct FezListQuery: Content, PaginatedQuery {
	/// Only return chats of these types.
	var type: [String] = []
	/// Don't return chats of these types.
	var excludetype: [String] = []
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
	/// Only return chats occurring on this day of the cruise. Embarkation day is day 0. A non-numeric value is ignored.
	var cruiseday: Int?
	/// Only return chats whose title, info, or any post contains this string.
	var search: String?
	/// Hide chats that started more than one hour in the past.
	var hidePast: Bool?
	/// Only return the chat with this ID.
	var matchID: UUID?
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

/// Selects a privileged mailbox to act as.
///
/// Required by (as URL query): any `/api/v3/fez/*` route that reads or writes Seamail, such as `GET /api/v3/fez/joined`
public struct ForUserQuery: Content {
	/// Moderators and above can name a pseudo-account (such as the moderator or twitarrteam mailbox) to access its Seamail.
	var foruser: String?
}

/// Filters for the user's Private Events.
///
/// Required by (as URL query): `GET /api/v3/personalevents`
///
/// `owned` and `joined` are mutually exclusive. Also accepts the parameters of `FezListQuery`.
public struct PersonalEventListQuery: Content {
	/// Only return events on this day of the cruise.
	var cruiseday: Int?
	/// Only return events whose title or description contains this string.
	var search: String?
	/// Only return events the user created.
	var owned: Bool?
	/// Only return events the user joined.
	var joined: Bool?
}
