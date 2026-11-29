import XCTVapor
import XCTest

@testable import swiftarr

final class MicroKaraokeCompletionTests: XCTestCase, SwiftarrBaseTest {

	/// Two final uploads overlapping must still leave the song complete. The first transaction holds its commit open while the
	/// second runs; without the song row lock the second counts only its own snippet and neither marks the song complete.
	func testOverlappingFinalUploads_SongIsMarkedComplete() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let user = User(
				username: "mk-\(suffix)",
				password: try Bcrypt.hash("password1"),
				recoveryKey: try Bcrypt.hash("recovery key"),
				accessLevel: .verified
			)
			try await user.save(on: app.db)
			let userID = try user.requireID()

			let song = MKSong(name: "Overlap \(suffix)", artist: "Test", totalSnippets: 2, bpm: 100, songCreatorID: userID)
			try await song.save(on: app.db)
			var snippets: [MKSnippet] = []
			for index in 0..<2 {
				let snippet = MKSnippet()
				snippet.$song.id = try song.requireID()
				snippet.$author.id = userID
				snippet.songSnippetIndex = index
				snippet.deletedAt = Date() + 1800
				try await snippet.save(on: app.db)
				snippet.mediaURL = "https://example.invalid/\(suffix)-\(index).mp4"
				snippet.deletedAt = nil
				snippets.append(snippet)
			}

			let (heldStream, heldSignal) = AsyncStream.makeStream(of: Void.self)
			let (releaseStream, releaseSignal) = AsyncStream.makeStream(of: Void.self)
			let first = snippets[0]
			let second = snippets[1]

			let firstUpload = Task {
				try await app.db.transaction { db in
					try await MicroKaraokeController.saveRecordedSnippet(first, on: db)
					heldSignal.yield()
					for await _ in releaseStream { break }
				}
			}
			for await _ in heldStream { break }

			let secondUpload = Task {
				try await app.db.transaction { db in
					try await MicroKaraokeController.saveRecordedSnippet(second, on: db)
				}
			}
			// Let the second upload run as far as it can while the first is uncommitted.
			try await Task.sleep(nanoseconds: 500_000_000)
			releaseSignal.yield()
			try await firstUpload.value
			try await secondUpload.value

			let stored = try await MKSong.find(try song.requireID(), on: app.db)
			XCTAssertEqual(stored?.isComplete, true)
		}
	}

	/// A non-final upload must leave the song incomplete.
	func testPartialUpload_SongStaysIncomplete() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let user = User(
				username: "mk-\(suffix)",
				password: try Bcrypt.hash("password1"),
				recoveryKey: try Bcrypt.hash("recovery key"),
				accessLevel: .verified
			)
			try await user.save(on: app.db)
			let userID = try user.requireID()
			let song = MKSong(name: "Partial \(suffix)", artist: "Test", totalSnippets: 2, bpm: 100, songCreatorID: userID)
			try await song.save(on: app.db)
			let snippet = MKSnippet()
			snippet.$song.id = try song.requireID()
			snippet.$author.id = userID
			snippet.songSnippetIndex = 0
			try await snippet.save(on: app.db)
			snippet.mediaURL = "https://example.invalid/\(suffix).mp4"

			try await app.db.transaction { db in
				try await MicroKaraokeController.saveRecordedSnippet(snippet, on: db)
			}
			let stored = try await MKSong.find(try song.requireID(), on: app.db)
			XCTAssertEqual(stored?.isComplete, false)
		}
	}
}
