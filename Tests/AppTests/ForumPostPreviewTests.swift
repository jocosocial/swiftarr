import XCTVapor

@testable import swiftarr

// Tests the forum post form's Preview button: `POST /forumpost/preview` renders post text the way a posted forum post
// displays it, posts nothing, and only the forum post forms offer it (#721).
class ForumPostPreviewTests: XCTestCase, SwiftarrBaseTest {

	private let sessionCookieName = "swiftarr_session"

	// Site routes authenticate with a Redis-backed session rather than a token. Signs a new user in through the Site's
	// own `loginUser`, on a test-only route, and returns the session cookie that the browser would send back.
	private func signedInSessionCookie(_ app: Application) async throws -> String {
		let suffix = UUID().uuidString.prefix(8).lowercased()
		let user = User(
			username: "previewer-\(suffix)",
			password: try Bcrypt.hash("password1"),
			recoveryKey: try Bcrypt.hash("recovery key"),
			accessLevel: .verified
		)
		try await user.save(on: app.db)
		let token = try Token.generate(for: user)
		try await token.save(on: app.db)
		// The cache is built from Redis, which is not reachable until the app has booted.
		try await app.asyncBoot()
		try await app.initializeUserCache(app)

		app.grouped(app.sessions.middleware, UserCacheData.SessionAuth())
			.post("test", "sitelogin") { req async throws -> HTTPStatus in
				try await SiteLoginController().loginUser(with: try req.content.decode(TokenStringData.self), on: req)
				return .ok
			}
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

	// The in-memory tester hands the route its whole body at once, so the body size cap is only checked over HTTP.
	private static var overHTTP: Application.Method { .running(hostname: "127.0.0.1", port: 5881) }

	private func preview(
		_ app: Application,
		cookie: String?,
		body: String,
		over method: Application.Method = .inMemory,
		verify: @escaping (XCTHTTPResponse) async throws -> Void
	) async throws {
		var headers = HTTPHeaders()
		headers.contentType = .urlEncodedForm
		if let cookie {
			headers.cookie = [sessionCookieName: HTTPCookies.Value(string: cookie)]
		}
		try await app.testable(method: method)
			.test(
				.POST,
				"/forumpost/preview",
				headers: headers,
				beforeRequest: { req async throws in
					req.body = ByteBuffer(string: body)
				},
				afterResponse: verify
			)
	}

	// Percent-encodes everything but ASCII letters and digits, as the browser's form encoding does for non-ASCII text.
	private static let formSafeCharacters = CharacterSet(
		charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
	)

	private func formBody(postText: String) -> String {
		"postText=" + postText.addingPercentEncoding(withAllowedCharacters: Self.formSafeCharacters)!
	}

	// MARK: - Rendering

	func testPreviewRendersMarkdownLikeAPostedPost() async throws {
		try await withApp { app in
			let cookie = try await signedInSessionCookie(app)
			try await preview(
				app,
				cookie: cookie,
				body: formBody(postText: "<Markdown>\n**bold** and *italic*\n\n- one\n- two")
			) { res in
				XCTAssertEqual(res.status, .ok)
				XCTAssertEqual(res.headers.contentType?.subType, "html")
				let html = res.body.string
				XCTAssertTrue(html.contains("<div class=\"markdown-body\">"), html)
				XCTAssertTrue(html.contains("<strong>bold</strong>"), html)
				XCTAssertTrue(html.contains("<em>italic</em>"), html)
				XCTAssertTrue(html.contains("<li><p>one</p>"), html)
				XCTAssertFalse(
					html.contains("&lt;Markdown&gt;"),
					"the Markdown marker is not part of the rendered post"
				)
			}
		}
	}

	func testPreviewRendersPlainTextLikeAPostedPost() async throws {
		try await withApp { app in
			let cookie = try await signedInSessionCookie(app)
			try await preview(app, cookie: cookie, body: formBody(postText: "first line\nsecond line 1+1")) { res in
				XCTAssertEqual(res.status, .ok)
				XCTAssertTrue(res.body.string.contains("first line<br>second line 1+1"), res.body.string)
			}
		}
	}

	func testPreviewEscapesTypedHTML() async throws {
		try await withApp { app in
			let cookie = try await signedInSessionCookie(app)
			for text in ["<script>alert(1)</script> hello", "<Markdown>\n<script>alert(1)</script> hello"] {
				try await preview(app, cookie: cookie, body: formBody(postText: text)) { res in
					XCTAssertEqual(res.status, .ok)
					XCTAssertFalse(res.body.string.contains("<script>"), "typed HTML must not run: \(res.body.string)")
					XCTAssertTrue(res.body.string.contains("hello"), res.body.string)
				}
			}
		}
	}

	func testPreviewDefusesJavascriptLinks() async throws {
		try await withApp { app in
			let cookie = try await signedInSessionCookie(app)
			try await preview(app, cookie: cookie, body: formBody(postText: "<Markdown>\n[click](javascript:alert(1))"))
			{ res in
				XCTAssertEqual(res.status, .ok)
				// The sanitizer swaps the script for a harmless javascript:void(0), as it does for posted posts.
				XCTAssertFalse(res.body.string.contains("alert(1)"), res.body.string)
				XCTAssertTrue(res.body.string.contains(">click</a>"), res.body.string)
			}
		}
	}

	func testBlankTextShowsAnEmptyPreview() async throws {
		try await withApp { app in
			let cookie = try await signedInSessionCookie(app)
			// A form without a postText field previews as blank too.
			for body in [formBody(postText: ""), formBody(postText: "  \n\t "), "forumTitle=Title"] {
				try await preview(app, cookie: cookie, body: body) { res in
					XCTAssertEqual(res.status, .ok)
					XCTAssertTrue(res.body.string.contains("Nothing to preview yet."), res.body.string)
				}
			}
		}
	}

	func testPreviewPostsNothing() async throws {
		try await withApp { app in
			let cookie = try await signedInSessionCookie(app)
			let postsBefore = try await ForumPost.query(on: app.db).withDeleted().count()
			let forumsBefore = try await Forum.query(on: app.db).withDeleted().count()
			try await preview(app, cookie: cookie, body: formBody(postText: "not a real post")) { res in
				XCTAssertEqual(res.status, .ok)
			}
			let postsAfter = try await ForumPost.query(on: app.db).withDeleted().count()
			let forumsAfter = try await Forum.query(on: app.db).withDeleted().count()
			XCTAssertEqual(postsAfter, postsBefore)
			XCTAssertEqual(forumsAfter, forumsBefore)
		}
	}

	func testLongUnicodePostWithinTheLimitPreviews() async throws {
		try await withApp { app in
			let cookie = try await signedInSessionCookie(app)
			// 2047 characters, each a letter with 22 combining accents: a valid post (the limit counts characters), and
			// over 256 kB once form encoded.
			let character = "e" + String(repeating: "\u{301}", count: 22)
			let text = String(repeating: character, count: 2047)
			XCTAssertEqual(text.count, 2047)
			let body = formBody(postText: text)
			XCTAssertEqual(body.utf8.count, 272_260)
			try await preview(app, cookie: cookie, body: body, over: Self.overHTTP) { res in
				XCTAssertEqual(res.status, .ok)
				XCTAssertTrue(res.body.string.contains(character))
			}
		}
	}

	// MARK: - Errors

	func testOversizedBodyIsRefusedInJSON() async throws {
		try await withApp { app in
			let cookie = try await signedInSessionCookie(app)
			let body = formBody(postText: String(repeating: "a", count: 1100 * 1024))
			try await preview(app, cookie: cookie, body: body, over: Self.overHTTP) { res in
				XCTAssertEqual(res.status, .payloadTooLarge)
				XCTAssertFalse(try res.content.decode(ErrorResponse.self).reason.isEmpty)
			}
		}
	}

	func testDisabledForumsAnswerInJSON() async throws {
		try await withApp { app in
			let cookie = try await signedInSessionCookie(app)
			let disabledFeatures = Settings.shared.disabledFeatures
			Settings.shared.disabledFeatures = DisabledFeaturesGroup(value: [.swiftarr: [.forums]])
			defer { Settings.shared.disabledFeatures = disabledFeatures }
			try await preview(app, cookie: cookie, body: formBody(postText: "hello")) { res in
				// The Preview button shows `reason` in the form's alert, so this must not be the Feature Disabled page.
				XCTAssertEqual(res.status, .unavailableForLegalReasons)
				let error = try res.content.decode(ErrorResponse.self)
				XCTAssertEqual(error.reason, "This feature has been disabled by the server admins.")
			}
		}
	}

	func testPreviewRequiresLoginAndAnswersInJSON() async throws {
		try await withApp { app in
			try await preview(app, cookie: nil, body: formBody(postText: "hello")) { res in
				XCTAssertEqual(res.status, .unauthorized)
				// The Preview button shows `reason` in the form's alert, so this must not be an HTML error page.
				let error = try res.content.decode(ErrorResponse.self)
				XCTAssertFalse(error.reason.isEmpty)
			}
		}
	}

	// MARK: - Which forms offer it

	// Renders the shared post form partial for one kind of form.
	private func renderPostForm(_ app: Application, _ type: MessagePostContext.InitType) async throws -> String {
		struct FormContext: Encodable {
			let post: MessagePostContext
		}
		let view = try await app.view.render("messagePostForm", FormContext(post: .init(forType: type)))
		return String(buffer: view.data)
	}

	func testForumPostFormsOfferPreview() async throws {
		try await withApp { app in
			for type: MessagePostContext.InitType in [.forum("category"), .forumPost("forum")] {
				let html = try await renderPostForm(app, type)
				XCTAssertTrue(html.contains("data-previewaction=\"/forumpost/preview\""), html)
				XCTAssertTrue(html.contains("aria-controls=\"messagePostPreview\""), html)
				// The preview region is labelled by a heading, and sits inside its list item rather than replacing the
				// list item's role.
				XCTAssertTrue(html.contains("id=\"messagePostPreview\" role=\"region\""), html)
				XCTAssertTrue(html.contains("id=\"messagePostPreviewLabel\">Post preview:</h2>"), html)
				XCTAssertNil(html.range(of: "<li[^>]*role=", options: .regularExpression), html)
			}
		}
	}

	// swiftarr.js is cached for a day, so pages ask for it under a new URL; a browser holding the script from before the
	// Preview button existed would otherwise show a button that does nothing.
	func testPagesLoadTheScriptWithThePreviewHandler() async throws {
		try await withApp { app in
			try await app.test(.GET, "/login") { res async throws in
				XCTAssertEqual(res.status, .ok)
				XCTAssertTrue(res.body.string.contains("<script src=\"/js/swiftarr.js?v=forum-preview\"></script>"))
			}
			try await app.test(.GET, "/js/swiftarr.js?v=forum-preview") { res async throws in
				XCTAssertEqual(res.status, .ok)
				XCTAssertEqual(res.headers.cacheControl?.maxAge, 86400)
				XCTAssertTrue(res.body.string.contains("async function showPostPreview("))
			}
		}
	}

	func testOtherPostFormsDoNotOfferPreview() async throws {
		try await withApp { app in
			for type: MessagePostContext.InitType in [.seamail, .announcement, .theme] {
				let html = try await renderPostForm(app, type)
				XCTAssertTrue(html.contains("id=\"messagePostForm\""), html)
				XCTAssertFalse(html.contains("data-previewaction"), html)
				XCTAssertFalse(html.contains("messagePostPreview"), html)
			}
		}
	}
}
