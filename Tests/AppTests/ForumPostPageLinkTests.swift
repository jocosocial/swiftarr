import Fluent
import XCTVapor

@testable import swiftarr

// Tests the Site's `GET /forum/:forum_ID?post=:post_ID`, which shows the thread's regular page that contains the post,
// and the moderator "View in Context" link that uses it (#219). The API's `startPost` keeps starting the page at the
// post itself.
final class ForumPostPageLinkTests: XCTestCase, SwiftarrBaseTest {

	private let sessionCookieName = "swiftarr_session"

	// Site pages call the API over HTTP, so these tests run a live server and point the Site's API URL at it.
	private static let port = 5882
	private static var overHTTP: Application.Method { .running(hostname: "127.0.0.1", port: port) }

	private struct Fixture {
		let reader: User
		let readerToken: String
		let readerCookie: String
		let authors: [User]
		let forum: Forum
		/// In creation order, so `posts[i].id` increases with `i`.
		let posts: [ForumPost]
	}

	private func makeUser(_ app: Application, _ prefix: String, accessLevel: UserAccessLevel = .verified) async throws
		-> User
	{
		let user = User(
			username: "\(prefix)-\(UUID().uuidString.prefix(8).lowercased())",
			password: try Bcrypt.hash("password1"),
			recoveryKey: try Bcrypt.hash("recovery key"),
			accessLevel: accessLevel
		)
		try await user.save(on: app.db)
		return user
	}

	private func makeToken(_ app: Application, for user: User) async throws -> Token {
		let token = try Token.generate(for: user)
		try await token.save(on: app.db)
		return token
	}

	// Site routes authenticate with a session. Signs the user in through the Site's own `loginUser`, on a test-only
	// route, and returns the session cookie that the browser would send back.
	private func signedInSessionCookie(_ app: Application, user: User, token: Token) async throws -> String {
		var cookie: String?
		try await app.test(
			.POST,
			"/test/sitelogin",
			beforeRequest: { req async throws in
				try req.content.encode(try TokenStringData(user: user, token: token))
			},
			afterResponse: { res async throws in
				XCTAssertEqual(res.status, .ok)
				cookie = res.headers.setCookie?[self.sessionCookieName]?.string
			}
		)
		return try XCTUnwrap(cookie, "signing in should set a session cookie")
	}

	/// Creates a reader, `authorCount` other users, and a forum with `postCount` posts. Post `i` is written by
	/// `authors[i % authorCount]`. The reader is signed in to the Site.
	private func makeFixture(_ app: Application, postCount: Int, authorCount: Int = 1) async throws -> Fixture {
		let reader = try await makeUser(app, "reader")
		var authors: [User] = []
		for index in 0..<authorCount {
			authors.append(try await makeUser(app, "author\(index)"))
		}
		let category = swiftarr.Category(title: "Post links \(UUID().uuidString)", purpose: "test fixture")
		try await category.save(on: app.db)
		let forum = try Forum(title: "Post link thread", category: category, creatorID: authors[0].requireID())
		try await forum.save(on: app.db)
		var posts: [ForumPost] = []
		for index in 0..<postCount {
			let post = try ForumPost(
				forum: forum,
				authorID: authors[index % authorCount].requireID(),
				text: "post \(index)"
			)
			try await post.save(on: app.db)
			posts.append(post)
		}
		forum.lastPostID = try posts.last?.requireID() ?? 0
		try await forum.save(on: app.db)
		let token = try await makeToken(app, for: reader)
		// The cache is built from Redis, which is not reachable until the app has booted.
		try await app.asyncBoot()
		try await app.initializeUserCache(app)
		app.grouped(app.sessions.middleware, UserCacheData.SessionAuth())
			.post("test", "sitelogin") { req async throws -> HTTPStatus in
				try await SiteLoginController().loginUser(with: try req.content.decode(TokenStringData.self), on: req)
				return .ok
			}
		let cookie = try await signedInSessionCookie(app, user: reader, token: token)
		return Fixture(
			reader: reader,
			readerToken: token.token,
			readerCookie: cookie,
			authors: authors,
			forum: forum,
			posts: posts
		)
	}

	// Configuring the app sets the Site's API URL, so it's replaced afterwards.
	private func withSiteApp(_ test: (Application) async throws -> Void) async throws {
		try await withApp { app in
			let originalAPIURL = Settings.shared.apiUrlComponents
			Settings.shared.apiUrlComponents = URLComponents(string: "http://127.0.0.1:\(Self.port)/api/v3")!
			defer { Settings.shared.apiUrlComponents = originalAPIURL }
			try await test(app)
		}
	}

	/// Fetches a Site page over HTTP as the signed-in user and returns its HTML.
	private func sitePage(_ app: Application, _ path: String, cookie: String) async throws -> String {
		var headers = HTTPHeaders()
		headers.cookie = [sessionCookieName: HTTPCookies.Value(string: cookie)]
		var html = ""
		try await app.testable(method: Self.overHTTP)
			.test(.GET, path, headers: headers) { res async throws in
				XCTAssertEqual(res.status, .ok, "GET \(path)")
				html = res.body.string
			}
		return html
	}

	private func threadPage(_ app: Application, _ fixture: Fixture, query: String) async throws -> String {
		try await sitePage(app, "/forum/\(fixture.forum.requireID())\(query)", cookie: fixture.readerCookie)
	}

	/// The IDs of the thread posts on a rendered page, in page order. Pinned posts aren't anchors and aren't included.
	private func anchoredPostIDs(_ html: String) -> [Int] {
		let pattern = try! NSRegularExpression(pattern: #"<li [^>]*id="post-(\d+)""#)
		let range = NSRange(html.startIndex..., in: html)
		return pattern.matches(in: html, range: range)
			.compactMap { match in
				Range(match.range(at: 1), in: html).flatMap { Int(html[$0]) }
			}
	}

	/// The page number the rendered paginator marks as current.
	private func activePage(_ html: String) -> Int? {
		let pattern = try! NSRegularExpression(pattern: #"page-item active"[^>]*><span class="page-link">(\d+)<"#)
		let range = NSRange(html.startIndex..., in: html)
		guard let match = pattern.firstMatch(in: html, range: range),
			let numberRange = Range(match.range(at: 1), in: html)
		else {
			return nil
		}
		return Int(html[numberRange])
	}

	private func ids(_ posts: some Sequence<ForumPost>) throws -> [Int] {
		try posts.map { try $0.requireID() }
	}

	private func lastRead(_ app: Application, _ fixture: Fixture) async throws -> Int? {
		try await ForumReaders.query(on: app.db)
			.filter(\.$user.$id == fixture.reader.requireID())
			.filter(\.$forum.$id == fixture.forum.requireID())
			.first()?
			.lastPostReadID
	}

	private func send(_ app: Application, _ method: HTTPMethod, _ path: String, token: String) async throws
		-> XCTHTTPResponse
	{
		var headers = HTTPHeaders()
		headers.bearerAuthorization = BearerAuthorization(token: token)
		return try await app.performTest(
			request: XCTHTTPRequest(method: method, url: URI(string: path), headers: headers, body: ByteBuffer())
		)
	}

	// MARK: Tests

	// The example from the issue: in a 40 post thread with 10 posts per page, post 25 is the 5th post on page 3.
	func testPostLinkShowsTheRegularPageContainingThePost() async throws {
		try await withSiteApp { app in
			let fixture = try await makeFixture(app, postCount: 40)
			let target = try fixture.posts[24].requireID()

			let html = try await threadPage(app, fixture, query: "?post=\(target)&limit=10")
			XCTAssertEqual(anchoredPostIDs(html), try ids(fixture.posts[20..<30]))
			XCTAssertEqual(anchoredPostIDs(html).firstIndex(of: target), 4)
			XCTAssertEqual(activePage(html), 3)
		}
	}

	func testPostsOnPageBoundariesLandOnTheirOwnPage() async throws {
		try await withSiteApp { app in
			let fixture = try await makeFixture(app, postCount: 40)
			let expectations: [(postIndex: Int, pageStart: Int)] = [
				(0, 0), (9, 0), (10, 10), (29, 20), (30, 30), (39, 30),
			]
			for (postIndex, pageStart) in expectations {
				let target = try fixture.posts[postIndex].requireID()
				let html = try await threadPage(app, fixture, query: "?post=\(target)&limit=10")
				XCTAssertEqual(
					anchoredPostIDs(html),
					try ids(fixture.posts[pageStart..<(pageStart + 10)]),
					"post at index \(postIndex)"
				)
				XCTAssertEqual(activePage(html), pageStart / 10 + 1, "post at index \(postIndex)")
			}
		}
	}

	// Without `limit`, the page size is the thread's default page size, as on the paginator's own links.
	func testDefaultPageSizeIsUsedWithoutALimit() async throws {
		try await withSiteApp { app in
			let fixture = try await makeFixture(app, postCount: 60)
			let html = try await threadPage(app, fixture, query: "?post=\(try fixture.posts[55].requireID())")
			XCTAssertEqual(anchoredPostIDs(html), try ids(fixture.posts[50..<60]))
			XCTAssertEqual(activePage(html), 2)
		}
	}

	// Pages are counted over the posts the reader can see, so muted authors and deleted posts don't shift the page.
	// A target the reader can't see, or that was deleted, still opens the page where it would have been.
	func testHiddenAndDeletedPostsDontShiftThePage() async throws {
		try await withSiteApp { app in
			let fixture = try await makeFixture(app, postCount: 40, authorCount: 2)
			let mutedAuthor = try fixture.authors[1].requireID()
			let mute = try await send(app, .POST, "/api/v3/users/\(mutedAuthor)/mute", token: fixture.readerToken)
			XCTAssertTrue([.created, .ok].contains(mute.status))
			try await fixture.posts[0].delete(on: app.db)
			try await fixture.posts[2].delete(on: app.db)
			// The reader sees posts 4, 6, 8, ..., 38: 18 posts, 5 to a page.
			let visible = Array(stride(from: 4, through: 38, by: 2).map { fixture.posts[$0] })

			// Post 24 is the 11th visible post, so it's the first post on page 3.
			var html = try await threadPage(app, fixture, query: "?post=\(try fixture.posts[24].requireID())&limit=5")
			XCTAssertEqual(anchoredPostIDs(html), try ids(visible[10..<15]))
			XCTAssertEqual(activePage(html), 3)

			// Post 25 is by the muted author. It isn't shown, but its neighbours' page is.
			let mutedTarget = try fixture.posts[25].requireID()
			html = try await threadPage(app, fixture, query: "?post=\(mutedTarget)&limit=5")
			XCTAssertEqual(anchoredPostIDs(html), try ids(visible[10..<15]))
			XCTAssertFalse(anchoredPostIDs(html).contains(mutedTarget))

			// Post 2 was deleted. The thread opens on its first page.
			html = try await threadPage(app, fixture, query: "?post=\(try fixture.posts[2].requireID())&limit=5")
			XCTAssertEqual(anchoredPostIDs(html), try ids(visible[0..<5]))
			XCTAssertEqual(activePage(html), 1)
		}
	}

	// A deleted last post sits after every visible post. When the visible posts exactly fill their pages, its position
	// would be the start of an empty page, so the link opens the last real page instead.
	func testDeletedLastPostOpensTheLastPage() async throws {
		try await withSiteApp { app in
			let fixture = try await makeFixture(app, postCount: 11)
			try await fixture.posts[10].delete(on: app.db)

			let html = try await threadPage(app, fixture, query: "?post=\(try fixture.posts[10].requireID())&limit=5")
			XCTAssertEqual(anchoredPostIDs(html), try ids(fixture.posts[5..<10]))
			XCTAssertEqual(activePage(html), 2)
		}
	}

	// Finding the page must not mark posts past that page as read.
	func testPostLinkMarksOnlyTheShownPageAsRead() async throws {
		try await withSiteApp { app in
			let fixture = try await makeFixture(app, postCount: 40)
			_ = try await threadPage(app, fixture, query: "?post=\(try fixture.posts[24].requireID())&limit=10")
			let marker = try await lastRead(app, fixture)
			XCTAssertEqual(marker, fixture.posts[29].id)
		}
	}

	// The API keeps starting the page at the `startPost` post itself; clients depend on that.
	func testAPIStartPostStillStartsAtThePost() async throws {
		try await withSiteApp { app in
			let fixture = try await makeFixture(app, postCount: 40)
			let target = try fixture.posts[24].requireID()
			let path = "/api/v3/forum/\(try fixture.forum.requireID())?startPost=\(target)&limit=10"
			let response = try await send(app, .GET, path, token: fixture.readerToken)
			XCTAssertEqual(response.status, .ok)
			let data = try response.content.decode(ForumData.self)
			XCTAssertEqual(data.paginator.start, 24)
			XCTAssertEqual(data.posts.map(\.postID), try ids(fixture.posts[24..<34]))
		}
	}

	func testModeratorViewInContextLinksToThePostOnItsPage() async throws {
		try await withSiteApp { app in
			let fixture = try await makeFixture(app, postCount: 3)
			let moderator = try await makeUser(app, "moderator", accessLevel: .moderator)
			let moderatorToken = try await makeToken(app, for: moderator)
			try await app.initializeUserCache(app)
			let moderatorCookie = try await signedInSessionCookie(app, user: moderator, token: moderatorToken)
			let forumID = try fixture.forum.requireID()
			let target = try fixture.posts[1].requireID()

			let html = try await sitePage(app, "/moderate/forumpost/\(target)", cookie: moderatorCookie)
			XCTAssertTrue(html.contains("href=\"/forum/\(forumID)?post=\(target)#post-\(target)\""), html)
			XCTAssertFalse(html.contains("startPost="), html)
		}
	}
}
