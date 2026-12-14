import XCTVapor

@testable import swiftarr

// A malformed URL query value must fail the request with a 400 at the route, not fall back to a default.
final class MalformedQueryRouteTests: XCTestCase, SwiftarrBaseTest {
	func testMalformedQueryValuesReturnBadRequest() async throws {
		try await withApp { app in
			let user = User(
				username: "query-\(UUID().uuidString.prefix(8).lowercased())",
				password: try Bcrypt.hash("password1"),
				recoveryKey: try Bcrypt.hash("recovery key"),
				accessLevel: .verified
			)
			try await user.save(on: app.db)
			let token = try Token.generate(for: user)
			try await token.save(on: app.db)
			try await app.asyncBoot()
			try await app.initializeUserCache(app)
			var headers = HTTPHeaders()
			headers.bearerAuthorization = BearerAuthorization(token: token.token)

			let valid = ["/api/v3/forum/search?search=x&limit=5", "/api/v3/forum/post/search?search=x&bookmarked=true"]
			for path in valid {
				try await app.test(.GET, path, headers: headers, afterResponse: { res async throws in
					XCTAssertEqual(res.status, .ok, path)
				})
			}
			let malformed = [
				"/api/v3/forum/search?search=x&limit=abc",
				"/api/v3/forum/post/search?search=x&bookmarked=yes",
				"/api/v3/forum/owner?sort=event",
				"/api/v3/fez/open?type=private",
				"/api/v3/fez/joined?cruiseday=soon",
				"/api/v3/fez/former?start=-x",
			]
			for path in malformed {
				try await app.test(.GET, path, headers: headers, afterResponse: { res async throws in
					XCTAssertEqual(res.status, .badRequest, path)
				})
			}
		}
	}
}
