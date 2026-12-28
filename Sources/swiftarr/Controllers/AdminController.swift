import FluentSQL
import Vapor

/// The collection of `/api/v3/admin` route endpoints and handler functions related to admin tasks.
///
/// All routes in this group should be restricted to users with administrator priviliges. This controller returns data of
/// a privledged nature, and has control endpoints for setting overall server state.
struct AdminController: APIRouteCollection {

	/// Required. Registers routes to the incoming router.
	func registerRoutes(_ app: Application) throws {

		// convenience route group for all /api/v3/admin endpoints
		let adminRoutes = app.grouped("api", "v3", "admin")
		
		// Open routes with no auth requirements
		adminRoutes.get("timezonechanges", use: timeZoneChangeHandler).setUsedForPreregistration()
		adminRoutes.get("clients", use: clientAppListHandler).setUsedForPreregistration()
		adminRoutes.get("clients", clientAppIDParam, use: clientAppGetHandler).setUsedForPreregistration()

		// endpoints available to TwitarrTeam and above, or users with the Account Manager role
		let accountMgrAuthGroup = adminRoutes.tokenRoutes(minAccess: .verified)
		accountMgrAuthGroup.get("regcodes", "stats", use: regCodeStatsHandler)
		accountMgrAuthGroup.get("regcodes", "find", searchStringParam, use: userForRegCodeHandler)
		accountMgrAuthGroup.get("regcodes", "findbyuser", userIDParam, use: regCodeForUserHandler)
		accountMgrAuthGroup.post("regcodes", "unlock", userIDParam, use: unlockRegCodeHandler)

		// endpoints available to TwitarrTeam and above
		let ttAuthGroup = adminRoutes.tokenRoutes(minAccess: .twitarrteam)
		ttAuthGroup.post("schedule", "update", use: scheduleUploadPostHandler)
		ttAuthGroup.post("schedule", "upload", use: schedSessionUploadPostHandler)
		ttAuthGroup.post("schedule", "fetch", use: schedSessionFetchHandler)
		ttAuthGroup.get("schedule", "verify", use: scheduleChangeVerificationHandler)
		ttAuthGroup.post("schedule", "update", "apply", use: scheduleChangeApplyHandler)
		ttAuthGroup.get("schedule", "viewlog", use: scheduleChangeLogHandler)
		ttAuthGroup.get("schedule", "viewlog", scheduleLogIDParam, use: scheduleGetLogEntryHandler)
		ttAuthGroup.post("schedule", "reload", use: reloadScheduleHandler)

		ttAuthGroup.get("regcodes", "discord", "allocate", searchStringParam, use: assignDiscordRegCode)

		ttAuthGroup.get("serversettings", use: settingsHandler)
		ttAuthGroup.get("rollup", use: serverRollupCounts)
		ttAuthGroup.get("auditlog", use: auditLogHandler)

		// Moderator management, TwitarrTeam and above. Note that there's several promote methods that promote to different
		// access levels, but only one demote, that returns the user to Verified. The handlers enforce that callers can only promote
		// to, or demote from, a staff level at or below their own (`UserAccessLevel.canManageStaffLevel`).
		ttAuthGroup.get("moderators", use: getModeratorsHandler)
		ttAuthGroup.get("twitarrteam", use: getTwitarrTeamHandler)
		ttAuthGroup.get("tho", use: getTHOHandler)
		ttAuthGroup.post("twitarrteam", "promote", userIDParam, use: makeTwitarrTeamHandler)
		ttAuthGroup.post("tho", "promote", userIDParam, use: makeTHOHandler)
		ttAuthGroup.post("moderator", "promote", userIDParam, use: makeModeratorHandler)
		ttAuthGroup.post("user", "demote", userIDParam, use: demoteToVerifiedHandler)

		// User Role management, TwitarrTeam and above
		ttAuthGroup.get("userroles", userRoleParam, use: getUsersWithRole)
		ttAuthGroup.post("userroles", userRoleParam, "addrole", userIDParam, use: addRoleForUser)
		ttAuthGroup.post("userroles", userRoleParam, "removerole", userIDParam, use: removeRoleForUser)

		ttAuthGroup.post("notifications", "reload", use: triggerConsistencyJobHandler)
		ttAuthGroup.post("authratelimits", "clear", use: clearAuthRateLimitsHandler)

		ttAuthGroup.on(.POST, "clients", "create", body: .collect(maxSize: ByteCount(value: Settings.shared.imageMaxBodySize)), use: clientAppCreateHandler)
		ttAuthGroup.on(.POST, "clients", clientAppIDParam, "update", body: .collect(maxSize: ByteCount(value: Settings.shared.imageMaxBodySize)), use: clientAppUpdateHandler)
		ttAuthGroup.post("clients", clientAppIDParam, "delete", use: clientAppDeleteHandler)
		ttAuthGroup.delete("clients", clientAppIDParam, use: clientAppDeleteHandler)

		ttAuthGroup.on(.POST, "dailytheme", "create", body: .collect(maxSize: ByteCount(value: Settings.shared.imageMaxBodySize)), use: addDailyThemeHandler).setUsedForPreregistration()
		ttAuthGroup.on(.POST, "dailytheme", dailyThemeIDParam, "edit", body: .collect(maxSize: ByteCount(value: Settings.shared.imageMaxBodySize)), use: editDailyThemeHandler).setUsedForPreregistration()
		ttAuthGroup.post("dailytheme", dailyThemeIDParam, "delete", use: deleteDailyThemeHandler).setUsedForPreregistration()
		ttAuthGroup.delete("dailytheme", dailyThemeIDParam, use: deleteDailyThemeHandler).setUsedForPreregistration()
		ttAuthGroup.get("dailytheme", "schedule", "verify", use: dailyThemeScheduleVerifyHandler).setUsedForPreregistration()
		ttAuthGroup.post("dailytheme", "schedule", "apply", use: dailyThemeScheduleApplyHandler).setUsedForPreregistration()

		// Routes that only the Admin account can access
		let adminAuthGroup = adminRoutes.tokenRoutes(minAccess: .admin)
		adminAuthGroup.post("serversettings", "update", use: settingsUpdateHandler)
		adminAuthGroup.post("timezonechanges", "reloadtzdata", use: reloadTimeZoneChangeData)
		adminAuthGroup.get("bulkuserfile", "download", use: userfileDownloadHandler)
		adminAuthGroup.on(.POST, "bulkuserfile", "upload", body: .stream,  use: userfileUploadPostHandler)
		adminAuthGroup.get("bulkuserfile", "verify", use: userfileVerificationHandler)
		adminAuthGroup.get("bulkuserfile", "update", "apply", use: userfileApplyHandler)
	}

	// MARK: - Client Apps

	/// `GET /api/v3/admin/clients`
	///
	/// Returns the list of suggested client apps, sorted by `sortName`. No auth required.
	///
	/// - Parameter platform: Query parameter. `web`, `ios`, `android`, or `other` to only return apps available on that platform.
	///   `all` or no parameter returns every app.
	/// - Returns: `[ClientAppData]`
	func clientAppListHandler(_ req: Request) async throws -> [ClientAppData] {
		let platform = try req.decodeQuery(ClientAppListQuery.self).platform.flatMap { ClientAppPlatform(rawValue: $0.rawValue) }
		let apps = try await ClientApp.query(on: req.db).sort(\.$sortName).sort(\.$name).all()
		return try apps.filter { platform == nil || $0.platforms.contains(platform!) }.map { try ClientAppData($0) }
	}

	/// `GET /api/v3/admin/clients/:client_app_id`
	///
	/// Returns a single client app. No auth required.
	///
	/// - Returns: `ClientAppData`
	func clientAppGetHandler(_ req: Request) async throws -> ClientAppData {
		return try ClientAppData(try await ClientApp.findFromParameter(clientAppIDParam, on: req))
	}

	/// `POST /api/v3/admin/clients/create`
	///
	/// Creates a new client app. TwitarrTeam and above.
	///
	/// - Parameter requestBody: `ClientAppUploadData`
	/// - Returns: `HTTP 201 Created` with the new `ClientAppData`.
	func clientAppCreateHandler(_ req: Request) async throws -> Response {
		let data = try ValidatingJSONDecoder().decode(ClientAppUploadData.self, fromBodyOf: req)
		let app = try await withProcessedImages(data.image.map { [$0] } ?? [], usage: .clientApp, maxImages: 1, on: req) { filenames in
			let app = ClientApp(name: data.name, description: data.description, image: filenames.first, developer: data.developer,
					sortName: data.sortName?.isEmpty == false ? data.sortName : nil, links: data.links,
					swiftarrClient: data.swiftarrClient)
			try await app.save(on: req.db)
			return app
		}
		let response = Response(status: .created)
		try response.content.encode(try ClientAppData(app), as: .json)
		return response
	}

	/// `POST /api/v3/admin/clients/:client_app_id/update`
	///
	/// Edits a client app. Passing nil for the image removes an existing image. TwitarrTeam and above.
	///
	/// - Parameter requestBody: `ClientAppUploadData`
	/// - Returns: `HTTP 201 Created` with the updated `ClientAppData`.
	func clientAppUpdateHandler(_ req: Request) async throws -> Response {
		let data = try ValidatingJSONDecoder().decode(ClientAppUploadData.self, fromBodyOf: req)
		let app = try await ClientApp.findFromParameter(clientAppIDParam, on: req)
		try await withProcessedImages(data.image.map { [$0] } ?? [], usage: .clientApp, maxImages: 1,
				existing: app.image.map { [$0] } ?? [], on: req) { filenames in
			app.name = data.name
			app.appDescription = data.description
			app.image = filenames.first
			app.developer = data.developer
			app.sortName = data.sortName?.isEmpty == false ? data.sortName! : data.name
			app.links = data.links
			app.swiftarrClient = data.swiftarrClient
			try await app.save(on: req.db)
		}
		let response = Response(status: .created)
		try response.content.encode(try ClientAppData(app), as: .json)
		return response
	}

	/// `POST /api/v3/admin/clients/:client_app_id/delete`
	/// `DELETE /api/v3/admin/clients/:client_app_id`
	///
	/// Deletes a client app. TwitarrTeam and above.
	///
	/// - Returns: `HTTP 204 No Content`
	func clientAppDeleteHandler(_ req: Request) async throws -> HTTPStatus {
		let app = try await ClientApp.findFromParameter(clientAppIDParam, on: req)
		try await app.delete(on: req.db)
		return .noContent
	}

	/// `POST /api/v3/admin/dailytheme/create`
	///
	/// Creates a new daily theme for a day of the cruise (or some other day). The 'day' field is unique, so attempts to create a new record
	/// with the same day as an existing record will fail--instead, you probably want to edit the existing DailyTheme for that day.
	///
	/// - Parameter requestBody: `DailyThemeUploadData`
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `HTTP 201 Created` if the theme was added successfully.
	func addDailyThemeHandler(_ req: Request) async throws -> HTTPStatus {
		let user = try req.auth.require(UserCacheData.self)
		try user.guardCanCreateContent(customErrorString: "user cannot add daily themes")
		let data = try ValidatingJSONDecoder().decode(DailyThemeUploadData.self, fromBodyOf: req)
		let imageArray = data.image != nil ? [data.image!] : []
		try await withProcessedImages(imageArray, usage: .dailyTheme, on: req) { filenames in
			let filename = filenames.isEmpty ? nil : filenames[0]
			let dailyTheme = DailyTheme(title: data.title, info: data.info, image: filename, day: data.cruiseDay)
			do {
				try await dailyTheme.save(on: req.db)
			}
			catch let error as DatabaseError where error.isConstraintFailure {
				throw Abort(.conflict, reason: "A daily theme for day \(data.cruiseDay) already exists. Edit the existing theme instead.")
			}
		}
		return .created
	}

	/// `POST /api/v3/admin/dailytheme/ID/edit`
	///
	/// Edits an existing daily theme. Passing nil for the image will remove an existing image. Although you can change the cruise day for a DailyTheme,
	/// you can't set the day to equal a day that already has a theme record. This means it'll take extra steps if you want to swap days for 2 themes.
	///
	/// - Parameter dailyThemeID: in URL path
	/// - Parameter requestBody: `DailyThemeUploadData`
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `HTTP 201 Created` if the theme was added successfully.
	func editDailyThemeHandler(_ req: Request) async throws -> HTTPStatus {
		let user = try req.auth.require(UserCacheData.self)
		try user.guardCanCreateContent(customErrorString: "user cannot add daily themes")
		let data = try ValidatingJSONDecoder().decode(DailyThemeUploadData.self, fromBodyOf: req)
		let dailyTheme = try await DailyTheme.findFromParameter(dailyThemeIDParam, on: req)
		try await withProcessedImages(data.image != nil ? [data.image!] : [], usage: .dailyTheme,
				existing: dailyTheme.image.map { [$0] } ?? [], on: req) { filenames in
			dailyTheme.title = data.title
			dailyTheme.info = data.info
			dailyTheme.image = filenames.isEmpty ? nil : filenames[0]
			dailyTheme.cruiseDay = data.cruiseDay
			do {
				try await dailyTheme.save(on: req.db)
			}
			catch let error as DatabaseError where error.isConstraintFailure {
				throw Abort(.conflict, reason: "A daily theme for day \(data.cruiseDay) already exists.")
			}
		}
		return .created
	}

	/// `POST /api/v3/admin/dailytheme/ID/delete`
	/// `DELETE /api/v3/admin/dailytheme/ID/`
	///
	///  Deletes a daily theme.
	///
	/// - Parameter dailyThemeID:in URL path
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `HTTP 204 noContent` if the theme was deleted successfully.
	func deleteDailyThemeHandler(_ req: Request) async throws -> HTTPStatus {
		let user = try req.auth.require(UserCacheData.self)
		try user.guardCanCreateContent(customErrorString: "user cannot delete daily themes")
		let theme = try await DailyTheme.findFromParameter(dailyThemeIDParam, on: req)
		try await theme.delete(on: req.db)
		return .noContent
	}

	/// `GET /api/v3/admin/dailytheme/schedule/verify`
	///
	/// Compares the daily themes in the database against the theme days in the schedule (events titled "Theme: ...") and returns what
	/// would be created, modified, or deleted. Nothing is changed. Themes are matched by cruise day.
	///
	/// - Parameter cruiseDayOffset: Optional query parameter. Added to each theme's computed cruise day; useful for testing outside the cruise week. Defaults to 0.
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `DailyThemeUpdateDifferenceData`
	func dailyThemeScheduleVerifyHandler(_ req: Request) async throws -> DailyThemeUpdateDifferenceData {
		let offset = try req.decodeQuery(DailyThemeScheduleQuery.self).cruiseDayOffset ?? 0
		return try await DailyThemeScheduleSync.compute(cruiseDayOffset: offset, on: req.db).differenceData()
	}

	/// `POST /api/v3/admin/dailytheme/schedule/apply`
	///
	/// Recomputes the difference from the schedule and applies it to the daily themes. Existing theme images are preserved.
	///
	/// - Parameter skipNew: Query parameter, `true` to not create themes. Defaults to false.
	/// - Parameter skipDiff: Query parameter, `true` to not modify existing themes. Defaults to false.
	/// - Parameter skipDelete: Query parameter, `true` to not delete themes. Defaults to false.
	/// - Parameter cruiseDayOffset: Query parameter, added to each theme's computed cruise day. Defaults to 0.
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `HTTP 200 OK` if the changes were applied.
	func dailyThemeScheduleApplyHandler(_ req: Request) async throws -> HTTPStatus {
		let user = try req.auth.require(UserCacheData.self)
		try user.guardCanCreateContent(customErrorString: "user cannot modify daily themes")
		let applyQuery = try req.decodeQuery(DailyThemeScheduleApplyQuery.self)
		let skipNew = applyQuery.skipNew == true
		let skipDiff = applyQuery.skipDiff == true
		let skipDelete = applyQuery.skipDelete == true
		let offset = applyQuery.cruiseDayOffset ?? 0
		let sync = try await DailyThemeScheduleSync.compute(cruiseDayOffset: offset, on: req.db)
		try await sync.apply(skipNew: skipNew, skipDiff: skipDiff, skipDelete: skipDelete, on: req.db)
		return .ok
	}

	/// `GET /api/v3/admin/serversettings`
	///
	///  Returns the current state of the server's Settings structure.
	///
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `SettingsAdminData`
	func settingsHandler(_ req: Request) throws -> SettingsAdminData {
		return SettingsAdminData(Settings.shared)
	}

	/// `POST /api/v3/admin/serversettings/update`
	///
	///  Updates a bunch of settings in the Settings.shared object.
	///
	/// - Parameter requestBody: `SettingsUpdateData`
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `HTTP 200 OK` if the settings were updated.
	func settingsUpdateHandler(_ req: Request) async throws -> HTTPStatus {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let data = try ValidatingJSONDecoder().decode(SettingsUpdateData.self, fromBodyOf: req)
		// Checked before anything is applied, so a bad time doesn't leave the other settings half-updated.
		if let hour = data.dailyReportEndHour, !(0...23).contains(hour) {
			throw Abort(.badRequest, reason: "dailyReportEndHour must be between 0 and 23.")
		}
		if let minute = data.dailyReportEndMinute, !(0...59).contains(minute) {
			throw Abort(.badRequest, reason: "dailyReportEndMinute must be between 0 and 59.")
		}
		let settingsBefore = SettingsAdminData(Settings.shared).auditSnapshot()
		let disabledBefore = Settings.shared.disabledFeatures.value
		if let value = data.minUserAccessLevel, let level = UserAccessLevel(fromRawString: value),
				[.banned, .moderator, .twitarrteam, .tho, .admin].contains(level) {
			Settings.shared.minAccessLevel = level
		}
		else {
			Settings.shared.minAccessLevel = .banned
		}
		if let value = data.enablePreregistration {
			Settings.shared.enablePreregistration = value
		}
		if let value = data.maxAlternateAccounts {
			Settings.shared.maxAlternateAccounts = value
		}
		if let value = data.maximumTwarrts {
			Settings.shared.maximumTwarrts = value
		}
		if let value = data.maximumForums {
			Settings.shared.maximumForums = value
		}
		if let value = data.maximumForumPosts {
			Settings.shared.maximumForumPosts = value
		}
		if let value = data.maxImageSize {
			Settings.shared.maxImageSize = value
		}
		if let value = data.maxForumPostImages {
			Settings.shared.maxForumPostImages = value
		}
		if let value = data.photostreamUploadRateLimit {
			Settings.shared.photostreamUploadRateLimit = value
		}
		if let value = data.photostreamMaxCaptureAge {
			Settings.shared.photostreamMaxCaptureAge = value
		}
		if let value = data.dailyReportEndHour {
			Settings.shared.dailyReportEndHour = value
		}
		if let value = data.dailyReportEndMinute {
			Settings.shared.dailyReportEndMinute = value
		}
		if let value = data.authRateLimitEnabled {
			Settings.shared.authRateLimitEnabled = value
		}
		if let value = data.authRateLimitLoginFailures {
			Settings.shared.authRateLimitLoginFailures = value
		}
		if let value = data.authRateLimitUsernameFailures {
			Settings.shared.authRateLimitUsernameFailures = value
		}
		if let value = data.authRateLimitIPFailures {
			Settings.shared.authRateLimitIPFailures = value
		}
		if let value = data.authRateLimitRecoveryFailures {
			Settings.shared.authRateLimitRecoveryFailures = value
		}
		if let value = data.forumAutoQuarantineThreshold {
			Settings.shared.forumAutoQuarantineThreshold = value
		}
		if let value = data.postAutoQuarantineThreshold {
			Settings.shared.postAutoQuarantineThreshold = value
		}
		if let value = data.userAutoQuarantineThreshold {
			Settings.shared.userAutoQuarantineThreshold = value
		}
		if let value = data.allowAnimatedImages {
			Settings.shared.allowAnimatedImages = value
		}
		if let value = data.shipWifiSSID {
			Settings.shared.shipWifiSSID = value
		}
		if let value = data.upcomingEventNotificationSeconds {
			Settings.shared.upcomingEventNotificationSeconds = Double(value)
		}
		if let value = data.upcomingEventNotificationSetting {
			Settings.shared.upcomingEventNotificationSetting = value
		}
		if let value = data.upcomingLFGNotificationSetting {
			Settings.shared.upcomingLFGNotificationSetting = value
		}
		if let value = data.enableSiteNotificationDataCaching {
			Settings.shared.enableSiteNotificationDataCaching = value
		}
		var localDisables = Settings.shared.disabledFeatures.value
		for pair in data.enableFeatures {
			if let app = SwiftarrClientApp(rawValue: pair.app), let feature = SwiftarrFeature(rawValue: pair.feature) {
				localDisables[app]?.remove(feature)
				if let featureSet = localDisables[app], featureSet.isEmpty {
					localDisables.removeValue(forKey: app)
				}
			}
		}
		for pair in data.disableFeatures {
			if let app = SwiftarrClientApp(rawValue: pair.app), let feature = SwiftarrFeature(rawValue: pair.feature) {
				if localDisables[app] == nil {
					localDisables[app] = Set(arrayLiteral: feature)
				}
				else {
					localDisables[app]?.insert(feature)
				}
			}
		}
		Settings.shared.disabledFeatures = DisabledFeaturesGroup(value: localDisables)
		try await Settings.shared.storeSettings(on: req)
		await logSettingsChanges(settingsBefore: settingsBefore, disabledBefore: disabledBefore, by: cacheUser, on: req)
		return .ok
	}

	/// Writes a `settingsChanged` audit entry if the settings update changed anything. The settings are already stored by this point, so a failure to
	/// log is reported but doesn't fail the request--the admin would just retry a change that already happened.
	private func logSettingsChanges(
		settingsBefore: [String: String],
		disabledBefore: [SwiftarrClientApp: Set<SwiftarrFeature>],
		by user: UserCacheData,
		on req: Request
	) async {
		var details: [String: String] = [:]
		let settingsAfter = SettingsAdminData(Settings.shared).auditSnapshot()
		for (key, after) in settingsAfter where settingsBefore[key] != after {
			details[key] = "\(settingsBefore[key] ?? "") -> \(after)"
		}
		var newlyDisabled: [String] = []
		var newlyEnabled: [String] = []
		let disabledAfter = Settings.shared.disabledFeatures.value
		for app in Set(disabledBefore.keys).union(disabledAfter.keys) {
			let before = disabledBefore[app] ?? []
			let after = disabledAfter[app] ?? []
			newlyDisabled += after.subtracting(before).map { "\(app.rawValue):\($0.rawValue)" }
			newlyEnabled += before.subtracting(after).map { "\(app.rawValue):\($0.rawValue)" }
		}
		if !newlyDisabled.isEmpty {
			details["featuresDisabled"] = newlyDisabled.sorted().joined(separator: ", ")
		}
		if !newlyEnabled.isEmpty {
			details["featuresEnabled"] = newlyEnabled.sorted().joined(separator: ", ")
		}
		guard !details.isEmpty else {
			return
		}
		do {
			try await AuditLogEntry.record(.settingsChanged, subject: "settings", actor: user.userID, details: details, on: req.db)
		}
		catch {
			req.logger.error("Failed to write settings change to the audit log: \(error)")
		}
	}

	/// `GET /api/v3/admin/auditlog`
	///
	/// Returns entries from the audit log (settings and feature-flag changes, auto-quarantines, role grants and revokes, auth rate limit clears), newest first.
	/// TwitarrTeam and above. Moderator actions and Community Support actions have their own logs.
	///
	/// **URL Query Parameters:**
	/// * `?since=DATE` - only entries at or after this time, as an ISO 8601 date.
	/// * `?until=DATE` - only entries before this time.
	/// * `?type=STRING` - only entries of this `AuditEventType`. May be repeated.
	/// * `?start=INT`, `?limit=INT` - pagination, limit 1-200, default 50.
	///
	/// - Returns: `Paginated<AuditLogEntryData>`
	func auditLogHandler(_ req: Request) async throws -> Paginated<AuditLogEntryData> {
		let urlQuery = try req.decodeQuery(AuditLogQuery.self)
		let pagination = urlQuery.pagination(maxPageSize: 200)
		let query = AuditLogEntry.query(on: req.db)
		if let since = urlQuery.since {
			query.filter(\.$createdAt >= since)
		}
		if let until = urlQuery.until {
			query.filter(\.$createdAt < until)
		}
		if let types = urlQuery.type, !types.isEmpty {
			query.filter(\.$eventType ~~ types)
		}
		let total = try await query.count()
		let entries = try await query.copy().sort(\.$createdAt, .descending).range(pagination.range).all()
		return Paginated(
			items: try entries.map { try AuditLogEntryData($0, on: req) },
			paginator: Paginator(total: total, start: pagination.start, limit: pagination.limit)
		)
	}

	/// `GET /api/v3/admin/timezonechanges`
	///
	/// Returns information about the declared time zone changes happening during the cruise.
	///
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `TimeZoneChangeData`
	func timeZoneChangeHandler(_ req: Request) async throws -> TimeZoneChangeData {
		let tzChangeSet = try await TimeZoneChangeSet(req.db)
		let result = TimeZoneChangeData(tzChangeSet)
		return result
	}

	/// `POST /api/v3/admin/serversettings/reloadtzdata`
	///
	///  Reloads the time zone change data from the seed file. Removes all previous entries.
	///
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `HTTP 200 OK` if the settings were updated.
	func reloadTimeZoneChangeData(_ req: Request) async throws -> HTTPStatus {
		let migrator = ImportTimeZoneChanges()
		try await migrator.loadTZFile(on: req.db, isMigrationTime: false)
		// Each user's cached next event and next LFG times were computed from the old table.
		try await req.queue.dispatch(OnDemandUpdateRedisJob.self, .init())
		return .ok
	}
	
	/// `GET /api/v3/admin/rollup`
	/// 
	///  Returns a bunch of summary data about how many rows of certain database objects we've created. Useful when we want to check
	///  whether a certain row-creating  operation is working, whether any operation is creating way more rows than we expect, or just to guage
	///  the popularity of various server features.
	///  
	///  More sophisticated servers run an operation like this on a cronjob and analyze the results each time to check that recent db activity matches expectations.
	///  Mostly this is just a quick way for us to check usage.
	func serverRollupCounts(_ req: Request) async throws -> ServerRollupData {
		return try await ServerRollupData.computeRollupCounts(on: req.db)
	}
	
	
// MARK: - Reg Codes
	/// `GET /api/v3/admin/regcodes/stats`
	///
	///  Returns basic info about how many regcodes have been used to create accounts, and how many there are in total.
	///  In the future, we may add a capability for admins to create and issue replacement codes to users (or pull codes from a pre-allocated
	///  'replacement' list, or something). This returns stats on those theoretical codes too, but the numbers are all 0.
	///
	/// - Returns: `RegistrationCodeStatsData`
	func regCodeStatsHandler(_ req: Request) async throws -> RegistrationCodeStatsData {
		try req.auth.require(UserCacheData.self).guardCanManageAccounts()
		let codeCount = try await RegistrationCode.query(on: req.db).filter(\.$isDiscordUser == false).count()
		let usedCodes = try await RegistrationCode.query(on: req.db).filter(\.$isDiscordUser == false).filter(\.$user.$id != nil).count()
		let allocatedDiscord = try await RegistrationCode.query(on: req.db).filter(\.$isDiscordUser == true).count()
		let assignedDiscord = try await RegistrationCode.query(on: req.db).filter(\.$isDiscordUser == true).filter(\.$discordUsername != nil).count()
		let usedDiscord = try await RegistrationCode.query(on: req.db).filter(\.$isDiscordUser == true).filter(\.$user.$id != nil).count()
		return RegistrationCodeStatsData(
			allocatedCodes: codeCount,
			usedCodes: usedCodes,
			unusedCodes: codeCount - usedCodes,
			allocatedDiscordCodes: allocatedDiscord,
			assignedDiscordCodes: assignedDiscord,
			usedDiscordCodes: usedDiscord,
			adminCodes: 0
		)
	}

	/// `GET /api/v3/admin/regcodes/find/:search_string`
	///
	///  Checks whether a user has been associated with a registration code. Can also be used to check whether a reg code is valid.
	///  Throws when the reg code is not found primarily to help differentiate between "No reg code found" "No User Found" and "User Found" cases.
	///
	/// - Throws: 400 Bad Request if the reg code isn't found in the db or if it's malformed. We don't check too thoroughly whether it's well-formed.
	/// - Returns: [] if no user has created an account using this reg code yet. If they have, returns an array containing the UserHeaders of all users associated with
	/// the registration code. The first item in the array will be the primary account.
	func userForRegCodeHandler(_ req: Request) async throws -> [UserHeader] {
		let cacheUser = try req.auth.require(UserCacheData.self)
		try cacheUser.guardCanManageAccounts()
		guard let rawCode = req.parameters.get(searchStringParam.paramString, as: String.self) else {
			throw Abort(.badRequest, reason: "Missing search parameter")
		}
		let decoded = rawCode.removingPercentEncoding ?? rawCode
		guard RegistrationCode.isWellFormed(decoded) else {
			throw Abort(.badRequest, reason: "Registration code search parameter is malformed.")
		}
		let regCode = RegistrationCode.normalized(decoded)
		guard let foundRecord = try await RegistrationCode.query(on: req.db).filter(\.$code == regCode).with(\.$user).first() else {
			throw Abort(.badRequest, reason: "\(regCode) is not found in the registration code table.")
		}
		guard let parentUser = foundRecord.user else {
			// This is the case where the reg code is valid, exists in the table, but hasn't been used to create a user account.
			return []
		}
		await parentUser.logIfModeratorAction(.regCodeSearched, user: cacheUser, on: req)

		let subAccountIDs = try await User.query(on: req.db).filter(\.$parent.$id == parentUser.id).all()
			.map { try $0.requireID() }
		return req.userCache.getHeaders([try parentUser.requireID()] + subAccountIDs)
	}

	/// `GET /api/v3/admin/regcodes/findbyuser/:userID`
	///
	///  Returns the primary user, all alt users, and registration code for the given user. The input userID can be for the primary user or any of their alts.
	///  If called with a userID that has no associated regcode (e.g. 'admin' or 'moderator'), regCode will be "".
	///
	/// - Throws: 400 Bad Request if the userID isn't found in the db or if it's malformed.
	/// - Returns: [] if no user has created an account using this reg code yet. If they have, returns a one-item array containing the UserHeader of that user.
	func regCodeForUserHandler(_ req: Request) async throws -> RegistrationCodeUserData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		try cacheUser.guardCanManageAccounts()
		let user = try await User.findFromParameter(userIDParam, on: req)
		try cacheUser.guardCanManageAccounts(try await user.allAccounts(on: req.db))
		await user.logIfModeratorAction(.regCodeViewed, user: cacheUser, on: req)
		return try await registrationCodeUserData(for: user, on: req)
	}

	/// `POST /api/v3/admin/regcodes/unlock/:userID`
	///
	/// Re-enables one-time password recovery via registration code for the given user and all of their alt accounts.
	/// Strips the '*' prefix from `User.verification` (see `AuthController.recoveryHandler`) and clears the accounts'
	/// recovery, username lookup, and per-username login rate limits (see `AuthRateLimiter`), so a locked-out user can try again
	/// right away. Per-IP limits are not cleared.
	///
	/// - Throws: 403 if the caller is not TwitarrTeam or an Account Manager. 400 if the userID is missing or unknown.
	/// - Returns: Updated `RegistrationCodeUserData`.
	func unlockRegCodeHandler(_ req: Request) async throws -> RegistrationCodeUserData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		try cacheUser.guardCanManageAccounts()
		let user = try await User.findFromParameter(userIDParam, on: req)
		let allAccounts = try await user.allAccounts(on: req.db)
		try cacheUser.guardCanManageAccounts(allAccounts)
		for account in allAccounts {
			account.unlockVerification()
			try await account.save(on: req.db)
			var buckets: [AuthRateLimiter.Bucket] = [.recovery(account.username), .username(account.username)]
			if let code = account.unspentVerification {
				buckets.append(.usernameLookup(code))
			}
			await AuthRateLimiter.clear(buckets, on: req)
		}
		await user.logIfModeratorAction(.accountUnlocked, user: cacheUser, on: req)
		let targetUserID = try user.requireID()
		req.logger.info(
			"User \(cacheUser.username) (\(cacheUser.userID)) unlocked password recovery for \(user.username) (\(targetUserID))"
		)
		return try await registrationCodeUserData(for: user, on: req)
	}

	/// Builds `RegistrationCodeUserData` for a user (primary plus alts).
	func registrationCodeUserData(for user: User, on req: Request) async throws -> RegistrationCodeUserData {
		let allAccounts = try await user.allAccounts(on: req.db)
		let userIDs = try allAccounts.map { try $0.requireID() }
		let regCodeResult = try await RegistrationCode.query(on: req.db).filter(\.$user.$id ~~ userIDs).first()
		let regCode = regCodeResult?.code ?? ""
		let resultUsers = req.userCache.getHeaders(userIDs)
		let hasUsed = allAccounts.contains { $0.verificationUsed }
		return RegistrationCodeUserData(
			users: resultUsers,
			regCode: regCode,
			isForDiscordUser: regCodeResult?.isDiscordUser ?? false,
			discordUsername: regCodeResult?.discordUsername,
			hasUsedRegCodeForPasswordRecovery: hasUsed,
			accountCreatedAt: allAccounts.first?.createdAt
		)
	}
	
	/// `POST /api/v3/admin/regcodes/discord/allocate/:username`
	/// 
	/// Finds an unallocated regcode that was reserved for Discord users, allocates it and assigns it to the given Discord user. This method allows TwitarrTeam
	/// members to hand out reg codes to be used on the preproduction Twitarr server for account creation, tying those reg codes to a Discord username.
	/// 
	/// This method is for Pre-Production only, as the boat server should not have any regcodes reserved for Discord users in its database.
	func assignDiscordRegCode(_ req: Request) async throws -> RegistrationCodeUserData {
		guard let discordUser = req.parameters.get(searchStringParam.paramString, as: String.self) else {
			throw Abort(.badRequest, reason: "Missing discord uesrname parameter")
		}
		// Check the discord username is valid, according to Discord's guidelines:
		// https://support.discord.com/hc/en-us/articles/12620128861463-New-Usernames-Display-Names
		guard Set("abcdefghijklmnopqrstuvwxyz0123456789._").isSuperset(of: discordUser) else {
			throw Abort(.badRequest, reason: "Invalid discord username. Make sure you're using the username, not the display name.")
		}
		// Find a Discord regcode that isn't assigned to a Discord user, and isn't associated with a Twitarr account.
		let registrationCode = try await RegistrationCode.query(on: req.db).filter(\.$isDiscordUser == true)
				.filter(\.$discordUsername == nil).filter(\.$user.$id == nil).first()
		guard let registrationCode = registrationCode else {
			throw Abort(.badRequest, reason: "No registration codes are available for this purpose.")
		}
		registrationCode.discordUsername = discordUser
		try await registrationCode.save(on: req.db)
		return RegistrationCodeUserData(
			users: [],
			regCode: registrationCode.code,
			isForDiscordUser: true,
			discordUsername: discordUser,
			hasUsedRegCodeForPasswordRecovery: false,
			accountCreatedAt: nil
		)
	}

	// MARK: - Promote/Demote
	/// `GET /api/v3/admin/moderators`
	///
	///  Returns a list of all site moderators. Only TwitarrTeam and above may call this method.
	///
	/// - Returns: Array of `UserHeader`.
	func getModeratorsHandler(_ req: Request) async throws -> [UserHeader] {
		let mods = try await User.query(on: req.db).filter(\.$accessLevel == .moderator).all()
		return try mods.map { try UserHeader(user: $0) }
	}

	/// `POST /api/v3/admin/moderator/promote/:user_id`
	///
	/// Makes the target user a moderator. Only TwitarrTeam and above may call this method. The user must have an access level of `.verified` and not
	/// be temp-quarantined. Unlike the Moderator method that sets access levels, mod promotion only affects the requested account, not
	/// other sub-accounts held by the same user.
	///
	/// - Throws: forbidden if the caller's access level is below the level being granted; badRequest if the target user isn't verified, or if they're temp quarantined.
	/// - Returns: 200 OK if the user was made a mod.
	func makeModeratorHandler(_ req: Request) async throws -> HTTPStatus {
		let actor = try req.auth.require(UserCacheData.self)
		try guardCanManageStaffLevel(actor, .moderator)
		let targetUser = try await User.findFromParameter(userIDParam, on: req)
		try guardNotSpecialAccount(targetUser)
		if targetUser.accessLevel == .moderator {
			throw Abort(.badRequest, reason: "Cannot promote: User is already a moderator.")
		}
		if targetUser.accessLevel > .moderator {
			throw Abort(.badRequest, reason: "Cannot promote to moderator: Access level is above moderator!")
		}
		guard targetUser.accessLevel == .verified else {
			throw Abort(.badRequest, reason: "Only verified users may be promoted to moderators.")
		}
		if let tempQuarantineEndTime = targetUser.tempQuarantineUntil {
			guard tempQuarantineEndTime <= Date() else {
				throw Abort(.badRequest, reason: "Temp Quarantined users may not be promoted to moderators.")
			}
		}
		try await setStaffAccessLevel(.moderator, for: targetUser, by: actor, on: req)
		return .ok
	}

	/// `POST /api/v3/admin/user/demote/:user_id`
	///
	/// Sets the target user's accessLevel to `.verified` if it was `.moderator`, `.twitarrteam`, or `.tho`.
	/// Must be TwitarrTeam or higher to call this. Callers may only demote users at or below their own access level, so TwitarrTeam
	/// can demote moderators and TwitarrTeam members but not THO, and THO can demote THO.
	///
	/// - Throws: forbidden if the target user's access level is above the caller's; badRequest if the target user isn't a mod.
	/// - Returns: 200 OK if the user was demoted successfully.
	func demoteToVerifiedHandler(_ req: Request) async throws -> HTTPStatus {
		let actor = try req.auth.require(UserCacheData.self)
		let targetUser = try await User.findFromParameter(userIDParam, on: req)
		guard targetUser.accessLevel >= .moderator else {
			throw Abort(
				.badRequest,
				reason: "User is not at moderator/twitarrteam/THO level: cannot demote to verified."
			)
		}
		try guardCanManageStaffLevel(actor, targetUser.accessLevel)
		try guardNotSpecialAccount(targetUser)
		try await setStaffAccessLevel(.verified, for: targetUser, by: actor, on: req)
		// Moderator/TwitarrTeam access is what let them read the shared mailboxes.
		try await FezController().removeStaleMailboxPivots(for: targetUser.requireID(), on: req)
		return .ok
	}

	/// `GET /api/v3/admin/twitarrteam`
	///
	///  Returns a list of all TwitarrTeam members. Only TwitarrTeam and above may call this method.
	///
	/// - Returns: Array of `UserHeader`.
	func getTwitarrTeamHandler(_ req: Request) async throws -> [UserHeader] {
		let twitarrTeam = try await User.query(on: req.db).filter(\.$accessLevel == .twitarrteam).all()
		return try twitarrTeam.map { try UserHeader(user: $0) }
	}

	/// `POST /api/v3/admin/twitarrteam/promote/:user_id`
	///
	/// Makes the target user a member of TwitarrTeam. Only TwitarrTeam and above may call this method. The user must have an access level of `.verified` and not
	/// be temp-quarantined.
	///
	/// - Throws: forbidden if the caller's access level is below the level being granted; badRequest if the target user isn't verified, or if they're temp quarantined.
	/// - Returns: 200 OK if the user was made a member of TwitarrTeam.
	func makeTwitarrTeamHandler(_ req: Request) async throws -> HTTPStatus {
		let actor = try req.auth.require(UserCacheData.self)
		try guardCanManageStaffLevel(actor, .twitarrteam)
		let targetUser = try await User.findFromParameter(userIDParam, on: req)
		try guardNotSpecialAccount(targetUser)
		if targetUser.accessLevel == .twitarrteam {
			throw Abort(.badRequest, reason: "Cannot promote: User is already at level twitarrteam.")
		}
		if targetUser.accessLevel > .twitarrteam {
			throw Abort(.badRequest, reason: "Cannot promote to twitarrteam: Access level is above twitarrteam!")
		}
		guard targetUser.accessLevel >= .verified else {
			throw Abort(.badRequest, reason: "Only verified users may be promoted to twitarrteam.")
		}
		if let tempQuarantineEndTime = targetUser.tempQuarantineUntil {
			guard tempQuarantineEndTime <= Date() else {
				throw Abort(.badRequest, reason: "Temp Quarantined users may not be promoted to twitarrteam.")
			}
		}
		try await setStaffAccessLevel(.twitarrteam, for: targetUser, by: actor, on: req)
		return .ok
	}

	/// `GET /api/v3/admin/tho`
	///
	///  Returns a list of all users with THO access level. Only TwitarrTeam and above may call this method.
	///
	///  THO access level lets users promote other users to Modaerator and TwitarrTeam access, and demote to Banned status. THO users can also post notifications
	///  and set daily themes.
	///
	/// - Returns: Array of `UserHeader`.
	func getTHOHandler(_ req: Request) async throws -> [UserHeader] {
		let tho = try await User.query(on: req.db).filter(\.$accessLevel == .tho).all()
		return try tho.map { try UserHeader(user: $0) }
	}

	/// `POST /api/v3/admin/tho/promote/:user_id`
	///
	/// Makes the target user a member of THO (The Home Office). Only THO and above may call this method. The user must have an access level of `.verified` and not
	/// be temp-quarantined.
	///
	/// - Throws: forbidden if the caller's access level is below the level being granted; badRequest if the target user isn't verified, or if they're temp quarantined.
	/// - Returns: 200 OK if the user was made a member of THO.
	func makeTHOHandler(_ req: Request) async throws -> HTTPStatus {
		let actor = try req.auth.require(UserCacheData.self)
		try guardCanManageStaffLevel(actor, .tho)
		let targetUser = try await User.findFromParameter(userIDParam, on: req)
		try guardNotSpecialAccount(targetUser)
		if targetUser.accessLevel == .tho {
			throw Abort(.badRequest, reason: "Cannot promote: User is already at level THO.")
		}
		if targetUser.accessLevel > .tho {
			throw Abort(.badRequest, reason: "Cannot promote to THO: Access level is above THO!")
		}
		guard targetUser.accessLevel >= .verified else {
			throw Abort(.badRequest, reason: "Only verified users may be promoted to THO.")
		}
		if let tempQuarantineEndTime = targetUser.tempQuarantineUntil {
			guard tempQuarantineEndTime <= Date() else {
				throw Abort(.badRequest, reason: "Temp Quarantined users may not be promoted to THO.")
			}
		}
		try await setStaffAccessLevel(.tho, for: targetUser, by: actor, on: req)
		return .ok
	}

	/// `GET /api/v3/admin/userroles/:user_role`
	///
	///  Returns a list of all users that have the given role. Only TwitarrTeam and above may call this method.
	///
	/// - Returns: Array of `UserHeader`.
	func getUsersWithRole(_ req: Request) async throws -> [UserHeader] {
		let role = try userRoleFromParameter(req)
		let userIDsWithRole = try await User.query(on: req.db).join(UserRole.self, on: \User.$id == \UserRole.$user.$id)
			.filter(UserRole.self, \.$role == role).all(\.$id)
		return req.userCache.getHeaders(userIDsWithRole)
	}

	/// `POST /api/v3/admin/userroles/:user_id/addrole/:user_role`
	///
	/// Adds the given role to the given user's role list. Only TwitarrTeam and above may call this method.
	///
	/// - Throws: badRequest if the target user already has the role, or isn't a verified user.
	/// - Returns: 200 OK if the user now has the given role.
	func addRoleForUser(_ req: Request) async throws -> HTTPStatus {
		let actor = try req.auth.require(UserCacheData.self)
		let targetUser = try await User.findFromParameter(userIDParam, on: req)
		let role = try userRoleFromParameter(req)
		try await addUserRole(role, to: targetUser, by: actor, on: req)
		return .ok
	}

	/// `POST /api/v3/admin/userroles/:user_id/removerole/:user_role`
	///
	/// Removes the given role from the target user's role list. Only TwitarrTeam and above may call this method.
	///
	/// - Throws: notFound if the target user doesn't exist.
	/// - Returns: 200 OK. Does not error if the target user doesn't have the role.
	func removeRoleForUser(_ req: Request) async throws -> HTTPStatus {
		let actor = try req.auth.require(UserCacheData.self)
		let role = try userRoleFromParameter(req)
		let targetUser = try await User.findFromParameter(userIDParam, on: req)
		try await removeUserRole(role, from: targetUser, by: actor, on: req)
		return .ok
	}
	
	// MARK: - Schedule Updating
	
	/// `POST /api/v3/admin/schedule/update`
	///
	///  Handles the POST of a new schedule .ics file.
	///
	///  - Warning: Updating the schedule isn't thread-safe, especially if admin is logged in twice. Uploading a schedule file while another
	///  admin account was attempting to apply its contents will cause errors. Once uploaded, an events file should be safe to verify and
	///  apply multiple times in parallel.
	///
	/// - Parameter requestBody: `EventsUpdateData` which is really one big String (the .ics file) wrapped in JSON.
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `HTTP 200 OK`
	func scheduleUploadPostHandler(_ req: Request) async throws -> HTTPStatus {
		var schedule = try req.content.decode(EventsUpdateData.self).schedule
		schedule = schedule.replacingOccurrences(of: "&amp;", with: "&")
		schedule = schedule.replacingOccurrences(of: "\\,", with: ",")
		if schedule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			schedule = emptySchedulePayload
		}
		try await stageSchedule(ByteBuffer(string: schedule), at: uploadSchedulePath(), on: req)
		return .ok
	}

	/// `POST /api/v3/admin/schedule/upload`
	///
	/// Handles the POST of a new schedule in sched.com API format: the raw JSON response from sched.com's
	/// `GET /api/session/export?format=json` endpoint. For servers that can't reach sched.com themselves; another machine
	/// can fetch the export and pass it along. Replaces any previously uploaded schedule, including `.ics` uploads.
	/// Like an `.ics` upload, this only stages the schedule; use `GET /api/v3/admin/schedule/verify` and
	/// `POST /api/v3/admin/schedule/update/apply` to review and apply it.
	///
	/// - Parameter requestBody: JSON array of Sched sessions.
	/// - Throws: 400 error if the body isn't valid Sched session data.
	/// - Returns: `HTTP 200 OK`
	func schedSessionUploadPostHandler(_ req: Request) async throws -> HTTPStatus {
		guard let body = req.body.data else {
			throw Abort(.badRequest, reason: "No schedule data in request.")
		}
		// Make sure the data is usable before staging it.
		_ = try SchedSession.decodeSessions(from: body).compactMap { try $0.makeEvent() }
		try await stageSchedule(body, at: uploadScheduleJSONPath(), on: req)
		return .ok
	}

	/// `POST /api/v3/admin/schedule/fetch`
	///
	/// Gets the current schedule from the sched.com API and stages it, as if it had been uploaded with
	/// `POST /api/v3/admin/schedule/upload`. Requires the server to have a Sched API key and access to sched.com.
	///
	/// - Throws: 400 or 5xx error if the Sched API couldn't be reached or returned bad data.
	/// - Returns: `HTTP 200 OK`
	func schedSessionFetchHandler(_ req: Request) async throws -> HTTPStatus {
		let sessions = try await SchedClient(client: req.client).exportSessions()
		_ = try sessions.compactMap { try $0.makeEvent() }
		try await stageSchedule(ByteBuffer(data: try JSONEncoder().encode(sessions)), at: uploadScheduleJSONPath(), on: req)
		return .ok
	}

	/// `GET /api/v3/admin/schedule/verify`
	///
	///  Returns a struct showing the differences between the current schedule and the (already uploaded and saved to a local file) new schedule.
	///
	///  - Note: This is a separate GET call, instead of the response from POSTing the updated .ics file, so that verifying and applying a schedule
	///  update can be idempotent. Once an update is uploaded, you can call the validate and apply endpoints repeatedly if necessary.
	///
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `EventUpdateDifferenceData`
	func scheduleChangeVerificationHandler(_ req: Request) async throws -> EventUpdateDifferenceData {
		let staged = try await loadStagedSchedule(on: req)
		return try await EventParser().validateEvents(staged.events, updatesAgeRating: staged.updatesAgeRating, on: req.db)
	}

	/// `POST /api/v3/admin/schedule/update/apply`
	///
	/// Applies schedule changes to the schedule. Reads in a previously uploaded schedule (`.ics` or Sched API format) and creates,
	/// deletes, and updates Event objects as necessary. If `forumPosts` is `true`, creates posts in Event forums notifying users of the schedule
	/// change. Whether `forumPosts` is true or not, forums are created for new Events, and forum titles and initial posts are updated to match
	/// the updated event info.
	///
	/// **URL Query Parameters:**
	///
	/// - `?processDeletes=true` to delete existing events not in the update list. Only set this if the update file is a comprehensive list of all events.
	/// - `?forumPosts=true` to create posts in the Event Forum of each modified event, alerting readers of the event change. We may want to forego
	///   	 	change posts if we update the schedule as soon as we board the ship. For events created by this update, we always try to create and associate
	///   	 	a forum for the event.
	///
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `HTTP 200 OK`
	func scheduleChangeApplyHandler(_ req: Request) async throws -> HTTPStatus {
		let user = try req.auth.require(UserCacheData.self)
		let applyQuery = try req.decodeQuery(ScheduleChangeApplyQuery.self)
		let processDeletes = applyQuery.processDeletes == true
		let makeForumPosts = applyQuery.forumPosts == true
		let staged = try await loadStagedSchedule(on: req)
		let differences =  try await EventParser().validateEvents(staged.events, updatesAgeRating: staged.updatesAgeRating,
				on: req.db)
		try await EventParser().updateDatabase(from: staged.events, updatesAgeRating: staged.updatesAgeRating, on: req.db,
				forumAuthor: user.makeHeader(), processDeletes: processDeletes, makeForumPosts: makeForumPosts)
		try await ScheduleLog(diff: differences, isAutomatic: false).save(on: req.db)
		return .ok
	}
	
	/// `GET /api/v3/admin/schedule/viewlog`
	///
	///  Gets the last 100 entries in the schedule update log, showing what the automatic (and manual) updates to the schedule have been doing.
	///
	/// - Returns: `[EventUpdateLogData]` the most recent 100 log entries, in descending order of update time.
	func scheduleChangeLogHandler(_ req: Request) async throws -> [EventUpdateLogData] {
		let logEntries = try await ScheduleLog.query(on: req.db).sort(\.$createdAt, .descending).limit(100).all()
		return try logEntries.map { try .init($0) }
	}
	
	/// `GET /api/v3/admin/schedule/viewlog/:log_id`
	///
	/// ** Parameters:**
	/// - `:log_id` the ID of the schedule change log entry to return.
	/// 
	///  NOTE: Unless you've requested the most recent change, the returned data may not match the state of the schedule in the db.  
	///
	/// - Returns: `EventUpdateDifferenceData` showing what events were modified by this change to the schedule
	func scheduleGetLogEntryHandler(_ req: Request) async throws -> EventUpdateDifferenceData {
		guard let entryIDString = req.parameters.get(scheduleLogIDParam.paramString, as: String.self), let entryID = Int(entryIDString) else {
			throw Abort(.badRequest, reason: "Could not parse log ID from request URL.")
		}
		guard let entry = try await ScheduleLog.query(on: req.db).filter(\.$id == entryID).first() else {
			throw Abort(.badRequest, reason: "No schedule log entry with this ID.")
		}
		guard let differenceData = entry.differenceData else {
			// Return an empty difference data object if this was an automatic schedule update that resulted in no changes.
			return EventUpdateDifferenceData()
		}
		// Yes, in this case we're decoding the JSON into the struct just so the response builder can encode it back.
		return try JSONDecoder().decode(EventUpdateDifferenceData.self, from: differenceData)
	}

	/// `GET /api/v3/admin/schedule/reload`
	///
	/// Trigger a reload of the Sched event schedule. Normally this happens automatically every hour.
	///
	/// - Returns: HTTP 200 OK.
	func reloadScheduleHandler(_ req: Request) async throws -> HTTPStatus {
		try await req.queue.dispatch(OnDemandScheduleUpdateJob.self, .init())
		return .ok
	}

	/// `POST /api/v3/admin/notifications/reload`
	///
	/// Trigger an internal consistency check job for Redis data.
	///
	/// - Returns: HTTP 200 OK.
	func triggerConsistencyJobHandler(_ req: Request) async throws -> HTTPStatus {
		try await req.queue.dispatch(OnDemandUpdateRedisJob.self, .init())
		return .ok
	}
	
	/// `POST /api/v3/admin/authratelimits/clear`
	///
	/// Clears every current login rate limit lockout (see `AuthRateLimiter`): for usernames, registration codes, and client
	/// IPs alike. Locked-out users can try again immediately, and their next lockout starts back at the shortest duration.
	/// Failed attempts that haven't reached a limit yet keep counting.
	///
	/// - Returns: `AuthRateLimitClearData` with the number of lockouts cleared.
	func clearAuthRateLimitsHandler(_ req: Request) async throws -> AuthRateLimitClearData {
		let cacheUser = try req.auth.require(UserCacheData.self)
		let cleared = await AuthRateLimiter.clearAllLockouts(on: req)
		req.logger.notice("User \(cacheUser.username) (\(cacheUser.userID)) cleared \(cleared) auth rate limit lockouts")
		try await AuditLogEntry.record(.authRateLimitsCleared, subject: "authratelimits", actor: cacheUser.userID,
				details: ["cleared": String(cleared)], on: req.db)
		return AuthRateLimitClearData(clearedCount: cleared)
	}

	// MARK: - Bulk User Update
	
	/// `GET /api/v3/admin/bulkuserfile/download`
	///
	///  Handles the GET of a userfile. A userfile is a zip file continaing a bunch of user records, with profile data and avatars. Intended to be used to
	///  facilitate server-to-server transfer of users.
	///  
	///  Warning: Uses blocking IO--the thing that isn't great for multithreaded servers. 
	///
	/// - Parameter requestBody: `EventsUpdateData` which is really one big String (the .ics file) wrapped in JSON.
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `HTTP 200 OK`
	func userfileDownloadHandler(_ req: Request) async throws -> Response {
		guard Settings.shared.minAccessLevel == .admin else {
			throw Abort(.badRequest, reason: "Server should be in admin-only mode before downloading a userfile archive.")
		}
		guard Settings.shared.enablePreregistration == false else {
			throw Abort(.badRequest, reason: "Server's 'enable pre-embark UI' setting should be OFF before downloading a userfile archive.")
		}
		let archiveName = "Twitarr_userfile"
		let temporaryDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
				.appendingPathComponent(UUID().uuidString, isDirectory: true)
		let sourceDirectoryURL = temporaryDirectoryURL.appendingPathComponent(archiveName, isDirectory: true)
		try FileManager.default.createDirectory(at: sourceDirectoryURL, withIntermediateDirectories: true)
		// Get the list of users we'll be archiving, save to 'userfile.json'
		let users = try await User.query(on: req.db)
				.filter(\.$verification != "generated user")
				.filter(\.$verification != nil)
				.join(RegistrationCode.self, on: \User.$id == \RegistrationCode.$user.$id)
				.filter(RegistrationCode.self, \RegistrationCode.$isDiscordUser == false)
				// If the user has favorited a now-(soft)-deleted event this will throw an exception
				// without withDeleted: true. This is safe to include in the export because it likely
				// wont match anything on the import and fail less verbosely.
				//
				// Filtering out deleted events seemed to be a whole pain so I elected to include
				// them instead.
				.with(\.$favoriteEvents.$pivots) { favoriteEvent in
					favoriteEvent.with(\.$event, withDeleted: true)
				}
				.with(\.$favorites) { favorite in
					favorite.with(\.$favorite)
				}
				.with(\.$roles)
				.with(\.$performer) { performer in
					performer.with(\.$events)
				}
				.all()
		// LFGs and Personal/Private Events travel with their owner. Seamail is never exported.
		let ownedFezzes = try await FriendlyFez.query(on: req.db)
				.filter(\.$fezType ~~ FezType.preregistrationTypes)
				.filter(\.$cancelled == false)
				.sort(\.$createdAt, .ascending)
				.all()
		let fezzesByOwner = Dictionary(grouping: ownedFezzes, by: { $0.$owner.id })
		let userData = users.compactMap { UserSaveRestoreData(user: $0, fezzes: fezzesByOwner[$0.id ?? UUID()] ?? []) }
		let performers = try await Performer.query(on: req.db).filter(\.$officialPerformer == true).with(\.$events).all()
		let performerData = try performers.map { try PerformerUploadData($0) }
		let needsPhotographerEvents = try await Event.query(on: req.db).filter(\.$needsPhotographer == true).all().map { $0.uid }
		let dailyThemes = try await DailyTheme.query(on: req.db).all()
		let dailyThemeData = dailyThemes.map { DailyThemeSaveRestoreData($0) }
		let hunts = try await Hunt.query(on: req.db).with(\.$puzzles).all()
		let huntData = hunts.map { HuntSaveRestoreData($0, $0.puzzles) }
		let locationData = try await Location.query(on: req.db).all().map { LocationSaveRestoreData($0) }
		let dto = SaveRestoreData(users: userData, performers: performerData, needsPhotographer: needsPhotographerEvents,
				dailyThemes: dailyThemeData, hunts: huntData, locations: locationData)
		let data = try JSONEncoder().encode(dto)
		let userfile = sourceDirectoryURL.appendingPathComponent("userfile.json", isDirectory: true)
		try data.write(to: userfile, options: .atomic)

		// Copy user avatar images into the '/images' dir inside our temp dir.
		let destImageDir = sourceDirectoryURL.appendingPathComponent("userImages", isDirectory: true)
		try FileManager.default.createDirectory(at: destImageDir, withIntermediateDirectories: true)
		let imageNames = users.compactMap { $0.userImage } + users.compactMap { $0.performer?.photo } +
				performerData.compactMap { $0.photo.filename } + dailyThemes.compactMap { $0.image } +
				hunts.flatMap { $0.puzzles.compactMap { $0.stickerFilename } }
		for imageName in imageNames {
			do {
				let imgSource = Settings.shared.userImagesRootPath.appendingPathComponent(ImageSizeGroup.full.rawValue)
						.appendingPathComponent(String(imageName.prefix(2)))
						.appendingPathComponent(imageName)
				let imgDest = destImageDir.appendingPathComponent(imageName, isDirectory: false)
				try FileManager.default.copyItem(at: imgSource, to: imgDest)
			}
			catch {
				req.logger.error("While copying userImage: \(error.localizedDescription)")
			}
		}
		// Zip the whole thing, stream download it.
		let zipDestURL = temporaryDirectoryURL.appendingPathComponent("\(archiveName).zip")
		try FileManager.default.zipItem(at: sourceDirectoryURL, to: zipDestURL, compressionMethod: .deflate)
		let	response = req.fileio.streamFile(at: zipDestURL.path)
		response.headers.replaceOrAdd(name: "Content-Disposition", value: "attachment; filename=\"\(archiveName).zip\"")
		return response
	}

	/// `POST /api/v3/admin/bulkuserfile/upload`
	///
	///  Handles the POST of a new userfile.
	///
	/// - Parameter requestBody: `Data` of the zip'ed userfile..
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `HTTP 200 OK`
	func userfileUploadPostHandler(_ req: Request) async throws -> HTTPStatus {
		guard Settings.shared.minAccessLevel == .admin else {
			throw Abort(.badRequest, reason: "Server must be in admin-only mode when uploading a userfile archive.")
		}
		guard Settings.shared.enablePreregistration == false else {
			throw Abort(.badRequest, reason: "Server's 'enable pre-embark UI' setting should be OFF when uploading a userfile archive.")
		}
		let destDirPath = try uploadUserDirPath()
		try? FileManager.default.removeItem(at: destDirPath)
		let destFilePath = try uploadUserfilePath()
		// If we attempt an upload, it's important we end up with the uploaded file or nothing at the filepath.
		// Leaving the previous file there would be bad. Also, 'unzippedDirPath' is what the zipfile *should* create 
		// when we unzip it, but what it actually creates is embedded in the zipfile itself.
		let unzippedDirPath = destDirPath.appendingPathComponent("Twitarr_userfile", isDirectory: true)
		guard !FileManager.default.fileExists(atPath: destFilePath.path), !FileManager.default.fileExists(atPath: unzippedDirPath.path) else {
			throw Abort(.internalServerError, reason: "Userfile upload dir not empty after emptying it--this could lead to applying a previously-uploaded userfile and not the one you tried to upload just now.")
		}
				
		_ = FileManager.default.createFile(atPath: destFilePath.path, contents: nil)
		if let fileHandle = FileHandle(forWritingAtPath: destFilePath.path)  {
			defer {
				try? fileHandle.close()
			}
			for try await fileChunk in req.body {
				fileHandle.seekToEndOfFile()
				fileHandle.write(Data(buffer: fileChunk))
			}
		}
		else {		
			throw Abort(.internalServerError, reason: "Could not open file for writing Userfile zip contents.")
		}
		try FileManager.default.unzipItem(at: destFilePath, to: destDirPath)
		let userfileJsonPath = try uploadUserDirPath().appendingPathComponent("Twitarr_userfile/userfile.json", isDirectory: false)
		guard FileManager.default.fileExists(atPath: userfileJsonPath.path) else {
			throw Abort(.badRequest, reason: "userfile.json file not found in zip file after expansion. Is this the correct user archive file?")
		}
		return .ok
	}

	/// `GET /api/v3/admin/bulkuserfile/verify`
	///
	///  Returns a struct showing the differences between the current schedule and the (already uploaded and saved to a local file) new schedule.
	///
	///  - Note: This is a separate GET call, instead of the response from POSTing the updated .ics file, so that verifying and applying a schedule
	///  update can be idempotent. Once an update is uploaded, you can call the validate and apply endpoints repeatedly if necessary.
	///
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `EventUpdateDifferenceData`
	func userfileVerificationHandler(_ req: Request) async throws -> BulkUserUpdateVerificationData {
		return try await importUsersFromUploadedUserfile(req, verifyOnly: true)
	}

	/// `POST /api/v3/admin/bulkuserfile/update/apply`
	///
	/// 
	///
	/// - Throws: A 5xx response should be reported as a likely bug, please and thank you.
	/// - Returns: `HTTP 200 OK`
	func userfileApplyHandler(_ req: Request) async throws -> BulkUserUpdateVerificationData {
		return try await importUsersFromUploadedUserfile(req, verifyOnly: false)
	}
	
	// MARK: - Utilities

	// Imports each user in the userfile into the database. 
	func importUsersFromUploadedUserfile(_ req: Request, verifyOnly: Bool) async throws -> BulkUserUpdateVerificationData {
		guard Settings.shared.minAccessLevel == .admin else {
			throw Abort(.badRequest, reason: "Bulk User Import is only allowed when the server is in Admin-only mode..")
		}
		guard Settings.shared.enablePreregistration == false else {
			throw Abort(.badRequest, reason: "Server's 'enable pre-embark UI' setting must be OFF when performing bulk user import.")
		}
		let filepath = try uploadUserDirPath().appendingPathComponent("Twitarr_userfile/userfile.json", isDirectory: false)
		guard FileManager.default.fileExists(atPath: filepath.path) else {
			throw Abort(.badRequest, reason: "userfile.json file not found in zip file.")
		}
		let buffer = try await req.fileio.collectFile(at: filepath.path)
		let importData = try JSONDecoder().decode(SaveRestoreData.self, from: buffer)
		var verification = BulkUserUpdateVerificationData(forVerification: verifyOnly)
		for newUser in importData.users where newUser.parentUsername == nil {
			await importUser(req, userToImport: newUser, verifyOnly: verifyOnly, verification: &verification)
		}
		for newUser in importData.users where newUser.parentUsername != nil {
			await importUser(req, userToImport: newUser, verifyOnly: verifyOnly, verification: &verification)
		}
		for userToImport in importData.users {
			await importUserFavorites(req, userToImport: userToImport, verifyOnly: verifyOnly, verification: &verification)
		}
		for userToImport in importData.users {
			await importUserFezzes(req, userToImport: userToImport, verifyOnly: verifyOnly, verification: &verification)
		}
		for performer in importData.performers {
			await importPerformer(req, performerData: performer, verifyOnly: verifyOnly, verification: &verification)
		}
		for needsPhotog in importData.needsPhotographer {
			await importNeedPhotographer_Event(req, eventUID: needsPhotog, verifyOnly: verifyOnly, verification: &verification)
		}
		for theme in importData.dailyThemes {
			await importDailyTheme(req, themeData: theme, verifyOnly: verifyOnly, verification: &verification)
		}
		for hunt in importData.hunts {
			await importHunt(req, huntData: hunt, verifyOnly: verifyOnly, verification: &verification)
		}
		await importLocations(req, locations: importData.locations ?? [], verifyOnly: verifyOnly, verification: &verification)
		return verification
	}

	// Imports a single user, as described in a `UserSaveRestoreData` struct, into the `User` table. Does a bunch of validity checcks
	// as part of importing, records results of the import in an existing `BulkUserUpdateVerificationData` structure.
	//
	// Since we don't want an error thrown during a single user's import to fail the entire operation, and also *some* errors shouldn't 
	// cancel a single user's import, and we want to log all the errors that occur, this method has some zany error handling.
	func importUser(_ req: Request, userToImport: UserSaveRestoreData, verifyOnly: Bool, verification: inout BulkUserUpdateVerificationData) async {
		// Exists because we can't pass the inout verification struct into the transaction
		enum ImportResult {
			case duplicate
			case regCodeConflict(String)
			case usernameConflict(String)
			case noRegCodeFound(String)
			case errorNotImported(String)
			case imported(UUID?)
		}
		
		// Copy the userImage first; in the db transaction below we set the user.userImage to nil if the userImage copy failed. 
		var copiedUserImage: String?
		var imageImportError: String?
		do {
			if let userImage = userToImport.userImage {
				copiedUserImage = try await copyImage(userImage, verifyOnly: verifyOnly, on: req)
			}
		}
		catch {
			// Gets added to verification.otherErrors if the user import succeeds.
			imageImportError = "Couldn't copy userImage for user \(userToImport.username): \(error.localizedDescription)"
		}
		
		let userImage = copiedUserImage
		var importedUserID: UUID?
		do {
			let importResult: ImportResult = try await req.db.transaction { transaction in
				if let _ = try await User.query(on: transaction).filter(\.$verification == userToImport.verification.lowercased())
						.filter(\.$username == userToImport.username).first() {
					return .duplicate
				}
				if PrivilegedUser.isReservedUsername(userToImport.username) {
					return .errorNotImported("Username \"\(userToImport.username)\" is reserved")
				}
				if let dbUserNameMatch = try await User.query(on: transaction).filter(\.$username == userToImport.username).first() {
					return .usernameConflict(dbUserNameMatch.username)
				}
				guard let regCode = try await RegistrationCode.query(on: transaction).filter(\.$code == userToImport.verification).first() else {
					return .noRegCodeFound(userToImport.username)
				}
				let newUser = User(username: userToImport.username, password: userToImport.password, recoveryKey: userToImport.recoveryKey, 
						accessLevel: userToImport.accessLevel)
				if let parentUsername = userToImport.parentUsername {
					guard let parentUser = try await User.query(on: transaction).filter(\.$username == parentUsername).first()  else {
						return .errorNotImported("While importing alternate account \"\(userToImport.username)\": Couldn't find primary account to attach")
					}
					guard parentUser.$parent.id == nil else {
						return .errorNotImported("While importing alternate account \"\(userToImport.username)\": 'parent' account is not a primary account")
					}
					guard parentUser.verification == userToImport.verification else {
						return .errorNotImported("While importing alternate account \"\(userToImport.username)\": primary account has different verification code.")
					}
					let altAccountCount = try await User.query(on: transaction).filter(\.$parent.$id == parentUser.requireID()).count()
					guard altAccountCount < Settings.shared.maxAlternateAccounts else {
						return .errorNotImported("While importing alternate account \"\(userToImport.username)\": Maximum number of alternate accounts reached.")
					}
					newUser.$parent.id = try parentUser.requireID()
				}
				else if regCode.$user.id != nil {
					// If the regcode is already assigned, it's an error unless we're adding an alt account to the same primary, with the same regcode
					return .regCodeConflict("While importing \"\(userToImport.username)\": Reg code already in use") 
				}
				newUser.verification = userToImport.verification
				newUser.displayName = userToImport.displayName
				newUser.realName = userToImport.realName
				newUser.userImage = userImage
				newUser.about = userToImport.about
				newUser.email = userToImport.email
				newUser.homeLocation = userToImport.homeLocation
				newUser.message = userToImport.message
				newUser.preferredPronoun = userToImport.preferredPronoun
				newUser.roomNumber = userToImport.roomNumber
				newUser.displayName = userToImport.displayName
				newUser.dinnerTeam = userToImport.dinnerTeam
				newUser.discordUsername = userToImport.discordUsername
				newUser.buildUserSearchString()
				if verifyOnly {
					return .imported(nil)
				}
				else {
					try await newUser.save(on: transaction)
					let newUserID = try newUser.requireID()
					regCode.$user.id = newUserID
					try await regCode.save(on: transaction)
					for role in userToImport.roles {
						let newRole = UserRole(user: newUserID, role: role)
						try await newRole.save(on: transaction)
					}
					return try .imported(newUser.requireID())
				}
			}
			switch importResult {
				case .duplicate:
					verification.userCounts.duplicateCount += 1
				case .usernameConflict(let name): verification.usernameConflicts.append("User \(name) already exists; tied to a different reg code")
					verification.userCounts.errorCount += 1
				case .regCodeConflict(let errorstring): verification.regCodeConflicts.append(errorstring)
					verification.userCounts.errorCount += 1
				case .noRegCodeFound(let name): verification.errorNotImported.append("While importing \(name): Reg code doesn't match any code in db")
					verification.userCounts.errorCount += 1
				case .errorNotImported(let err): verification.errorNotImported.append(err.localizedDescription)
					verification.userCounts.errorCount += 1
				case .imported(let userID): importedUserID = userID
					verification.userCounts.importedCount += 1
			}
		}
		catch {
			verification.errorNotImported.append("During db transaction for user \(userToImport.username): \(error.localizedDescription)")
			verification.userCounts.errorCount += 1
		}
		verification.userCounts.totalRecordsProcessed += 1
		
		// Now do other importing actions related to this user; stuff that shouldn't fail the user import transaction if it doesn't work
		if let newUserID = importedUserID {
			do {
				// Import the user's Performer; attach the Performer to shadow events they're running
				if let performerData = userToImport.performer {
					await importPerformer(req, performerData: performerData, verifyOnly: verifyOnly, userID: newUserID, verification: &verification)
				}

				if !verifyOnly {
					// Add the user to the userCache
					try await req.userCache.updateUser(newUserID)
					guard let addedUser = try await User.find(newUserID, on: req.db) else {
						throw Abort(.internalServerError, reason: "User not found in User table")
					}
					if let err = imageImportError {
						verification.otherErrors.append(err)
					}
					// Import the user's favorited events
					let eventList = Set(userToImport.favoriteEvents + userToImport.photographerEvents)
					let matchedEvents = try await Event.query(on: req.db).filter(\.$uid ~~ eventList).all()
					for event in matchedEvents {
						try await event.$favorites.attach(addedUser, on: req.db) { pivot in
							pivot.favorite = userToImport.favoriteEvents.contains(event.uid)
							pivot.photographer = userToImport.photographerEvents.contains(event.uid)
							// "Shouldn't" occur, but let's disallow pivots where neither favorite nor photographer are true.
							if !(pivot.favorite || pivot.photographer) {
								pivot.favorite = true
							}
						}
					}
					_ = try await storeNextFollowedEvent(userID: newUserID, on: req)
				}				
			}
			catch {
				verification.otherErrors.append(error.localizedDescription)
			}
		}
	}
	
	// Imports favorite user relationships for a user. This must be called after all users have been imported
	// so that the target favorite users exist in the database.
	// If `verifyOnly` is set, no db changes occur, but `verification` gets filled in with any import errors.
	func importUserFavorites(_ req: Request, userToImport: UserSaveRestoreData, verifyOnly: Bool, verification: inout BulkUserUpdateVerificationData) async {
		do {
			// Find the user by username
			guard let user = try await User.query(on: req.db).filter(\.$username == userToImport.username).first() else {
				// User wasn't imported, skip favorite processing
				return
			}
			let userID = try user.requireID()
			
			// Import the user's favorited users
			if !userToImport.favoriteUsers.isEmpty {
				let matchedUsers = try await User.query(on: req.db).filter(\.$username ~~ userToImport.favoriteUsers).all()
				if verifyOnly {
					// Just verify - check if all favorite users exist
					let favoriteUsernames = Set(userToImport.favoriteUsers)
					let matchedUsernames = Set(matchedUsers.map { $0.username })
					let missingUsers = favoriteUsernames.subtracting(matchedUsernames)
					if !missingUsers.isEmpty {
						verification.otherErrors.append("User \(userToImport.username) has favorite users that don't exist: \(missingUsers.joined(separator: ", "))")
					}
				}
				else {
					// Actually import the relationships
					for favoriteUser in matchedUsers {
						let favoriteUserID = try favoriteUser.requireID()
						// Check if the relationship already exists to avoid duplicates
						let existingFavorite = try await UserFavorite.query(on: req.db)
							.filter(\UserFavorite.$user.$id == userID)
							.filter(\UserFavorite.$favorite.$id == favoriteUserID)
							.first()
						if existingFavorite == nil {
							try await UserFavorite(userID: userID, favoriteUserID: favoriteUserID).save(on: req.db)
						}
					}
				}
			}
		}
		catch {
			verification.otherErrors.append("Error importing favorite users for \(userToImport.username): \(error.localizedDescription)")
		}
	}
	
	// Imports the LFGs and Personal/Private Events a user created. Must be called after the users have been imported.
	// Fezzes are only attached to a DB user whose registration code matches the file's user, so a username or reg code conflict
	// can't hand someone else's account these fezzes.
	// Fezzes keep their exported IDs. Safe to re-run: a fez is skipped if the owner already has one with that ID (or, for older
	// userfiles without IDs, one with the same type, title and start time). An ID that belongs to another user's fez is an error.
	// If `verifyOnly` is set, no db changes occur, but `verification` gets filled in with the counts and any import errors.
	func importUserFezzes(_ req: Request, userToImport: UserSaveRestoreData, verifyOnly: Bool, verification: inout BulkUserUpdateVerificationData) async {
		guard let fezzesToImport = userToImport.fezzes, !fezzesToImport.isEmpty else {
			return
		}
		let validFezzes = fezzesToImport.filter { $0.fezType.isPreregistrationType }
		let invalidCount = fezzesToImport.count - validFezzes.count
		verification.fezCounts.totalRecordsProcessed += fezzesToImport.count
		if invalidCount > 0 {
			verification.fezCounts.errorCount += invalidCount
			verification.otherErrors.append("User \(userToImport.username) has \(invalidCount) chat(s) in the userfile that aren't LFGs or Personal/Private Events, which can't be imported.")
		}
		do {
			let user = try await User.query(on: req.db).filter(\.$username == userToImport.username).first()
			guard let user = user else {
				if verifyOnly {
					// The owner hasn't been created yet (verify doesn't save users), so there's nothing to dedupe against.
					verification.fezCounts.importedCount += validFezzes.count
				}
				else {
					verification.fezCounts.errorCount += validFezzes.count
					verification.otherErrors.append("Couldn't import LFGs/events for \(userToImport.username): user was not imported.")
				}
				return
			}
			guard user.verification == userToImport.verification.lowercased() else {
				verification.fezCounts.errorCount += validFezzes.count
				verification.otherErrors.append("Couldn't import LFGs/events for \(userToImport.username): the account in the database has a different registration code.")
				return
			}
			let userID = try user.requireID()
			for fezData in validFezzes {
				if let fezID = fezData.id {
					// Includes deleted fezzes, since their IDs are still taken.
					if let existing = try await FriendlyFez.query(on: req.db).withDeleted().filter(\.$id == fezID).first() {
						if existing.$owner.id == userID {
							verification.fezCounts.duplicateCount += 1
						}
						else {
							verification.fezCounts.errorCount += 1
							verification.otherErrors.append("Couldn't import \"\(fezData.title)\" for \(userToImport.username): its ID \(fezID) belongs to another user's chat.")
						}
						continue
					}
				}
				else {
					let existing = try await FriendlyFez.query(on: req.db)
							.filter(\.$owner.$id == userID)
							.filter(\.$fezType == fezData.fezType)
							.filter(\.$title == fezData.title)
							.filter(\.$startTime == fezData.startTime)
							.first()
					if existing != nil {
						verification.fezCounts.duplicateCount += 1
						continue
					}
				}
				if !verifyOnly {
					let fez = FriendlyFez(owner: userID, fezType: fezData.fezType, visibility: fezData.visibility, title: fezData.title,
							info: fezData.info, location: fezData.location, startTime: nil, endTime: nil,
							minCapacity: fezData.minCapacity, maxCapacity: fezData.maxCapacity)
					// Keep the exporting server's ID so links to this fez work on both servers.
					fez.id = fezData.id
					// The exported times are already port time; set them directly rather than converting again.
					fez.startTime = fezData.startTime
					fez.startSecondPass = fezData.startSecondPass ?? false
					fez.endTime = fezData.endTime
					fez.participantArray = [userID]
					try await req.db.transaction { db in
						try await fez.save(on: db)
						try await fez.$participants.attach(user, on: db, {
							$0.readCount = 0
							$0.hiddenCount = 0
						})
					}
					await dispatchEffect(on: req) {
						try await storeNextJoinedAppointment(userID: userID, on: req)
					}
				}
				verification.fezCounts.importedCount += 1
			}
		}
		catch {
			verification.fezCounts.errorCount += 1
			verification.otherErrors.append("Error importing LFGs/events for \(userToImport.username): \(error.localizedDescription)")
		}
	}

	// Imports a single performer into the Performer table. Works with both official and non-official (shadow) performers.
	// For a shadow performer, you must set the userID of the Twitarr user that 'owns' the performer object.
	// If `verifyOnly` is set, no db changes occur, but `verification` gets filled in with any import errors.
	func importPerformer(_ req: Request, performerData: PerformerUploadData, verifyOnly: Bool, userID: UUID? = nil,
			verification: inout BulkUserUpdateVerificationData) async {
		// Copy the performer's image first;
		var copiedUserImage: String?
		do {
			if let image = performerData.photo.filename {
				copiedUserImage = try await copyImage(image, verifyOnly: verifyOnly, on: req)
			}
		}
		catch {
			verification.otherErrors.append("Couldn't copy photo for Performer named \(performerData.name): \(error.localizedDescription)")
		}
		
		verification.performerCounts.totalRecordsProcessed += 1
		do {
			if performerData.isOfficialPerformer, userID != nil {
				throw ImportError("Official performers cannot be attached to a user.")
			}
			else if !performerData.isOfficialPerformer, userID == nil {
				throw ImportError("Shadow event performers must have a user attached.")
			}
			
			if let foundPerformer = try await Performer.query(on: req.db).filter(\.$name == performerData.name).first() {
				if foundPerformer.officialPerformer != performerData.isOfficialPerformer {
					throw ImportError("Found Performer in db with same name as import record, but officialPerformer bool doesn't match.")
				}
				if let userID = userID, foundPerformer.$user.id != userID {
					throw ImportError("Performer already exists and is associated with a different user.")
				}
				verification.performerCounts.duplicateCount += 1
				return
			}
			else if let userID = userID, let foundSameUser = try await Performer.query(on: req.db).filter(\.$user.$id == userID).first() {
				throw ImportError("Associated user \"\(foundSameUser.name)\" already has a performer record, with a different name")
			}
			var performer = Performer()
			try await PerformerController().buildPerformerFromUploadData(performer: &performer, uploadData: performerData, on: req)
			performer.$user.id = userID
			performer.$photo.value = copiedUserImage
			// The performer and its event links are written together. Events that can't be found are reported, not fatal.
			let performerToSave = performer
			var missingEventErrors: [String] = []
			if !verifyOnly {
				missingEventErrors = try await req.db.transaction { db -> [String] in
					try await performerToSave.save(on: db)			// Updates or creates
					var errors: [String] = []
					for eventUID in performerData.eventUIDs {
						guard let event = try await Event.query(on: db).filter(\.$uid == eventUID).first() else {
							errors.append("Couldn't find Event that Performer \"\(performerData.name)\" is performing in: UID = \(eventUID)")
							continue
						}
						let attachedEvent = try await EventPerformer.query(on: db)
								.filter(\.$performer.$id == performerToSave.requireID()).filter(\.$event.$id == event.requireID()).first()
						if attachedEvent == nil {
							let newEventPerformer = EventPerformer()
							newEventPerformer.$performer.id = try performerToSave.requireID()
							newEventPerformer.$event.id = try event.requireID()
							try await newEventPerformer.save(on: db)
						}
					}
					return errors
				}
			}
			else {
				for eventUID in performerData.eventUIDs {
					if try await Event.query(on: req.db).filter(\.$uid == eventUID).first() == nil {
						missingEventErrors.append("Couldn't find Event that Performer \"\(performerData.name)\" is performing in: UID = \(eventUID)")
					}
				}
			}
			verification.otherErrors.append(contentsOf: missingEventErrors)
			verification.performerCounts.importedCount += 1
		}
		catch {
			verification.otherErrors.append("Error when importing Performer \"\(performerData.name)\": \(error.localizedDescription)")
			verification.performerCounts.errorCount += 1
		}
	}
	
	// Imports a single "Needs Photographer" flag, which is a field in the Event model. This fn works on a single Event
	// at a time due to the way verification works. Even then, this could work as a single fn that takes the array of Event UIDs,
	// but this makes the fn work the same way as the other importers.
	func importNeedPhotographer_Event(_ req: Request, eventUID: String, verifyOnly: Bool, 
			verification: inout BulkUserUpdateVerificationData) async {
		do {
			verification.needsPhotographerCounts.totalRecordsProcessed += 1
			guard let event = try await Event.query(on: req.db).filter(\Event.$uid == eventUID).first() else {
				throw ImportError("Event not found in database.")
			}
			if event.needsPhotographer {
				verification.needsPhotographerCounts.duplicateCount += 1
				return
			}
			event.needsPhotographer = true
			if !verifyOnly {
				try await event.save(on: req.db)
			}
			verification.needsPhotographerCounts.importedCount += 1
		}
		catch {
			verification.needsPhotographerCounts.errorCount += 1
			verification.otherErrors.append("Error when importing Needs Photographer flag for event with UID \(eventUID): \(error.localizedDescription)")
		}
	}

	// Imports a single DailyTheme. `cruiseDay` is unique in the db, so we use it to detect duplicates--this lets the same
	// bulk import file be applied more than once without creating multiple theme records for the same day.
	func importDailyTheme(_ req: Request, themeData: DailyThemeSaveRestoreData, verifyOnly: Bool,
			verification: inout BulkUserUpdateVerificationData) async {
		// Copy the theme's image first, if it has one.
		var copiedImage: String?
		do {
			if let image = themeData.image {
				copiedImage = try await copyImage(image, verifyOnly: verifyOnly, on: req)
			}
		}
		catch {
			verification.otherErrors.append("Couldn't copy image for Daily Theme \"\(themeData.title)\": \(error.localizedDescription)")
		}

		verification.dailyThemeCounts.totalRecordsProcessed += 1
		do {
			if try await DailyTheme.query(on: req.db).filter(\.$cruiseDay == themeData.cruiseDay).first() != nil {
				verification.dailyThemeCounts.duplicateCount += 1
				return
			}
			let theme = DailyTheme(title: themeData.title, info: themeData.info, image: copiedImage, day: themeData.cruiseDay)
			if !verifyOnly {
				try await theme.save(on: req.db)
			}
			verification.dailyThemeCounts.importedCount += 1
		}
		catch {
			verification.otherErrors.append("Error when importing Daily Theme \"\(themeData.title)\": \(error.localizedDescription)")
			verification.dailyThemeCounts.errorCount += 1
		}
	}

	// Imports a single Hunt, along with all of its child Puzzles, as a single unit. Hunt has no natural unique key, so
	// we dedupe on title--if a Hunt with the same title already exists we assume it's a true duplicate (e.g. this import
	// file was already applied) and skip it rather than trying to merge/update its puzzles.
	func importHunt(_ req: Request, huntData: HuntSaveRestoreData, verifyOnly: Bool,
			verification: inout BulkUserUpdateVerificationData) async {
		verification.huntCounts.totalRecordsProcessed += 1
		do {
			if try await Hunt.query(on: req.db).filter(\.$title == huntData.title).first() != nil {
				verification.huntCounts.duplicateCount += 1
				return
			}
			if !verifyOnly {
				try await req.db.transaction { transaction in
					let hunt = try Hunt(title: huntData.title, description: huntData.description)
					try await hunt.create(on: transaction)
					for puzzleData in huntData.puzzles {
						var copiedImage: String?
						if let stickerFilename = puzzleData.stickerFilename {
							copiedImage = try await copyImage(stickerFilename, verifyOnly: false, on: req)
						}
						let puzzle = try Puzzle(hunt: hunt, title: puzzleData.title, body: puzzleData.body,
								answer: puzzleData.answer, hints: puzzleData.hints, unlockTime: puzzleData.unlockTime,
								stickerFilename: copiedImage)
						try await puzzle.create(on: transaction)
					}
				}
			}
			verification.huntCounts.importedCount += 1
		}
		catch {
			verification.otherErrors.append("Error when importing Hunt \"\(huntData.title)\": \(error.localizedDescription)")
			verification.huntCounts.errorCount += 1
		}
	}

	// Imports Locations. Sched locations match on `schedID`; custom locations match on case-insensitive display name, the same
	// rule the create endpoint uses. Existing locations are never renamed (Sched sync owns that) or unhidden, but an
	// export that has a location hidden hides it here too.
	func importLocations(_ req: Request, locations: [LocationSaveRestoreData], verifyOnly: Bool,
			verification: inout BulkUserUpdateVerificationData) async {
		var existing: [Location]
		do {
			existing = try await Location.query(on: req.db).all()
		}
		catch {
			verification.locationCounts.totalRecordsProcessed += locations.count
			verification.locationCounts.errorCount += locations.count
			verification.otherErrors.append("Error when loading Locations for import: \(error.localizedDescription)")
			return
		}
		for locationData in locations {
			verification.locationCounts.totalRecordsProcessed += 1
			let trimmedName = locationData.name.trimmingCharacters(in: .whitespaces)
			let trimmedAddress = locationData.address.trimmingCharacters(in: .whitespaces)
			do {
				let match: Location?
				if let schedID = locationData.schedID {
					match = existing.first { $0.schedID == schedID }
				}
				else {
					let wanted = Location.displayName(name: trimmedName, address: trimmedAddress).lowercased()
					match = existing.first { $0.displayName.lowercased() == wanted }
				}
				if let match = match {
					if locationData.isHidden && !match.isHidden {
						match.isHidden = true
						if !verifyOnly {
							try await match.save(on: req.db)
						}
						verification.locationCounts.importedCount += 1
					}
					else {
						verification.locationCounts.duplicateCount += 1
					}
					continue
				}
				let location = Location(schedID: locationData.schedID, name: trimmedName, address: trimmedAddress,
						isHidden: locationData.isHidden)
				if !verifyOnly {
					try await location.save(on: req.db)
				}
				existing.append(location)
				verification.locationCounts.importedCount += 1
			}
			catch {
				verification.otherErrors.append("Error when importing Location \"\(locationData.name)\": \(error.localizedDescription)")
				verification.locationCounts.errorCount += 1
			}
		}
	}

	// Copy an image from the uploaded data bundle to the expected location on the filesystem.
	func copyImage(_ image: String, verifyOnly: Bool, on req: Request) async throws -> String {
		// The name comes from the uploaded userfile and is used to build both paths below, so it must not be able to
		// reach outside either directory.
		guard isServerImageFilename(image) else {
			throw Abort(.badRequest, reason: "Invalid image filename")
		}
		let archiveSource = try uploadUserDirPath().appendingPathComponent("Twitarr_userfile/userImages", isDirectory: true)
				.appendingPathComponent(image)
		let serverImageDestDir = Settings.shared.userImagesRootPath.appendingPathComponent(ImageSizeGroup.full.rawValue)
				.appendingPathComponent(String(image.prefix(2)))
		let serverImageDest = serverImageDestDir.appendingPathComponent(image)
		if !FileManager.default.fileExists(atPath: archiveSource.path) {
			throw Abort(.badRequest, reason: "Source image file not found")
		}
		if !verifyOnly, !FileManager.default.fileExists(atPath: serverImageDest.path) {
			// Testing this requires copying from Computer A to Computer B or otherwise
			// wiping the local images directory.
			if (!FileManager.default.fileExists(atPath: serverImageDestDir.path)) {
				try FileManager.default.createDirectory(at: serverImageDestDir, withIntermediateDirectories: true)
			}
			try FileManager.default.copyItem(at: archiveSource, to: serverImageDest)
		}
		if !verifyOnly {
			try await regenerateThumbnail(for: serverImageDest, on: req)
		}
		return image
	}

	// Gets the path where the uploaded schedule is kept. Only one schedule file can be in the hopper at a time.
	// This fn ensures intermediate directories are created.
	func uploadSchedulePath() throws -> URL {
		let filePath = Settings.shared.adminDirectoryPath.appendingPathComponent("uploadschedule.ics")
		return filePath
	}

	// Gets the path where an uploaded schedule in Sched API (JSON) format is kept. At most one of this and
	// `uploadSchedulePath()` holds a file at any time.
	func uploadScheduleJSONPath() throws -> URL {
		return Settings.shared.adminDirectoryPath.appendingPathComponent("uploadschedule.json")
	}

	// Writes an uploaded schedule to `filepath`, first removing any previously uploaded schedule in either format.
	// If we attempt an upload, it's important we end up with the uploaded file or nothing in the hopper.
	// Leaving the previous file there would be bad.
	private func stageSchedule(_ data: ByteBuffer, at filepath: URL, on req: Request) async throws {
		try? FileManager.default.removeItem(at: uploadSchedulePath())
		try? FileManager.default.removeItem(at: uploadScheduleJSONPath())
		try await req.fileio.writeFile(data, at: filepath.path)
	}

	// Reads the uploaded schedule, in whichever format it was uploaded.
	private func loadStagedSchedule(on req: Request) async throws -> (events: [Event], updatesAgeRating: Bool) {
		let jsonPath = try uploadScheduleJSONPath()
		if FileManager.default.fileExists(atPath: jsonPath.path) {
			let buffer = try await req.fileio.collectFile(at: jsonPath.path)
			let events = try SchedSession.decodeSessions(from: buffer).compactMap { try $0.makeEvent() }
			return (events, true)
		}
		let buffer = try await req.fileio.collectFile(at: uploadSchedulePath().path)
		guard let scheduleFileStr = buffer.getString(at: 0, length: buffer.readableBytes) else {
			throw Abort(.badRequest, reason: "Could not read schedule file.")
		}
		return (try EventParser().parse(scheduleFileStr), false)
	}

	private var emptySchedulePayload: String {
		"""
		BEGIN:VCALENDAR
		VERSION:2.0
		X-WR-CALNAME:jococruise2026
		X-WR-CALDESC:Event Calendar
		METHOD:PUBLISH
		CALSCALE:GREGORIAN
		PRODID:-//Sched.com JoCo Cruise 2026//EN
		X-WR-TIMEZONE:UTC
		END:VCALENDAR
		"""
	}

	// Gets the directory path to the directory where we store the "Twitarr_userfile.zip" and the unzipped "Twitarr_userfile" dir.
	// Creates the dir if necessary. 
	func uploadUserDirPath() throws -> URL {
		let dirPath = Settings.shared.adminDirectoryPath.appendingPathComponent("uploadUserfileDir")
		try FileManager.default.createDirectory(at: dirPath, withIntermediateDirectories: true)
		return dirPath
	}
	
	// Gets the path where the uploaded userfile.zip is kept. Only one file can be in the hopper at a time.
	// The folder decompressed from the ZIP archive will be right alonsize the archive, at "/<adminDirectoryPath>/Twitarr_userfile/"
	// This fn ensures intermediate directories are created.
	func uploadUserfilePath() throws -> URL {
		let filePath = try uploadUserDirPath().appendingPathComponent("Twitarr_userfile.zip")
		return filePath
	}

	// An error type for the admin-level bulk importers to use. Really it just wraps a string; its purpose is to enable
	// localizedError to work correclty.
	struct ImportError: LocalizedError {
		var str: String
		public var errorDescription: String? { return str }
		init(_ string: String) {
			str = string
		}
	}
}

