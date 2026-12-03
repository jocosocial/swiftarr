import Foundation
import Vapor

/// Shared custom emoji metadata for website and API clients.
struct CustomEmojiData: Content {
	let reaction: String
	let name: String
	let imageURL: String
}

/// Builds custom emoji metadata from the registry used to format posts.
///
/// This is the only definition of custom emoji: clients hold no list of their own.
enum ReactionEmojiCatalog {
	private static let labels = ["hottub": "hot tub", "joco": "Joco", "wangwang": "Wang Wang"]
	static let jocomoji = AddJocomojiTag.jocomoji.map { entry($0) }

	/// Every custom emoji token, for checking that a submitted reaction is one of them.
	static let tokens = Set(jocomoji.map(\.reaction))

	private static func entry(_ name: String) -> CustomEmojiData {
		CustomEmojiData(reaction: ":\(name):", name: labels[name] ?? name.replacingOccurrences(of: "-", with: " "),
			imageURL: "/img/emoji/small/\(name).png")
	}
}
