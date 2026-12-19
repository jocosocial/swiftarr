import FluentSQL
import LeafKit
import Vapor

private enum DayPlannerLayoutConstants {
	static let minimumAppointmentWidth = 160
	static let timeColumnWidth = 55

	static func gridColumnCount(requiredColumnCount: Int) -> Int {
		return max(1, requiredColumnCount)
	}

	static func minimumTableWidth(requiredColumnCount: Int) -> Int {
		return timeColumnWidth + gridColumnCount(requiredColumnCount: requiredColumnCount) * minimumAppointmentWidth
	}
}

// Form data from the Create/Update Private Event form
struct CreatePrivateEventPostFormContent: Codable {
	var subject: String
	var location: String
	var starttime: String
	var duration: Int
	var postText: String
	var inviteOthers: String?
	var participants: String  // Comma separated list of participant usernames
	var unlisted: String?
	// Hidden marker, present iff the visibility toggle was actually rendered on the page (only true for
	// Private Events--not Personal Events--on both create and update). Distinguishes "toggle shown but left
	// unchecked" (which must send .private) from "toggle not shown at all" (which must leave visibility untouched).
	var showVisibilityOption: String?
}

struct PrivateEventListPageContext: Encodable {
	var trunk: TrunkContext
	var fezList: FezListData
	var fezzes: [FezData]
	var effectiveUser: String?
	var paginator: PaginatorContext
	var query: PrivateEventQueryOptions
	var queryDescription: String

	init(_ req: Request, fezList: FezListData, fezzes: [FezData]) throws {
		trunk = .init(req, title: "Private Events", tab: .home)
		self.fezList = fezList
		self.fezzes = fezzes
		let limit = fezList.paginator.limit
		let searchQuery = try req.query.decode(PrivateEventQueryOptions.self)
		query = searchQuery
		queryDescription = query.describeQuery()
		paginator = .init(fezList.paginator) { pageIndex in
			return searchQuery.buildQuery(baseURL: "/privateevent/list", startOffset: pageIndex * limit) ?? "/privateevent/list"
		}
	}
}

struct PrivateEventQueryOptions: Content {
	var search: String?
	var start: Int?
	var limit: Int?
	var onlynew: Bool?
	
	func describeQuery() -> String {
		return "\(onlynew == true ? "New " : "")Private Events\(search != nil ? " containing \"\(search!)\"" : "")"
	}

	// Builds a new URL given the saved query options plus the given baseURL and startOffset. Used
	// to build paginator links.
	func buildQuery(baseURL: String, startOffset: Int?) -> String? {
		guard var components = URLComponents(string: baseURL) else {
			return nil
		}
		// We don't expose the type=open&type=closed paramters here because they could
		// get overridden elsewhere.
		var elements = [URLQueryItem]()
		if let search = search { elements.append(URLQueryItem(name: "search", value: search)) }
		let newOffset = max(startOffset ?? start ?? 0, 0)
		if newOffset != 0 { elements.append(URLQueryItem(name: "start", value: String(newOffset))) }
		if let limit = limit { elements.append(URLQueryItem(name: "limit", value: String(limit))) }
		if let onlynew = onlynew { elements.append(URLQueryItem(name: "onlynew", value: String(onlynew))) }

		components.queryItems = elements
		return components.string
	}
}


struct SitePrivateEventController: SiteControllerUtils {

	enum AppointmentColor: String, Codable {
		case redTeam
		case goldTeam
		case schedule			// Blue
		case lfg				// Green
		case personalEvent		// Purple?
		case photographer		// Gray
		case blankItem
	}
	
	class AppointmentVisualData: Codable {
		var title: String
		var startTime: Date				// Not necessarily the underlying event/LFG/PE's start and end time
		var endTime: Date
		var concurrentCount: Int = 0
		var rowCount: Int = 0
		var columnCount: Int = 0
		var topMargin: Int = 0
		var bottomMargin: Int = 0
		var color: AppointmentColor
		var link: String?
		
		init?(lfg: FezData) {
			guard let start = lfg.startTime, let end = lfg.endTime else {
				return nil
			}
			title = lfg.cancelled ? "CANCELLED - \(lfg.title)" : lfg.title
			startTime = start
			endTime = end
			if lfg.fezType.isLFGType {
				color = .lfg
			}
			else {
				color = .personalEvent
			}
			link = "/lfg/\(lfg.fezID)"
		}
		
		init(event: EventData) {
			title = event.title
			startTime = event.startTime
			endTime = event.endTime
			if event.shutternautData?.userIsPhotographer == true {
				// photographing's color takes precedence over red/gold or followed events
				color = .photographer
			}
			else if event.title.range(of: "Gold Team", options: .caseInsensitive) != nil {
				color = .goldTeam
			}
			else if event.title.range(of: "Red Team", options: .caseInsensitive) != nil {
				color = .redTeam
			}
			else {
				// User favorited the event
				color = .schedule
			}
			link = "/events/\(event.eventID)"
		}
	
		// Creates 'filler' cells because HTML tables go wonky with sparse td elements.
		init(cols: Int) {
			title = ""
			startTime = Date()
			endTime = Date()
			rowCount = 1
			concurrentCount = 0
			columnCount = cols
			color = .blankItem
			link = nil
		}
		
		func adjustStartEndTimes(dayStart: Date, dayEnd: Date) -> Self? {
			// Remove this item if it doesn't intersect the day's displayed times. An item that starts within the day is kept even if
			// it has no length: a Sched event listed entirely inside an hour the ship's clocks skip has its start moved forward to
			// its end (see `TimeZoneChangeSet.portTimesToDisplayTimes`), and Sched's own "Set clocks forward" item is one of those.
			// It still belongs on the planner, at the moment the clocks change, and gets the minimum length below.
			guard startTime <= endTime, startTime < dayEnd, endTime > dayStart || startTime >= dayStart else {
				return nil
			}
			// Increase displayed length of very short events so their text is legible.
			if endTime.timeIntervalSince(startTime) < 20.0 * 60.0 {
				endTime = startTime + 20.0 * 60.0
			}
			// Clip start and end to the day's displayed times
			if startTime < dayStart {
				startTime = dayStart
			}
			if endTime > dayEnd {
				endTime = dayEnd
			}
			// Calculate how many table rows this item needs to span
			let cal = Settings.shared.calendarForDate(startTime)
			var startTimeComponents = cal.dateComponents(in: cal.timeZone, from: startTime)
			topMargin = ((startTimeComponents.minute ?? 0) % 30) * 25 / 30
			startTimeComponents.minute = startTimeComponents.minute ?? 0 >= 30 ? 30 : 0
			let startRowTime = cal.date(from: startTimeComponents) ?? startTime
			rowCount = Int(ceil(endTime.timeIntervalSince(startRowTime) / (30.0 * 60.0)))
			let endTimeComponents = cal.dateComponents(in: cal.timeZone, from: endTime)
			bottomMargin = ((60 - (endTimeComponents.minute ?? 0)) % 30) * 25 / 30
			return self
		}
	}

	struct TableRow: Codable {
		var hour: String?
		var timezone: String?
		var date: Date
		var newAppointments: [AppointmentVisualData]
		
		init() {
			date = Date()
			newAppointments = []
		}
	}

	func registerRoutes(_ app: Application) throws {
		// Routes that the user needs to be logged in to access.
		let globalRoutes = getGlobalRoutes(app, feature: .personalevents, path: "dayplanner")
		globalRoutes.get("", use: showDayPlanner).destination("the day planner").setUsedForPreregistration()
		globalRoutes.get("subscribe", use: dayplannerSubscribeExplainer).destination("the day planner subscription page")
		globalRoutes.get("shutternauts", use: showDayPlanner).destination("the Shutternaut day planner").setUsedForPreregistration()
		
		let globalPERoutes = getGlobalRoutes(app, feature: .personalevents, path: "privateevent")
		globalPERoutes.get(fezIDParam, use: privateEventPageHandler).destination("private event").setUsedForPreregistration()

		let privateRoutes = getPrivateRoutes(app, feature: .personalevents, path: "privateevent")
		privateRoutes.get("create", use: peCreatePageHandler).setUsedForPreregistration()
		privateRoutes.post("create", use: peCreateOrUpdatePostHandler).setUsedForPreregistration()
		privateRoutes.get(fezIDParam, "update", use: peUpdatePageHandler).setUsedForPreregistration()
		privateRoutes.post(fezIDParam, "update", use: peCreateOrUpdatePostHandler).setUsedForPreregistration()
		privateRoutes.get("list", use: peListHandler).setUsedForPreregistration()
		privateRoutes.post("post", postIDParam, "react", use: SiteFriendlyFezController().fezPostReactHandler)
		privateRoutes.post("post", postIDParam, "unreact", use: SiteFriendlyFezController().fezPostUnreactHandler)

		// This route is intended for calendar apps, allowing for subscriptions to iCal calendar feeds.
		let calendaringRoute = app.grouped([
				CalendarSessionFixerMiddleware(pathPrefix: "/dayplanner"),  // Adds a path component to the session cookie after sessions.middleware sets it
				app.sessions.middleware,  // Gets session data from Redis; sets cookie on responses
				UserCacheData.SessionAuth(),  // Auths a UserCacheData based on the session data from Redis
				UserCacheData.BasicAuth(),
				Token.authenticator(),
				DisabledSiteSectionMiddleware(feature: .personalevents),
		])
		calendaringRoute.get("dayplanner", usernameParam, "jocoDayPlanner.ics", use: calendarDownload)
	}
	
	// GET /dayplanner						The user's events, LFGs, private events, personal events
	// GET /dayplanner/shutternauts			Events any Shutternaut has signed up to photograph. Usable by Shutternauts and administrative access levels.
	//
	/// **URL Query Parameters:**
	/// - cruiseday=INT		Embarkation day is day 1, value should be  less than or equal to `Settings.shared.cruiseLengthInDays`, which will be 8 for the 2022 cruise.
	func showDayPlanner(_ req: Request) async throws -> View {
		var cruiseDay: Int
		var eventParams = [URLQueryItem]()
		var lfgParams = [URLQueryItem]()
		if let day = try req.decodeQuery(SiteDayPlannerQuery.self).cruiseday {
			cruiseDay = day
		}
		else {
			// Today: the cruise day whose window contains now, the same window the planner draws. 1-based.
			cruiseDay = Settings.shared.sailing.currentCruiseDayIndex(now: Date()) + 1
		}
		let shutternautSharedSchedule = req.url.path == "/dayplanner/shutternauts"
					
		eventParams.append(URLQueryItem(name: "cruiseday", value: "\(cruiseDay)"))
		lfgParams.append(URLQueryItem(name: "cruiseday", value: "\(cruiseDay-1)"))
		if shutternautSharedSchedule {
			eventParams.append(URLQueryItem(name: "hasPhotographer", value: "true"))
		}
		else {
			eventParams.append(URLQueryItem(name: "dayplanner", value: "true"))
		}
		let eventsResponse = try await apiQuery(req, endpoint: "/events", query: eventParams, passThroughQuery: false)
		let events = try eventsResponse.content.decode([EventData].self)

		var lfgs: FezListData? = nil
		let preregistrationApplies = req.auth.get(UserCacheData.self)?.preregistrationApplies == true
		if !shutternautSharedSchedule {
			// During preregistration only the user's own LFGs and Personal/Private Events are available.
			let lfgResponse = try await apiQuery(req, endpoint: preregistrationApplies ? "/fez/owner" : "/fez/joined", query: lfgParams +
					[URLQueryItem(name: "excludetype", value: "open"), URLQueryItem(name: "excludetype", value: "closed")], passThroughQuery: false)
			lfgs = try lfgResponse.content.decode(FezListData.self)
		}

		struct DayPlannerPageContext: Encodable {
			var trunk: TrunkContext
			var dayStart: Date
			var dayEnd: Date
			var titleText: String
			let previousDayLink: String?
			let nextDayLink: String?
			var rows: [TableRow]
			var shutternautSharedSchedule: Bool
			var plannerGridColumns: [Int] = []
			var plannerColumnCount = 1
			var plannerMinWidth = DayPlannerLayoutConstants.timeColumnWidth

			init(_ req: Request, cruiseDay: Int, events: [EventData], lfgs: FezListData?) {
				trunk = .init(req, title: "Day Planner", tab: .home)
				// `dayBoundaryHour` (3 AM) to the same hour next day, ship time, the same day the Events and LFG APIs return. Not always 24 hours long: the ship may change zones overnight.
				let dayWindow = Settings.shared.sailing.dayWindow(dayIndex: cruiseDay - 1)
				dayStart = Settings.shared.timeZoneChanges.portTimeToDisplayTime(dayWindow.lowerBound)
				dayEnd = Settings.shared.timeZoneChanges.portTimeToDisplayTime(dayWindow.upperBound)
				let dateFormatter = DateFormatter()
				dateFormatter.dateFormat = "EEEE, MMMM d"
				dateFormatter.timeZone = Settings.shared.timeZoneChanges.tzAtTime(dayStart)
				let currentPath = req.url.path
				previousDayLink = cruiseDay <= 1 ? nil : "\(currentPath)?cruiseday=\(cruiseDay - 1)"
				nextDayLink = cruiseDay >= Settings.shared.cruiseLengthInDays ? nil : "\(currentPath)?cruiseday=\(cruiseDay + 1)"
				rows = []
				titleText = dateFormatter.string(from: dayStart)
				shutternautSharedSchedule = req.url.path == "/dayplanner/shutternauts"
				let avds = generateAVDs(events: events, lfgs: lfgs, dayStart: dayStart, dayEnd: dayEnd)
				let maxConcurrentCount = max(avds.map(\.concurrentCount).max() ?? 1, 1)
				let minimumGridColumnCount = DayPlannerLayoutConstants.gridColumnCount(requiredColumnCount: maxConcurrentCount)
				let initialLayout = generateTableRows(avds: avds, gridColumnCount: minimumGridColumnCount)
				let gridColumnCount = DayPlannerLayoutConstants.gridColumnCount(
					requiredColumnCount: max(minimumGridColumnCount, initialLayout.maxVisibleAppointmentCount)
				)
				plannerGridColumns = Array(0..<gridColumnCount)
				plannerColumnCount = plannerGridColumns.count + 1
				plannerMinWidth = DayPlannerLayoutConstants.minimumTableWidth(requiredColumnCount: gridColumnCount)
				rows = gridColumnCount == minimumGridColumnCount
					? initialLayout.rows
					: generateTableRows(avds: avds, gridColumnCount: gridColumnCount).rows
				// for testing the red horizontal rule 'Current Time' indicator
				if false {
					dayStart = Calendar.current.startOfDay(for: Date())
					dayEnd = Calendar.current.startOfDay(for: Date().addingTimeInterval(27 * 60 * 60))
				}
			}
			
			func generateAVDs(events: [EventData], lfgs: FezListData?, dayStart: Date, dayEnd: Date) -> [AppointmentVisualData] {
				var appointments = events.map { AppointmentVisualData(event: $0) }
				if (lfgs != nil) {
					appointments += lfgs!.fezzes.compactMap { AppointmentVisualData(lfg: $0) }
				}
				appointments = appointments.compactMap { $0.adjustStartEndTimes(dayStart: dayStart, dayEnd: dayEnd) }
				var group = [AppointmentVisualData]()
				var columnEndTimes = [Date]()
				var groupEndTime = Date.distantPast
				let sorted = appointments.sorted(by: { $0.startTime < $1.startTime })
				// Figure out how many columns we need for each 'group' of overlapping appointments.
				for appt in sorted {
					if groupEndTime <= appt.startTime {
						// Previous Group complete. Every group member gets the same concurrentCount and will draw with that many columns.
						for groupedAppt in group {
							let concurrentCount = columnEndTimes.count
							groupedAppt.concurrentCount = concurrentCount
							groupedAppt.columnCount = 1
						}
						columnEndTimes = []
						groupEndTime = Date.distantPast
						group.removeAll()
					}
					if let colIndex = columnEndTimes.firstIndex(where: { $0 <= appt.startTime }) {
						// Add new appt to existing column
						columnEndTimes[colIndex] = appt.endTime
					}
					else {
						// Add new column
						columnEndTimes.append(appt.endTime)
					}
					groupEndTime = max(groupEndTime, appt.endTime)
					group.append(appt)
				}
				// Close out the last group
				for groupedAppt in group {
					let concurrentCount = columnEndTimes.count
					groupedAppt.concurrentCount = concurrentCount
					groupedAppt.columnCount = 1
				}
				return sorted
			}
			
			func generateTableRows(
				avds: [AppointmentVisualData],
				gridColumnCount: Int
			) -> (rows: [TableRow], maxVisibleAppointmentCount: Int) {
				var rowTime = dayStart
				let dateFormatter = DateFormatter()
				dateFormatter.dateFormat = "h a"
				var result = [TableRow]()
				var maxVisibleAppointmentCount = 1
				// Half hour rows of real time from dayStart to dayEnd, so a day with a skipped hour has 2 fewer rows and a day with a
				// repeated hour shows it twice, labeled by timezone.
				var index = 0
				while rowTime < dayEnd {
					let nextRowTime = rowTime.addingTimeInterval(30 * 60)
					var row = TableRow()
					row.date = rowTime
					row.newAppointments = avds.filter {$0.startTime >= rowTime && $0.startTime < nextRowTime }
					let continuingAppointments = avds.filter { $0.startTime < rowTime && $0.endTime > rowTime }
					// Short sequential appointments can occupy the same rendered half-hour row without overlapping in time.
					maxVisibleAppointmentCount = max(
						maxVisibleAppointmentCount,
						row.newAppointments.count + continuingAppointments.count
					)
					if let modelAppt = row.newAppointments.first ?? continuingAppointments.first {
						let fillerCellCount = max(0, modelAppt.concurrentCount - row.newAppointments.count - continuingAppointments.count)
						for _ in 0..<fillerCellCount {
							row.newAppointments.append(.init(cols: modelAppt.columnCount))
						}
					}
					else {
						// Empty row
						row.newAppointments.append(.init(cols: gridColumnCount))
					}
					let tz = Settings.shared.timeZoneChanges.tzAtTime(rowTime)
					if index % 2 == 0 {
						dateFormatter.timeZone = tz
						row.hour = dateFormatter.string(from: rowTime)
					}
					row.timezone = tz.gmtOffsetLabel(for: rowTime)
					result.append(row)
					rowTime = nextRowTime
					index += 1
				}
				return (result, maxVisibleAppointmentCount)
			}
		}
		let ctx = DayPlannerPageContext(req, cruiseDay: cruiseDay, events: events, lfgs: lfgs)
		return try await req.view.render("PrivateEvent/dayPlanner", ctx)		
	}
	
	// GET /privateevent/create
	//
	// Shows the Create New Private Event page
	func peCreatePageHandler(_ req: Request) async throws -> View {
		var ctx = try FezCreateUpdatePageContext(req, isPrivateEvent: true)
		ctx.locations = await locationSuggestions(req)
		return try await req.view.render(ctx.leafPath, ctx)
	}
	
	// GET `/privateevent/ID/update`
	// GET `/privateevent/ID/edit`
	//
	// Shows the Update Private Event page.
	func peUpdatePageHandler(_ req: Request) async throws -> View {
		guard let fezID = req.parameters.get(fezIDParam.paramString)?.percentEncodeFilePathEntry() else {
			throw "Invalid ID"
		}
		let response = try await apiQuery(req, endpoint: "/fez/\(fezID)")
		let fez = try response.content.decode(FezData.self)
		var ctx = try FezCreateUpdatePageContext(req, fezToUpdate: fez, isPrivateEvent: true)
		ctx.locations = await locationSuggestions(req)
		return try await req.view.render(ctx.leafPath, ctx)
	}

	// POST /privateevent/create
	// POST /privateevent/ID/update
	// Handles the POST from either the Create Or Update Private Event page
	func peCreateOrUpdatePostHandler(_ req: Request) async throws -> Response {
		struct NewFezResponse: Content {
			var fezID: UUID
		}
		let postStruct = try req.content.decode(CreatePrivateEventPostFormContent.self)
		let fezType: FezType = postStruct.inviteOthers == "on" ? .privateEvent : .personalEvent
		guard postStruct.subject.count > 0 else {
			throw Abort(.badRequest, reason: "Title cannot be empty.")
		}
		let lines = postStruct.postText.replacingOccurrences(of: "\r\n", with: "\r").components(separatedBy: .newlines).count
		guard lines <= 25 else {
			throw Abort(.badRequest, reason: "Messages are limited to 25 lines of text.")
		}
		guard let startTime = dateFromW3DatetimeString(postStruct.starttime) else {
			throw Abort(.badRequest, reason: "Couldn't parse start time")
		}
		let endTime = startTime.addingTimeInterval(TimeInterval(postStruct.duration) * 60.0)
		// Others can't be invited until we're on the boat.
		let preregistrationApplies = req.auth.get(UserCacheData.self)?.preregistrationApplies == true
		var participants = postStruct.participants.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
		participants = preregistrationApplies ? [] : Array(Set(participants))
		var fezContentData = FezContentData(
			fezType: fezType,
			visibility: postStruct.showVisibilityOption != nil ? (postStruct.unlisted == "on" ? .unlisted : .private) : nil,
			title: postStruct.subject,
			info: postStruct.postText,
			startTime: startTime,
			endTime: endTime,
			location: postStruct.location,
			minCapacity: 0,
			maxCapacity: 0,
			initialUsers: participants
		)
		// The form's datetime-local value is ship wall clock time; send it that way so the API keeps it as entered.
		fezContentData.$startTime = .wallClock
		fezContentData.$endTime = .wallClock
		let isCreating = req.parameters.get(fezIDParam.paramString) == nil
		var path = "/fez/create"
		var usersToAdd = [UUID]()
		if let updatingFezID = req.parameters.get(fezIDParam.paramString)?.percentEncodeFilePathEntry() {
			path = "/fez/\(updatingFezID)/update"
			let response = try await apiQuery(req, endpoint: "/fez/\(updatingFezID)")
			let fez = try response.content.decode(FezData.self)
			fezContentData.fezType = fez.fezType
			// A Personal Event can be converted to a Private Event, once. Update ignores `initialUsers`, so the invitees
			// get added after the conversion. If an earlier submit converted the event but failed partway through the
			// invitations, the event is already private; a resubmit adds whoever is still missing.
			if postStruct.inviteOthers == "on" {
				if fez.fezType == .personalEvent {
					fezContentData.fezType = .privateEvent
					usersToAdd = participants
				}
				else if fez.fezType == .privateEvent {
					usersToAdd = Self.outstandingInvitees(participants, in: fez)
				}
			}
		}
		let apiResponse = try await apiQuery(req, endpoint: path, method: .POST, encodeContent: fezContentData)
		if let updatingFezID = req.parameters.get(fezIDParam.paramString)?.percentEncodeFilePathEntry() {
			let selfID = req.auth.get(UserCacheData.self)?.userID
			for userID in usersToAdd where userID != selfID {
				try await apiQuery(req, endpoint: "/fez/\(updatingFezID)/user/\(userID)/add", method: .POST)
			}
		}
		let response = Response(status: .created)
		if isCreating {
			let newFez = try apiResponse.content.decode(FezData.self)
			try response.content.encode(NewFezResponse(fezID: newFez.fezID))
		}
		return response
	}

	/// The requested invitees who aren't already members of the event.
	static func outstandingInvitees(_ invitees: [UUID], in fez: FezData) -> [UUID] {
		let existing = Set((fez.members?.participants ?? []).map { $0.userID } + (fez.members?.waitingList ?? []).map { $0.userID })
		return invitees.filter { !existing.contains($0) }
	}

	// GET /privateevent/ID
	//
	// Paginated.
	//
	// Shows a single Private Event with all its posts.
	func privateEventPageHandler(_ req: Request) async throws -> View {
		return try await SiteFriendlyFezController().singleFezPageHandler(req)
	}
	
	// GET /privateevent/list
	//
	// Shows the Private Events page, with a list of all events.
	func peListHandler(_ req: Request) async throws -> View {
		// During preregistration only the user's own events are available.
		let preregistrationApplies = req.auth.get(UserCacheData.self)?.preregistrationApplies == true
		let response = try await apiQuery(req, endpoint: preregistrationApplies ? "/fez/owner" : "/fez/joined",
				query: [URLQueryItem(name: "type", value: "privateEvent"), URLQueryItem(name: "type", value: "personalEvent")])
		let eventList = try response.content.decode(FezListData.self)
		let ctx = try PrivateEventListPageContext(req, fezList: eventList, fezzes: eventList.fezzes)
		return try await req.view.render("PrivateEvent/privateEventList", ctx)
	}
	
	// GET /dayplanner/subscribe
	//
	// Shows a page explaining to the user what calendar subscriptions do, with a button to actually subscribe to the
	// Day Planner calendar.
	//
	// Notes on the webcal:// URL
	//
	// Using the 'webcal' scheme causes the link to open in Apple Calendar in a way that makes Calendar subscribe to the URL, 
	// including asking the user for credentials. An http scheme causes the .ics file to be downloaded and then passed to Calendar, 
	// where it ingests all the  events but does not subscribe for updates.
	//
	// On Mac, the webcal scheme will be treated as 'https', even though you get a 'connection not secure' dialog. So far, this is
	// only an issue for local development builds. On iOS, the webcal scheme will fall back to http if https fails.
	//
	// In my limited testing, Google Calendar really wants to run its subscription serverside, via a google.com link with a "?cid=<url>"
	// query item. This won't work on boat even if the user has internet access, as Google can't route to the boat's Twitarr server.
	func dayplannerSubscribeExplainer(_ req: Request) async throws -> View {
		guard let user = req.auth.get(UserCacheData.self),
				let username = user.username.percentEncodeFilePathEntry() else {
			throw Abort(.unauthorized, reason: "Must be logged in to subscribe to Day Planner Calendar.")
		}

		struct SubscribePageContext: Encodable {
			var trunk: TrunkContext
			var currentYear: String
			var webcalURL: String
			
			init(_ req: Request, _ username: String) throws {
				trunk = .init(req, title: "Day Planner Subscribe", tab: .home)
				let yearFormatter = DateFormatter()
				yearFormatter.setLocalizedDateFormatFromTemplate("y")
				self.currentYear = yearFormatter.string(from: Settings.shared.cruiseStartDate())
				var urlComponents = Settings.shared.canonicalServerURLComponents
				urlComponents.scheme = "webcal"
				urlComponents.path = "/dayplanner/\(username)/jocoDayPlanner.ics"
				self.webcalURL = urlComponents.string ?? "webcal://twitarr.com/dayplanner/\(username)/jocoDayPlanner.ics"
			}
		}
		let ctx = try SubscribePageContext(req, username)
		return try await req.view.render("PrivateEvent/subscribe", ctx)
	}
	
	/// Follows a paginated API endpoint to its final page. `fetchPage` takes the start offset and returns that page's
	/// items and the overall result total. Stops on an empty page, so a stale total can't cause an endless loop.
	static func collectAllPages<Item>(_ fetchPage: (_ start: Int) async throws -> (items: [Item], total: Int)) async throws -> [Item] {
		var results = [Item]()
		var start = 0
		while true {
			let page = try await fetchPage(start)
			results.append(contentsOf: page.items)
			start += page.items.count
			if page.items.isEmpty || start >= page.total {
				return results
			}
		}
	}

	// GET /dayplanner/:username/jocodayplanner.ics
	//
	// Builds and returns an .ics file with the calendar events that appear on the user's Day Planner.
	// The file has the MIME type "text/calendar".
	// This route will often be called by calendaring apps--not browsers.
	//
	// This route allows for login via basic auth and also supports sessions. I believe some calendaring apps don't support
	// pulling data from private calendars and require users to make the calendars public. We're not doing that--don't make this
	// route open to all without creds.
	//
	// Also, Google Calendar (the google-hosted web app) won't work with this, because the Google servers cannot see twittar.com.
	func calendarDownload(_ req: Request) async throws -> Response {
		// Calendar apps almost certainly use ETags or the 'If-Modified-Since' header, but we'd need to cache the last 
		// change time to Redis and update everyone's change time whenever the schedule itself changes.
		// Building the whole response just to compare it to a saved hash probably isn't worth it (the file isn't that big).
		
		// This route uses a custom middleware stack, and we can't use the regular .unauthorized response if we're not authed.
		// For this route we have to add the WWW-Authenticate header to indicate how the client can retry with auth.
		// (regular routes don't do this because they need to go to /login to auth).
		guard let user = req.auth.get(UserCacheData.self) else {
			req.session.destroy()
			var apiHeaders = HTTPHeaders()
			apiHeaders.add(name: "WWW-Authenticate", value: "Basic charset=\"UTF-8\"")
			let resp = Response(status: .unauthorized, headers: apiHeaders)
			return resp
		}
		guard let username = req.parameters.get(usernameParam.paramString)?.removingPercentEncoding, user.username == username else {
			throw Abort(.unauthorized, reason: "Not logged in as the user for this calendar subscription.")
		}
		// If we basic auth'ed on this call (remember: it's the calendar app making the request, not a browser), we should
		// create a session as if they called /login. That is, the calendar app can't know to use the /login route.
		if let basicAuthHeader = req.headers.first(name: "Authorization"), basicAuthHeader.hasPrefix("Basic ") {
			var loginHeaders = HTTPHeaders()
			loginHeaders.add(name: "Authorization", value: basicAuthHeader)
			let response = try await apiQuery(req, endpoint: "/auth/login", method: .POST, defaultHeaders: loginHeaders)
			let tokenResponse = try response.content.decode(TokenStringData.self)
			// on iOS, the user-agent from Calendar is: User-Agent: iOS/16.3.1 (20D67) dataaccessd/1.0
			try await SiteLoginController().loginUser(with: tokenResponse, on: req, defaultDeviceType: "Calendaring App")
		}

		let eventResponse = try await apiQuery(req, endpoint: "/events", query: [URLQueryItem(name: "dayplanner", value: "true")])
		let events = try eventResponse.content.decode([EventData].self)
		let lfgs = try await Self.collectAllPages { start in
			let lfgResponse = try await apiQuery(req, endpoint: "/fez/joined", query: [
				URLQueryItem(name: "excludetype", value: "open"), URLQueryItem(name: "excludetype", value: "closed"),
				URLQueryItem(name: "start", value: String(start)),
			], passThroughQuery: false)
			let page = try lfgResponse.content.decode(FezListData.self)
			return (page.fezzes, page.paginator.total)
		}
		// Rows can shift between page requests if an LFG updates mid-export; keep one copy of each.
		var seenIDs = Set<UUID>()
		let uniqueLfgs = lfgs.filter { seenIDs.insert($0.fezID).inserted }
		let icsString = ICSHelper.buildICSFile(events: events, lfgs: uniqueLfgs, username: user.username, contentType: .dayplanner)
		let yearFormatter = DateFormatter()
		yearFormatter.setLocalizedDateFormatFromTemplate("y")
		let year = yearFormatter.string(from: Settings.shared.cruiseStartDate())
		let cleanEventTitle = "JoCo Cruise \(year): \(user.username)"
		let headers = HTTPHeaders([
			("Content-Disposition", "attachment; filename=\"\(cleanEventTitle).ics\""),
			("Content-Type", "text/calendar; charset=utf-8"),
		])
		return try await icsString.encodeResponse(status: .ok, headers: headers, for: req)
	}
}
