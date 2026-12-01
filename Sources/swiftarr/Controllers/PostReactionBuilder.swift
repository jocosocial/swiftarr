import Fluent
import FluentSQL
import Vapor

/// Builds each post's grouped reactions together with the reaction revision they belong to.
enum PostReactionBuilder {
	struct Snapshot {
		var reactions: [ReactionData] = []
		var revision: Int = 0

		/// The snapshot as seen by someone who can't see `users`: their reactions are left out, and so is any emoji
		/// only they used.
		func hiding(_ users: Set<UUID>) -> Snapshot {
			guard !users.isEmpty else { return self }
			var result = self
			result.reactions = reactions.compactMap { reaction in
				let visibleUsers = reaction.users.filter { !users.contains($0.userID) }
				return visibleUsers.isEmpty ? nil : ReactionData(reaction: reaction.reaction, users: visibleUsers)
			}
			return result
		}
	}

	/// Builds forum snapshots without the reactions of `hiddenUsers` (usually the viewer's blocks), optionally on the
	/// caller's transaction.
	static func forum(postIDs: [Int], hiding hiddenUsers: Set<UUID>, on req: Request, db: Database? = nil) async throws
		-> [Int: Snapshot]
	{
		guard !postIDs.isEmpty else { return [:] }
		let db = db ?? req.db
		let revisions = try await revisions(of: ForumPost.self, postIDs: postIDs, on: db)
		let reactions = try await ForumPostReaction.query(on: db)
			.filter(\.$post.$id ~~ postIDs)
			.sort(\.$createdAt)
			.sort(\.$groupOrder)
			.all()
		return snapshots(revisions: revisions,
			reactions: reactions.map { (postID: $0.$post.id, emoji: $0.emoji, userID: $0.$user.id) }, on: req)
			.mapValues { $0.hiding(hiddenUsers) }
	}

	/// Builds chat snapshots without the reactions of `hiddenUsers` (usually the viewer's blocks), optionally on the
	/// caller's transaction.
	static func fez(postIDs: [Int], hiding hiddenUsers: Set<UUID>, on req: Request, db: Database? = nil) async throws
		-> [Int: Snapshot]
	{
		guard !postIDs.isEmpty else { return [:] }
		let db = db ?? req.db
		let revisions = try await revisions(of: FezPost.self, postIDs: postIDs, on: db)
		let reactions = try await FezPostReaction.query(on: db)
			.filter(\.$post.$id ~~ postIDs)
			.sort(\.$createdAt)
			.sort(\.$groupOrder)
			.all()
		return snapshots(revisions: revisions,
			reactions: reactions.map { (postID: $0.$post.id, emoji: $0.emoji, userID: $0.$user.id) }, on: req)
			.mapValues { $0.hiding(hiddenUsers) }
	}

	/// Reads each post's revision. Callers read the reactions afterwards, so outside a transaction a snapshot can pair
	/// a revision with newer reactions but never with older ones; a client that discards lower revisions still ends up
	/// showing the newest reactions.
	private static func revisions<Post: Model>(of _: Post.Type, postIDs: [Int], on db: Database) async throws
		-> [Int: Int]
	{
		guard let sql = db as? SQLDatabase else {
			throw Abort(.internalServerError, reason: "Reaction reads require SQL")
		}
		let rows = try await sql.select()
			.column("id")
			.column("reactionRevision")
			.from(Post.schema)
			.where("id", .in, postIDs)
			.all(decoding: RevisionRow.self)
		return Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.reactionRevision) })
	}

	private struct RevisionRow: Decodable {
		var id: Int
		var reactionRevision: Int
	}

	/// Groups reactions by post and emoji. Reactions arrive in chip order, so each chip appears where its first
	/// reaction does.
	private static func snapshots(revisions: [Int: Int], reactions: [(postID: Int, emoji: String, userID: UUID)],
		on req: Request) -> [Int: Snapshot] {
		var result = revisions.mapValues { Snapshot(revision: $0) }
		var users = [Int: [String: [UUID]]]()
		var order = [Int: [String]]()
		for reaction in reactions where result[reaction.postID] != nil {
			if users[reaction.postID]?[reaction.emoji] == nil {
				order[reaction.postID, default: []].append(reaction.emoji)
			}
			users[reaction.postID, default: [:]][reaction.emoji, default: []].append(reaction.userID)
		}
		for (postID, emojis) in order {
			result[postID]?.reactions = emojis.map {
				ReactionData(reaction: $0, users: req.userCache.getHeaders(users[postID]?[$0] ?? []))
			}
		}
		return result
	}
}
