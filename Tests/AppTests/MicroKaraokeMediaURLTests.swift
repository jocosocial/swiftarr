import Fluent
import XCTVapor
import XCTest

@testable import swiftarr

/// Micro Karaoke clip URLs must point at the server's current canonical URL, not the one it had when the clip was saved,
/// so that moving the server (or restoring its database somewhere else) doesn't break every existing song.
final class MicroKaraokeMediaURLTests: XCTestCase, SwiftarrBaseTest {
	private let oldServer = URLComponents(string: "https://old-twitarr.example.com")!
	private let newServer = URLComponents(string: "https://new-twitarr.example.com:8443")!

	private func makeUser(_ app: Application, username: String, accessLevel: UserAccessLevel) async throws -> User {
		// Passing tests don't clean up after themselves, so keep usernames unique across runs.
		let user = User(
			username: "\(username)\(UUID().uuidString.prefix(6).lowercased())",
			password: try Bcrypt.hash("password1"),
			recoveryKey: try Bcrypt.hash("recovery key"),
			accessLevel: accessLevel
		)
		try await user.save(on: app.db)
		return user
	}

	private func bearer(_ app: Application, for user: User) async throws -> HTTPHeaders {
		let token = try Token.generate(for: user)
		try await token.save(on: app.db)
		var headers = HTTPHeaders()
		headers.bearerAuthorization = BearerAuthorization(token: token.token)
		return headers
	}

	/// Sets the canonical server URL to `oldServer`. `withApp` configures the app, which sets this value, so call this inside it.
	/// Returns a function that restores the original value.
	private func useOldCanonicalServerURL() -> () -> Void {
		let original = Settings.shared.canonicalServerURLComponents
		Settings.shared.canonicalServerURLComponents = oldServer
		return { Settings.shared.canonicalServerURLComponents = original }
	}

	/// The clip durations `useTemporarySongAssets` declares for a song with `count` snippets.
	private func clipDurations(count: Int) -> [Double] {
		(0..<count).map { 4.0 + Double($0) / 2 }
	}

	/// Points the static files root at a temporary directory holding a Micro Karaoke song with `snippetCount` snippets
	/// (durations from `clipDurations`) and filler audio for snippet 0. The song assets are deployed separately from the
	/// repo, so tests that read them supply their own. Call inside `withApp`, which sets the static files root.
	/// Returns a function that restores the original root and removes the directory.
	private func useTemporarySongAssets(songName: String, snippetCount: Int = 1) throws -> () -> Void {
		let originalRoot = Settings.shared.staticFilesRootPath
		let root = FileManager.default.temporaryDirectory.appendingPathComponent(
			"swiftarr-mk-\(UUID().uuidString)",
			isDirectory: true
		)
		let songDir = root.appendingPathComponent("Resources/Assets/microkaraoke/\(songName)", isDirectory: true)
		let snippetDir = songDir.appendingPathComponent("0", isDirectory: true)
		try FileManager.default.createDirectory(at: snippetDir, withIntermediateDirectories: true)
		let songInfo: [String: Any] = [
			"songname": songName, "artist": "Test", "totalSnippets": snippetCount, "bpm": 100, "allowAdds": true,
			"durations": clipDurations(count: snippetCount),
		]
		try JSONSerialization.data(withJSONObject: songInfo).write(to: songDir.appendingPathComponent("songinfo.json"))
		try Data("la la la".utf8).write(to: snippetDir.appendingPathComponent("lyric.txt"))
		try Data().write(to: snippetDir.appendingPathComponent("fill.mp3"))
		Settings.shared.staticFilesRootPath = root
		return {
			Settings.shared.staticFilesRootPath = originalRoot
			try? FileManager.default.removeItem(at: root)
		}
	}

	private func makeSong(_ app: Application, name: String, creator: User) async throws -> MKSong {
		let song = MKSong(
			name: name,
			artist: "Test",
			totalSnippets: 1,
			bpm: 100,
			songCreatorID: try creator.requireID()
		)
		try await song.save(on: app.db)
		return song
	}

	private func moderationVideoURLs(_ app: Application, songID: Int, headers: HTTPHeaders) async throws -> [String?] {
		var urls: [String?] = []
		try await app.test(
			.GET,
			"/api/v3/mod/microkaraoke/snippets/\(songID)",
			headers: headers,
			afterResponse: { response async throws in
				XCTAssertEqual(response.status, .ok, response.body.string)
				urls = try response.content.decode([MicroKaraokeSnippetModeration].self).map { $0.videoURL }
			}
		)
		return urls
	}

	/// A clip uploaded while the server had one URL is served from the new URL after it changes.
	func testUploadedClip_UsesCurrentCanonicalURL() async throws {
		try await withApp { app in
			let songName = "Upload Song \(UUID().uuidString.prefix(6))"
			let restoreImagesRoot = try useTemporaryImagesRoot()
			defer { restoreImagesRoot() }
			let restoreSongAssets = try useTemporarySongAssets(songName: songName)
			defer { restoreSongAssets() }
			let restoreServerURL = useOldCanonicalServerURL()
			defer { restoreServerURL() }
			let singer = try await makeUser(app, username: "mksinger", accessLevel: .verified)
			let moderator = try await makeUser(app, username: "mkmod", accessLevel: .moderator)
			// The user cache loads tokens when it initializes, so make them first.
			let singerHeaders = try await bearer(app, for: singer)
			let modHeaders = try await bearer(app, for: moderator)
			try await app.asyncBoot()
			try await app.initializeUserCache(app)

			let song = try await makeSong(app, name: songName, creator: singer)
			let songID = try song.requireID()
			let offer = MKSnippet()
			offer.$song.id = songID
			offer.$author.id = try singer.requireID()
			offer.songSnippetIndex = 0
			offer.deletedAt = Date() + 1800
			try await offer.save(on: app.db)
			let offerID = try offer.requireID()

			let upload = MicroKaraokeRecordingData(offerID: offerID, videoData: Data(repeating: 0, count: 600_000))
			try await app.test(
				.POST,
				"/api/v3/microkaraoke/recording",
				headers: singerHeaders,
				beforeRequest: { req async throws in try req.content.encode(upload) },
				afterResponse: { response async throws in
					XCTAssertEqual(response.status, .ok, response.body.string)
				}
			)
			// Storage keeps its absolute form, so a server rolled back to an older build still serves a full URL.
			let stored = try await MKSnippet.find(offerID, on: app.db)
			XCTAssertEqual(
				stored?.mediaURL,
				"https://old-twitarr.example.com/api/v3/microkaraoke/video/\(offerID.uuidString).mp4"
			)

			Settings.shared.canonicalServerURLComponents = newServer
			let expected = "https://new-twitarr.example.com:8443/api/v3/microkaraoke/video/\(offerID.uuidString).mp4"
			let modURLs = try await moderationVideoURLs(app, songID: songID, headers: modHeaders)
			XCTAssertEqual(modURLs, [expected])
			try await app.test(
				.GET,
				"/api/v3/microkaraoke/song/\(songID)",
				headers: singerHeaders,
				afterResponse: { response async throws in
					XCTAssertEqual(response.status, .ok, response.body.string)
					let manifest = try response.content.decode(MicroKaraokeSongManifest.self)
					XCTAssertEqual(manifest.snippetVideoURLs.map { $0.absoluteString }, [expected])
					XCTAssertEqual(manifest.snippetDurations, clipDurations(count: 1))
				}
			)
		}
	}

	/// Filler clips that `addSong` creates for instrumental sections also follow the current canonical URL.
	func testFillerClip_UsesCurrentCanonicalURL() async throws {
		try await withApp { app in
			let songName = "Filler Song \(UUID().uuidString.prefix(6))"
			let restoreSongAssets = try useTemporarySongAssets(songName: songName)
			defer { restoreSongAssets() }
			let restoreServerURL = useOldCanonicalServerURL()
			defer { restoreServerURL() }
			let moderator = try await makeUser(app, username: "mkmod", accessLevel: .moderator)
			// The user cache loads tokens when it initializes, so make them first.
			let modHeaders = try await bearer(app, for: moderator)
			try await app.asyncBoot()
			try await app.initializeUserCache(app)
			let req = Request(application: app, on: app.eventLoopGroup.next())
			try await MicroKaraokeController().addSong(req, currentSong: nil)
			let created = try await MKSong.query(on: app.db).filter(\.$songName == songName).first()
			let song = try XCTUnwrap(created)
			let fillVideo = song.isPortrait ? "fillVideoPortrait" : "fillVideoLandscape"
			let encodedSongName = try XCTUnwrap(songName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed))
			let fillPath = "/microkaraoke/\(encodedSongName)/0/\(fillVideo).mp4"
			// Storage keeps its absolute form, so a server rolled back to an older build still serves a full URL.
			let stored = try await MKSnippet.query(on: app.db).filter(\.$song.$id == song.requireID()).all()
			XCTAssertEqual(stored.map { $0.mediaURL }, ["https://old-twitarr.example.com\(fillPath)"])

			Settings.shared.canonicalServerURLComponents = newServer
			let modURLs = try await moderationVideoURLs(app, songID: try song.requireID(), headers: modHeaders)
			XCTAssertEqual(modURLs, ["https://new-twitarr.example.com:8443\(fillPath)"])
		}
	}

	/// Adds a snippet per value in `storedValues` to `song`, in order, bypassing the writers so any stored form can be set.
	private func addSnippets(_ app: Application, to song: MKSong, by author: User, storing storedValues: [String?])
		async throws
	{
		for (index, stored) in storedValues.enumerated() {
			let snippet = MKSnippet()
			snippet.$song.id = try song.requireID()
			snippet.$author.id = try author.requireID()
			snippet.songSnippetIndex = index
			snippet.mediaURL = stored
			try await snippet.save(on: app.db)
		}
	}

	/// Makes a completed song with one snippet per value in `storedValues`, readable through the manifest endpoint.
	private func makeCompletedSong(_ app: Application, name: String, by author: User, storing storedValues: [String?])
		async throws -> Int
	{
		let song = MKSong(
			name: name,
			artist: "Test",
			totalSnippets: storedValues.count,
			bpm: 100,
			songCreatorID: try author.requireID()
		)
		song.isComplete = true
		try await song.save(on: app.db)
		try await addSnippets(app, to: song, by: author, storing: storedValues)
		return try song.requireID()
	}

	/// Clips saved before this fix hold absolute URLs on whatever host the server had then. They're served on the current
	/// canonical scheme, host and port, keeping everything after the host as it was stored.
	func testStoredAbsoluteURLs_AreServedOnCurrentServer() async throws {
		try await withApp { app in
			let songName = "Legacy Song \(UUID().uuidString.prefix(6))"
			let restoreServerURL = useOldCanonicalServerURL()
			defer { restoreServerURL() }
			let singer = try await makeUser(app, username: "mksinger", accessLevel: .verified)
			let moderator = try await makeUser(app, username: "mkmod", accessLevel: .moderator)
			// The user cache loads tokens when it initializes, so make them first.
			let singerHeaders = try await bearer(app, for: singer)
			let modHeaders = try await bearer(app, for: moderator)
			try await app.asyncBoot()
			try await app.initializeUserCache(app)

			// (stored value, what follows the new host when it's served)
			let cases: [(stored: String, served: String)] = [
				(
					"https://old-twitarr.example.com/microkaraoke/Code%20Monkey/0/fillVideoLandscape.mp4",
					"/microkaraoke/Code%20Monkey/0/fillVideoLandscape.mp4"
				),
				(
					"http://old-twitarr.example.com:8081/api/v3/microkaraoke/video/B5A3A3D1-6C5E-4E4B-9C55-2D2B8B9E1C11.mp4",
					"/api/v3/microkaraoke/video/B5A3A3D1-6C5E-4E4B-9C55-2D2B8B9E1C11.mp4"
				),
				("https://backups.example/clip.mp4?download=1&tag=a%2Fb#t=2", "/clip.mp4?download=1&tag=a%2Fb#t=2"),
				("https://old.example/microkaraoke/A%2FB/0/fillVideo.mp4", "/microkaraoke/A%2FB/0/fillVideo.mp4"),
				(
					"https://old.example/microkaraoke/Caf%C3%A9%20%252F/0/fillVideo.mp4",
					"/microkaraoke/Caf%C3%A9%20%252F/0/fillVideo.mp4"
				),
				("https://old.example/microkaraoke/trailing/", "/microkaraoke/trailing/"),
				(
					"https://old.example//microkaraoke/a/0/clip.mp4?tag=%2F#t=2",
					"//microkaraoke/a/0/clip.mp4?tag=%2F#t=2"
				),
				("/api/v3/microkaraoke/video/already.mp4", "/api/v3/microkaraoke/video/already.mp4"),
				(
					"/api/v3/microkaraoke/video/legacy.mp4?version=2",
					"/api/v3/microkaraoke/video/legacy.mp4?version=2"
				),
			]
			let restoreSongAssets = try useTemporarySongAssets(songName: songName, snippetCount: cases.count)
			defer { restoreSongAssets() }
			let songID = try await makeCompletedSong(app, name: songName, by: singer, storing: cases.map { $0.stored })

			// Only the canonical URL's scheme, host and port are used.
			Settings.shared.canonicalServerURLComponents = URLComponents(
				string: "https://new-twitarr.example.com:8443/ignored/path?ignored=query#ignored"
			)!
			let expected = cases.map { "https://new-twitarr.example.com:8443\($0.served)" }
			let modURLs = try await moderationVideoURLs(app, songID: songID, headers: modHeaders)
			XCTAssertEqual(modURLs, expected)
			try await app.test(
				.GET,
				"/api/v3/microkaraoke/song/\(songID)",
				headers: singerHeaders,
				afterResponse: { response async throws in
					XCTAssertEqual(response.status, .ok, response.body.string)
					let manifest = try response.content.decode(MicroKaraokeSongManifest.self)
					XCTAssertEqual(manifest.snippetVideoURLs.map { $0.absoluteString }, expected)
					XCTAssertEqual(manifest.snippetDurations, clipDurations(count: cases.count))
				}
			)
			// Serving rewrites nothing, so asking again gives the same URLs and the stored values are untouched.
			let modURLsAgain = try await moderationVideoURLs(app, songID: songID, headers: modHeaders)
			XCTAssertEqual(modURLsAgain, expected)
			let stored = try await MKSnippet.query(on: app.db).filter(\.$song.$id == songID).sort(\.$songSnippetIndex)
				.all()
			XCTAssertEqual(stored.map { $0.mediaURL }, cases.map { $0.stored })
		}
	}

	/// A stored value with no path from the server root can't be served. Moderators still get the whole clip list, with
	/// that value as it was stored, so they can find and delete the clip; the manifest names the unplayable clip.
	func testUnusableStoredValue_KeepsModerationAvailable() async throws {
		try await withApp { app in
			let songName = "Unusable Song \(UUID().uuidString.prefix(6))"
			let restoreServerURL = useOldCanonicalServerURL()
			defer { restoreServerURL() }
			let singer = try await makeUser(app, username: "mksinger", accessLevel: .verified)
			let moderator = try await makeUser(app, username: "mkmod", accessLevel: .moderator)
			// The user cache loads tokens when it initializes, so make them first.
			let singerHeaders = try await bearer(app, for: singer)
			let modHeaders = try await bearer(app, for: moderator)
			try await app.asyncBoot()
			try await app.initializeUserCache(app)

			let good = "/api/v3/microkaraoke/video/0F7E9A40-2F0B-4C0D-8C8F-0E3B2A1D4C55.mp4"
			let unusable = ["", "clip.mp4", "https://old.example"]
			let restoreSongAssets = try useTemporarySongAssets(songName: songName, snippetCount: 1 + unusable.count)
			defer { restoreSongAssets() }
			let songID = try await makeCompletedSong(app, name: songName, by: singer, storing: [good] + unusable)

			let modURLs = try await moderationVideoURLs(app, songID: songID, headers: modHeaders)
			XCTAssertEqual(modURLs, ["https://old-twitarr.example.com\(good)"] + unusable)
			try await app.test(
				.GET,
				"/api/v3/microkaraoke/song/\(songID)",
				headers: singerHeaders,
				afterResponse: { response async throws in
					XCTAssertEqual(response.status, .internalServerError)
					XCTAssertTrue(response.body.string.contains("for clip 1"), response.body.string)
				}
			)
		}
	}
}
