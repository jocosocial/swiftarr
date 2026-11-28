import Testing
import XCTVapor

@testable import swiftarr

// `GET /api/v3/forum/post/search?mentionname=` must apply the exact @mention match before counting and paging (#672).
class ForumMentionSearchTests: XCTestCase, SwiftarrBaseTest {

	func testMentionSearch_ExactMatchAppliedBeforeCountAndPaging() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let author = User(
				username: "mentionauthor-\(suffix)",
				password: try Bcrypt.hash("password1"),
				recoveryKey: try Bcrypt.hash("recovery key"),
				accessLevel: .verified
			)
			try await author.save(on: app.db)
			let category = Category(title: "Mention Fixture \(suffix)", purpose: "test fixture")
			try await category.save(on: app.db)
			let forum = try Forum(title: "Mention Fixture \(suffix)", category: category, creatorID: author.requireID())
			try await forum.save(on: app.db)

			let name = "ann\(suffix)"
			// Saved first, so the newer @anna post sorts ahead of it and would fill a page of one.
			let exactPost = try ForumPost(forum: forum, authorID: author.requireID(), text: "hello @\(name) there")
			try await exactPost.save(on: app.db)
			let prefixPost = try ForumPost(forum: forum, authorID: author.requireID(), text: "hello @\(name)a there")
			try await prefixPost.save(on: app.db)

			let token = try Token.generate(for: author)
			try await token.save(on: app.db)
			try await app.asyncBoot()
			try await app.initializeUserCache(app)
			var headers = HTTPHeaders()
			headers.bearerAuthorization = BearerAuthorization(token: token.token)

			try await app.test(
				.GET,
				"/api/v3/forum/post/search?mentionname=\(name)&limit=1",
				headers: headers,
				afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok)
					let result = try res.content.decode(PostSearchData.self)
					XCTAssertEqual(result.posts.map { $0.postID }, [try exactPost.requireID()])
					XCTAssertEqual(result.paginator.total, 1)
				}
			)
		}
	}
}
