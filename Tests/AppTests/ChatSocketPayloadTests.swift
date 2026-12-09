import Foundation
import NIOEmbedded
import NIOWebSocket
import Testing
import Vapor
import XCTVapor

@testable import swiftarr

extension SharedAppTests {

/// Tests the JSON that live chat websocket clients receive when a post is added to a chat they're viewing.
class ChatSocketPayloadTests: SwiftarrBaseTest {

	private func makeUser(_ app: Application, _ prefix: String) async throws -> (token: String, id: UUID) {
		let user = User(
			username: "\(prefix)\(UUID().uuidString.prefix(8).lowercased())",
			password: try Bcrypt.hash("password1"),
			recoveryKey: try Bcrypt.hash("recovery key"),
			accessLevel: .verified
		)
		try await user.save(on: app.db)
		let token = try Token.generate(for: user)
		try await token.save(on: app.db)
		try await app.updateUser(user.requireID())
		return (token.token, try user.requireID())
	}

	private func bearer(_ token: String) -> HTTPHeaders {
		var headers = HTTPHeaders()
		headers.bearerAuthorization = BearerAuthorization(token: token)
		return headers
	}

	/// A server-side websocket on an in-memory channel, so tests can read the frames the server sends.
	private func makeSocket() async throws -> (WebSocket, NIOAsyncTestingChannel) {
		let channel = NIOAsyncTestingChannel()
		let upgraded = channel.eventLoop.makePromise(of: WebSocket.self)
		// WebSocket's loop-bound state must be created on the channel's event loop.
		try await channel.eventLoop.flatSubmit { WebSocket.server(on: channel) { upgraded.succeed($0) } }.get()
		return (try await upgraded.futureResult.get(), channel)
	}

	// Socket messages must use the same date encoding as the HTTP API (ISO8601 strings), not Swift's default
	// (seconds since 2001 as a number), or clients that validate the payload reject it.
	@Test
	func testPostedMessageTimestampIsISO8601String() async throws {
		try await withApp { app in
			let sender = try await makeUser(app, "socksender")
			let recipient = try await makeUser(app, "sockrecipient")

			let content = FezContentData(
				fezType: .closed,
				title: "Socket Seamail",
				info: "",
				minCapacity: 0,
				maxCapacity: 0,
				initialUsers: [recipient.id],
				firstPost: PostContentData(text: "first", images: [])
			)
			var fezID: UUID?
			try await app.test(
				.POST,
				"/api/v3/fez/create",
				headers: bearer(sender.token),
				beforeRequest: { req in try req.content.encode(content) },
				afterResponse: { res async throws in
					#expect(res.status == .created)
					fezID = try res.content.decode(FezData.self).fezID
				}
			)
			let chatID = try #require(fezID)

			let (ws, channel) = try await makeSocket()
			let userSocket = UserSocket(userID: recipient.id, socket: ws, fezID: chatID)
			let req = Request(application: app, method: .GET, url: URI(string: "/"), on: app.eventLoopGroup.next())
			try await req.webSocketStore.storeChatSocket(userSocket)
			defer { try? req.webSocketStore.removeChatSocket(userSocket) }

			try await app.test(
				.POST,
				"/api/v3/fez/\(chatID)/post",
				headers: bearer(sender.token),
				beforeRequest: { req in try req.content.encode(PostContentData(text: "reply1", images: [])) },
				afterResponse: { res async throws in
					#expect(res.status == .created)
				}
			)

			let frame = try await channel.waitForOutboundWrite(as: WebSocketFrame.self)
			#expect(frame.opcode == .text)
			let json = try #require(
				JSONSerialization.jsonObject(with: Data(buffer: frame.unmaskedData)) as? [String: Any]
			)
			#expect(json["text"] as? String == "reply1")
			let timestamp = try #require(json["timestamp"] as? String, "timestamp should be a string, got \(String(describing: json["timestamp"]))")
			let date = try #require(timestamp.iso8601ms, "timestamp should be ISO8601, got \(timestamp)")
			#expect(abs(date.timeIntervalSinceNow) < 60)
		}
	}
}

}
