import Vapor

// URL query parameters read by the web UI's own pages. These aren't part of the API contract, so they live apart
// from QueryStructs.swift. Pages that pass their query through to the API reuse the API's query structs instead.
// A value that cannot be parsed is rejected with a 400, as for the API.

/// A single free-text `search` parameter.
struct SiteSearchQuery: Content {
	var search: String?
}

/// Day selection for the day planner page.
struct SiteDayPlannerQuery: Content {
	var cruiseday: Int?
}

/// Search, favorites, and history search for the karaoke page.
struct SiteKaraokePageQuery: Content {
	var search: String?
	var favorite: Bool?
	var searchhistory: String?
}

/// Prefill values for the new seamail page.
struct SiteSeamailCreateQuery: Content {
	var withuser: UUID?
	var withsubject: String?
}

/// Selects the page of a forum thread that contains the given post.
struct SiteForumThreadPageQuery: Content {
	var post: Int?
}

/// The `intent` of an edit form.
struct SiteEditIntentQuery: Content {
	var intent: MessagePostContext.EditIntent?
}

/// Deck number for the ship map page.
struct SiteMapQuery: Content {
	var deck: String?
}

/// Whether a text page is shown without its header bar.
struct SiteBoxedQuery: Content {
	var boxed: Bool?
}

/// Event type filter for the audit log page.
struct SiteAuditLogPageQuery: Content {
	var type: String?
}

/// Sources to prefill the performer form from.
struct SitePerformerFormQuery: Content {
	var performer: UUID?
	var performerurl: String?
	var schedurl: String?
}

/// Where the Quartermaster edit form returns to.
struct SiteQuartermasterFromQuery: Content {
	var from: String?
}

/// The category the Quartermaster create form preselects.
struct SiteQuartermasterCategoryQuery: Content {
	var category: QuartermasterCategory?
}

/// Status filter for the Community Support reports page.
struct SiteCommunitySupportStatusQuery: Content {
	/// The status filter form submits an empty value for "All statuses".
	var status: String?
	var start: Int?
	var limit: Int?
}

/// Filters for the event feedback reports page.
struct SiteEventFeedbackFilterQuery: Content {
	var location: String?
	var userid: String?
}

/// Selects a privileged mailbox to act as on the site's Seamail and chat pages.
struct SiteForUserQuery: Content {
	var foruser: String?
}

extension Request {
	/// The `foruser` URL query parameter naming a privileged mailbox, if any. Throws a 400 if the query can't be decoded.
	var forUser: String? {
		get throws {
			return try decodeQuery(SiteForUserQuery.self).foruser
		}
	}
}
