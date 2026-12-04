import Foundation
import Testing

@testable import swiftarr

class FezParticipantUnreadCountTests {

	private func participant(postCount: Int, readCount: Int, hiddenCount: Int) throws -> FezParticipant {
		let fez = FriendlyFez(owner: UUID(), fezType: .open, location: nil, startTime: nil, endTime: nil)
		fez.id = UUID()
		fez.postCount = postCount
		let participant = try FezParticipant(UUID(), fez)
		participant.readCount = readCount
		participant.hiddenCount = hiddenCount
		return participant
	}

	// Reading a chat sets readCount to postCount - hiddenCount, which must leave nothing unread.
	@Test
	func testFullyReadChatWithHiddenPostHasNoUnread() throws {
		#expect(try participant(postCount: 2, readCount: 1, hiddenCount: 1).unreadCount == 0)
	}

	@Test
	func testUnreadCountExcludesHiddenPosts() throws {
		#expect(try participant(postCount: 5, readCount: 1, hiddenCount: 2).unreadCount == 2)
	}

	@Test
	func testUnreadCountWithNoHiddenPosts() throws {
		#expect(try participant(postCount: 3, readCount: 1, hiddenCount: 0).unreadCount == 2)
	}
}
