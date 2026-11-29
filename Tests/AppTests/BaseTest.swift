import XCTVapor
@testable import swiftarr

protocol SwiftarrBaseTest {}

extension SwiftarrBaseTest {
    func withApp(_ test: (Application) async throws -> ()) async throws {
        let app = try await Application.testable()
        do {
            try await app.autoMigrate()   
            try await test(app)
        }
        catch {
            try? await app.autoRevert()
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    /// The number of attempts currently counted against an `AuthRateLimiter` bucket.
    func authRateLimitCount(_ app: Application, _ bucket: AuthRateLimiter.Bucket) async -> Int {
        await app.authRateLimitStore.count(bucket.key)
    }

    /// Points image storage (and `Settings.adminDirectoryPath`, which lives under it) at a fresh temporary directory.
    /// The default images path is inside the toolchain on macOS and isn't writable under test, so endpoints that stage
    /// uploads there fail with ENOENT. Returns a function that restores the original path and removes the temp dir.
    func useTemporaryImagesRoot() throws -> () -> Void {
        let original = Settings.shared.userImagesRootPath
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        Settings.shared.userImagesRootPath = root
        return {
            Settings.shared.userImagesRootPath = original
            try? FileManager.default.removeItem(at: root)
        }
    }
}
