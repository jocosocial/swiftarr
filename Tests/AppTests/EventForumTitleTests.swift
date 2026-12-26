import Fluent
import XCTVapor

@testable import swiftarr

// A schedule update that changes an existing event must retitle its linked forum to the plain event title,
// with no day/time prefix.
final class EventForumTitleTests: XCTestCase, SwiftarrBaseTest {

	func testUpdateDatabaseRetitlesLinkedForumWithoutTimePrefix() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8)
			let user = User(
				username: "forumtitle\(suffix)",
				password: try Bcrypt.hash("password1"),
				recoveryKey: try Bcrypt.hash("recovery key"),
				accessLevel: .admin
			)
			try await user.save(on: app.db)
			let author = UserHeader(
				userID: try user.requireID(), username: user.username, displayName: nil, userImage: nil,
				preferredPronoun: nil)

			// updateDatabase looks these up by title prefix, so reuse any that already exist.
			var createdCategories: [swiftarr.Category] = []
			if try await swiftarr.Category.query(on: app.db).filter(\.$title, .custom("ILIKE"), "event%").first() == nil {
				let category = swiftarr.Category(title: "Event Fixture", purpose: "test fixture", isEventCategory: true)
				try await category.save(on: app.db)
				createdCategories.append(category)
			}
			if try await swiftarr.Category.query(on: app.db).filter(\.$title, .custom("ILIKE"), "shadow%").first() == nil {
				let category = swiftarr.Category(title: "Shadow Fixture", purpose: "test fixture", isEventCategory: true)
				try await category.save(on: app.db)
				createdCategories.append(category)
			}
			let officialCategory = try await swiftarr.Category.query(on: app.db)
				.filter(\.$title, .custom("ILIKE"), "event%").first()!

			// 5:00 PM PDT on a Saturday is 00:00 Sunday UTC, the case the old UTC-formatted prefix got wrong.
			let start = Date(timeIntervalSince1970: 1_776_988_800)
			let uid = "forum-title-\(suffix)"
			let event = Event(
				startTime: start,
				endTime: start.addingTimeInterval(3600),
				title: "Ship-wide Chess Match Begins",
				description: "fixture",
				location: "Deck 5",
				eventType: .general,
				uid: uid
			)
			let forum = try Forum(title: event.title, category: officialCategory, creatorID: user.requireID(), isLocked: false)
			try await forum.save(on: app.db)
			event.$forum.id = forum.id
			try await event.save(on: app.db)

			let updated = Event(
				startTime: start.addingTimeInterval(1800),
				endTime: start.addingTimeInterval(5400),
				title: "Ship-wide Chess Match Begins (Moved)",
				description: "fixture",
				location: "Deck 6",
				eventType: .general,
				uid: uid
			)
			try await EventParser().updateDatabase(
				from: [updated], updatesAgeRating: false, on: app.db, forumAuthor: author,
				processDeletes: false, makeForumPosts: false)

			let reloaded = try await Forum.find(forum.requireID(), on: app.db)
			XCTAssertEqual(reloaded?.title, "Ship-wide Chess Match Begins (Moved)")

			try await Post_cleanup(app, forum: forum, event: event, user: user, categories: createdCategories)
		}
	}

	private func Post_cleanup(
		_ app: Application, forum: Forum, event: Event, user: User, categories: [swiftarr.Category]
	) async throws {
		try await ForumPost.query(on: app.db).filter(\.$forum.$id == forum.requireID()).delete(force: true)
		try await event.delete(force: true, on: app.db)
		try await forum.delete(force: true, on: app.db)
		for category in categories { try await category.delete(force: true, on: app.db) }
		try await user.delete(force: true, on: app.db)
	}
}
