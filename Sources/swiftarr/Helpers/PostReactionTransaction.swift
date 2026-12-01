import Fluent
import FluentSQL
import Vapor

/// Serializes reaction writes to a single post and advances the post's `reactionRevision` when they change anything.
///
/// The transaction starts by locking the post's row, which is held until commit, so concurrent writers queue behind it,
/// including when the post has no reactions yet and across server processes. Anything the body reads or writes
/// afterwards sees state no other reaction writer can change.
struct PostReactionTransaction<Post: Model> where Post.IDValue == Int {
	let postID: Int

	init(_ post: Post) throws {
		postID = try post.requireID()
	}

	/// Runs `body` on the transaction's database. `body` returns whether it changed the post's reactions; only then is
	/// the revision advanced, in the same commit. Returns that same value.
	@discardableResult
	func run(on db: Database, _ body: @escaping @Sendable (Database) async throws -> Bool) async throws -> Bool {
		let postID = self.postID
		return try await db.transaction { transaction in
			guard let sql = transaction as? SQLDatabase else {
				throw Abort(.internalServerError, reason: "Reaction writes require SQL")
			}
			try await sql.select().column("id").from(Post.schema).where("id", .equal, postID).for(.update).run()
			let changed = try await body(transaction)
			if changed {
				try await sql.update(Post.schema)
					.set("reactionRevision",
						to: SQLBinaryExpression(SQLIdentifier("reactionRevision"), .add, SQLLiteral.numeric("1")))
					.where("id", .equal, postID)
					.run()
			}
			return changed
		}
	}
}
