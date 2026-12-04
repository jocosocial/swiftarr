import Foundation
import Testing

@testable import swiftarr

// Tests for splitting a raw "Unread<mailbox>-<userID>" Redis hash into added-to chat IDs vs. unread chat counts,
// and for surfacing those IDs on UserNotificationData.
class ChatUnreadStateTests {

	private let addedToValue = 10000

	private func state(_ hash: [String: Int?]) -> ChatUnreadState {
		return ChatUnreadState(unreadMailHash: hash)
	}

	// MARK: - ChatUnreadState

	@Test
	func testEmptyInboxHasNoAddedToChats() throws {
		let result = state([:])
		#expect(result.addedToChatIDs == [])
		#expect(result.addedToChatCount == 0)
		#expect(result.unreadChatCount == 0)
	}

	@Test
	func testAddedToChatIsReportedByID() throws {
		let chatID = UUID()
		let result = state([chatID.uuidString: addedToValue])
		#expect(result.addedToChatIDs == [chatID])
		#expect(result.addedToChatCount == 1)
		#expect(result.unreadChatCount == 0)
	}

	@Test
	func testUnreadMessagesDoNotProduceAddedToIDs() throws {
		let chatID = UUID()
		let result = state([chatID.uuidString: 3])
		#expect(result.addedToChatIDs == [])
		#expect(result.unreadChatCount == 1)
	}

	// A chat the user was added to that then gets new messages stays above the added-to threshold, so it must
	// keep being reported as an added-to chat and must not also be counted as an unread chat.
	@Test
	func testAddedToChatWithNewMessagesStaysAddedTo() throws {
		let chatID = UUID()
		let result = state([chatID.uuidString: addedToValue + 7])
		#expect(result.addedToChatIDs == [chatID])
		#expect(result.unreadChatCount == 0)
	}

	@Test
	func testAddedToIDsAndUnreadCountsAreSeparated() throws {
		let addedFirst = UUID()
		let addedSecond = UUID()
		let unread = UUID()
		let result = state([
			addedFirst.uuidString: addedToValue,
			addedSecond.uuidString: addedToValue + 1,
			unread.uuidString: 2,
		])
		#expect(Set(result.addedToChatIDs) == Set([addedFirst, addedSecond]))
		#expect(result.addedToChatCount == 2)
		#expect(result.unreadChatCount == 1)
	}

	// addedToChatCount is derived from addedToChatIDs, so the count a client sees always matches the ID list.
	@Test
	func testAddedToCountMatchesIDCount() throws {
		let hash = Dictionary(uniqueKeysWithValues: (0..<5).map { _ in (UUID().uuidString, Int?.some(addedToValue)) })
		let result = state(hash)
		#expect(result.addedToChatCount == result.addedToChatIDs.count)
		#expect(result.addedToChatCount == 5)
	}

	// Redis returns nil for hash values that can't be coerced to Int; those entries shouldn't count as anything.
	@Test
	func testNilHashValuesAreIgnored() throws {
		let chatID = UUID()
		let result = state([chatID.uuidString: nil, UUID().uuidString: nil])
		#expect(result.addedToChatIDs == [])
		#expect(result.unreadChatCount == 0)
	}

	// Defensive: a malformed hash field can't be turned into a chat ID, but it shouldn't crash or be reported.
	@Test
	func testNonUUIDFieldIsNotReportedAsAddedTo() throws {
		let result = state(["not-a-uuid": addedToValue])
		#expect(result.addedToChatIDs == [])
		#expect(result.addedToChatCount == 0)
	}

	// The threshold is "> 9000"; a chat with 9000 unread messages is still just an unread chat.
	@Test
	func testValueAtThresholdIsUnreadNotAddedTo() throws {
		let chatID = UUID()
		let result = state([chatID.uuidString: 9000])
		#expect(result.addedToChatIDs == [])
		#expect(result.unreadChatCount == 1)
	}

	// MARK: - UserNotificationData

	@Test
	func testNotificationDataCarriesAddedToIDsPerInbox() throws {
		let seamailID = UUID()
		let lfgID = UUID()
		let privateEventID = UUID()
		let data = UserNotificationData(
			seamailState: state([seamailID.uuidString: addedToValue, UUID().uuidString: 1]),
			lfgState: state([lfgID.uuidString: addedToValue]),
			privateEventState: state([privateEventID.uuidString: addedToValue]),
			activeAnnouncementIDs: [],
			newAnnouncementCount: 0,
			nextEventTime: nil,
			nextEvent: nil,
			nextLFGTime: nil,
			nextLFG: nil,
			microKaraokeFinishedSongCount: 0
		)
		#expect(data.addedToSeamailIDs == [seamailID])
		#expect(data.addedToLFGIDs == [lfgID])
		#expect(data.addedToPrivateEventIDs == [privateEventID])
		#expect(data.addedToSeamailCount == 1)
		#expect(data.addedToLFGCount == 1)
		#expect(data.addedToPrivateEventCount == 1)
		#expect(data.newSeamailMessageCount == 1)
		#expect(data.newFezMessageCount == 0)
		#expect(data.newPrivateEventMessageCount == 0)
	}

	// The logged-out struct must not leak any chat IDs.
	@Test
	func testLoggedOutNotificationDataHasEmptyAddedToIDs() throws {
		let data = UserNotificationData()
		#expect(data.addedToSeamailIDs == [])
		#expect(data.addedToLFGIDs == [])
		#expect(data.addedToPrivateEventIDs == [])
	}

	// The new fields are additive, so they must round-trip through the JSON clients actually receive.
	@Test
	func testAddedToIDsRoundTripThroughJSON() throws {
		let lfgID = UUID()
		let original = UserNotificationData(
			seamailState: state([:]),
			lfgState: state([lfgID.uuidString: addedToValue]),
			privateEventState: state([:]),
			activeAnnouncementIDs: [],
			newAnnouncementCount: 0,
			nextEventTime: nil,
			nextEvent: nil,
			nextLFGTime: nil,
			nextLFG: nil,
			microKaraokeFinishedSongCount: 0
		)
		let encoded = try JSONEncoder().encode(original)
		let decoded = try JSONDecoder().decode(UserNotificationData.self, from: encoded)
		#expect(decoded.addedToLFGIDs == [lfgID])
		#expect(decoded.addedToSeamailIDs == [])
		#expect(decoded.addedToPrivateEventIDs == [])
		#expect(decoded.addedToLFGCount == 1)
	}
}
