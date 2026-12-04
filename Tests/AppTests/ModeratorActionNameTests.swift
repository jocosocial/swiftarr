import Testing
@testable import swiftarr

class ModeratorActionNameTests {
	
	// MARK: - ModeratorActionType.visibleName
	@Test
	func testVisibleName_NewAccountManagerActions() {
		#expect(ModeratorActionType.regCodeSearched.visibleName() == "Searched by Registration Code")
		#expect(ModeratorActionType.regCodeViewed.visibleName() == "Viewed Registration Code")
		#expect(ModeratorActionType.accountUnlocked.visibleName() == "Unlocked Account")
	}

	static let allModeratorActions: [ModeratorActionType] = [
		.post, .edit, .delete, .move, .quarantine, .markReviewed, .lock, .unlock, .pin, .unpin,
		.accessLevelUnverified, .accessLevelBanned, .accessLevelQuarantined, .accessLevelVerified,
		.accessLevelModerator, .accessLevelTwitarrTeam, .accessLevelTHO,
		.tempQuarantine, .tempQuarantineCleared,
		.regCodeSearched, .regCodeViewed, .accountUnlocked,
	]

	@Test
	func testModeratorActionListDistinct() async throws {
		#expect(Set(Self.allModeratorActions).count == Self.allModeratorActions.count, "test list should cover every ModeratorActionType case")
	}
	
	@Test(arguments: allModeratorActions)
	func testVisibleName_AllCasesHaveLabels(action: ModeratorActionType) {
		#expect(!action.visibleName().trimmingCharacters(in: .whitespaces).isEmpty, "no label for \(action)")
	}
	
	@Test
	func testVisibleName_DistinctLabels() {
		// Each action should have its own label so log rows don't look identical.
		let names = Set(Self.allModeratorActions.map { $0.visibleName() })
		#expect(names.count == Self.allModeratorActions.count, "labels should be distinct: \(names.sorted())")
	}
	
}