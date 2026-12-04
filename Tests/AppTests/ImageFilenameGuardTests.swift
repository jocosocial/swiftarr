import Fluent
import XCTVapor

@testable import swiftarr

// Uploads may name an existing image instead of sending image data, so edits can keep a photo. Only names already on the
// content being edited are accepted: stored names end up in pages (the avatar tag) and in file paths (replacing an image
// archives the old file), so a user must not be able to store an arbitrary string or another user's image name.
class ImageFilenameGuardTests: XCTestCase, SwiftarrBaseTest {

	private func makeUser(_ app: Application, prefix: String, userImage: String? = nil) async throws -> User {
		let user = User(
			username: "\(prefix)-\(UUID().uuidString.prefix(8).lowercased())",
			password: try Bcrypt.hash("password1", cost: 4),
			recoveryKey: try Bcrypt.hash("recovery key", cost: 4),
			accessLevel: .verified
		)
		user.userImage = userImage
		try await user.save(on: app.db)
		return user
	}

	private func makeToken(_ app: Application, for user: User) async throws -> String {
		let token = try Token.generate(for: user)
		try await token.save(on: app.db)
		return token.token
	}

	private func bootCache(_ app: Application) async throws {
		try await app.asyncBoot()
		try await app.initializeUserCache(app)
	}

	private func jsonHeaders(_ token: String) -> HTTPHeaders {
		var headers = HTTPHeaders()
		headers.bearerAuthorization = BearerAuthorization(token: token)
		headers.contentType = .json
		return headers
	}

	private func post(
		_ app: Application,
		_ path: String,
		token: String,
		json: String,
		expect status: HTTPStatus,
		file: StaticString = #filePath,
		line: UInt = #line
	) async throws {
		try await app.test(.POST, path, headers: jsonHeaders(token), body: ByteBuffer(string: json)) { res async in
			XCTAssertEqual(res.status, status, "body=\(String(buffer: res.body))", file: file, line: line)
		}
	}

	// MARK: - Imported filenames

	// The bulk user import builds file paths from image names in the uploaded file.
	func testServerImageFilename_AcceptsGeneratedNames() {
		XCTAssertTrue(isServerImageFilename("\(UUID().uuidString).jpg"))
		XCTAssertTrue(isServerImageFilename("\(UUID().uuidString).webp"))
	}

	func testServerImageFilename_RejectsPathsAndOtherNames() {
		let uuid = UUID().uuidString
		for name in [
			"../\(uuid).jpg", "a/\(uuid).jpg", "../../../../etc/passwd", "\(uuid).jpg/..", "\(uuid).php.jpg",
			"\(uuid).svg", "\(uuid)", "not-a-uuid.jpg", "", ".jpg",
		] {
			XCTAssertFalse(isServerImageFilename(name), name)
		}
	}

	// MARK: - Avatar

	func testAvatarTag_EscapesImageName() {
		let tag = AvatarTag.imgTag(userID: "id", userImage: #"x" onerror="alert(1)"#, size: 40)
		XCTAssertFalse(tag.contains(#"" onerror=""#), "the image name must not be able to close the src attribute")
		XCTAssertTrue(tag.contains("&quot;"))
	}

	func testAvatar_RejectsArbitraryFilename() async throws {
		try await withApp { app in
			let user = try await makeUser(app, prefix: "avatar-arb")
			let token = try await makeToken(app, for: user)
			try await bootCache(app)
			try await post(app, "/api/v3/user/image", token: token, json: #"{"filename":"x\" data-x=\"1"}"#, expect: .badRequest)
			let reloaded = try await User.find(user.requireID(), on: app.db)
			XCTAssertNil(reloaded?.userImage)
		}
	}

	// Pointing your avatar at someone else's image and then replacing it would archive (delete) their file.
	func testAvatar_RejectsAnotherUsersImage() async throws {
		try await withApp { app in
			let victimImage = "\(UUID().uuidString).jpg"
			_ = try await makeUser(app, prefix: "avatar-victim", userImage: victimImage)
			let attacker = try await makeUser(app, prefix: "avatar-attacker")
			let token = try await makeToken(app, for: attacker)
			try await bootCache(app)
			try await post(app, "/api/v3/user/image", token: token, json: #"{"filename":"\#(victimImage)"}"#, expect: .badRequest)
		}
	}

	func testAvatar_AcceptsCurrentImage() async throws {
		try await withApp { app in
			let image = "\(UUID().uuidString).jpg"
			let user = try await makeUser(app, prefix: "avatar-keep", userImage: image)
			let token = try await makeToken(app, for: user)
			try await bootCache(app)
			try await post(app, "/api/v3/user/image", token: token, json: #"{"filename":"\#(image)"}"#, expect: .ok)
		}
	}

	// MARK: - Forum posts

	func testForumPostCreate_RejectsFilename() async throws {
		try await withApp { app in
			let author = try await makeUser(app, prefix: "fp-create")
			let category = Category(title: "Image Guard \(UUID().uuidString.prefix(8))", purpose: "test fixture")
			try await category.save(on: app.db)
			let forum = try Forum(title: "Image Guard", category: category, creatorID: author.requireID())
			try await forum.save(on: app.db)
			let token = try await makeToken(app, for: author)
			try await bootCache(app)
			let json = """
				{"text":"hi","images":[{"filename":"\(UUID().uuidString).jpg"}],"postAsModerator":false,"postAsTwitarrTeam":false}
				"""
			try await post(app, "/api/v3/forum/\(try forum.requireID())/create", token: token, json: json, expect: .badRequest)
		}
	}

	// MARK: - Quartermaster

	func testQuartermasterCreate_RejectsFilename() async throws {
		try await withApp { app in
			let user = try await makeUser(app, prefix: "qm-create")
			let token = try await makeToken(app, for: user)
			try await bootCache(app)
			let json = """
				{"category":"have","location":"Deck 5","items":[{"itemName":"Widget","image":{"filename":"\(UUID().uuidString).jpg"}}]}
				"""
			try await post(app, "/api/v3/quartermaster/create", token: token, json: json, expect: .badRequest)
		}
	}

	func testQuartermasterUpdate_RejectsAnotherFilename() async throws {
		try await withApp { app in
			let user = try await makeUser(app, prefix: "qm-update")
			let token = try await makeToken(app, for: user)
			try await bootCache(app)
			var itemID: UUID?
			try await app.test(
				.POST, "/api/v3/quartermaster/create", headers: jsonHeaders(token),
				body: ByteBuffer(string: #"{"category":"have","location":"Deck 5","items":[{"itemName":"Widget"}]}"#)
			) { res async throws in
				itemID = try res.content.decode([QuartermasterData].self).first?.itemID
			}
			let id = try XCTUnwrap(itemID)
			let json = """
				{"category":"have","itemName":"Widget","location":"Deck 5","image":{"filename":"\(UUID().uuidString).jpg"}}
				"""
			try await post(app, "/api/v3/quartermaster/\(id)/update", token: token, json: json, expect: .badRequest)
		}
	}
}
