import Fluent
import Testing
import Vapor

@testable import swiftarr

extension SharedAppTests {

class DebounceTests {
	static func suffix() -> String { UUID().uuidString.prefix(8).lowercased() }
    static func makeUser(_ app: Application, username: String, accessLevel: UserAccessLevel) async throws -> User {
		let user = User(
			username: username,
			password: try Bcrypt.hash("password1"),
			recoveryKey: try Bcrypt.hash("recovery key"),
			accessLevel: accessLevel
		)
		try await user.save(on: app.db)
		return user
	}

    static func tokenFor(_ app: Application, user: User) async throws -> String {
		let token = try Token.generate(for: user)
		try await token.save(on: app.db)
        return token.token
    }

	static func bearer(_ token: String) -> HTTPHeaders {
		var headers = HTTPHeaders()
		headers.bearerAuthorization = BearerAuthorization(token: token)
		return headers
	}

    class ForumPostDebounceTests: SwiftarrBaseTest {
        struct Fixture {
            var category: swiftarr.Category
            var forum: Forum
            var post: ForumPost
            var poster: User
            var token: String
        }

        private func makeFixture(_ app: Application, suffix: String, postText: String, idempotencyKey: UUID?) async throws -> Fixture {
            let poster = try await makeUser(app, username: "debounce-poster-\(suffix)", accessLevel: .verified)
            let category = Category(title: "Debounce Fixture \(suffix)", purpose: "test fixture")
            try await category.save(on: app.db)
            let forum = try Forum(title: "Debounce Fixture \(suffix)", category: category, creatorID: poster.requireID())
            try await forum.save(on: app.db)
            let post = try ForumPost(
                forum: forum,
                authorID: poster.requireID(),
                text: postText,
                images: [],
                idempotencyKey: idempotencyKey
            )
            try await post.save(on: app.db)
            let token = try await tokenFor(app, user: poster)
            try await app.updateUser(poster.requireID())

            return Fixture(category: category, forum: forum, post: post, poster: poster, token: token)
        }

        @Test
        func testOwnSameKey_debounced() async throws {
            try await withApp { app in
                let suffix = suffix()
                let postText = "Post the same thing"
                let fixture = try await makeFixture(app, suffix: suffix, postText: postText, idempotencyKey: UUID())
                let body = """
                    {"text":"\(postText)", "images": [], "idempotencyKey": "\(fixture.post.idempotencyKey!)"}
                    """

                try await app.test(
                    .POST,
                    "/api/v3/forum/\(fixture.forum.requireID())/create",
                    headers: bearer(fixture.token),
                    beforeRequest: { req async throws in
                        req.headers.contentType = .json
                        req.body = ByteBuffer(string: body)
                    },
                    afterResponse: { res async throws in
                        try #require(res.status == .ok)
                        let data = try res.content.decode(PostData.self)
                        try #require(data.postID == fixture.post.id)
                    }
                )
            }
        }

        @Test
        func testOwnSameKeyDifferentText_conflict() async throws {
            try await withApp { app in
                let suffix = suffix()
                let postText = "Post the same thing"
                let fixture = try await makeFixture(app, suffix: suffix, postText: postText, idempotencyKey: UUID())
                let body = """
                    {"text":"something else", "images": [], "idempotencyKey": "\(fixture.post.idempotencyKey!)"}
                    """

                try await app.test(
                    .POST,
                    "/api/v3/forum/\(fixture.forum.requireID())/create",
                    headers: bearer(fixture.token),
                    beforeRequest: { req async throws in
                        req.headers.contentType = .json
                        req.body = ByteBuffer(string: body)
                    },
                    afterResponse: { res async throws in
                        try #require(res.status == .conflict)
                    }
                )
            }
        }

        @Test
        func testOwnDifferentKey_posted() async throws {
            try await withApp { app in
                let suffix = suffix()
                let postText = "Post the same thing"
                let fixture = try await makeFixture(app, suffix: suffix, postText: postText, idempotencyKey: UUID())
                
                let body = """
                    {"text":"\(postText)", "images": [], "idempotencyKey": "\(UUID())"}
                    """

                try await app.test(
                    .POST,
                    "/api/v3/forum/\(fixture.forum.requireID())/create",
                    headers: bearer(fixture.token),
                    beforeRequest: { req async throws in
                        req.headers.contentType = .json
                        req.body = ByteBuffer(string: body)
                    },
                    afterResponse: { res async throws in
                        try #require(res.status == .created)
                        let data = try res.content.decode(PostData.self)
                        try #require(data.postID != fixture.post.id)
                    }
                )
            }
        }

        @Test
        func testUnsetKey_posted() async throws {
            try await withApp { app in
                let suffix = suffix()
                let postText = "Post the same thing"
                let fixture = try await makeFixture(app, suffix: suffix, postText: postText, idempotencyKey: nil)
                
                let body = """
                    {"text":"\(postText)", "images": []}
                    """

                try await app.test(
                    .POST,
                    "/api/v3/forum/\(fixture.forum.requireID())/create",
                    headers: bearer(fixture.token),
                    beforeRequest: { req async throws in
                        req.headers.contentType = .json
                        req.body = ByteBuffer(string: body)
                    },
                    afterResponse: { res async throws in
                        try #require(res.status == .created)
                        let data = try res.content.decode(PostData.self)
                        try #require(data.postID != fixture.post.id)
                    }
                )
            }
        }

        @Test
        func testSameKeyDifferentUser_posted() async throws {
            try await withApp { app in
                let suffix = suffix()
                let postText = "Post the same thing"
                let poster2 = try await makeUser(app, username: "debounce-poster-\(suffix)-2", accessLevel: .verified)
                let token2 = try await tokenFor(app, user: poster2)
                try await app.updateUser(poster2.requireID())
                let fixture = try await makeFixture(app, suffix: suffix, postText: postText, idempotencyKey: UUID())
                let body = """
                    {"text":"\(postText)", "images": [], "idempotencyKey": "\(fixture.post.idempotencyKey!)"}
                    """

                try await app.test(
                    .POST,
                    "/api/v3/forum/\(fixture.forum.requireID())/create",
                    headers: bearer(token2),
                    beforeRequest: { req async throws in
                        req.headers.contentType = .json
                        req.body = ByteBuffer(string: body)
                    },
                    afterResponse: { res async throws in
                        try #require(res.status == .created)
                        let data = try res.content.decode(PostData.self)
                        try #require(data.postID != fixture.post.id)
                    }
                )
            }
        }
    }

    final class FezPostDebounceTests: SwiftarrBaseTest {
        struct Fixture {
            var fez: FriendlyFez
            var post: FezPost
            var poster: User
            var posterToken: String
            var participant: User
            var participantToken: String
        }

        private func makeFixture(_ app: Application, suffix: String, postText: String, idempotencyKey: UUID?) async throws -> Fixture {
            let poster = try await makeUser(app, username: "debounce-fez-poster-\(suffix)", accessLevel: .verified)
            let participant = try await makeUser(app, username: "debounce-fez-participant-\(suffix)", accessLevel: .verified)
            let fez = try FriendlyFez(owner: poster.requireID())
            fez.participantArray = [try poster.requireID(), try participant.requireID()]
            try await fez.save(on: app.db)
            let post = try FezPost(
                fez: fez,
                authorID: poster.requireID(),
                text: postText,
                image: nil,
                idempotencyKey: idempotencyKey
            )
            try await post.save(on: app.db)
            let token = try await tokenFor(app, user: poster)
            let participantToken = try await tokenFor(app, user: participant)
            try await app.updateUsers([poster.requireID(), participant.requireID()])

            return Fixture(fez: fez, post: post, poster: poster, posterToken: token, participant: participant, participantToken: participantToken)
        }

        @Test
        func testOwnSameKey_debounced() async throws {
            try await withApp { app in
                let suffix = suffix()
                let postText = "Post the same thing"
                let fixture = try await makeFixture(app, suffix: suffix, postText: postText, idempotencyKey: UUID())
                let body = """
                    {"text":"\(postText)", "images":[], "idempotencyKey": "\(fixture.post.idempotencyKey!)"}
                    """

                try await app.test(
                    .POST,
                    "/api/v3/fez/\(fixture.fez.requireID())/post",
                    headers: bearer(fixture.posterToken),
                    beforeRequest: { req async throws in
                        req.headers.contentType = .json
                        req.body = ByteBuffer(string: body)
                    },
                    afterResponse: { res async throws in
                        try #require(res.status == .ok)
                        let data = try res.content.decode(FezPostData.self)
                        try #require(data.postID == fixture.post.id)
                    }
                )
            }
        }

        @Test
        func testOwnSameKeyDifferentText_conflict() async throws {
            try await withApp { app in
                let suffix = suffix()
                let postText = "Post the same thing"
                let fixture = try await makeFixture(app, suffix: suffix, postText: postText, idempotencyKey: UUID())
                let body = """
                    {"text":"something else", "images": [], "idempotencyKey": "\(fixture.post.idempotencyKey!)"}
                    """

               
                try await app.test(
                    .POST,
                    "/api/v3/fez/\(fixture.fez.requireID())/post",
                    headers: bearer(fixture.posterToken),
                    beforeRequest: { req async throws in
                        req.headers.contentType = .json
                        req.body = ByteBuffer(string: body)
                    },
                    afterResponse: { res async throws in
                        try #require(res.status == .conflict)
                    }
                )
            }
        }

        @Test
        func testUnsetKey_posted() async throws {
            try await withApp { app in
                let suffix = suffix()
                let postText = "Post the same thing"
                let fixture = try await makeFixture(app, suffix: suffix, postText: postText, idempotencyKey: nil)
                let body = """
                    {"text":"\(postText)", "images":[]}
                    """

                try await app.test(
                    .POST,
                    "/api/v3/fez/\(fixture.fez.requireID())/post",
                    headers: bearer(fixture.posterToken),
                    beforeRequest: { req async throws in
                        req.headers.contentType = .json
                        req.body = ByteBuffer(string: body)
                    },
                    afterResponse: { res async throws in
                        try #require(res.status == .created)
                        let data = try res.content.decode(FezPostData.self)
                        try #require(data.postID != fixture.post.id)
                    }
                )
            }
        }

        @Test
        func testOwnDifferentKey_posted() async throws {
            try await withApp { app in
                let suffix = suffix()
                let postText = "Post the same thing"
                let fixture = try await makeFixture(app, suffix: suffix, postText: postText, idempotencyKey: UUID())
                

                let body = """
                    {"text":"\(postText)", "images":[], "idempotencyKey": "\(UUID())"}
                    """

                try await app.test(
                    .POST,
                    "/api/v3/fez/\(fixture.fez.requireID())/post",
                    headers: bearer(fixture.posterToken),
                    beforeRequest: { req async throws in
                        req.headers.contentType = .json
                        req.body = ByteBuffer(string: body)
                    },
                    afterResponse: { res async throws in
                        try #require(res.status == .created)
                        let data = try res.content.decode(FezPostData.self)
                        try #require(data.postID != fixture.post.id)
                    }
                )
            }
        }

        @Test
        func testSameKeyDifferentUser_posted() async throws {
            try await withApp { app in
                let suffix = suffix()
                let postText = "Post the same thing"
                let fixture = try await makeFixture(app, suffix: suffix, postText: postText, idempotencyKey: UUID())
                let body = """
                    {"text":"\(postText)", "images":[], "idempotencyKey": "\(fixture.post.idempotencyKey!)"}
                    """

                try await app.test(
                    .POST,
                    "/api/v3/fez/\(fixture.fez.requireID())/post",
                    headers: bearer(fixture.participantToken),
                    beforeRequest: { req async throws in
                        req.headers.contentType = .json
                        req.body = ByteBuffer(string: body)
                    },
                    afterResponse: { res async throws in
                        try #require(res.status == .created)
                        let data = try res.content.decode(FezPostData.self)
                        try #require(data.postID != fixture.post.id)
                    }
                )
            }
        }
    }
    final class FezCreateDebounceTests: SwiftarrBaseTest {
        private func content(title: String, key: UUID?, other: User, post: String? = nil) throws -> FezContentData {
            FezContentData(
                fezType: .closed,
                title: title,
                info: "",
                minCapacity: 0,
                maxCapacity: 0,
                initialUsers: [try other.requireID()],
                firstPost: post.map { PostContentData(text: $0, images: []) },
                idempotencyKey: key
            )
        }

        private func create(_ app: Application, token: String, _ content: FezContentData, expect: HTTPResponseStatus) async throws -> FezData? {
            var result: FezData?
            try await app.test(
                .POST,
                "/api/v3/fez/create",
                headers: bearer(token),
                beforeRequest: { req async throws in try req.content.encode(content) },
                afterResponse: { res async throws in
                    try #require(res.status == expect, "got \(res.status): \(res.body.string)")
                    if expect == .created || expect == .ok {
                        result = try res.content.decode(FezData.self)
                    }
                }
            )
            return result
        }

        @Test
        func testRetrySameKey_returnsOriginal() async throws {
            try await withApp { app in
                let suffix = suffix()
                let creator = try await makeUser(app, username: "debounce-fezc-a-\(suffix)", accessLevel: .verified)
                let other = try await makeUser(app, username: "debounce-fezc-b-\(suffix)", accessLevel: .verified)
                let token = try await tokenFor(app, user: creator)
                try await app.updateUsers([creator.requireID(), other.requireID()])
                let key = UUID()
                let body = try content(title: "Retry me", key: key, other: other, post: "hello")
                let first = try #require(try await create(app, token: token, body, expect: .created))
                let second = try #require(try await create(app, token: token, body, expect: .ok))
                try #require(first.fezID == second.fezID)
                try #require(second.members?.posts?.count == 1)
                let creatorID = try creator.requireID()
                let fezCount = try await FriendlyFez.query(on: app.db).filter(\FriendlyFez.$owner.$id == creatorID).count()
                try #require(fezCount == 1)
                let postCount = try await FezPost.query(on: app.db).filter(\.$fez.$id == first.fezID).count()
                try #require(postCount == 1)
            }
        }

        @Test
        func testSameKeyDifferentTitle_conflict() async throws {
            try await withApp { app in
                let suffix = suffix()
                let creator = try await makeUser(app, username: "debounce-fezc-a-\(suffix)", accessLevel: .verified)
                let other = try await makeUser(app, username: "debounce-fezc-b-\(suffix)", accessLevel: .verified)
                let token = try await tokenFor(app, user: creator)
                try await app.updateUsers([creator.requireID(), other.requireID()])
                let key = UUID()
                _ = try await create(app, token: token, content(title: "Debounce first \(suffix)", key: key, other: other), expect: .created)
                _ = try await create(app, token: token, content(title: "Debounce second \(suffix)", key: key, other: other), expect: .conflict)
            }
        }

        @Test
        func testDifferentKeyAndNoKey_createNew() async throws {
            try await withApp { app in
                let suffix = suffix()
                let creator = try await makeUser(app, username: "debounce-fezc-a-\(suffix)", accessLevel: .verified)
                let other = try await makeUser(app, username: "debounce-fezc-b-\(suffix)", accessLevel: .verified)
                let token = try await tokenFor(app, user: creator)
                try await app.updateUsers([creator.requireID(), other.requireID()])
                let a = try #require(try await create(app, token: token, content(title: "Same", key: UUID(), other: other), expect: .created))
                let b = try #require(try await create(app, token: token, content(title: "Same", key: UUID(), other: other), expect: .created))
                let c = try #require(try await create(app, token: token, content(title: "Same", key: nil, other: other), expect: .created))
                let d = try #require(try await create(app, token: token, content(title: "Same", key: nil, other: other), expect: .created))
                try #require(Set([a.fezID, b.fezID, c.fezID, d.fezID]).count == 4)
            }
        }

        @Test
        func testRetryAfterDelete_conflict() async throws {
            try await withApp { app in
                let suffix = suffix()
                let creator = try await makeUser(app, username: "debounce-fezc-a-\(suffix)", accessLevel: .verified)
                let other = try await makeUser(app, username: "debounce-fezc-b-\(suffix)", accessLevel: .verified)
                let token = try await tokenFor(app, user: creator)
                try await app.updateUsers([creator.requireID(), other.requireID()])
                let body = try content(title: "Gone", key: UUID(), other: other)
                let first = try #require(try await create(app, token: token, body, expect: .created))
                try await FriendlyFez.find(first.fezID, on: app.db)?.delete(on: app.db)
                _ = try await create(app, token: token, body, expect: .conflict)
            }
        }
    }
}
}
