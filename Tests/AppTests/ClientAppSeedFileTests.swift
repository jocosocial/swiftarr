import Foundation
import Testing
@testable import swiftarr

// Pure tests (no DB) for the client apps seed files and icon path handling.
class ClientAppSeedFileTests {

	/// The `seeds/` directory in the source tree, located relative to this file.
	private var seedsDirectory: URL {
		URL(fileURLWithPath: #filePath)
			.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
			.appendingPathComponent("Sources/swiftarr/seeds", isDirectory: true)
	}

	private func load(_ fileName: String) throws -> [CreateClientApps.SeedApp] {
		let data = try Data(contentsOf: seedsDirectory.appendingPathComponent(fileName))
		return try JSONDecoder().decode([CreateClientApps.SeedApp].self, from: data)
	}

	/// Whichever file a build picks, it must parse, be sane, and point at icon files that exist.
	@Test(arguments: ["client-apps.json", "test-client-apps.json"])
	func testShippedSeedFilesAreValid(fileName: String) throws {
		let apps = try load(fileName)
		#expect(!apps.isEmpty, "empty app list")
		#expect(Set(apps.map { $0.name }).count == apps.count, "names should be unique")
		for app in apps {
			#expect(!app.name.isEmpty, "empty name")
			#expect(!app.links.isEmpty, "\(app.name) needs a link")
			#expect(Set(app.links.map { $0.platform }).count == app.links.count,
					"\(app.name) has two links for one platform")
			if let icon = app.icon {
				let url = try #require(CreateClientApps.iconURL(for: icon, seedsDirectory: seedsDirectory),
						" \(app.name) icon escapes the seeds directory")
				#expect(FileManager.default.fileExists(atPath: url.path), "missing icon \(icon)")
			}
		}
	}

	@Test
	func testSeedFileContainsKnownClients() throws {
		let apps = try load("client-apps.json")
		let tricordarr = try #require(apps.first { $0.name == "Tricordarr" })
		#expect(Set(tricordarr.links.map { $0.platform }) == [.ios, .android])
		#expect(tricordarr.swiftarrClient == .tricordarr)
		#expect(try #require(apps.first { $0.name == "The Kraken" }).swiftarrClient == .kraken)
		#expect(try #require(apps.first { $0.name == "Twitarr Web UI" }).links.first?.platform == .web)
	}

	@Test
	func testIconPathsMustStayInsideSeedsDirectory() {
		let seeds = URL(fileURLWithPath: "/srv/swiftarr/seeds", isDirectory: true)
		#expect(CreateClientApps.iconURL(for: "ClientApps/kraken.png", seedsDirectory: seeds) != nil)
		#expect(CreateClientApps.iconURL(for: "ClientApps/../ClientApps/kraken.png", seedsDirectory: seeds) != nil)
		#expect(CreateClientApps.iconURL(for: "../secrets.png", seedsDirectory: seeds) == nil)
		#expect(CreateClientApps.iconURL(for: "ClientApps/../../secrets.png", seedsDirectory: seeds) == nil)
		#expect(CreateClientApps.iconURL(for: "/etc/passwd", seedsDirectory: seeds) == nil)
		#expect(CreateClientApps.iconURL(for: "..", seedsDirectory: seeds) == nil)
	}
}
