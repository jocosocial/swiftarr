import Leaf
import XCTVapor
@testable import swiftarr

/// Exercises the common reaction partial through Leaf's parameterized template extension.
final class ReactionViewTests: XCTestCase {
	/// Every forum post action bar puts React first, ahead of the post and moderator actions, as chat posts do.
	func testForumPostActionBarsPutReactFirst() throws {
		let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
			.deletingLastPathComponent().appendingPathComponent("Sources/swiftarr/Resources/Views")
		for file in ["Forums/forum.html", "Forums/forumPostsList.html"] {
			let source = try String(contentsOf: views.appendingPathComponent(file), encoding: .utf8)
			let actionBars = source.components(separatedBy: "data-label=\"actionbar\"").dropFirst()
			XCTAssertFalse(actionBars.isEmpty, file)
			for actionBar in actionBars {
				let react = try XCTUnwrap(actionBar.range(of: "data-reaction-controls")?.lowerBound, file)
				let postActions = try XCTUnwrap(actionBar.range(of: "aria-label=\"Post actions\"")?.lowerBound, file)
				XCTAssertLessThan(react, postActions, file)
			}
		}
	}

	/// A chat post's action bar puts React first, ahead of Mod and Report, for anyone but the post's author.
	func testChatPostActionBarPutsReactFirst() async throws {
		let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
			.deletingLastPathComponent().appendingPathComponent("Sources/swiftarr/Resources/Views")
		let app = try await Application.make(.testing)
		do {
			app.directory.viewsDirectory = views.path + "/"
			try SwiftarrConfigurator(app).configureLeaf(app)
			struct Context: Encodable {
				struct Thread: Encodable {
					var fezType: FezType
				}
				var fez: Thread
				var userID: UUID
				var fezPost: SocketFezPostData
				var showModButton: Bool
				var reactionActionPrefix: String
			}
			let author = UserHeader(userID: UUID(), username: "action-bar-author", displayName: nil, userImage: nil,
				preferredPronoun: nil)
			let fez = FriendlyFez(owner: author.userID, fezType: .activity, title: "Action bar fixture", location: nil,
				startTime: nil, endTime: nil)
			fez.id = UUID()
			let post = try FezPost(fez: fez, authorID: author.userID, text: "action bar fixture", image: nil)
			post.id = 42
			let fezPost = try SocketFezPostData(post: post, author: author)
			for viewer in [UUID(), author.userID] {
				let context = Context(fez: .init(fezType: .activity), userID: viewer, fezPost: fezPost,
					showModButton: true, reactionActionPrefix: "/lfg/post")
				let html = String(buffer: try await app.view.render("Fez/fezPost", context).get().data)
				let mod = try XCTUnwrap(html.range(of: ">Mod</a>")?.lowerBound)
				if viewer == author.userID {
					XCTAssertNil(html.range(of: "data-reaction-controls"))
					XCTAssertLessThan(mod, try XCTUnwrap(html.range(of: ">Delete</button>")?.lowerBound))
				}
				else {
					let react = try XCTUnwrap(html.range(of: "data-reaction-controls")?.lowerBound)
					XCTAssertLessThan(react, mod)
					XCTAssertLessThan(mod, try XCTUnwrap(html.range(of: ">Report</a>")?.lowerBound))
				}
			}
		}
		catch {
			try await app.asyncShutdown()
			throw error
		}
		try await app.asyncShutdown()
	}

	/// Clients have no emoji list of their own, so the catalog must name every jocomoji.
	func testCatalogListsEveryJocomoji() throws {
		let catalog = ReactionEmojiCatalog.jocomoji
		XCTAssertEqual(catalog.count, AddJocomojiTag.jocomoji.count)
		XCTAssertEqual(Set(catalog.map(\.reaction)).count, catalog.count)
		let arr = try XCTUnwrap(catalog.first { $0.reaction == ":arr:" })
		XCTAssertEqual(arr.imageURL, "/img/emoji/small/arr.png")
		// Every image the catalog points at has to exist, or clients render nothing for that emoji.
		let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
			.deletingLastPathComponent().appendingPathComponent("Sources/swiftarr/Resources/Assets")
		for emoji in catalog {
			XCTAssertTrue(FileManager.default.fileExists(atPath: assets.appendingPathComponent(emoji.imageURL).path), emoji.imageURL)
		}
	}

	/// A single partial must render matching chip state for initial pages and WebSocket fragments.
	func testSharedReactionTemplate() async throws {
		let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
		defer { try? FileManager.default.removeItem(at: directory) }
		let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
			.deletingLastPathComponent().appendingPathComponent("Sources/swiftarr/Resources/Views")
		for file in ["reactionsView.html", "reactionChip.html"] {
			try FileManager.default.copyItem(at: views.appendingPathComponent(file), to: directory.appendingPathComponent(file))
		}
		let wrapper = "#extend(\"reactionsView\"):\n#export(\"viewer\", viewer)\n#export(\"reactionAuthor\", post.author.userID)\n#export(\"reactionPostID\", post.postID)\n#export(\"reactionPrefix\", \"/privateevent/post\")\n#export(\"reactionCount\", post.reactions)\n#export(\"reactionItems\"):\n#for(reaction in post.reactions):#extend(\"reactionChip\")#endfor\n#endexport\n#endextend"
		try wrapper.write(to: directory.appendingPathComponent("wrapper.html"), atomically: true, encoding: .utf8)
		let app = try await Application.make(.testing)
		do {
			app.directory.viewsDirectory = directory.path + "/"
			try SwiftarrConfigurator(app).configureLeaf(app)
			struct User: Encodable { let userID: String; let username: String = "reactor<&" }
			struct Reaction: Encodable { let reaction: String; let users: [User] }
			struct Post: Encodable { let reactions: [Reaction]; let author: User; let postID: Int }
			struct Context: Encodable { let post: Post; let viewer: String }
			for viewer in ["author", "reactor"] {
				let context = Context(post: Post(reactions: [Reaction(reaction: "👍", users: [User(userID: "reactor")])], author: User(userID: "author"), postID: 42), viewer: viewer)
				let view = try await app.view.render("wrapper", context).get()
				let html = String(buffer: view.data)
				XCTAssertTrue(html.contains("/privateevent/post/42/react"))
				XCTAssertEqual(html.contains("data-open-reaction-picker"), viewer != "author")
				XCTAssertEqual(html.contains("reaction-chip-disabled"), viewer == "author")
				XCTAssertEqual(html.contains("aria-pressed=\"true\""), viewer == "reactor")
				XCTAssertTrue(html.contains("data-reaction-popover"))
				XCTAssertTrue(html.contains("data-reaction-user"))
				XCTAssertTrue(html.contains("@reactor&lt;&amp;"))
				XCTAssertFalse(html.contains("data-tooltip"))
			}
		} catch {
			try await app.asyncShutdown()
			throw error
		}
		try await app.asyncShutdown()
	}
}
