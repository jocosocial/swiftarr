import FluentSQL
import LeafKit
import Vapor
import RegexBuilder
import SwiftSoup

struct PerformersListContext: Encodable {
	var trunk: TrunkContext
	var performers: PerformerResponseData
	var searchText: String
	var paginator: PaginatorContext
	var officialPerformers: Bool
	var titleString: String

	init(_ req: Request, performers: PerformerResponseData, official: Bool) throws {
		trunk = .init(req, title: "Performers", tab: .home)
		self.performers = performers
		searchText = try req.decodeQuery(SiteSearchQuery.self).search ?? ""
		let limit = performers.paginator.limit
		paginator = .init(performers.paginator) { pageIndex in
			"/boardgames?start=\(pageIndex * limit)&limit=\(limit)"
		}
		self.officialPerformers = official
		self.titleString = official ? "JoCo Performers" : "Shadow Cruise Event Organizers"
	}
}

struct PerformerContext: Encodable {
	var trunk: TrunkContext
	var performer: PerformerData

	init(_ req: Request, performer: PerformerData) throws {
		trunk = .init(req, title: "Performer", tab: .home)
		self.performer = performer
	}
}

struct ManagePerformersContext: Encodable {
	struct ManagePerformerRow: Encodable {
		var id: UUID
		var name: String
		var photo: String?
		var isOfficialPerformer: Bool
	}

	var trunk: TrunkContext
	var performers: [ManagePerformerRow]

	init(_ req: Request, performers: [PerformerHeaderData]) throws {
		trunk = .init(req, title: "Manage Performers", tab: .events)
		self.performers = performers.compactMap { performer in
			guard let id = performer.id else {
				return nil
			}
			return ManagePerformerRow(
				id: id,
				name: performer.name,
				photo: performer.photo,
				isOfficialPerformer: performer.isOfficialPerformer
			)
		}.sorted { lhs, rhs in
			lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
		}
	}
}

// Form data from the Add/Update Event Organizer and Add/Update Performer form
fileprivate struct AddPerformerFormContent: Codable {
	var performerID: UUID?		// non-nil if editing an existing performer
	var eventUID: String?			// non-nil if we're linking this performer to this event
	var name: String
	var pronouns: String?
	var photoURL: String?
	var photo: Data?
	var serverPhoto: String?
	var org: String?
	var title: String?
	var bio: String?
	var website: String?
	var facebookURL: String?
	var xURL: String?
	var instagramURL: String?
	var youtubeURL: String?
	var yearsAttended: String?
	var alternativeNames: String?
	var isOfficialPerformer: Bool?
}


struct SitePerformerController: SiteControllerUtils {
	func registerRoutes(_ app: Application) throws {
	
		let globalRoutes = getOpenRoutes(app, feature: .performers)
		globalRoutes.get("performers", use: officialPerformersPageHandler).setUsedForPreregistration()
		globalRoutes.get("performer", performerIDParam, use: performerPageHandler).setUsedForPreregistration()
		globalRoutes.get("performers", "shadow", use: shadowPerformersPageHandler).setUsedForPreregistration()

		let privateRoutes = getPrivateRoutes(app, feature: .performers)
		privateRoutes.get("performer", "shadow", "addtoevent", eventIDParam, use: addEventOrganizer).setUsedForPreregistration()
		privateRoutes.post("performer", "shadow", "add", eventIDParam, use: postAddEventOrganizer).setUsedForPreregistration()
		privateRoutes.get("performer", "shadow", "self", use: editSelfPerformer).setUsedForPreregistration()
		privateRoutes.post("performer", "shadow", "self", use: postEditSelfPerformer).setUsedForPreregistration()
		privateRoutes.post("performer", "self", "delete", use: selfPerformerDeleteHandler).setUsedForPreregistration()

		let ttRoutes = getPrivateRoutes(app, feature: .performers, minAccess: .twitarrteam)
		ttRoutes.get("admin", "performer", "root", use: getPerformersRoot)
		ttRoutes.get("admin", "performer", "manage", use: managePerformersPage)
		ttRoutes.get("admin", "performer", "add", use: upsertPerformer)
		ttRoutes.post("admin", "performer", "add", use: postUpsertPerformer)
		ttRoutes.post("admin", "performer", performerIDParam, "delete", use: performerDeleteHandler)
		ttRoutes.get("admin", "performer", "event", eventIDParam, use: eventPerformersPage)
		ttRoutes.post("admin", "performer", performerIDParam, "event", eventIDParam, "link", use: linkPerformerToEventHandler)
		ttRoutes.post("admin", "performer", performerIDParam, "event", eventIDParam, "unlink", use: unlinkPerformerFromEventHandler)
		
		ttRoutes.get("admin", "performer", "link", use: linkPerformersPage)
		ttRoutes.post("admin", "performer", "link", "upload", use: postLinkPerformersUpload)
		ttRoutes.get("admin", "performer", "link", "verify", use: showLinkPerformersVerifyResults)
		ttRoutes.post("admin", "performer", "link", "apply", use: postLinkPerformersApply)

		ttRoutes.get("admin", "performer", "bulk", use: bulkAddPerformersPage)
		ttRoutes.post("admin", "performer", "bulk", "fetch", use: postBulkFetchPerformers)
		ttRoutes.get("admin", "performer", "bulk", "verify", use: bulkAddVerifyPage)
		ttRoutes.post("admin", "performer", "bulk", "apply", use: postBulkApplyPerformers)
		ttRoutes.get("admin", "performer", "bulk", "complete", use: bulkAddCompletePage)
	}
	
	/// `GET /performers`
	///
	/// Returns a list of Official Performers matching the query. Pageable.
	///
	/// Query Parameters:
	/// - search=STRING		Filter only performers whose title that match the given string.
	/// - start=INT
	/// - limit=INT
	func officialPerformersPageHandler(_ req: Request) async throws -> View {
		let response = try await apiQuery(req, endpoint: "/performer/official")
		let performers = try response.content.decode(PerformerResponseData.self)
		let context = try PerformersListContext(req, performers: performers, official: true)
		return try await req.view.render("Performers/list", context)
	}
	
	/// `GET /performers/shadow`
	///
	/// Returns a list of Shadow Event Performers matching the query. Pageable. This route MAY OR MAY NOT end up being viewable by all users,
	/// but WILL need to be available to mods to access for moderation purposes.
	///
	/// Query Parameters:
	/// - search=STRING		Filter only performers whose title that match the given string.
	/// - start=INT
	/// - limit=INT
	func shadowPerformersPageHandler(_ req: Request) async throws -> View {
		let response = try await apiQuery(req, endpoint: "/performer/shadow")
		let performers = try response.content.decode(PerformerResponseData.self)
		let context = try PerformersListContext(req, performers: performers, official: false)
		return try await req.view.render("Performers/list", context)
	}
	
	/// `GET /performer/:performer_ID`
	///
	/// Shows the Bio page for the indicated performer.
	func performerPageHandler(_ req: Request) async throws -> View {
		guard let performerID = req.parameters.get(performerIDParam.paramString, as: UUID.self) else {
			throw Abort(.badRequest, reason: "Request parameter identifying Performer is missing.")
		}
		let response = try await apiQuery(req, endpoint: "/performer/\(performerID)")
		let performer = try response.content.decode(PerformerData.self)
		let context = try PerformerContext(req, performer: performer)
		return try await req.view.render("Performers/bio", context)
	}
	
	// `GET /performer/shadow/addtoevent/:event_id`
	//
	// Shows a form that lets a user fill in a Performer profle for themselves, and marks themselves as the organizer/performer/speaker
	// for the given event.
	func addEventOrganizer(_ req: Request) async throws -> View {
		guard let eventID = req.parameters.get(eventIDParam.paramString, as: UUID.self) else {
			throw Abort(.badRequest, reason: "Missing event ID parameter.")
		}
		let event = try await apiQuery(req, endpoint: "/events/\(eventID)").content.decode(EventData.self)
		if !["Shadow Event", "Workshop"].contains(event.eventType) {
			throw Abort(.badRequest, reason: "The referenced event is not a Shadow Event; you can't use this form to modify it.")
		}
		let performer = try await apiQuery(req, endpoint: "/performer/self").content.decode(PerformerData.self)
		let ctx = try AddOrganizerPageContext(req, performer: performer, event: event)
		return try await req.view.render("Performers/addOrganizer", ctx)
	}
	
	// Context for the organizer bio form. `event` is nil when the bio is being created without an event.
	struct AddOrganizerPageContext: Encodable {
		var trunk: TrunkContext
		var performer: PerformerData
		var event: EventData?
		var formAction: String
		var deleteAction: String?
		var alreadyAttached: Bool		// TRUE if this performer is already attached to this event
		var successURL: String
		
		init(_ req: Request, performer: PerformerData, event: EventData?) throws {
			trunk = .init(req, title: "Add/Modify Event Organizer", tab: .events)
			self.performer = performer
			self.event = event
			if let event = event {
				self.formAction = "/performer/shadow/add/\(event.eventID)"
				self.successURL = "/events"
			}
			else {
				self.formAction = "/performer/shadow/self"
				self.successURL = "/"
			}
			if let _ = performer.header.id {
				self.deleteAction = "/performer/self/delete"
				alreadyAttached = event.map { event in performer.events.contains { $0.eventID == event.eventID } } ?? false
			}
			else {
				alreadyAttached = false
			}
		}
	}
	
	// `GET /performer/shadow/self`
	//
	// Shows the organizer bio form for users with the performerselfeditor role, without attaching the bio to an event. TwitarrTeam
	// can attach the bio to an event afterwards.
	func editSelfPerformer(_ req: Request) async throws -> View {
		guard let cacheUser = req.auth.get(UserCacheData.self), (cacheUser.userRoles.contains(.performerselfeditor) || cacheUser.accessLevel.hasAccess(.twitarrteam)) else {
			throw Abort(.forbidden, reason: "You need the Shadow Event Performer role or TwitarrTeam access to create a bio without an event.")
		}
		let performer = try await apiQuery(req, endpoint: "/performer/self").content.decode(PerformerData.self)
		let ctx = try AddOrganizerPageContext(req, performer: performer, event: nil)
		return try await req.view.render("Performers/addOrganizer", ctx)
	}
	
	// `POST /performer/shadow/add/:event_id`
	//
	func postAddEventOrganizer(_ req: Request) async throws -> HTTPStatus {
		guard let eventID = req.parameters.get(eventIDParam.paramString, as: UUID.self) else {
			throw Abort(.badRequest, reason: "Missing event ID parameter.")
		}
		let uploadData = try await shadowPerformerUploadData(from: req)
		try await apiQuery(req, endpoint: "/performer/forevent/\(eventID)", method: .POST, encodeContent: uploadData)
		return .ok
	}
	
	// `POST /performer/shadow/self`
	//
	func postEditSelfPerformer(_ req: Request) async throws -> HTTPStatus {
		let uploadData = try await shadowPerformerUploadData(from: req)
		try await apiQuery(req, endpoint: "/performer/self", method: .POST, encodeContent: uploadData)
		return .ok
	}
	
	// Builds API upload data for a shadow event organizer's bio from the organizer form.
	fileprivate func shadowPerformerUploadData(from req: Request) async throws -> PerformerUploadData {
		let postStruct = try req.content.decode(AddPerformerFormContent.self)
		var photoData: Data?
		var serverPhotoName: String? = nil
		if let data = postStruct.photo, !data.isEmpty {
			photoData = data
		}
		else if let photoURL = postStruct.photoURL, !photoURL.isEmpty {
			// Some browser safety configurations (Chrome's defaults?) won't let JS get image data from an image dropped from another
			// server, but will let JS get the URL of the drag and drop image. Since this is an issue that only affects browser clients
			// it's probably better to handle this in the front end.
			let response = try await req.client.send(.GET, to: URI(string: photoURL))
			if let body = response.body {
				photoData = Data(buffer: body)
			}
		} else {
			serverPhotoName = postStruct.serverPhoto
		}
		return PerformerUploadData(form: postStruct, photo:  ImageUploadData(filename: serverPhotoName, image: photoData), 
				overrideIsOfficial: false)
	}

	// `POST /performer/self/delete`
	//
	func selfPerformerDeleteHandler(_ req: Request) async throws -> HTTPStatus {
		let response = try await apiQuery(req, endpoint: "/performer/self", method: .DELETE)
		return response.status
	}
	
	// MARK:  TT Routes
	
	// `GET /admin/performer/root`
	//
	func getPerformersRoot(_ req: Request) async throws -> View {
		struct PerformerPageContext: Encodable {
			var trunk: TrunkContext
			
			init(_ req: Request) throws {
				trunk = .init(req, title: "Performers Admin Page", tab: .events)
			}
		}
		let ctx = try PerformerPageContext(req)
		return try await req.view.render("Performers/adminRoot", ctx)
	}

	// `GET /admin/performer/manage`
	//
	// Shows a list of official and shadow performers for multi-select bulk deletion.
	func managePerformersPage(_ req: Request) async throws -> View {
		let officialResponse = try await apiQuery(req, endpoint: "/performer/official?start=0&limit=200")
		let shadowResponse = try await apiQuery(req, endpoint: "/performer/shadow?start=0&limit=200")
		let officialPerformers = try officialResponse.content.decode(PerformerResponseData.self).performers
		let shadowPerformers = try shadowResponse.content.decode(PerformerResponseData.self).performers
		let ctx = try ManagePerformersContext(req, performers: officialPerformers + shadowPerformers)
		return try await req.view.render("Performers/manage", ctx)
	}
	
	
	// `GET /admin/performer/add`
	//
	// Adds an official performer to the performer list, or edits an existing official or shadow performer.
	// Only TwitarrTeam and above can access.
	// - Parameter performer: UUID. In URL Query. Set if this is an edit of an existing performer.
	// - Parameter performerurl: String. In URL Query. Set if the form should be filled in with data from jococruise.com.
	// - Parameter schedurl: String. In URL Query. Set if the form should be filled in with data from sched.com.
	func upsertPerformer(_ req: Request) async throws -> View {
		var performer: PerformerData?
		var performerImageURL: String?
		let formQuery = try req.decodeQuery(SitePerformerFormQuery.self)
		if let performerID = formQuery.performer {
			performer = try await apiQuery(req, endpoint: "/performer/\(performerID)").content.decode(PerformerData.self)
		}
		else if let performerURL = formQuery.performerurl {
			performer = try await buildPerformerFromURL(performerURL, on: req)
			performerImageURL = performer?.header.photo
			performer?.header.photo = nil
			performer?.header.isOfficialPerformer = true
		}
		else if let schedURL = formQuery.schedurl {
			performer = try await buildPerformerFromSchedURL(schedURL, on: req)
			performerImageURL = performer?.header.photo
			performer?.header.photo = nil
			performer?.header.isOfficialPerformer = true
		}
		else {
			performer = PerformerData()
			performer?.header.isOfficialPerformer = true
		}
		struct AddPerformerPageContext: Encodable {
			var trunk: TrunkContext
			var performer: PerformerData?
			var performerImageURL: String?			// For 3rd party images that should appear on load
			var formAction: String
			var deleteAction: String?
			var attendedYears: [String]
			var alternativeNames: [String]
			
			init(_ req: Request, performer: PerformerData?, image: String?) throws {
				trunk = .init(req, title: "Add/Modify Official Performer Bio", tab: .events)
				self.performer = performer
				self.performerImageURL = image
				self.formAction = "/admin/performer/add"
				if let performerID = performer?.header.id {
					self.deleteAction = "/admin/performer/\(performerID)/delete"
				}
				let currentYear = Settings.shared.cruiseStartDateComponents.year ?? 2026
				var years = performer?.yearsAttended ?? [currentYear]
				if !years.contains(currentYear) {
					years.append(currentYear)
				}
				attendedYears = years.map { String($0) }
				alternativeNames = performer?.alternativeNames ?? []
			}
		}
		let ctx = try AddPerformerPageContext(req, performer: performer, image: performerImageURL)
		return try await req.view.render("Performers/addPerformer", ctx)
	}
	
	// `POST /admin/performer/add`
	//
	// Takes the HTML form for adding/updating a performer, sends it to the API layer.
	// Only TwitarrTeam and above can access.
	func postUpsertPerformer(_ req: Request) async throws -> HTTPStatus {
		let postStruct = try req.content.decode(AddPerformerFormContent.self)
		var photoData: Data?
		var serverPhotoName: String? = nil
		if let data = postStruct.photo, !data.isEmpty {
			photoData = data
		}
		else if let photoURL = postStruct.photoURL, !photoURL.isEmpty {
			// Some browser safety configurations (Chrome's defaults?) won't let JS get image data from an image dropped from another
			// server, but will let JS get the URL of the drag and drop image. Since this is an issue that only affects browser clients
			// it's probably better to handle this in the front end.
			let response = try await req.client.send(.GET, to: URI(string: photoURL))
			if let body = response.body {
				photoData = Data(buffer: body)
			}
		} else {
			serverPhotoName = postStruct.serverPhoto
		}
		let uploadData = PerformerUploadData(form: postStruct, photo:  ImageUploadData(filename: serverPhotoName, image: photoData))
		try await apiQuery(req, endpoint: "/admin/performer/upsert", method: .POST, encodeContent: uploadData)
		return .ok
	}

	// `GET /admin/performer/link`
	//
	// Starts the flow for uploading and parsing an Excel spreadsheet that contains info on which performers are playing at which
	// events. This page has the upload form.
	func linkPerformersPage(_ req: Request) async throws -> View {
		struct LinkPerformersPageContext: Encodable {
			var trunk: TrunkContext
			var formAction: String
			
			init(_ req: Request) throws {
				trunk = .init(req, title: "Link Performers To Events", tab: .events)
				self.formAction = "/admin/performer/link/upload"
			}
		}
		let ctx = try LinkPerformersPageContext(req)
		return try await req.view.render("Performers/bulkLink", ctx)
	}

	// `POST /admin/performer/link/upload`
	//
	// Takes a file upload containing an XLSX spreadsheet.
	func postLinkPerformersUpload(_ req: Request) async throws -> HTTPStatus {
		struct XLSXFileUploadData: Content {
			var performerlinks: Data
		}
		let spreadsheet = try req.content.decode(XLSXFileUploadData.self)
		try await apiQuery(req, endpoint: "/admin/performer/link/upload", method: .POST, encodeContent: spreadsheet.performerlinks)
		return .ok
	}
	
	// GET /admin/performer/link/verify
	//
	// Displays a page showing the schedule changes that will happen when the (saved) uploaded schedule is applied.
	// We diff the existing schedule with the new update, and display the adds, deletes, and modified events for review.
	// This page also has a form where the user can approve the changes to apply them to the db.
	func showLinkPerformersVerifyResults(_ req: Request) async throws -> View {
		let response = try await apiQuery(req, endpoint: "/admin/performer/link/verify")
		let validationData = try response.content.decode(EventPerformerValidationData.self)

		struct PerformerLinkValidationContext: Encodable {
			var trunk: TrunkContext
			var diff: EventPerformerValidationData

			init(_ req: Request, validationData: EventPerformerValidationData) throws {
				trunk = .init(req, title: "Verify Schedule Changes", tab: .admin)
				self.diff = validationData
			}
		}
		let ctx = try PerformerLinkValidationContext(req, validationData: validationData)
		return try await req.view.render("Performers/bulkLinkVerify", ctx)
	}


	// POST /admin/performer/link/apply
	//
	// Applies the performer/event link changes.
	func postLinkPerformersApply(_ req: Request) async throws -> HTTPStatus {
		try await apiQuery(req, endpoint: "/admin/performer/link/apply", method: .POST)
		return .ok
	}

	// `POST /performer/:performer_ID/delete`
	//
	func performerDeleteHandler(_ req: Request) async throws -> HTTPStatus {
		guard let performerID = req.parameters.get(performerIDParam.paramString, as: UUID.self) else {
			throw Abort(.badRequest, reason: "Request parameter identifying Performer is missing.")
		}
		let response = try await apiQuery(req, endpoint: "/admin/performer/\(performerID)", method: .DELETE)
		return response.status
	}

	// `GET /admin/performer/event/:event_ID`
	//
	// Shows the performers linked to an event, with controls to link or unlink performers by hand.
	func eventPerformersPage(_ req: Request) async throws -> View {
		guard let eventID = req.parameters.get(eventIDParam.paramString, as: UUID.self) else {
			throw Abort(.badRequest, reason: "Missing event ID parameter.")
		}
		let event = try await apiQuery(req, endpoint: "/events/\(eventID)").content.decode(EventData.self)
		let officialResponse = try await apiQuery(req, endpoint: "/performer/official?start=0&limit=200")
		let shadowResponse = try await apiQuery(req, endpoint: "/performer/shadow?start=0&limit=200")
		let officialPerformers = try officialResponse.content.decode(PerformerResponseData.self).performers
		let shadowPerformers = try shadowResponse.content.decode(PerformerResponseData.self).performers
		struct EventPerformersContext: Encodable {
			var trunk: TrunkContext
			var event: EventData
			var officialChoices: [PerformerHeaderData]
			var shadowChoices: [PerformerHeaderData]

			init(_ req: Request, event: EventData, official: [PerformerHeaderData], shadow: [PerformerHeaderData]) {
				trunk = .init(req, title: "Event Performers", tab: .events)
				self.event = event
				let linkedIDs = Set(event.performers.compactMap { $0.id })
				func available(_ list: [PerformerHeaderData]) -> [PerformerHeaderData] {
					list.filter { performer in performer.id.map { !linkedIDs.contains($0) } ?? false }
							.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
				}
				officialChoices = available(official)
				shadowChoices = available(shadow)
			}
		}
		let ctx = EventPerformersContext(req, event: event, official: officialPerformers, shadow: shadowPerformers)
		return try await req.view.render("Performers/eventPerformers", ctx)
	}

	// `POST /admin/performer/:performer_ID/event/:event_ID/link`
	//
	func linkPerformerToEventHandler(_ req: Request) async throws -> HTTPStatus {
		guard let performerID = req.parameters.get(performerIDParam.paramString, as: UUID.self),
				let eventID = req.parameters.get(eventIDParam.paramString, as: UUID.self) else {
			throw Abort(.badRequest, reason: "Request parameters identifying Performer and Event are missing.")
		}
		let response = try await apiQuery(req, endpoint: "/admin/performer/\(performerID)/event/\(eventID)", method: .POST)
		return response.status
	}

	// `POST /admin/performer/:performer_ID/event/:event_ID/unlink`
	//
	func unlinkPerformerFromEventHandler(_ req: Request) async throws -> HTTPStatus {
		guard let performerID = req.parameters.get(performerIDParam.paramString, as: UUID.self),
				let eventID = req.parameters.get(eventIDParam.paramString, as: UUID.self) else {
			throw Abort(.badRequest, reason: "Request parameters identifying Performer and Event are missing.")
		}
		let response = try await apiQuery(req, endpoint: "/admin/performer/\(performerID)/event/\(eventID)", method: .DELETE)
		return response.status
	}

// MARK: Bulk Add Performers

	// `GET /admin/performer/bulk`
	//
	// Shows the landing page for bulk performer import. Offers two options: import from file (stub) and import from URL.
	func bulkAddPerformersPage(_ req: Request) async throws -> View {
		struct BulkAddPerformersPageContext: Encodable {
			var trunk: TrunkContext
			var defaultURL: String
			var defaultSchedURL: String
			/// TRUE if the server has a Sched API key, so Sched speakers can come from the API instead of scraping.
			var schedAPIAvailable: Bool

			init(_ req: Request) throws {
				trunk = .init(req, title: "Bulk Add Performers", tab: .admin)
				defaultURL = "https://jococruise.com/2026guests/"
				defaultSchedURL = Settings.shared.schedSpeakersURL
				schedAPIAvailable = !Settings.shared.schedApiKey.isEmpty
			}
		}
		let ctx = try BulkAddPerformersPageContext(req)
		return try await req.view.render("Performers/bulkAdd", ctx)
	}

	// `POST /admin/performer/bulk/fetch`
	//
	// Fetches the performer listing page at the given URL, scrapes all linked performer pages,
	// and uploads the scraped data to the API for storage. On success, the browser navigates to the verify page.
	// For the "schedapi" source, the API fetches and stages the speakers from the Sched API instead.
	func postBulkFetchPerformers(_ req: Request) async throws -> HTTPStatus {
		struct BulkFetchFormData: Content {
			var sourceURL: String
			var source: String?
			var sampleOnly: Bool?
		}
		if (try? req.content.get(String.self, at: "source")) == "schedapi" {
			try await apiQuery(req, endpoint: "/admin/performer/bulk/sched/fetch", method: .POST)
			return .ok
		}
		let formData = try req.content.decode(BulkFetchFormData.self)
		let sampleOnly = formData.sampleOnly ?? false
		let performers: [PerformerData]
		if formData.source == "sched" {
			performers = try await buildPerformersFromSchedListingPage(formData.sourceURL, sampleOnly: sampleOnly, on: req)
		}
		else {
			performers = try await buildPerformersFromListingPage(formData.sourceURL, sampleOnly: sampleOnly, on: req)
		}
		guard !performers.isEmpty else {
			throw Abort(.badRequest, reason: "No performers were scraped from the provided source URL.")
		}
		try await apiQuery(req, endpoint: "/admin/performer/bulk/upload", method: .POST, encodeContent: performers)
		return .ok
	}

	// `GET /admin/performer/bulk/verify`
	//
	// Calls the API verify endpoint and renders the diff page showing new, updated, unchanged, and not-in-source performers.
	// `?overwrite=true` shows the diff for an overwrite-mode apply instead of the default merge mode.
	func bulkAddVerifyPage(_ req: Request) async throws -> View {
		let overwrite = try req.decodeQuery(BulkPerformerVerifyQuery.self, flags: ["overwrite": .trueIgnoringCase]).overwrite == true
		let response = try await apiQuery(req, endpoint: "/admin/performer/bulk/verify\(overwrite ? "?overwrite=true" : "")")
		let differenceData = try response.content.decode(PerformerUpdateDifferenceData.self)

		struct BulkAddVerifyContext: Encodable {
			var trunk: TrunkContext
			var diff: PerformerUpdateDifferenceData
			var overwrite: Bool

			init(_ req: Request, differenceData: PerformerUpdateDifferenceData, overwrite: Bool) throws {
				trunk = .init(req, title: "Verify Performer Import", tab: .admin)
				self.diff = differenceData
				self.overwrite = overwrite
			}
		}
		let ctx = try BulkAddVerifyContext(req, differenceData: differenceData, overwrite: overwrite)
		return try await req.view.render("Performers/bulkAddVerify", ctx)
	}

	// `POST /admin/performer/bulk/apply`
	//
	// Reads checkbox form values and calls the API apply endpoint with the appropriate query parameters.
	// Uses try? for content decoding since the body may be empty when no checkboxes are checked.
	func postBulkApplyPerformers(_ req: Request) async throws -> HTTPStatus {
		let linkEvents = (try? req.content.get(String.self, at: "linkEvents")) == "on"
		let ignoreUpdates = (try? req.content.get(String.self, at: "ignoreUpdates")) == "on"
		let processDeletes = (try? req.content.get(String.self, at: "processDeletes")) == "on"
		let overwrite = (try? req.content.get(String.self, at: "overwrite")) == "true"
		var query = [URLQueryItem]()
		if overwrite {
			query.append(URLQueryItem(name: "overwrite", value: "true"))
		}
		if !linkEvents {
			query.append(URLQueryItem(name: "linkEvents", value: "false"))
		}
		if ignoreUpdates {
			query.append(URLQueryItem(name: "processUpdates", value: "false"))
		}
		if processDeletes {
			query.append(URLQueryItem(name: "processDeletes", value: "true"))
		}
		var components = URLComponents()
		components.queryItems = query
		try await apiQuery(
			req,
			endpoint: "/admin/performer/bulk/apply?\(components.percentEncodedQuery ?? "")",
			method: .POST
		)
		return .ok
	}

	// `GET /admin/performer/bulk/complete`
	//
	// Shows a success page after the bulk performer import has been applied.
	func bulkAddCompletePage(_ req: Request) async throws -> View {
		struct BulkAddCompleteContext: Encodable {
			var trunk: TrunkContext

			init(_ req: Request) throws {
				trunk = .init(req, title: "Performer Import Complete", tab: .admin)
			}
		}
		let ctx = try BulkAddCompleteContext(req)
		return try await req.view.render("Performers/bulkAddComplete", ctx)
	}
}

// Thrown when a scraped site answers with a Cloudflare bot challenge instead of the page.
fileprivate struct ScrapeChallengeError: AbortError {
	var host: String
	var status: HTTPResponseStatus { .badGateway }
	var reason: String {
		"\(host) answered with a Cloudflare bot challenge instead of the page, so it can't be scraped from this server right now."
	}
}

extension SitePerformerController {
	fileprivate var scrapeUserAgent: String {
		"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko)"
	}

	// GETs a page to scrape and returns its HTML. Throws `ScrapeChallengeError` if Cloudflare served a bot challenge
	// instead of the page (it marks those with a `cf-mitigated: challenge` header), and an error for other non-200 responses.
	fileprivate func fetchScrapePage(_ urlString: String, userAgent: String? = nil, on req: Request) async throws -> String {
		var headers = HTTPHeaders()
		if let userAgent {
			headers.add(name: .userAgent, value: userAgent)
		}
		let response = try await req.client.get(URI(string: urlString), headers: headers)
		let host = URL(string: urlString)?.host ?? urlString
		let html = response.body.flatMap { body in body.getString(at: body.readerIndex, length: body.readableBytes) }
		if response.headers.first(name: "cf-mitigated")?.lowercased() == "challenge"
				|| (response.headers.first(name: .server)?.lowercased() == "cloudflare"
					&& html?.contains("<title>Just a moment...</title>") == true) {
			throw ScrapeChallengeError(host: host)
		}
		guard response.status == .ok else {
			throw Abort(.badGateway, reason: "\(host) returned \(response.status.code) for \(urlString).")
		}
		guard let html else {
			throw Abort(.badRequest, reason: "No HTML returned from URL: \(urlString)")
		}
		return html
	}

	// Helper function to check if a URL contains a 4-digit year pattern (e.g., "/2026", "/2027").
	// Used to filter out year-specific navigation links when scraping performer pages.
	fileprivate func containsYearPattern(_ url: String) -> Bool {
		return url.range(of: #"jococruise\.com/\d{4}"#, options: .regularExpression) != nil
	}
	
	// Scrapes the performer listing page at the given URL, finds links to individual performer pages,
	// and scrapes each one using buildPerformerFromURL to get full performer data.
	// Meant to work with the JoCo Cruise guests page (e.g. "https://jococruise.com/2026guests/").
	// Like all scrapers, this code is fragile to changes in the HTML structure of the page being scraped.
	fileprivate func buildPerformersFromListingPage(_ urlString: String, sampleOnly: Bool = false, on req: Request) async throws -> [PerformerData] {
		guard let _ = URL(string: urlString) else {
			throw Abort(.badRequest, reason: "Invalid listing URL: \(urlString)")
		}
		let html = try await fetchScrapePage(urlString, on: req)
		let doc = try SwiftSoup.parse(html)
		// Find all h2 elements that contain a link -- these are the performer entries on the listing page.
		// Each performer name is an <a> tag inside an <h2>, linking to their individual page.
		let headings = try doc.select("h2")
		var performerURLs = [String]()
		for heading in headings {
			if let link = try heading.select("a").first() {
				let href = try link.attr("href")
				// Filter to only jococruise.com links that look like performer pages, not navigation links
				if href.contains("jococruise.com/") && !href.contains("jococruise.com/guests")
						&& !containsYearPattern(href)
						&& !href.contains("book.jococruise.com") {
					performerURLs.append(href)
				}
			}
		}
		guard !performerURLs.isEmpty else {
			throw Abort(.badRequest, reason: "No performer links were found on the listing page at \(urlString). The page format may have changed.")
		}
		req.logger.info("Found \(performerURLs.count) performer URLs on listing page")
		var performers = [PerformerData]()
		for performerURL in performerURLs {
			do {
				var performer = try await buildPerformerFromURL(performerURL, on: req)
				performer.header.isOfficialPerformer = true
				performers.append(performer)
				req.logger.info("Scraped performer: \(performer.header.name)")
				if sampleOnly {
					break
				}
			}
			catch let error as ScrapeChallengeError {
				throw error
			}
			catch {
				req.logger.warning("Failed to scrape performer from \(performerURL): \(error)")
			}
		}
		return performers
	}

	// Scrapes the sched.com speakers directory page at the given URL, finds links to individual speaker pages,
	// and scrapes each one using buildPerformerFromSchedURL to get full performer data.
	// Meant to work with URLs of the form: "https://jococruise2026.sched.com/directory/speakers"
	// Like all scrapers, this code is fragile to changes in the HTML structure of the page being scraped.
	fileprivate func buildPerformersFromSchedListingPage(_ urlString: String, sampleOnly: Bool = false, on req: Request) async throws -> [PerformerData] {
		guard let listingURL = URL(string: urlString) else {
			throw Abort(.badRequest, reason: "Invalid sched listing URL: \(urlString)")
		}
		var rootComponents = URLComponents()
		rootComponents.scheme = listingURL.scheme ?? "https"
		rootComponents.host = listingURL.host
		guard let siteRootURL = rootComponents.url else {
			throw Abort(.badRequest, reason: "Could not derive site root from sched listing URL: \(urlString)")
		}
		let html = try await fetchScrapePage(urlString, userAgent: scrapeUserAgent, on: req)
		let doc = try SwiftSoup.parse(html)
		let avatarLinks = try doc.select("a.sched-avatar")
		guard !avatarLinks.isEmpty else {
			throw Abort(.badRequest, reason: "No speaker links were found on the Sched directory page. Sched may be rate-limiting requests or the page format may have changed.")
		}
		var speakerURLs = [String]()
		for link in avatarLinks {
			let href = try link.attr("href")
			guard !href.isEmpty else { continue }
			if let resolved = URL(string: href, relativeTo: siteRootURL)?.absoluteString {
				speakerURLs.append(resolved)
			}
		}
		req.logger.info("Found \(speakerURLs.count) speaker URLs on sched listing page")
		var performers = [PerformerData]()
		for speakerURL in speakerURLs {
			do {
				var performer = try await buildPerformerFromSchedURL(speakerURL, on: req)
				performer.header.isOfficialPerformer = true
				performers.append(performer)
				req.logger.info("Scraped sched performer: \(performer.header.name)")
				if sampleOnly {
					break
				}
			}
			catch let error as ScrapeChallengeError {
				throw error
			}
			catch {
				req.logger.warning("Failed to scrape sched performer from \(speakerURL): \(error)")
			}
		}
		guard !performers.isEmpty else {
			throw Abort(.badRequest, reason: "Sched returned speaker links, but none of the speaker pages could be scraped.")
		}
		return performers
	}

	// Scrapes the HTML found at the given url, builds a PerformerData out of what it finds.
	// Meant to work with urls of the form: "https://jococruise.com/jonathan-coulton/" 
	// Like all scrapers, this code is fragile to changes in the HTML structure in the page being scraped.
	fileprivate func buildPerformerFromURL(_ urlString: String, on req: Request) async throws -> PerformerData {
		guard let _ = URL(string: urlString) else {
			throw Abort(.badRequest, reason: "Invalid performer URL: \(urlString)")
		}
		let html = try await fetchScrapePage(urlString, on: req)
		var result = PerformerData()
		let doc = try SwiftSoup.parse(html)
		result.youtubeURL = try doc.select("li.et-social-youtube a").first()?.attr("href")
		result.instagramURL = try doc.select("li.et-social-instagram a").first()?.attr("href")
		result.facebookURL = try doc.select("li.et-social-facebook a").first()?.attr("href")
		result.website = try doc.select("li.et-social-google-plus a").first()?.attr("href")
		result.xURL = try doc.select("li.et-social-twitter a").first()?.attr("href")
		result.header.name = try doc.select("div.et_pb_text_0_tb_body div").first()?.text() ?? ""
		result.pronouns = try doc.select("div.et_pb_text_1_tb_body div").first()?.text()
		result.header.photo = try doc.select("div.et_pb_image_0_tb_body img").first()?.attr("src")
		result.yearsAttended = try doc.select("div.et_pb_column_2_tb_body div.et_pb_blurb_description").first()?.text()
				.split(separator: " • ").compactMap( { Int($0) } ) ?? []
		if let bio = try doc.select("div.et_pb_text_2_tb_body div").first() {
			result.bio = try markdown(fromHTML: bio)
		}
		// Clear out any values scraped from the page footer (they're all JoCo links, not specific to this performer)
		if result.youtubeURL == "https://www.youtube.com/jococruise" {
			result.youtubeURL = nil
		}
		if result.instagramURL == "https://www.instagram.com/jococruise/" {
			result.instagramURL = nil
		}
		if result.facebookURL == "https://www.facebook.com/JoCoCruise" {
			result.facebookURL = nil
		}
		return result
	}
	
	// Scrapes a sched.com speaker page at the given URL, builds a PerformerData out of what it finds.
	// Meant to work with URLs of the form: "https://jococruise2026.sched.com/speaker/kate_rubins.29by5qbb"
	// Like all scrapers, this code is fragile to changes in the HTML structure of the page being scraped.
	fileprivate func buildPerformerFromSchedURL(_ urlString: String, on req: Request) async throws -> PerformerData {
		guard let _ = URL(string: urlString) else {
			throw Abort(.badRequest, reason: "Invalid sched.com URL: \(urlString)")
		}
		let html = try await fetchScrapePage(urlString, userAgent: scrapeUserAgent, on: req)
		var result = PerformerData()
		let doc = try SwiftSoup.parse(html)
		result.header.name = try doc.select("h2.user-profile__name").first()?.text() ?? ""
		if let photoSrc = try doc.select("div.user-profile__image img").first()?.attr("src") {
			if photoSrc.hasPrefix("//") {
				result.header.photo = "https:" + photoSrc
			} else {
				result.header.photo = photoSrc
			}
		}
		let company = try doc.select("div.user-profile__company").first()?.text().trimmingCharacters(in: .whitespacesAndNewlines)
		result.organization = company?.isEmpty == true ? nil : company
		let position = try doc.select("div.user-profile__position").first()?.text().trimmingCharacters(in: .whitespacesAndNewlines)
		result.title = position?.isEmpty == true ? nil : position
		result.website = try doc.select("div.user-profile__link a").first()?.attr("href")
		result.xURL = try doc.select("div.social-profile.twitter a").first()?.attr("href")
		result.facebookURL = try doc.select("div.social-profile.facebook a").first()?.attr("href")
		result.instagramURL = try doc.select("div.social-profile.instagram a").first()?.attr("href")
		result.youtubeURL = try doc.select("div.social-profile.youtube a").first()?.attr("href")
		if let bio = try doc.select("div.user-profile__about-content").first() {
			result.bio = try markdown(fromHTML: bio)
		}
		result.scrapedEventRefs = try buildSchedSessionReferences(from: doc)
		req.logger.info("Scraped sched.com performer: '\(result.header.name)', photo: \(result.header.photo ?? "nil")")
		return result
	}

	fileprivate func buildSchedSessionReferences(from doc: Document) throws -> [ScrapedPerformerEventReferenceData] {
		guard let sessionsContainer = try doc.select("h3:contains(My Performers/Speakers Sessions) + div.list-simple").first() else {
			return []
		}
		var currentDate: String?
		var currentTime: String?
		var scrapedEvents = [ScrapedPerformerEventReferenceData]()
		var seenKeys = Set<String>()
		for element in try sessionsContainer.select("div.sched-current-date, h3, a.name") {
			if element.hasClass("sched-current-date") {
				currentDate = try element.text().trimmingCharacters(in: .whitespacesAndNewlines)
				continue
			}
			if element.tagName() == "h3" {
				currentTime = try element.text().trimmingCharacters(in: .whitespacesAndNewlines)
				continue
			}
			guard let currentDate, let currentTime else {
				continue
			}
			let venue = try element.select("span.vs").text()
			let fullTitle = try element.text().trimmingCharacters(in: .whitespacesAndNewlines)
			let title = (venue.isEmpty ? fullTitle : fullTitle.replacingOccurrences(of: venue, with: ""))
				.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !title.isEmpty else {
				continue
			}
			let uidValue = try element.attr("id")
			let uid = uidValue.isEmpty ? nil : uidValue
			let startTime = try schedDateAndTimeToDate(dateString: currentDate, startTimeString: currentTime)
			let dedupeKey = uid ?? "\(title.lowercased())|\(startTime.timeIntervalSinceReferenceDate)"
			if seenKeys.insert(dedupeKey).inserted {
				scrapedEvents.append(.init(uid: uid, title: title, startTime: startTime))
			}
		}
		return scrapedEvents
	}

	fileprivate func schedDateAndTimeToDate(dateString: String, startTimeString: String) throws -> Date {
		let cleanedTime = startTimeString.replacing(#/\s+[A-Z]{2,5}$/#, with: "")
			.trimmingCharacters(in: .whitespacesAndNewlines)
		let portCalendar = Settings.shared.getPortCalendar()
		if cleanedTime == "All Day" {
			let formatter = DateFormatter()
			formatter.calendar = portCalendar
			formatter.timeZone = portCalendar.timeZone
			formatter.locale = Locale(identifier: "en_US_POSIX")
			formatter.dateFormat = "EEEE, MMMM d, yyyy"
			let cruiseYear = Settings.shared.cruiseStartDateComponents.year ?? portCalendar.component(.year, from: Settings.shared.cruiseStartDate())
			guard let baseDate = formatter.date(from: "\(dateString), \(cruiseYear)") else {
				throw "Couldn't convert Sched date '\(dateString)' into a Date."
			}
			var allDayComponents = portCalendar.dateComponents([.year, .month, .day], from: baseDate)
			allDayComponents.hour = 7
			allDayComponents.minute = 0
			allDayComponents.second = 0
			guard let eventTime = portCalendar.date(from: allDayComponents) else {
				throw "Couldn't create all-day Sched event time for '\(dateString)'."
			}
			return eventTime
		}
		let formatter = DateFormatter()
		formatter.calendar = portCalendar
		formatter.timeZone = portCalendar.timeZone
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "EEEE, MMMM d, yyyy h:mma"
		let cruiseYear = Settings.shared.cruiseStartDateComponents.year ?? portCalendar.component(.year, from: Settings.shared.cruiseStartDate())
		guard let eventTime = formatter.date(from: "\(dateString), \(cruiseYear) \(cleanedTime)") else {
			throw "Couldn't convert Sched event time '\(dateString) \(startTimeString)' into a Date."
		}
		return eventTime
	}
}

// Used to create a PerformerUploadData from the web form. Used in a couple of places.
extension PerformerUploadData {
	fileprivate init(form: AddPerformerFormContent, photo: ImageUploadData, overrideIsOfficial: Bool? = nil ) {
		performerID = form.performerID
		if let eventUID = form.eventUID {
			eventUIDs = [eventUID]
		}
		else {
			eventUIDs = []
		}
		name = form.name
		pronouns = form.pronouns
		bio = form.bio
		self.photo = photo
		organization = form.org
		title = form.title
		website = form.website
		facebookURL = form.facebookURL
		xURL = form.xURL
		instagramURL = form.instagramURL
		youtubeURL = form.youtubeURL
		isOfficialPerformer = overrideIsOfficial ?? form.isOfficialPerformer ?? true
		yearsAttended = form.yearsAttended?.matches(of: #/20\d\d/#).compactMap { Int($0.output) }.sorted() ?? []
		alternativeNames = form.alternativeNames?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
	}
}
