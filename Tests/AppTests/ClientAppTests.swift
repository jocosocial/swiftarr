import Fluent
import Testing
import XCTVapor
@testable import swiftarr

// MARK: - Pure tests (no DB)

class ClientAppValidationTests {

	private let decoder = ValidatingJSONDecoder()

	private func validationErrors(_ json: String) throws -> [String] {
		let result = try decoder.validate(ClientAppUploadData.self, from: json.data(using: .utf8)!)
		return result?.validationFailures.map { $0.errorString } ?? []
	}

	@Test
	func testValid_PassesValidation() throws {
		let json = #"{"name":"App","description":"d","developer":"dev","links":[{"platform":"ios","url":"https://x"},{"platform":"android","url":"https://y"}]}"#
		#expect(try validationErrors(json) == [])
	}

	@Test
	func testNoLinks_Fails() throws {
		let json = #"{"name":"App","description":"d","developer":"dev","links":[]}"#
		#expect(try validationErrors(json).contains("At least one link is required"))
	}

	@Test
	func testDuplicatePlatform_Fails() throws {
		let json = #"{"name":"App","description":"d","developer":"dev","links":[{"platform":"ios","url":"a"},{"platform":"ios","url":"b"}]}"#
		#expect(try validationErrors(json).contains("Each platform may only have one link"))
	}

	@Test
	func testEmptyURL_Fails() throws {
		let json = #"{"name":"App","description":"d","developer":"dev","links":[{"platform":"web","url":" "}]}"#
		#expect(try validationErrors(json).contains("Link URLs cannot be empty"))
	}

	@Test
	func testEmptyName_Fails() throws {
		let json = #"{"name":" ","description":"d","developer":"dev","links":[{"platform":"web","url":"/"}]}"#
		#expect(try validationErrors(json).contains("Name cannot be empty"))
	}
}

class ClientAppPlatformTests {
	@Test
	func testAllAndAbsentMeanNoFilter() throws {
		#expect(try ClientAppPlatform.fromAPIString(nil) == nil)
		#expect(try ClientAppPlatform.fromAPIString("") == nil)
		#expect(try ClientAppPlatform.fromAPIString("all") == nil)
		#expect(try ClientAppPlatform.fromAPIString("ALL") == nil)
	}

	@Test
	func testKnownPlatforms() throws {
		#expect(try ClientAppPlatform.fromAPIString("iOS") == .ios)
		#expect(try ClientAppPlatform.fromAPIString("other") == .other)
	}

	@Test
	func testUnknownPlatformThrows() {
		#expect(throws: (any Error).self) {
			try ClientAppPlatform.fromAPIString("windows")
		}
	}
}

// MARK: - Controller tests (live Postgres/Redis, like the other controller tests)
extension SharedAppTests {
struct ClientAppControllerTests: SwiftarrBaseTest {

	@Test("Open client list has seeds and filters")
	func openListHasSeedsAndFilters() async throws {
		try await withApp { app in
			try await app.test(.GET, "/api/v3/admin/clients") { res async throws in
				try #require(res.status == .ok)
				let all = try res.content.decode([ClientAppData].self)
				let names = all.map { $0.name }
				#expect(names.contains("Tricordarr"))
				#expect(names.contains("The Kraken"))
				#expect(names.contains("Twitarr Web UI"))
				let tric = try #require(all.first { $0.name == "Tricordarr" })
				#expect(Set(tric.platforms) == [.ios, .android])
				#expect(tric.swiftarrClient == .tricordarr)
			}
			try await app.test(.GET, "/api/v3/admin/clients?platform=all") { res async throws in
				try #require(res.status == .ok)
				#expect(try res.content.decode([ClientAppData].self).count >= 3)
			}
			try await app.test(.GET, "/api/v3/admin/clients?platform=web") { res async throws in
				try #require(res.status == .ok)
				let web = try res.content.decode([ClientAppData].self)
				#expect(web.allSatisfy { $0.platforms.contains(.web) })
				#expect(web.contains { $0.name == "Twitarr Web UI" })
			}
			try await app.test(.GET, "/api/v3/admin/clients?platform=bogus") { res async throws in
				#expect(res.status == .badRequest)
			}
		}
	}

	@Test("Creating a client app requires auth")
	func createRequiresAuth() async throws {
		try await withApp { app in
			try await app.test(.POST, "/api/v3/admin/clients/create") { res async throws in
				#expect(res.status == .unauthorized)
			}
		}
	}
}
}
