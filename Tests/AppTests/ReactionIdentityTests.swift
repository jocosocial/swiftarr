import Testing
@testable import swiftarr

/// Reactions preserve the exact Unicode sequence supplied by clients.
final class ReactionIdentityTests {

	/// Exercises picker forms, legacy tokens, custom tokens, and meaningful modifiers.
	static let reactions = ["☺", "☺️", "👍", "👍\u{FE0F}", "👍\u{FE0E}", "❤", "❤️", ":arr:", "👍🏽", "👨‍👩‍👧‍👦"]
	@Test(arguments: reactions)
	func testReactionIdentity(reaction: String) throws {
		#expect(try PostReactionData(reaction: reaction).validatedReaction() == reaction)
	}

	@Test
	func invalidReaction() {
		#expect(throws: (any Error).self) { try PostReactionData(reaction: "\u{FE0F}").validatedReaction() }
	}
}
