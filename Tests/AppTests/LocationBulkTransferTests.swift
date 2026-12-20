import Fluent
import XCTVapor
import ZIPFoundation

@testable import swiftarr

// Locations in the bulk data export/import archive.
final class LocationBulkTransferTests: XCTestCase, SwiftarrBaseTest {

	private func makeAdminToken(_ app: Application, suffix: String) async throws -> String {
		let admin = User(username: "admin-\(suffix)", password: try Bcrypt.hash("password1"),
				recoveryKey: try Bcrypt.hash("recovery key"), accessLevel: .admin)
		try await admin.save(on: app.db)
		let token = try Token.generate(for: admin)
		try await token.save(on: app.db)
		try await app.asyncBoot()
		try await app.initializeUserCache(app)
		return token.token
	}

	private func headers(_ token: String) -> HTTPHeaders {
		var headers = HTTPHeaders()
		headers.bearerAuthorization = BearerAuthorization(token: token)
		return headers
	}

	private struct SavedSettings {
		let prereg = Settings.shared.enablePreregistration
		let minAccess = Settings.shared.minAccessLevel
		let imagesRoot = Settings.shared.userImagesRootPath
		func restore() {
			Settings.shared.enablePreregistration = prereg
			Settings.shared.minAccessLevel = minAccess
			Settings.shared.userImagesRootPath = imagesRoot
		}
	}

	private func get(_ app: Application, _ path: String, token: String) async throws -> (status: HTTPStatus, body: ByteBuffer) {
		var result: (HTTPStatus, ByteBuffer)?
		try await app.test(.GET, path, headers: headers(token), afterResponse: { res async throws in
			result = (res.status, res.body)
		})
		return result!
	}

	private func unzip(_ data: ByteBuffer) throws -> Data {
		let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: dir) }
		let zipURL = dir.appendingPathComponent("userfile.zip")
		try Data(buffer: data).write(to: zipURL)
		let outDir = dir.appendingPathComponent("out", isDirectory: true)
		try FileManager.default.unzipItem(at: zipURL, to: outDir)
		return try Data(contentsOf: outDir.appendingPathComponent("Twitarr_userfile/userfile.json"))
	}

	/// Lays a userfile down where the upload endpoint would put it. Returns a cleanup closure.
	private func layDownUserfile(locations: [[String: Any]]?) throws -> () -> Void {
		let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
		try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
		Settings.shared.userImagesRootPath = tempRoot
		var userfile: [String: Any] = [
			"users": [Any](), "performers": [Any](), "needsPhotographer": [String](), "dailyThemes": [Any](), "hunts": [Any](),
		]
		if let locations = locations {
			userfile["locations"] = locations
		}
		let dir = Settings.shared.adminDirectoryPath.appendingPathComponent("uploadUserfileDir/Twitarr_userfile", isDirectory: true)
		try? FileManager.default.removeItem(at: dir)
		try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
		try JSONSerialization.data(withJSONObject: userfile).write(to: dir.appendingPathComponent("userfile.json"))
		return {
			try? FileManager.default.removeItem(at: dir)
			try? FileManager.default.removeItem(at: tempRoot)
		}
	}

	private func locationJSON(schedID: String?, name: String, address: String, hidden: Bool) -> [String: Any] {
		var json: [String: Any] = ["name": name, "address": address, "isHidden": hidden]
		if let schedID = schedID {
			json["schedID"] = schedID
		}
		return json
	}

	func testExportIncludesLocations() async throws {
		try await withApp { app in
			let saved = SavedSettings()
			defer { saved.restore() }
			Settings.shared.enablePreregistration = false
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let token = try await makeAdminToken(app, suffix: suffix)
			try await Location(schedID: "sched-\(suffix)", name: "Hidden Venue \(suffix)", address: "Deck 3", isHidden: true).save(on: app.db)
			try await Location(name: "Custom Spot \(suffix)", address: "", isHidden: false).save(on: app.db)

			Settings.shared.minAccessLevel = .admin
			let download = try await get(app, "/api/v3/admin/bulkuserfile/download", token: token)
			XCTAssertEqual(download.status, .ok)
			let parsed = try JSONSerialization.jsonObject(with: try unzip(download.body)) as? [String: Any]
			let locations = parsed?["locations"] as? [[String: Any]] ?? []
			let hidden = locations.first { $0["name"] as? String == "Hidden Venue \(suffix)" }
			XCTAssertEqual(hidden?["schedID"] as? String, "sched-\(suffix)")
			XCTAssertEqual(hidden?["address"] as? String, "Deck 3")
			XCTAssertEqual(hidden?["isHidden"] as? Bool, true)
			let custom = locations.first { $0["name"] as? String == "Custom Spot \(suffix)" }
			XCTAssertNotNil(custom)
			XCTAssertNil(custom?["schedID"])
		}
	}

	func testImportCreatesHidesAndIsIdempotent() async throws {
		try await withApp { app in
			let saved = SavedSettings()
			defer { saved.restore() }
			Settings.shared.enablePreregistration = false
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let token = try await makeAdminToken(app, suffix: suffix)
			// Already on the target, visible; the export says hidden.
			try await Location(schedID: "exist-\(suffix)", name: "Existing \(suffix)", address: "Deck 4").save(on: app.db)
			// Custom location already on the target, matched by name ignoring case.
			try await Location(name: "Dup Custom \(suffix)", address: "Deck 5").save(on: app.db)
			let cleanup = try layDownUserfile(locations: [
				locationJSON(schedID: "exist-\(suffix)", name: "Existing \(suffix)", address: "Deck 4", hidden: true),
				locationJSON(schedID: "new-\(suffix)", name: "New Sched \(suffix)", address: "Deck 6", hidden: true),
				locationJSON(schedID: nil, name: "New Custom \(suffix)", address: "", hidden: false),
				locationJSON(schedID: nil, name: "DUP CUSTOM \(suffix)", address: "Deck 5", hidden: false),
			])
			defer { cleanup() }
			Settings.shared.minAccessLevel = .admin

			let first = try await get(app, "/api/v3/admin/bulkuserfile/update/apply", token: token)
			XCTAssertEqual(first.status, .ok, String(buffer: first.body))
			let report = try JSONDecoder.custom(dates: .iso8601).decode(BulkUserUpdateVerificationData.self, from: first.body)
			XCTAssertEqual(report.locationCounts.totalRecordsProcessed, 4)
			XCTAssertEqual(report.locationCounts.importedCount, 3)
			XCTAssertEqual(report.locationCounts.duplicateCount, 1)
			XCTAssertEqual(report.locationCounts.errorCount, 0)
			let existing = try await Location.query(on: app.db).filter(\.$schedID == "exist-\(suffix)").first()
			XCTAssertEqual(existing?.isHidden, true)
			let newSched = try await Location.query(on: app.db).filter(\.$schedID == "new-\(suffix)").first()
			XCTAssertEqual(newSched?.isHidden, true)
			let newCustom = try await Location.query(on: app.db).filter(\.$name == "New Custom \(suffix)").count()
			XCTAssertEqual(newCustom, 1)

			let second = try await get(app, "/api/v3/admin/bulkuserfile/update/apply", token: token)
			let again = try JSONDecoder.custom(dates: .iso8601).decode(BulkUserUpdateVerificationData.self, from: second.body)
			XCTAssertEqual(again.locationCounts.importedCount, 0)
			XCTAssertEqual(again.locationCounts.duplicateCount, 4)
			let total = try await Location.query(on: app.db).filter(\.$name ~~ ["New Custom \(suffix)", "New Sched \(suffix)"]).count()
			XCTAssertEqual(total, 2)
		}
	}

	func testVerifyOnlyDoesNotWriteLocations() async throws {
		try await withApp { app in
			let saved = SavedSettings()
			defer { saved.restore() }
			Settings.shared.enablePreregistration = false
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let token = try await makeAdminToken(app, suffix: suffix)
			let cleanup = try layDownUserfile(locations: [
				locationJSON(schedID: "v-\(suffix)", name: "Verify Only \(suffix)", address: "Deck 2", hidden: false)
			])
			defer { cleanup() }
			Settings.shared.minAccessLevel = .admin

			let res = try await get(app, "/api/v3/admin/bulkuserfile/verify", token: token)
			XCTAssertEqual(res.status, .ok, String(buffer: res.body))
			let report = try JSONDecoder.custom(dates: .iso8601).decode(BulkUserUpdateVerificationData.self, from: res.body)
			XCTAssertEqual(report.locationCounts.importedCount, 1)
			let count = try await Location.query(on: app.db).filter(\.$name == "Verify Only \(suffix)").count()
			XCTAssertEqual(count, 0, "verify must not create locations")
		}
	}

	func testOlderUserfileWithoutLocationsKeyStillImports() async throws {
		try await withApp { app in
			let saved = SavedSettings()
			defer { saved.restore() }
			Settings.shared.enablePreregistration = false
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let token = try await makeAdminToken(app, suffix: suffix)
			let cleanup = try layDownUserfile(locations: nil)
			defer { cleanup() }
			Settings.shared.minAccessLevel = .admin

			let res = try await get(app, "/api/v3/admin/bulkuserfile/update/apply", token: token)
			XCTAssertEqual(res.status, .ok, String(buffer: res.body))
			let report = try JSONDecoder.custom(dates: .iso8601).decode(BulkUserUpdateVerificationData.self, from: res.body)
			XCTAssertEqual(report.locationCounts.totalRecordsProcessed, 0)
		}
	}
}
