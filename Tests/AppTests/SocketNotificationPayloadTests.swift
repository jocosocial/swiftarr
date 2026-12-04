import Foundation
import Testing
@testable import swiftarr

/// Tests the JSON that notification websocket clients receive. Clients rely on `contentID` to deep link to the content
/// and on `secondaryContentID` to know which parent (the forum) a post belongs to.
class SocketNotificationPayloadTests {

	private let forumID = UUID().uuidString

	// `type` is a synthesized-Codable enum, so it encodes as `{"forumMention": {}}`.
	private func payload(_ type: NotificationType) throws -> [String: Any] {
		let msg = SocketNotificationData(type, info: "info", id: type.objectID())
		let data = try JSONEncoder().encode(msg)
		return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
	}

	// MARK: - Forum events include the forum

	@Test
	func testForumMention_IncludesPostAndForum() throws {
		let json = try payload(.forumMention(42, forumID))
		#expect((json["type"] as? [String: Any])?["forumMention"] != nil)
		#expect(json["contentID"] as? String == "42")
		#expect(json["secondaryContentID"] as? String == forumID)
	}

	@Test
	func testModeratorForumMention_IncludesPostAndForum() throws {
		let json = try payload(.moderatorForumMention(42, forumID))
		#expect((json["type"] as? [String: Any])?["moderatorForumMention"] != nil)
		#expect(json["contentID"] as? String == "42")
		#expect(json["secondaryContentID"] as? String == forumID)
	}

	@Test
	func testTwitarrTeamForumMention_IncludesPostAndForum() throws {
		let json = try payload(.twitarrTeamForumMention(42, forumID))
		#expect((json["type"] as? [String: Any])?["twitarrTeamForumMention"] != nil)
		#expect(json["contentID"] as? String == "42")
		#expect(json["secondaryContentID"] as? String == forumID)
	}

	@Test
	func testAlertwordPost_IncludesPostAndForum() throws {
		let json = try payload(.alertwordPost("kraken", 42, forumID))
		#expect((json["type"] as? [String: Any])?["alertwordPost"] != nil)
		#expect(json["contentID"] as? String == "42")
		#expect(json["secondaryContentID"] as? String == forumID)
	}

	// MARK: - Other events are unchanged

	@Test
	func testChatUnreadMsg_HasNoSecondaryContentID() throws {
		let fezID = UUID()
		let json = try payload(.chatUnreadMsg(fezID, .open))
		#expect(json["contentID"] as? String == fezID.uuidString)
		#expect(json["secondaryContentID"] == nil)
	}

	@Test
	func testPhoneCall_HasNoSecondaryContentID() throws {
		let callID = UUID()
		let data = try JSONEncoder().encode(SocketNotificationData(forCallAnswered: callID))
		let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
		#expect(json["contentID"] as? String == callID.uuidString)
		#expect(json["secondaryContentID"] == nil)
	}

	// MARK: - Missing forum info

	@Test
	func testForumMention_WithoutForum_OmitsSecondaryContentID() throws {
		let json = try payload(.forumMention(42))
		#expect(json["contentID"] as? String == "42")
		#expect(json["secondaryContentID"] == nil)
	}

	// MARK: - Bookkeeping isn't affected by the forum

	@Test
	func testForumID_DoesNotChangeRedisFieldNames() {
		#expect(NotificationType.forumMention(42, forumID).redisFieldName() == NotificationType.forumMention(0).redisFieldName())
		#expect(
			NotificationType.alertwordPost("kraken", 42, forumID).redisFieldName() ==
			NotificationType.alertwordPost("kraken", 0).redisFieldName()
		)
	}

	// MARK: - notificationID (notification log de-dupe)

	@Test
	func testNotificationID_WhenProvided_IsIncludedInPayload() throws {
		let notificationID = UUID()
		let msg = SocketNotificationData(.forumMention(7), info: "info", id: "7", notificationID: notificationID)
		let data = try JSONEncoder().encode(msg)
		let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
		#expect(json["notificationID"] as? String == notificationID.uuidString)
	}

	@Test
	func testNotificationID_WhenOmitted_IsNotInPayload() throws {
		let json = try payload(.forumMention(7))
		#expect(json["notificationID"] == nil)
	}

	// MARK: - author

	@Test
	func testAuthor_WhenProvided_IsIncludedInPayload() throws {
		let header = UserHeader(userID: UUID(), username: "kraken", displayName: "The Kraken", userImage: nil,
				preferredPronoun: nil)
		let msg = SocketNotificationData(.forumMention(42, forumID), info: "info", id: "42", author: header)
		let data = try JSONEncoder().encode(msg)
		let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
		let author = try #require(json["author"] as? [String: Any])
		#expect(author["userID"] as? String == header.userID.uuidString)
		#expect(author["username"] as? String == "kraken")
		#expect(author["displayName"] as? String == "The Kraken")
	}

	@Test
	func testAuthor_WhenOmitted_IsNotInPayload() throws {
		let json = try payload(.followedEventStarting(UUID()))
		#expect(json["author"] == nil)
	}

	@Test
	func testPhoneCall_HasNoNotificationID() throws {
		let data = try JSONEncoder().encode(SocketNotificationData(forCallAnswered: UUID()))
		let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
		#expect(json["notificationID"] == nil)
	}

	// MARK: - NotificationTypeData.databaseKey (Notification log storage)

	// `type` itself must keep encoding as `{"caseName": {}}` for the live socket push (clients depend on this
	// shape), so the notification log stores a separately-computed string key instead of a `RawValue`. Every
	// case must round-trip through that key, or rows written for that case can never be read back.
	@Test(arguments: SocketNotificationData.NotificationTypeData.allCases)
	func testNotificationTypeData_DatabaseKey_RoundTripsForEveryCase(type: SocketNotificationData.NotificationTypeData) throws {
		let key = type.databaseKey
		let decoded = try #require(
			SocketNotificationData.NotificationTypeData(databaseKey: key),
			"Failed to decode databaseKey \"\(key)\" back to \(type)"
		)
		#expect(decoded == type)
	}

	@Test
	func testNotificationTypeData_DatabaseKey_UnknownKeyDecodesToNil() {
		#expect(SocketNotificationData.NotificationTypeData(databaseKey: "notARealCase") == nil)
	}

	// MARK: - NotificationLogData(_:) (Notification log read path)

	// A row written under a case that's since been renamed/removed must not take down the whole log fetch--
	// see `AlertController.notificationLogHandler(_:)`, which drops rows this returns nil for instead of
	// propagating a throw.
	@Test
	func testNotificationLogData_UnrecognizedTypeKey_ReturnsNil() throws {
		let entry = NotificationLogEntry()
		entry.id = UUID()
		entry.typeKey = "notARealCaseAnymore"
		entry.info = "whatever"
		entry.contentID = "0"
		#expect(try NotificationLogData(entry) == nil)
	}
}
