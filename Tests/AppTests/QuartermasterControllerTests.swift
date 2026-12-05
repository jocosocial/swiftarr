import Fluent
import Foundation
import NIOCore
import Testing
import Vapor
@testable import swiftarr

// Tests for Quartermaster Phase 2: DTO validation and HTTP controller behaviour.
//
// Validation tests (QuartermasterValidationTests) are pure-Swift — no DB or network required.
// Controller tests (QuartermasterControllerTests) use SwiftarrBaseTest and a live Postgres instance
// (port 5433) plus Redis (port 6380) in the same way as ForumQuarantineVisibilityTests.

// MARK: - DTO Validation

class QuartermasterValidationTests {

	private let decoder = ValidatingJSONDecoder()

	// Collect tester.validate() failures for a given JSON string.
	// Returns an empty array when validation passes.
	// Throws when runValidations() calls `throw Abort(...)` (cross-field / throw-based checks).
	private func validationErrors<T: Decodable>(_ type: T.Type, _ json: String) throws -> [String] {
		let data = json.data(using: .utf8)!
		let result = try decoder.validate(type, from: data)
		return result?.validationFailures.map { $0.errorString } ?? []
	}

	// MARK: - QuartermasterCreateData — location required when hiding name

	@Test
	func testCreate_HideOwnerNameWithoutLocation_Throws() throws {
		let json = #"{"category":"have","hideOwnerName":true,"items":[{"itemName":"Widget"}]}"#
		let abort = try #require(throws: Abort.self) { try validationErrors(QuartermasterCreateData.self, json) }
		#expect(abort.status == .badRequest)
		#expect(abort.reason.contains("location"))
	}

	@Test
	func testCreate_NoLocationNoHide_PassesCrossFieldCheck() throws {
		let json = #"{"category":"have","items":[{"itemName":"Widget"}]}"#
		let errs = try validationErrors(QuartermasterCreateData.self, json)
		#expect(!errs.contains { $0.contains("location") },
			"location should not be required when hideOwnerName is absent/false")
	}

	@Test
	func testCreate_HideOwnerNameWithLocation_PassesCrossFieldCheck() throws {
		let json = #"{"category":"need","location":"Deck 5","hideOwnerName":true,"items":[{"itemName":"Widget"}]}"#
		let errs = try validationErrors(QuartermasterCreateData.self, json)
		#expect(!errs.contains { $0.contains("location") && $0.contains("hid") })
	}

	// MARK: - QuartermasterCreateData — items array bounds

	@Test
	func testCreate_EmptyItemsArray_FailsValidation() throws {
		let json = #"{"category":"have","location":"Deck 5","items":[]}"#
		let errs = try validationErrors(QuartermasterCreateData.self, json)
		#expect(errs.contains("must include at least one item"))
	}

	@Test
	func testCreate_11Items_FailsValidation() throws {
		let items = Array(repeating: #"{"itemName":"Widget"}"#, count: 11).joined(separator: ",")
		let json = #"{"category":"have","location":"Deck 5","items":[\#(items)]}"#
		let errs = try validationErrors(QuartermasterCreateData.self, json)
		#expect(errs.contains("cannot create more than 10 items at once"))
	}

	@Test
	func testCreate_10Items_PassesValidation() throws {
		let items = Array(repeating: #"{"itemName":"Widget"}"#, count: 10).joined(separator: ",")
		let json = #"{"category":"have","location":"Deck 5","items":[\#(items)]}"#
		try validationErrors(QuartermasterCreateData.self, json)
	}

	// MARK: - QuartermasterCreateData — per-item itemName bounds

	@Test
	func testCreate_ItemNameTooShort_Throws() throws {
		let json = #"{"category":"have","location":"Deck 5","items":[{"itemName":"x"}]}"#
		let abort = try #require(throws: Abort.self) { try validationErrors(QuartermasterCreateData.self, json) }
		#expect(abort.status == .badRequest)
		#expect(abort.reason.contains("2 character minimum"))
	}

	@Test
	func testCreate_ItemNameTooLong_Throws() throws {
		let name = String(repeating: "a", count: 101)
		let json = #"{"category":"have","location":"Deck 5","items":[{"itemName":"\#(name)"}]}"#
		let abort = try #require(throws: Abort.self) {try validationErrors(QuartermasterCreateData.self, json) }
		#expect(abort.status == .badRequest)
		#expect(abort.reason.contains("100 character limit"))
	}

	@Test
	func testCreate_ItemDescriptionTooLong_Throws() throws {
		let desc = String(repeating: "a", count: 2049)
		let json = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Widget","itemDescription":"\#(desc)"}]}"#
		let abort = try #require(throws: Abort.self) { try validationErrors(QuartermasterCreateData.self, json) }
		#expect(abort.status == .badRequest)
		#expect(abort.reason.contains("2048 character limit"))
	}

	// MARK: - QuartermasterCreateData — shared location bounds

	@Test
	func testCreate_LocationTooShort_FailsValidation() throws {
		let json = #"{"category":"have","location":"ab","items":[{"itemName":"Widget"}]}"#
		let errs = try validationErrors(QuartermasterCreateData.self, json)
		#expect(errs.contains("location field has a 3 character minimum"))
	}

	@Test
	func testCreate_LocationTooLong_FailsValidation() throws {
		let loc = String(repeating: "a", count: 101)
		let json = #"{"category":"have","location":"\#(loc)","items":[{"itemName":"Widget"}]}"#
		let errs = try validationErrors(QuartermasterCreateData.self, json)
		#expect(errs.contains("location field has a 100 character limit"))
	}

	// MARK: - QuartermasterCreateData — happy paths

	@Test
	func testCreate_HappyPath_WithLocation() throws {
		let json = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Widget","itemDescription":"Nice widget"}]}"#
		let errs = try validationErrors(QuartermasterCreateData.self, json)
		#expect(errs == [])
	}

	@Test
	func testCreate_HappyPath_NoLocationNoHide() throws {
		let json = #"{"category":"need","items":[{"itemName":"Sunscreen"}]}"#
		let errs = try validationErrors(QuartermasterCreateData.self, json)
		#expect(errs == [])
	}

	@Test
	func testCreate_HappyPath_WithLocationAndHide() throws {
		let json = #"{"category":"have","location":"Lido Deck","hideOwnerName":true,"items":[{"itemName":"Sunscreen"},{"itemName":"Hat"}]}"#
		let errs = try validationErrors(QuartermasterCreateData.self, json)
		#expect(errs == [])
	}

	// MARK: - QuartermasterContentData (update) — location required when hiding name

	@Test
	func testUpdate_HideOwnerNameWithoutLocation_Throws() throws {
		let json = #"{"category":"have","itemName":"Widget","hideOwnerName":true}"#
		let err = try #require(throws: Abort.self) { try validationErrors(QuartermasterContentData.self, json) }
		#expect(err.status == .badRequest)
	}

	@Test
	func testUpdate_NoLocationNoHide_PassesCrossFieldCheck() throws {
		let json = #"{"category":"have","itemName":"Widget"}"#
		let errs = try validationErrors(QuartermasterContentData.self, json)
		#expect(!errs.contains { $0.contains("location") },
			"location should not be required when hideOwnerName is absent/false")
	}

	// MARK: - QuartermasterContentData — itemName bounds

	@Test
	func testUpdate_ItemNameTooShort_FailsValidation() throws {
		let json = #"{"category":"have","itemName":"x","location":"Deck 5"}"#
		let errs = try validationErrors(QuartermasterContentData.self, json)
		#expect(errs.contains("itemName field has a 2 character minimum"))
	}

	@Test
	func testUpdate_ItemNameTooLong_FailsValidation() throws {
		let name = String(repeating: "a", count: 101)
		let json = #"{"category":"have","itemName":"\#(name)","location":"Deck 5"}"#
		let errs = try validationErrors(QuartermasterContentData.self, json)
		#expect(errs.contains("itemName field has a 100 character limit"))
	}

	@Test
	func testUpdate_DescriptionTooLong_FailsValidation() throws {
		let desc = String(repeating: "a", count: 2049)
		let json = #"{"category":"have","itemName":"Widget","location":"Deck 5","itemDescription":"\#(desc)"}"#
		let errs = try validationErrors(QuartermasterContentData.self, json)
		#expect(errs.first(where: { $0.contains("2048 character limit") }) != nil)
	}

	@Test
	func testUpdate_HappyPath() throws {
		let json = #"{"category":"need","itemName":"Widget","location":"Deck 5"}"#
		let errs = try validationErrors(QuartermasterContentData.self, json)
		#expect(errs == [])
	}

	// MARK: - QuartermasterContentData — image decoding

	@Test
	func testUpdate_ImageOmitted_DecodesNil() throws {
		let json = #"{"category":"need","itemName":"Widget"}"#
		let data = try JSONDecoder().decode(QuartermasterContentData.self, from: json.data(using: .utf8)!)
		#expect(data.image == nil)
	}

	@Test
	func testUpdate_ImageWithFilename_DecodesFilename() throws {
		let json = #"{"category":"need","itemName":"Widget","image":{"filename":"existing.jpg"}}"#
		let data = try JSONDecoder().decode(QuartermasterContentData.self, from: json.data(using: .utf8)!)
		#expect(data.image?.filename == "existing.jpg")
	}

	// MARK: - QuartermasterData — quarantine masks the image

	@Test
	func testQuartermasterData_Quarantined_MasksImage() throws {
		let ownerID = UUID()
		let item = QuartermasterItem(
			ownerID: ownerID, category: .have, itemName: "Widget", image: "photo.jpg"
		)
		item.id = UUID()
		item.moderationStatus = .quarantined
		let owner = UserHeader(userID: ownerID, username: "tester", displayName: nil, userImage: "", preferredPronoun: nil)
		let data = try QuartermasterData(item: item, owner: owner, showOwner: true)
		#expect(data.image == nil, "image should be masked while quarantined")
	}

	@Test
	func testQuartermasterData_Normal_ShowsImage() throws {
		let ownerID = UUID()
		let item = QuartermasterItem(
			ownerID: ownerID, category: .have, itemName: "Widget", image: "photo.jpg"
		)
		item.id = UUID()
		let owner = UserHeader(userID: ownerID, username: "tester", displayName: nil, userImage: "", preferredPronoun: nil)
		let data = try QuartermasterData(item: item, owner: owner, showOwner: true)
		#expect(data.image == "photo.jpg")
	}
}

// MARK: - HTTP Controller Tests

extension SharedAppTests {

final class QuartermasterControllerTests: SwiftarrBaseTest {

	// MARK: - Helpers

	private func makeUser(_ app: Application, username: String, accessLevel: UserAccessLevel) async throws -> User {
		let user = User(
			username: username,
			password: try Bcrypt.hash("password1"),
			recoveryKey: try Bcrypt.hash("recovery key"),
			accessLevel: accessLevel
		)
		try await user.save(on: app.db)
		return user
	}

	private func makeToken(_ app: Application, for user: User) async throws -> String {
		let token = try Token.generate(for: user)
		try await token.save(on: app.db)
		try await app.updateUser(user.requireID())
		return token.token
	}

	private func bearer(_ token: String) -> HTTPHeaders {
		var headers = HTTPHeaders()
		headers.bearerAuthorization = BearerAuthorization(token: token)
		return headers
	}

	private func contentHeaders(_ token: String) -> HTTPHeaders {
		var headers = bearer(token)
		headers.contentType = .json
		return headers
	}

	/// Builds a valid batch-create JSON payload with a single item.
	private func createPayload(
		category: String = "have",
		itemName: String = "Extra sunscreen",
		itemDescription: String? = nil,
		location: String? = "Deck 5",
		hideOwnerName: Bool = false
	) -> String {
		var fields = [#""category":"\#(category)""#]
		if let loc = location { fields.append(#""location":"\#(loc)""#) }
		if hideOwnerName { fields.append(#""hideOwnerName":true"#) }
		var itemFields = [#""itemName":"\#(itemName)""#]
		if let desc = itemDescription { itemFields.append(#""itemDescription":"\#(desc)""#) }
		let itemJSON = "{" + itemFields.joined(separator: ",") + "}"
		fields.append(#""items":[\#(itemJSON)]"#)
		return "{" + fields.joined(separator: ",") + "}"
	}

	// MARK: - Test: unauthenticated access is rejected

	@Test
	func testList_Unauthenticated_Returns401() async throws {
		try await withApp { app in
			try await app.test(.GET, "/api/v3/quartermaster") { res async throws in
				#expect(res.status == .unauthorized)
			}
		}
	}

	// MARK: - Test: batch create

	@Test
	func testCreate_BatchCreate_ReturnsCreatedItems() async throws {
		try await withApp { app in
			let user = try await makeUser(app, username: "qm-creator-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let token = try await makeToken(app, for: user)

			// Two items in one call sharing location.
			let payload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Extra sunscreen"},{"itemName":"Spare hat"}]}"#

			var createdIDs: [UUID] = []
			try await app.test(
				.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(token),
				body: ByteBuffer(string: payload)
			) { res async throws in
				try #require(res.status == .created, "body=\(String(buffer: res.body))")
				let created = try res.content.decode([QuartermasterData].self)
				#expect(created.count == 2, "expected 2 created items")
				#expect(created[0].itemName == "Extra sunscreen")
				#expect(created[1].itemName == "Spare hat")
				#expect(created.allSatisfy { $0.location == "Deck 5" }, "shared location should apply to all")
				#expect(created.allSatisfy { $0.category == .have }, "shared category should apply to all")
				createdIDs = created.map { $0.itemID }
			}

			// Verify rows persisted (the DB is shared across the test run, so scope by the IDs
			// this call actually returned rather than counting the whole table).
			let count = try await QuartermasterItem.query(on: app.db).filter(\.$id ~~ createdIDs).count()
			#expect(count == 2, "expected 2 rows in the database")
		}
	}

	// MARK: - Test: list

	@Test
	func testList_Returns200() async throws {
		try await withApp { app in
			let user = try await makeUser(app, username: "qm-lister-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let token = try await makeToken(app, for: user)

			try await app.test(.GET, "/api/v3/quartermaster", headers: bearer(token)) { res async throws in
				try #require(res.status == .ok, "body=\(String(buffer: res.body))")
				let list = try res.content.decode(QuartermasterListData.self)
				#expect(list.paginator != nil)
			}
		}
	}

	// MARK: - Test: category filter

	@Test
	func testList_CategoryFilter_ReturnsOnlyMatchingCategory() async throws {
		try await withApp { app in
			let user = try await makeUser(app, username: "qm-cat-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let token = try await makeToken(app, for: user)

			// Create one "have" and one "need".
			let havePayload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Sunscreen"}]}"#
			let needPayload = #"{"category":"need","location":"Deck 5","items":[{"itemName":"Sunscreen"}]}"#
			for payload in [havePayload, needPayload] {
				try await app.test(.POST, "/api/v3/quartermaster/create",
					headers: contentHeaders(token), body: ByteBuffer(string: payload)) { _ async throws in }
			}

			try await app.test(.GET, "/api/v3/quartermaster?category=have", headers: bearer(token)) { res async throws in
				try #require(res.status == .ok)
				let list = try res.content.decode(QuartermasterListData.self)
				#expect(list.items.allSatisfy { $0.category == .have },
					"?category=have should return only 'have' items")
			}
		}
	}

	// MARK: - Test: search filter

	@Test
	func testList_SearchFilter_MatchesDescription() async throws {
		try await withApp { app in
			let user = try await makeUser(app, username: "qm-search-desc-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let token = try await makeToken(app, for: user)

			let payload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Widget","itemDescription":"a rare narwhal figurine"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(token), body: ByteBuffer(string: payload)) { _ async throws in }

			try await app.test(.GET, "/api/v3/quartermaster?search=narwhal", headers: bearer(token)) { res async throws in
				try #require(res.status == .ok, "body=\(String(buffer: res.body))")
				let list = try res.content.decode(QuartermasterListData.self)
				#expect(list.items.contains { $0.itemName == "Widget" },
					"search=narwhal should match items via itemDescription")
			}
		}
	}

	@Test
	func testList_SearchFilter_MatchesLocation() async throws {
		try await withApp { app in
			let user = try await makeUser(app, username: "qm-search-loc-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let token = try await makeToken(app, for: user)

			let payload = #"{"category":"have","location":"Promenade Deck","items":[{"itemName":"Gadget"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(token), body: ByteBuffer(string: payload)) { _ async throws in }

			try await app.test(.GET, "/api/v3/quartermaster?search=promenade", headers: bearer(token)) { res async throws in
				try #require(res.status == .ok, "body=\(String(buffer: res.body))")
				let list = try res.content.decode(QuartermasterListData.self)
				#expect(list.items.contains { $0.itemName == "Gadget" },
					"search=promenade should match items via location")
			}
		}
	}

	// MARK: - Test: mine filter

	@Test
	func testList_MineFilter_ReturnsOnlyCallerItems() async throws {
		try await withApp { app in
			let userA = try await makeUser(app, username: "qm-mine-a-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let userB = try await makeUser(app, username: "qm-mine-b-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let tokenA = try await makeToken(app, for: userA)
			let tokenB = try await makeToken(app, for: userB)

			let payloadA = #"{"category":"have","location":"Lido Deck","items":[{"itemName":"User A item"}]}"#
			let payloadB = #"{"category":"have","location":"Pool Deck","items":[{"itemName":"User B item"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(tokenA), body: ByteBuffer(string: payloadA)) { _ async throws in }
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(tokenB), body: ByteBuffer(string: payloadB)) { _ async throws in }

			try await app.test(.GET, "/api/v3/quartermaster?mine=true", headers: bearer(tokenA)) { res async throws in
				try #require(res.status == .ok)
				let list = try res.content.decode(QuartermasterListData.self)
				#expect(list.items.allSatisfy { $0.owner?.username == userA.username },
					"?mine=true should return only the caller's own items, not other users'")
				#expect(!list.items.contains { $0.itemName == "User B item" },
					"user B's item should not appear in user A's mine list")
			}
		}
	}

	// MARK: - Test: get single item

	@Test
	func testGet_ExistingItem_Returns200() async throws {
		try await withApp { app in
			let user = try await makeUser(app, username: "qm-get-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let token = try await makeToken(app, for: user)

			var createdID: UUID?
			let payload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Widget"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(token), body: ByteBuffer(string: payload)
			) { res async throws in
				let items = try res.content.decode([QuartermasterData].self)
				createdID = items.first?.itemID
			}

			guard let id = createdID else { Issue.record("no created ID"); return }
			try await app.test(.GET, "/api/v3/quartermaster/\(id)", headers: bearer(token)) { res async throws in
				try #require(res.status == .ok)
				let item = try res.content.decode(QuartermasterData.self)
				#expect(item.itemID == id)
				#expect(item.itemName == "Widget")
			}
		}
	}

	// MARK: - Test: hideOwnerName masking

	@Test
	func testGet_HideOwnerName_MasksOwnerFromOtherUsers() async throws {
		try await withApp { app in
			let owner = try await makeUser(app, username: "qm-hide-own-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let other = try await makeUser(app, username: "qm-hide-oth-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let ownerToken = try await makeToken(app, for: owner)
			let otherToken = try await makeToken(app, for: other)

			var itemID: UUID?
			let payload = #"{"category":"have","location":"Deck 5","hideOwnerName":true,"items":[{"itemName":"Hidden widget"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(ownerToken), body: ByteBuffer(string: payload)
			) { res async throws in
				let items = try res.content.decode([QuartermasterData].self)
				itemID = items.first?.itemID
				#expect(items.first?.owner != nil, "the owner should see their own identity in the create response")
			}
			guard let id = itemID else { Issue.record("no item"); return }

			try await app.test(.GET, "/api/v3/quartermaster/\(id)", headers: bearer(otherToken)) { res async throws in
				try #require(res.status == .ok)
				let item = try res.content.decode(QuartermasterData.self)
				#expect(item.owner == nil, "owner must be masked from other users when hideOwnerName is true")
				#expect(item.hideOwnerName)
				#expect(item.location == "Deck 5", "location must remain visible so the item can still be found")
			}

			try await app.test(.GET, "/api/v3/quartermaster/\(id)", headers: bearer(ownerToken)) { res async throws in
				try #require(res.status == .ok)
				let item = try res.content.decode(QuartermasterData.self)
				#expect(item.owner != nil, "the owner must still see their own identity")
			}
		}
	}

	@Test
	func testGet_HideOwnerNameFalse_ShowsOwnerToOtherUsers() async throws {
		try await withApp { app in
			let owner = try await makeUser(app, username: "qm-show-own-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let other = try await makeUser(app, username: "qm-show-oth-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let ownerToken = try await makeToken(app, for: owner)
			let otherToken = try await makeToken(app, for: other)

			var itemID: UUID?
			let payload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Visible widget"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(ownerToken), body: ByteBuffer(string: payload)
			) { res async throws in
				itemID = try res.content.decode([QuartermasterData].self).first?.itemID
			}
			guard let id = itemID else { Issue.record("no item"); return }

			try await app.test(.GET, "/api/v3/quartermaster/\(id)", headers: bearer(otherToken)) { res async throws in
				try #require(res.status == .ok)
				let item = try res.content.decode(QuartermasterData.self)
				#expect(item.owner?.username == owner.username, "owner should be visible when hideOwnerName is false")
			}
		}
	}

	// MARK: - Test: update creates edit record when text changes

	@Test
	func testUpdate_TextChange_CreatesEditRecord() async throws {
		try await withApp { app in
			let user = try await makeUser(app, username: "qm-upd-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let token = try await makeToken(app, for: user)

			var itemID: UUID?
			let createPayload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Original name"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(token), body: ByteBuffer(string: createPayload)
			) { res async throws in
				itemID = try res.content.decode([QuartermasterData].self).first?.itemID
			}
			guard let id = itemID else { Issue.record("no item"); return }

			let updatePayload = #"{"category":"have","itemName":"Updated name","location":"Deck 5"}"#
			try await app.test(.POST, "/api/v3/quartermaster/\(id)/update",
				headers: contentHeaders(token), body: ByteBuffer(string: updatePayload)
			) { res async throws in
				try #require(res.status == .ok, "body=\(String(buffer: res.body))")
				let updated = try res.content.decode(QuartermasterData.self)
				#expect(updated.itemName == "Updated name")
			}

			guard let savedItem = try await QuartermasterItem.find(id, on: app.db) else {
				Issue.record("item not found after update"); return
			}
			try await savedItem.$edits.load(on: app.db)
			#expect(savedItem.edits.count == 1, "a text change should create a QuartermasterItemEdit")
		}
	}

	@Test
	func testUpdate_CategoryOnlyChange_CreatesNoEditRecord() async throws {
		try await withApp { app in
			let user = try await makeUser(app, username: "qm-cat-upd-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let token = try await makeToken(app, for: user)

			var itemID: UUID?
			let createPayload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Widget"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(token), body: ByteBuffer(string: createPayload)
			) { res async throws in
				itemID = try res.content.decode([QuartermasterData].self).first?.itemID
			}
			guard let id = itemID else { Issue.record("no item"); return }

			// Only category changes; text fields stay identical.
			let updatePayload = #"{"category":"need","itemName":"Widget","location":"Deck 5"}"#
			try await app.test(.POST, "/api/v3/quartermaster/\(id)/update",
				headers: contentHeaders(token), body: ByteBuffer(string: updatePayload)
			) { res async throws in
				#expect(res.status == .ok)
			}

			guard let savedItem = try await QuartermasterItem.find(id, on: app.db) else {
				Issue.record("item not found after update"); return
			}
			try await savedItem.$edits.load(on: app.db)
			#expect(savedItem.edits.count == 0, "category-only change must not create a QuartermasterItemEdit")
		}
	}

	@Test
	func testUpdate_HideOwnerNameChange_CreatesEditRecord() async throws {
		try await withApp { app in
			let user = try await makeUser(app, username: "qm-hon-upd-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let token = try await makeToken(app, for: user)

			var itemID: UUID?
			let createPayload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Widget"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(token), body: ByteBuffer(string: createPayload)
			) { res async throws in
				itemID = try res.content.decode([QuartermasterData].self).first?.itemID
			}
			guard let id = itemID else { Issue.record("no item"); return }

			// Only hideOwnerName changes; text fields and category stay identical.
			let updatePayload = #"{"category":"have","itemName":"Widget","location":"Deck 5","hideOwnerName":true}"#
			try await app.test(.POST, "/api/v3/quartermaster/\(id)/update",
				headers: contentHeaders(token), body: ByteBuffer(string: updatePayload)
			) { res async throws in
				#expect(res.status == .ok)
			}

			guard let savedItem = try await QuartermasterItem.find(id, on: app.db) else {
				Issue.record("item not found after update"); return
			}
			try await savedItem.$edits.load(on: app.db)
			#expect(savedItem.edits.count == 1, "a hideOwnerName change should create a QuartermasterItemEdit")
		}
	}

	// MARK: - Test: delete

	@Test
	func testDelete_Owner_Succeeds() async throws {
		try await withApp { app in
			let user = try await makeUser(app, username: "qm-del-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let token = try await makeToken(app, for: user)

			var itemID: UUID?
			let createPayload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Delete me"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(token), body: ByteBuffer(string: createPayload)
			) { res async throws in
				itemID = try res.content.decode([QuartermasterData].self).first?.itemID
			}
			guard let id = itemID else { Issue.record("no item"); return }

			try await app.test(.POST, "/api/v3/quartermaster/\(id)/delete", headers: bearer(token)) { res async throws in
				#expect(res.status == .noContent)
			}
			// Verify the row is soft-deleted (not found without withDeleted).
			let found = try await QuartermasterItem.find(id, on: app.db)
			#expect(found == nil, "deleted item should not appear in normal queries (soft-delete)")
		}
	}

	@Test
	func testDelete_OtherUserAsNonMod_Returns403() async throws {
		try await withApp { app in
			let owner = try await makeUser(app, username: "qm-del-own-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let other = try await makeUser(app, username: "qm-del-oth-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let ownerToken = try await makeToken(app, for: owner)
			let otherToken = try await makeToken(app, for: other)

			var itemID: UUID?
			let createPayload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"My item"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(ownerToken), body: ByteBuffer(string: createPayload)
			) { res async throws in
				itemID = try res.content.decode([QuartermasterData].self).first?.itemID
			}
			guard let id = itemID else { Issue.record("no item"); return }

			try await app.test(.POST, "/api/v3/quartermaster/\(id)/delete", headers: bearer(otherToken)) { res async throws in
				#expect(res.status == .forbidden, "non-owner non-mod must not delete another user's item")
			}
		}
	}

	@Test
	func testDelete_ModeratorCanDeleteOthers() async throws {
		try await withApp { app in
			let owner = try await makeUser(app, username: "qm-del-own2-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let mod = try await makeUser(app, username: "qm-del-mod-\(UUID().uuidString.prefix(6))", accessLevel: .moderator)
			let ownerToken = try await makeToken(app, for: owner)
			let modToken = try await makeToken(app, for: mod)

			var itemID: UUID?
			let createPayload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Mod target"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(ownerToken), body: ByteBuffer(string: createPayload)
			) { res async throws in
				itemID = try res.content.decode([QuartermasterData].self).first?.itemID
			}
			guard let id = itemID else { Issue.record("no item"); return }

			try await app.test(.POST, "/api/v3/quartermaster/\(id)/delete", headers: bearer(modToken)) { res async throws in
				#expect(res.status == .noContent, "moderator must be able to delete any item")
			}
		}
	}

	// MARK: - Test: block-list filtering

	@Test
	func testList_BlockedUserItems_HiddenFromBlocker() async throws {
		try await withApp { app in
			let blocker = try await makeUser(app, username: "qm-blk-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let blocked = try await makeUser(app, username: "qm-blkd-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let blockerToken = try await makeToken(app, for: blocker)
			let blockedToken = try await makeToken(app, for: blocked)

			// Post from the blocked user.
			var hiddenItemID: UUID?
			let payload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Should be hidden"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(blockedToken), body: ByteBuffer(string: payload)) { res async throws in
				hiddenItemID = try res.content.decode([QuartermasterData].self).first?.itemID
			}
			guard let hiddenItemID else { Issue.record("no item"); return }

			// Block that user.
			let blockedID = try blocked.requireID()
			try await app.test(.POST, "/api/v3/users/\(blockedID)/block", headers: bearer(blockerToken)) { res async throws in
				// Accept 200 or 201; just make sure the block request doesn't error.
				#expect([.ok, .created].contains(res.status),
					"block request failed: \(res.status)")
			}

			try await app.test(.GET, "/api/v3/quartermaster", headers: bearer(blockerToken)) { res async throws in
				try #require(res.status == .ok)
				let list = try res.content.decode(QuartermasterListData.self)
				// Match on the ID this test actually created, not the item name: the DB is shared
				// across the test run, and "Should be hidden" isn't unique to this test.
				#expect(!list.items.contains { $0.itemID == hiddenItemID },
					"items from a blocked user must not appear in the list")
			}
		}
	}

	// MARK: - Test: mute-list filtering

	@Test
	func testList_MutedUserItems_HiddenFromMuter_ButMuterStillVisibleToMuted() async throws {
		try await withApp { app in
			let muter = try await makeUser(app, username: "qm-mut-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let muted = try await makeUser(app, username: "qm-mutd-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let muterToken = try await makeToken(app, for: muter)
			let mutedToken = try await makeToken(app, for: muted)

			// Post from the muted user, and from the muter, so we can check both directions.
			var hiddenItemID: UUID?
			let hiddenPayload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Should be hidden from muter"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(mutedToken), body: ByteBuffer(string: hiddenPayload)) { res async throws in
				hiddenItemID = try res.content.decode([QuartermasterData].self).first?.itemID
			}
			guard let hiddenItemID else { Issue.record("no item"); return }

			var muterItemID: UUID?
			let muterPayload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Should stay visible to muted user"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(muterToken), body: ByteBuffer(string: muterPayload)) { res async throws in
				muterItemID = try res.content.decode([QuartermasterData].self).first?.itemID
			}
			guard let muterItemID else { Issue.record("no item"); return }

			// Mute the other user (one-directional: muter mutes muted).
			let mutedID = try muted.requireID()
			try await app.test(.POST, "/api/v3/users/\(mutedID)/mute", headers: bearer(muterToken)) { res async throws in
				#expect([.ok, .created].contains(res.status), "mute request failed: \(res.status)")
			}

			// The muter should no longer see the muted user's items.
			try await app.test(.GET, "/api/v3/quartermaster", headers: bearer(muterToken)) { res async throws in
				try #require(res.status == .ok)
				let list = try res.content.decode(QuartermasterListData.self)
				#expect(!list.items.contains { $0.itemID == hiddenItemID },
					"items from a muted user must not appear in the muter's list")
			}
			try await app.test(.GET, "/api/v3/quartermaster/\(hiddenItemID)", headers: bearer(muterToken)) { res async throws in
				#expect(res.status == .badRequest, "fetching a muted user's item directly must also be hidden")
			}

			// Muting is one-directional: the muted user must still see the muter's items.
			try await app.test(.GET, "/api/v3/quartermaster", headers: bearer(mutedToken)) { res async throws in
				try #require(res.status == .ok)
				let list = try res.content.decode(QuartermasterListData.self)
				#expect(list.items.contains { $0.itemID == muterItemID },
					"muting is one-directional -- the muted user must still see the muter's items")
			}
		}
	}

	// MARK: - Test: report

	@Test
	func testReport_Creates201() async throws {
		try await withApp { app in
			let owner = try await makeUser(app, username: "qm-rpt-own-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let reporter = try await makeUser(app, username: "qm-rpt-usr-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let ownerToken = try await makeToken(app, for: owner)
			let reporterToken = try await makeToken(app, for: reporter)

			var itemID: UUID?
			let createPayload = #"{"category":"have","location":"Deck 5","items":[{"itemName":"Reportable item"}]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(ownerToken), body: ByteBuffer(string: createPayload)
			) { res async throws in
				itemID = try res.content.decode([QuartermasterData].self).first?.itemID
			}
			guard let id = itemID else { Issue.record("no item"); return }

			let reportPayload = #"{"message":"Inappropriate content"}"#
			try await app.test(
				.POST, "/api/v3/quartermaster/\(id)/report",
				headers: contentHeaders(reporterToken),
				body: ByteBuffer(string: reportPayload)
			) { res async throws in
				#expect(res.status == .created, "report should return 201 Created")
			}

			// Verify a Report row was created for this specific item (the DB is shared across the
			// test run, so scope by reportedID rather than counting all Report rows).
			let reportCount = try await Report.query(on: app.db)
				.filter(\.$reportType == .quartermasterItem)
				.filter(\.$reportedID == id.uuidString)
				.count()
			#expect(reportCount == 1, "filing a report should create one Report row")
		}
	}

	// MARK: - Test: create rejects empty batch

	@Test
	func testCreate_EmptyBatch_Returns400() async throws {
		try await withApp { app in
			let user = try await makeUser(app, username: "qm-emp-\(UUID().uuidString.prefix(6))", accessLevel: .verified)
			let token = try await makeToken(app, for: user)

			let payload = #"{"category":"have","location":"Deck 5","items":[]}"#
			try await app.test(.POST, "/api/v3/quartermaster/create",
				headers: contentHeaders(token), body: ByteBuffer(string: payload)
			) { res async throws in
				#expect(res.status == .badRequest, "empty items array must be rejected with 400")
			}
		}
	}
}
}
