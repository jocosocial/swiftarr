import Fluent
import Testing
import Vapor

@testable import swiftarr

// MARK: - Pure tests (no DB)

class LocationSeedAndValidationTests {

	@Test
	func testSeedFileParsesAndIsSane() throws {
		let seedsDirectory = URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
			.appendingPathComponent("Sources/swiftarr/seeds", isDirectory: true)
		let venues = try ImportLocations.loadSeedVenues(from: seedsDirectory)
		#expect(!venues.isEmpty)
		#expect(Set(venues.map { $0.id }).count == venues.count, "Sched IDs should be unique")
		#expect(venues.allSatisfy { !$0.name.isEmpty })
		#expect(venues.contains { $0.name == "Explorer's Lounge" && $0.address == "Deck 2, Aft" })
	}

	@Test
	func testDisplayName() {
		#expect(Location.displayName(name: "Atrium", address: "Deck 1, Midship") == "Atrium, Deck 1, Midship")
		#expect(Location.displayName(name: "Whole Ship", address: "") == "Whole Ship")
	}

	@Test
	func testEmptyNameFailsValidation() throws {
		let json = #"{"name":" ","address":"Deck 1","isHidden":false}"#
		let result = try ValidatingJSONDecoder().validate(LocationUploadData.self, from: json.data(using: .utf8)!)
		#expect(result?.validationFailures.map { $0.errorString }.contains("Name cannot be empty") == true)
	}
}

// MARK: - Controller tests (live Postgres/Redis, like the other controller tests)
extension SharedAppTests {
class LocationControllerTests: SwiftarrBaseTest {

	private func makeToken(_ app: Application, accessLevel: UserAccessLevel) async throws -> String {
		let user = User(
			username: "loc-\(UUID().uuidString.prefix(8).lowercased())",
			password: try Bcrypt.hash("password1"),
			recoveryKey: try Bcrypt.hash("recovery key"),
			accessLevel: accessLevel
		)
		try await user.save(on: app.db)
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

	private func unique(_ base: String) -> String {
		"\(base) \(UUID().uuidString.prefix(8))"
	}

	@Test("Seeded venues are in the public list, which needs no auth")
	func publicListHasSeededVenues() async throws {
		try await withApp { app in
			try await app.test(.GET, "/api/v3/locations") { res async throws in
				try #require(res.status == .ok)
				let locations = try res.content.decode([LocationData].self)
				let lounge = try #require(locations.first { $0.name == "Explorer's Lounge" })
				#expect(lounge.displayName == "Explorer's Lounge, Deck 2, Aft")
				#expect(lounge.schedID == "2254109")
				// The stage shares a prefix with the lounge but has its own displayName.
				#expect(locations.contains { $0.displayName == "Explorer's Lounge Stage, Deck 2, Aft" })
			}
		}
	}

	@Test("Hidden locations are left out of the public list but shown to TwitarrTeam")
	func hiddenLocationsStayOutOfPublicList() async throws {
		try await withApp { app in
			let tt = try await makeToken(app, accessLevel: .twitarrteam)
			let name = unique("Hidden Spot")
			let location = Location(name: name, address: "Deck 4", isHidden: true)
			try await location.save(on: app.db)
			try await app.test(.GET, "/api/v3/locations") { res async throws in
				#expect(try !res.content.decode([LocationData].self).contains { $0.name == name })
			}
			try await app.test(.GET, "/api/v3/admin/locations", headers: bearer(tt)) { res async throws in
				#expect(try res.content.decode([LocationData].self).contains { $0.name == name && $0.isHidden })
			}
			try await location.delete(on: app.db)
		}
	}

	@Test("Admin routes need TwitarrTeam")
	func adminRoutesRequireTwitarrTeam() async throws {
		try await withApp { app in
			let verified = try await makeToken(app, accessLevel: .verified)
			let tt = try await makeToken(app, accessLevel: .twitarrteam)
			try await app.test(.GET, "/api/v3/admin/locations") { res async throws in
				#expect(res.status == .unauthorized)
			}
			try await app.test(.GET, "/api/v3/admin/locations", headers: bearer(verified)) { res async throws in
				#expect(res.status == .forbidden)
			}
			try await app.test(.GET, "/api/v3/admin/locations", headers: bearer(tt)) { res async throws in
				#expect(res.status == .ok)
			}
		}
	}

	@Test("A location can't duplicate another's name and address, ignoring case")
	func duplicateDisplayNamesAreRejected() async throws {
		try await withApp { app in
			let tt = try await makeToken(app, accessLevel: .twitarrteam)
			let name = unique("Dup Spot")
			func create(_ name: String, _ address: String) async throws -> HTTPStatus {
				var status = HTTPStatus.ok
				try await app.test(.POST, "/api/v3/admin/locations/create", headers: bearer(tt), beforeRequest: { req in
					try req.content.encode(LocationUploadData(name: name, address: address, isHidden: false), as: .json)
				}) { res async throws in
					status = res.status
				}
				return status
			}
			#expect(try await create(name, "Deck 5") == .created)
			#expect(try await create(name.uppercased(), " deck 5 ") == .conflict)
			// A different address is a different place, and a Sched venue's display name is taken too.
			#expect(try await create(name, "Deck 6") == .created)
			#expect(try await create("Explorer's Lounge", "Deck 2, Aft") == .conflict)

			// Editing a custom location into a clash is refused; saving it unchanged (e.g. to hide it) is fine.
			let other = try #require(try await Location.query(on: app.db).filter(\.$name == name).filter(\.$address == "Deck 6").first())
			let otherID = try other.requireID()
			try await app.test(.POST, "/api/v3/admin/locations/\(otherID)/update", headers: bearer(tt), beforeRequest: { req in
				try req.content.encode(LocationUploadData(name: name, address: "Deck 5", isHidden: false), as: .json)
			}) { res async throws in
				#expect(res.status == .conflict)
			}
			try await app.test(.POST, "/api/v3/admin/locations/\(otherID)/update", headers: bearer(tt), beforeRequest: { req in
				try req.content.encode(LocationUploadData(name: name, address: "Deck 6", isHidden: true), as: .json)
			}) { res async throws in
				#expect(res.status == .created)
			}
			try await Location.query(on: app.db).filter(\.$name == name).delete()
		}
	}

	// One test, since the staged list is shared server state that parallel tests would trip over.
	@Test("Sched routes are refused without an API key unless a venue list was uploaded; apply consumes the upload")
	func schedUploadStagesVenuesForVerifyAndApply() async throws {
		try await withApp { app in
			// Don't edit the shared setting; the testing environment normally has no key.
			try #require(Settings.shared.schedApiKey.isEmpty)
			// The staged list is a file in the admin directory; make sure no test leaves one behind.
			let stagedPath = Settings.shared.adminDirectoryPath.appendingPathComponent("uploadvenues.json")
			defer { try? FileManager.default.removeItem(at: stagedPath) }
			let tt = try await makeToken(app, accessLevel: .twitarrteam)
			let verified = try await makeToken(app, accessLevel: .verified)
			let newID = "test-upload-\(UUID().uuidString.prefix(8))"
			let venueName = unique("Uploaded Venue")
			defer { try? await Location.query(on: app.db).filter(\.$schedID == newID).delete() }
			let json = #"[{"id":"\#(newID)","name":"\#(venueName)","address":"Deck 5, Aft"}]"#

			try await app.test(.POST, "/api/v3/admin/locations/upload", headers: bearer(verified),
					body: ByteBuffer(string: json)) { res async throws in
				#expect(res.status == .forbidden)
			}
			// Bad data, and a list with no venues, are rejected and stage nothing.
			try await app.test(.POST, "/api/v3/admin/locations/upload", headers: bearer(tt),
					body: ByteBuffer(string: "ERR: Authorization failed.")) { res async throws in
				#expect(res.status == .badRequest)
			}
			try await app.test(.POST, "/api/v3/admin/locations/upload", headers: bearer(tt),
					body: ByteBuffer(string: "[]")) { res async throws in
				#expect(res.status == .badRequest)
			}
			#expect(!FileManager.default.fileExists(atPath: stagedPath.path))
			// With nothing staged and no API key, verify, apply and fetch refuse.
			try await app.test(.GET, "/api/v3/admin/locations/verify", headers: bearer(tt)) { res async throws in
				#expect(res.status == .badRequest)
			}
			try await app.test(.POST, "/api/v3/admin/locations/apply", headers: bearer(tt)) { res async throws in
				#expect(res.status == .badRequest)
			}
			try await app.test(.POST, "/api/v3/admin/locations/fetch", headers: bearer(verified)) { res async throws in
				#expect(res.status == .forbidden)
			}
			try await app.test(.POST, "/api/v3/admin/locations/fetch", headers: bearer(tt)) { res async throws in
				#expect(res.status == .badRequest)
			}
			#expect(!FileManager.default.fileExists(atPath: stagedPath.path))

			try await app.test(.POST, "/api/v3/admin/locations/upload", headers: bearer(tt),
					body: ByteBuffer(string: json)) { res async throws in
				#expect(res.status == .ok, "\(res.body.string)")
			}
			// Verify works without an API key now, changes nothing, and can be repeated.
			for _ in 0..<2 {
				try await app.test(.GET, "/api/v3/admin/locations/verify", headers: bearer(tt)) { res async throws in
					try #require(res.status == .ok, "\(res.body.string)")
					let diff = try res.content.decode(LocationUpdateDifferenceData.self)
					#expect(diff.createdLocations.map { $0.name } == [venueName])
				}
			}
			#expect(try await Location.query(on: app.db).filter(\.$schedID == newID).count() == 0)

			// A second upload replaces the first.
			let otherID = "test-upload-\(UUID().uuidString.prefix(8))"
			defer { try? await Location.query(on: app.db).filter(\.$schedID == otherID).delete() }
			try await app.test(.POST, "/api/v3/admin/locations/upload", headers: bearer(tt),
					body: ByteBuffer(string: #"[{"id":"\#(otherID)","name":"Replacement","address":""}]"#)) { res async throws in
				#expect(res.status == .ok)
			}
			try await app.test(.GET, "/api/v3/admin/locations/verify", headers: bearer(tt)) { res async throws in
				let diff = try res.content.decode(LocationUpdateDifferenceData.self)
				#expect(diff.createdLocations.map { $0.name } == ["Replacement"])
			}

			// Apply uses the staged list (skipping deletes so the seeded venues survive), then discards it.
			try await app.test(.POST, "/api/v3/admin/locations/apply?skipDelete=true", headers: bearer(tt)) { res async throws in
				#expect(res.status == .ok, "\(res.body.string)")
			}
			#expect(try await Location.query(on: app.db).filter(\.$schedID == otherID).count() == 1)
			#expect(try await Location.query(on: app.db).filter(\.$schedID == newID).count() == 0)
			#expect(!FileManager.default.fileExists(atPath: stagedPath.path))
			try await app.test(.GET, "/api/v3/admin/locations/verify", headers: bearer(tt)) { res async throws in
				#expect(res.status == .badRequest, "the staged list should be gone")
			}
		}
	}

	@Test("Custom locations can be created, edited, hidden and deleted; Sched ones can't be renamed")
	func customAndSchedLocationManagement() async throws {
		try await withApp { app in
			let tt = try await makeToken(app, accessLevel: .twitarrteam)
			let name = unique("Custom Spot")
			var created: LocationData?
			try await app.test(.POST, "/api/v3/admin/locations/create", headers: bearer(tt), beforeRequest: { req in
				try req.content.encode(LocationUploadData(name: name, address: "Deck 5", isHidden: false), as: .json)
			}) { res async throws in
				try #require(res.status == .created)
				created = try res.content.decode(LocationData.self)
			}
			let custom = try #require(created)
			#expect(custom.schedID == nil)

			let renamed = unique("Renamed Spot")
			try await app.test(.POST, "/api/v3/admin/locations/\(custom.locationID)/update", headers: bearer(tt), beforeRequest: { req in
				try req.content.encode(LocationUploadData(name: renamed, address: "Deck 6", isHidden: true), as: .json)
			}) { res async throws in
				try #require(res.status == .created)
				let updated = try res.content.decode(LocationData.self)
				#expect(updated.name == renamed && updated.address == "Deck 6" && updated.isHidden)
			}

			// A Sched location can be hidden, but not renamed or deleted.
			let sched = try #require(try await Location.query(on: app.db).filter(\.$schedID == "2254034").first())
			let schedID = try sched.requireID()
			try await app.test(.POST, "/api/v3/admin/locations/\(schedID)/update", headers: bearer(tt), beforeRequest: { req in
				try req.content.encode(LocationUploadData(name: "Renamed Atrium", address: sched.address, isHidden: false), as: .json)
			}) { res async throws in
				#expect(res.status == .badRequest)
			}
			try await app.test(.POST, "/api/v3/admin/locations/\(schedID)/update", headers: bearer(tt), beforeRequest: { req in
				try req.content.encode(LocationUploadData(name: sched.name, address: sched.address, isHidden: true), as: .json)
			}) { res async throws in
				#expect(res.status == .created)
			}
			// Put the shared seed row back as other tests expect it.
			sched.isHidden = false
			try await sched.save(on: app.db)

			try await app.test(.DELETE, "/api/v3/admin/locations/\(custom.locationID)", headers: bearer(tt)) { res async throws in
				#expect(res.status == .noContent)
			}
			#expect(try await Location.find(custom.locationID, on: app.db) == nil)

			// A Sched-sourced location can be deleted too. Use a made-up one so the shared seed rows stay put.
			let fakeSched = Location(schedID: "test-delete-\(UUID().uuidString.prefix(8))", name: unique("Fake Venue"), address: "Deck 7")
			try await fakeSched.save(on: app.db)
			let fakeID = try fakeSched.requireID()
			try await app.test(.DELETE, "/api/v3/admin/locations/\(fakeID)", headers: bearer(tt)) { res async throws in
				#expect(res.status == .noContent)
			}
			#expect(try await Location.find(fakeID, on: app.db) == nil)
		}
	}
}
}

// MARK: - Sched sync
extension SharedAppTests {
class LocationSchedSyncTests: SwiftarrBaseTest {

	/// Sched IDs unique to one test, so parallel tests and the seeded venues don't interfere.
	private func makeID(_ tag: String) -> String { "test-\(tag)-\(UUID().uuidString.prefix(8))" }

	@Test("Compute finds created, modified and deleted venues and leaves custom ones alone")
	func computeFindsDifferences() async throws {
		try await withApp { app in
			let keepID = makeID("keep"), changeID = makeID("change"), goneID = makeID("gone"), newID = makeID("new")
			try await Location(schedID: keepID, name: "Keep", address: "Deck 1").save(on: app.db)
			try await Location(schedID: changeID, name: "Old Name", address: "Deck 2", isHidden: true).save(on: app.db)
			let gone = Location(schedID: goneID, name: "Gone", address: "Deck 3")
			try await gone.save(on: app.db)
			let custom = Location(name: "Custom \(newID)", address: "Deck 4")
			try await custom.save(on: app.db)

			// Only venues whose IDs this test made are compared; the seeded venues will show up as deleted.
			let sync = try await LocationSchedSync.compute(venues: [
				SchedVenue(id: keepID, name: "Keep", address: "Deck 1"),
				SchedVenue(id: changeID, name: "New Name", address: "Deck 2"),
				SchedVenue(id: newID, name: "Brand New", address: ""),
			], on: app.db)
			#expect(sync.created.map { $0.id } == [newID])
			#expect(sync.modified.map { $0.location.schedID } == [changeID])
			#expect(sync.modified.first?.proposed.name == "New Name")
			#expect(sync.deleted.contains { $0.schedID == goneID })
			#expect(!sync.deleted.contains { $0.schedID == keepID })
			#expect(!sync.deleted.contains { $0.id == custom.id }, "custom locations are never deleted")

			try await Location.query(on: app.db).filter(\.$schedID ~~ [keepID, changeID, goneID]).delete()
			try await custom.delete(on: app.db)
		}
	}

	@Test("Apply keeps the hidden flag and respects the skip flags")
	func applyKeepsHiddenAndRespectsSkips() async throws {
		try await withApp { app in
			let changeID = makeID("change"), goneID = makeID("gone"), newID = makeID("new")
			try await Location(schedID: changeID, name: "Old Name", address: "Deck 2", isHidden: true).save(on: app.db)
			try await Location(schedID: goneID, name: "Gone", address: "Deck 3").save(on: app.db)
			let venues = [
				SchedVenue(id: changeID, name: "New Name", address: "Deck 9"),
				SchedVenue(id: newID, name: "Brand New", address: "Deck 8"),
			]

			// Skip everything: nothing for this test's rows changes. (Seeded venues are also "deleted", so keep deletes skipped.)
			try await LocationSchedSync.compute(venues: venues, on: app.db)
				.apply(skipNew: true, skipDiff: true, skipDelete: true, on: app.db)
			#expect(try await Location.query(on: app.db).filter(\.$schedID == newID).count() == 0)
			#expect(try await Location.query(on: app.db).filter(\.$schedID == changeID).first()?.name == "Old Name")

			// Apply new and modified only.
			try await LocationSchedSync.compute(venues: venues, on: app.db)
				.apply(skipNew: false, skipDiff: false, skipDelete: true, on: app.db)
			let changed = try #require(try await Location.query(on: app.db).filter(\.$schedID == changeID).first())
			#expect(changed.name == "New Name" && changed.address == "Deck 9")
			#expect(changed.isHidden, "a sync must not unhide a location")
			#expect(try await Location.query(on: app.db).filter(\.$schedID == newID).count() == 1)
			#expect(try await Location.query(on: app.db).filter(\.$schedID == goneID).count() == 1, "deletes were skipped")

			try await Location.query(on: app.db).filter(\.$schedID ~~ [changeID, goneID, newID]).delete()
		}
	}
}
}
