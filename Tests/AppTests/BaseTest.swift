import XCTVapor
import Testing
@testable import swiftarr

protocol SwiftarrBaseTest {}

extension SwiftarrBaseTest {
    func withApp(_ test: (Application) async throws -> ()) async throws {
        if let app = SharedAppTrait.sharedApp {
            try await test(app)
        } else if Test.current == nil {
            // This means we're in XCTest. 
            let app = try await Application.testable()
            do {
                try await test(app)
            }
            catch {
                try await app.asyncShutdown()
                throw error
            }
            try await app.asyncShutdown()
        } else {
            Issue.record("In SwiftTesting, this method must be used from an extension of SharedAppTests.")
        }
    }

    /// The number of attempts currently counted against an `AuthRateLimiter` bucket.
    func authRateLimitCount(_ app: Application, _ bucket: AuthRateLimiter.Bucket) async -> Int {
        if Test.current != nil {
            #expect(SharedAppTrait.sharedApp == nil, "Running in shared instance -- bucket counts could be shared with other test cases.")
        }
        return await app.authRateLimitStore.count(bucket.key)
    }

    /// Points image storage (and `Settings.adminDirectoryPath`, which lives under it) at a fresh temporary directory.
    /// The default images path is inside the toolchain on macOS and isn't writable under test, so endpoints that stage
    /// uploads there fail with ENOENT. Returns a function that restores the original path and removes the temp dir.
    func useTemporaryImagesRoot() throws -> () -> Void {
        try #require(SharedAppTrait.sharedApp == nil)  // Editing shared settings in parallel tests is a recipe for flakiness.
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

// Extend this with your @Suite/@Test to run it using a shared instance of Application.
// Your test will run in parallel with other test cases on the same application instance.
@Suite(SharedAppTrait())
struct SharedAppTests {}

fileprivate struct SharedAppTrait: SuiteTrait, TestScoping {
    @TaskLocal static var sharedApp: Application?

    func provideScope(
        for test: Test,
        testCase: Test.Case?,
        performing function: () async throws -> Void
    ) async throws {
        let app = try await Application.testable()
        do {
            try await app.asyncBoot()
            try await app.initializeUserCache(app)
            try await SharedAppTrait.$sharedApp.withValue(app) {
                try await function()
            }
            try await app.asyncShutdown()
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
    }
}
