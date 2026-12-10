import Foundation
import Testing
@testable import swiftarr

// Tests for FezContentData and PersonalEventContentData validation logic.
// FezContentData has interesting branching by fezType plus startTime/endTime
// throw-based 24-hour cap; PersonalEventContentData has a similar 24-hour cap.
class FezAndEventValidationTests {

	private let decoder = ValidatingJSONDecoder()

	private func validationErrors<T: Decodable>(_ type: T.Type, _ json: String) throws -> [String] {
		let data = json.data(using: .utf8)!
		let result = try decoder.validate(type, from: data)
		return result?.validationFailures.map { $0.errorString } ?? []
	}

	// MARK: - FezContentData base fixture

	private func fezJSON(
		fezType: String = "activity",
		title: String = "Card games",
		info: String = "Looking for cribbage partners",
		location: String? = "Card Room",
		startTime: String? = nil,
		endTime: String? = nil
	) -> String {
		var fields = [
			#""fezType":"\#(fezType)""#,
			#""title":"\#(title)""#,
			#""info":"\#(info)""#,
			#""minCapacity":2"#,
			#""maxCapacity":4"#,
			#""initialUsers":[]"#,
		]
		if let location { fields.append(#""location":"\#(location)""#) }
		if let startTime { fields.append(#""startTime":"\#(startTime)""#) }
		if let endTime { fields.append(#""endTime":"\#(endTime)""#) }
		return "{" + fields.joined(separator: ",") + "}"
	}

	// MARK: - FezContentData — title bounds (always checked)

	@Test
	func testFez_TitleTooShort() throws {
		let errs = try validationErrors(FezContentData.self, fezJSON(title: "x"))
		#expect(errs.contains("title field has a 2 character minimum"))
	}

	@Test
	func testFez_TitleTooLong() throws {
		let title = String(repeating: "a", count: 101)
		let errs = try validationErrors(FezContentData.self, fezJSON(title: title))
		#expect(errs.contains("title field has a 100 character limit"))
	}

	// MARK: - FezContentData — info/location only validated for non-chat types

	@Test
	func testFez_OpenChatType_SkipsInfoCheck() throws {
		// 'open' chat type → info not required to be ≥2 chars
		let errs = try validationErrors(FezContentData.self, fezJSON(fezType: "open", info: "x"))
		#expect(!errs.contains("info field has a 2 character minimum"))
	}

	@Test
	func testFez_ClosedChatType_SkipsInfoCheck() throws {
		let errs = try validationErrors(FezContentData.self, fezJSON(fezType: "closed", info: ""))
		#expect(!errs.contains("info field has a 2 character minimum"))
	}

	@Test
	func testFez_ActivityType_InfoTooShort() throws {
		let errs = try validationErrors(FezContentData.self, fezJSON(fezType: "activity", info: "x"))
		#expect(errs.contains("info field has a 2 character minimum"))
	}

	@Test
	func testFez_ActivityType_LocationTooShort() throws {
		let errs = try validationErrors(FezContentData.self, fezJSON(fezType: "activity", location: "ab"))
		#expect(errs.contains("location field has a 3 character minimum"))
	}

	@Test
	func testFez_ActivityType_HappyPath() throws {
		#expect((try validationErrors(FezContentData.self, fezJSON())).isEmpty)
	}

	@Test
	func testFez_BothCreatorFlagsAreRejected() throws {
		let json = fezJSON().dropLast() + #","createdByModerator":true,"createdByTwitarrTeam":true}"#
		let errs = try validationErrors(FezContentData.self, String(json))
		#expect(errs.contains("cannot create as both @moderator and @TwitarrTeam"))
	}

	// MARK: - FezContentData — startTime/endTime throw paths

	@Test
	func testFez_StartTimeWithoutEndTime_Throws() {
		let json = fezJSON(startTime: "2024-03-12T15:00:00.000Z")
		#expect(throws: (any Error).self) { try validationErrors(FezContentData.self, json) }
	}

	@Test
	func testFez_EndMoreThan24HoursAfterStart_Throws() {
		let json = fezJSON(
			startTime: "2024-03-12T15:00:00.000Z",
			endTime: "2024-03-13T16:00:00.000Z" // 25h later
		)
		#expect(throws: (any Error).self) { try validationErrors(FezContentData.self, json) }
	}

	@Test
	func testFez_EndExactly24HoursAfterStart_OK() throws {
		let json = fezJSON(
			startTime: "2024-03-12T15:00:00.000Z",
			endTime: "2024-03-13T15:00:00.000Z" // exactly 24h
		)
		#expect((try validationErrors(FezContentData.self, json)).isEmpty)
	}

	@Test
	func testFez_EndBeforeStart_Throws() {
		let json = fezJSON(startTime: "2024-03-12T15:00:00.000Z", endTime: "2024-03-12T14:00:00.000Z")
		#expect(throws: (any Error).self) { try validationErrors(FezContentData.self, json) }
	}

	@Test
	func testFez_WallClockTimes_OK() throws {
		let json = fezJSON(startTime: "2027-02-24T23:30", endTime: "2027-02-25T02:30:00")
		#expect((try validationErrors(FezContentData.self, json)).isEmpty)
	}

	@Test
	func testFez_WallClockEndBeforeStart_Throws() {
		let json = fezJSON(startTime: "2027-02-24T14:00", endTime: "2027-02-24T13:00")
		#expect(throws: (any Error).self) { try validationErrors(FezContentData.self, json) }
	}

	/// A typo'd date is a 400, not a silent move to another day.
	/// Each end is an hour after the date the bad start would silently roll over to, so only the bad start can fail validation.
	@Test(arguments: [("2027-02-30T10:00", "2027-03-02T11:00"), ("2027-02-29T10:00", "2027-03-01T11:00"),
			("2027-13-01T10:00", "2028-01-01T11:00"), ("2027-02-24T24:00", "2027-02-25T01:00"), ("2027-02-24T10:60", "2027-02-24T12:00"),
			("2027-02-24T10:00:60", "2027-02-24T11:00")])
	func testFez_ImpossibleWallClock_Throws(_ startTime: String, _ endTime: String) {
		let json = fezJSON(startTime: startTime, endTime: endTime)
		#expect(throws: (any Error).self) { try validationErrors(FezContentData.self, json) }
	}

	@Test(arguments: [("2028-02-29T10:00", "2028-02-29T11:00"), ("2027-02-28T23:59:59", "2027-03-01T00:30"),
			("2027-01-31T00:00", "2027-01-31T01:00")])
	func testFez_EdgeOfMonthWallClock_OK(_ startTime: String, _ endTime: String) throws {
		let json = fezJSON(startTime: startTime, endTime: endTime)
		#expect((try validationErrors(FezContentData.self, json)).isEmpty)
	}

	@Test
	func testFez_MixedWallClockAndInstant_Throws() {
		let json = fezJSON(startTime: "2027-02-24T14:00", endTime: "2027-02-24T20:00:00.000Z")
		#expect(throws: (any Error).self) { try validationErrors(FezContentData.self, json) }
	}

	@Test
	func testFez_MalformedTime_Throws() {
		let json = fezJSON(startTime: "Wednesday at 2", endTime: "Wednesday at 3")
		#expect(throws: (any Error).self) { try validationErrors(FezContentData.self, json) }
	}

	// MARK: - FezContentData — optional firstPost (nested PostContentData validation)

	private func fezJSONWithFirstPost(firstPostText: String, images: String = "[]") -> String {
		let base = fezJSON()
		// Splice a "firstPost" field into the base fixture's object.
		let firstPostJSON = #""firstPost":{"text":"\#(firstPostText)","images":\#(images)}"#
		return String(base.dropLast()) + "," + firstPostJSON + "}"
	}

	@Test
	func testFez_NoFirstPost_HappyPath() throws {
		// Regression check: omitting firstPost entirely still validates cleanly.
		#expect((try validationErrors(FezContentData.self, fezJSON())).isEmpty)
	}

	@Test
	func testFez_FirstPost_HappyPath() throws {
		#expect((try validationErrors(FezContentData.self, fezJSONWithFirstPost(firstPostText: "Hello there!"))).isEmpty)
	}

	@Test
	func testFez_FirstPost_EmptyText_PropagatesPostContentDataValidation() throws {
		let errs = try validationErrors(FezContentData.self, fezJSONWithFirstPost(firstPostText: ""))
		#expect(errs.contains("post text cannot be empty."))
	}

	@Test
	func testFez_FirstPost_TextTooLong_PropagatesPostContentDataValidation() throws {
		let text = String(repeating: "a", count: 2048)
		let errs = try validationErrors(FezContentData.self, fezJSONWithFirstPost(firstPostText: text))
		#expect(errs.contains("post length of \(text.count) is over the 2048 character limit"))
	}

	// MARK: - PersonalEventContentData

	private func eventJSON(
		title: String = "My event",
		startTime: String = "2024-03-12T15:00:00.000Z",
		endTime: String = "2024-03-12T16:00:00.000Z"
	) -> String {
		return #"{"title":"\#(title)","startTime":"\#(startTime)","endTime":"\#(endTime)","participants":[]}"#
	}

	@Test
	func testPersonalEvent_HappyPath() throws {
		#expect((try validationErrors(PersonalEventContentData.self, eventJSON())).isEmpty)
	}

	@Test
	func testPersonalEvent_TitleTooShort() throws {
		let errs = try validationErrors(PersonalEventContentData.self, eventJSON(title: "x"))
		#expect(errs.contains("title field has a 2 character minimum"))
	}

	@Test
	func testPersonalEvent_TitleTooLong() throws {
		let title = String(repeating: "a", count: 101)
		let errs = try validationErrors(PersonalEventContentData.self, eventJSON(title: title))
		#expect(errs.contains("title field has a 100 character limit"))
	}

	@Test
	func testPersonalEvent_LongerThan24Hours_Throws() {
		let json = eventJSON(
			startTime: "2024-03-12T15:00:00.000Z",
			endTime: "2024-03-13T16:00:00.000Z"
		)
		#expect(throws: (any Error).self) { try validationErrors(PersonalEventContentData.self, json) }
	}

	@Test
	func testPersonalEvent_WallClockTimes_OK() throws {
		let json = eventJSON(startTime: "2027-02-24T14:00", endTime: "2027-02-24T15:00")
		#expect((try validationErrors(PersonalEventContentData.self, json)).isEmpty)
		let decoded = try decoder.decode(PersonalEventContentData.self, from: Data(json.utf8))
		#expect(decoded.$startTime == .wallClock)
		#expect(FezContentData(privateEvent: decoded).$endTime == .wallClock)
	}

	@Test
	func testPersonalEvent_EndBeforeStart_Throws() {
		let json = eventJSON(startTime: "2024-03-12T15:00:00.000Z", endTime: "2024-03-12T14:59:00.000Z")
		#expect(throws: (any Error).self) { try validationErrors(PersonalEventContentData.self, json) }
	}

	// MARK: - FezController.resolveVisibilityForCreate (issue #470 "unlisted" Private Events)

	@Test
	func testResolveVisibilityForCreate_LFG_DefaultsToPublic() throws {
		let visibility = try FezController().resolveVisibilityForCreate(fezType: .activity, requested: nil)
		#expect(visibility == .public)
	}

	@Test
	func testResolveVisibilityForCreate_Seamail_DefaultsToPrivate() throws {
		let visibility = try FezController().resolveVisibilityForCreate(fezType: .closed, requested: nil)
		#expect(visibility == .private)
	}

	@Test
	func testResolveVisibilityForCreate_PersonalEvent_DefaultsToPrivate() throws {
		let visibility = try FezController().resolveVisibilityForCreate(fezType: .personalEvent, requested: nil)
		#expect(visibility == .private)
	}

	@Test
	func testResolveVisibilityForCreate_PrivateEvent_DefaultsToPrivate() throws {
		let visibility = try FezController().resolveVisibilityForCreate(fezType: .privateEvent, requested: nil)
		#expect(visibility == .private)
	}

	@Test
	func testResolveVisibilityForCreate_PrivateEvent_CanRequestUnlisted() throws {
		let visibility = try FezController().resolveVisibilityForCreate(fezType: .privateEvent, requested: .unlisted)
		#expect(visibility == .unlisted)
	}

	@Test
	func testResolveVisibilityForCreate_PrivateEvent_RejectsPublic() {
		#expect(throws: (any Error).self) { try FezController().resolveVisibilityForCreate(fezType: .privateEvent, requested: .public) }
	}

	@Test
	func testResolveVisibilityForCreate_LFG_RejectsNonDefault() {
		#expect(throws: (any Error).self) { try FezController().resolveVisibilityForCreate(fezType: .activity, requested: .private) }
	}

	@Test
	func testResolveVisibilityForCreate_Seamail_RejectsNonDefault() {
		#expect(throws: (any Error).self) { try FezController().resolveVisibilityForCreate(fezType: .closed, requested: .unlisted) }
	}

	// MARK: - UserRecoveryData

	private func recoveryJSON(username: String = "skyler", recoveryKey: String = "abc123", newPassword: String = "newpass1") -> String {
		return #"{"username":"\#(username)","recoveryKey":"\#(recoveryKey)","newPassword":"\#(newPassword)"}"#
	}

	@Test
	func testRecovery_HappyPath() throws {
		#expect((try validationErrors(UserRecoveryData.self, recoveryJSON())).isEmpty)
	}

	@Test
	func testRecovery_RecoveryKeyTooShort() throws {
		let errs = try validationErrors(UserRecoveryData.self, recoveryJSON(recoveryKey: "abc"))
		#expect(errs.contains("password/recovery code has a 6 character minimum"))
	}

	@Test
	func testRecovery_NewPasswordTooShort() throws {
		let errs = try validationErrors(UserRecoveryData.self, recoveryJSON(newPassword: "abc"))
		#expect(errs.contains(passwordLengthError))
	}

	@Test
	func testRecovery_BadUsername_PropagatesUsernameValidations() throws {
		let errs = try validationErrors(UserRecoveryData.self, recoveryJSON(username: "x"))
		#expect(errs.contains("username has a 2 character minimum"))
	}
}
