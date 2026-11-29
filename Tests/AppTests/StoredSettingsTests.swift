import XCTVapor
@testable import swiftarr

final class StoredSettingsTests: XCTestCase, SwiftarrBaseTest {

	/// `configureStoredSettings` must finish its reads before returning, so a caller that proceeds to serve sees the stored values.
	func testConfigureStoredSettings_LoadsTimeZoneChangesBeforeReturning() async throws {
		try await withApp { app in
			try await app.asyncBoot()
			let saved = Settings.shared.timeZoneChanges
			defer { Settings.shared.timeZoneChanges = saved }
			Settings.shared.timeZoneChanges = TimeZoneChangeSet()

			try await SwiftarrConfigurator(app).configureStoredSettings(app)

			let expected = try await TimeZoneChange.query(on: app.db).count()
			XCTAssertGreaterThan(expected, 0)
			XCTAssertEqual(Settings.shared.timeZoneChanges.changePoints.count, expected)
		}
	}

	func testIsRunningMigrateCommand() async throws {
		let app = try await Application.make(.testing)
		defer { Task { try? await app.asyncShutdown() } }
		app.environment.arguments = ["swiftarr", "migrate"]
		XCTAssertTrue(app.isRunningMigrateCommand)
		app.environment.arguments = ["swiftarr", "serve"]
		XCTAssertFalse(app.isRunningMigrateCommand)
		app.environment.arguments = ["swiftarr"]
		XCTAssertFalse(app.isRunningMigrateCommand)
	}
}
