import FluentSQL
import Vapor

/// FezPostData, modified to be easier for sockets.
///
/// Fez and Seamail socket clients will receive this message as a JSON string when a user posts in the fez/seamail. Posts made by a user
/// will be reflected back to them via this socket. If a user is logged on from 2 clients and both have open sockets, both clients will see the
/// socket message when the user posts a new message from one of the clients.
/// Each struct contains the UserHeader of the poster instead of the author's UUID; this way clients (okay, the javascript web client) can
/// format the post without additional requests.
///
/// Note: Fezzes have other state changes that don't currently have websocket notifications. Your socket message handler should gracefully
/// handle the possibility that you receive a message that doesn't fit any of the currently documented message structs.
///
/// See:
/// * `WS /api/v3/fez/:fezID/socket`
struct SocketFezPostData: Content {
	/// PostID of the new post
	var postID: Int
	/// User that posted. Should be a current member of the fez; socket should get a `SocketMemberChangeData` adding a new user before any posts by that user.
	/// But, there's a possible race condition where membership could change before the socket is opened. Unless you update FezData after opening the socket, you may
	/// see posts from users that don't appear to be members of the fez.
	var author: UserHeader
	/// The text of this post.
	var text: String
	/// Grouped emoji reactions attached to this post.
	var reactions: [ReactionData]
	/// Revision corresponding to the grouped reactions.
	var reactionRevision: Int = 0
	/// When the post was made.
	var timestamp: Date
	/// An optional image that may be attached to the post.
	var image: String?
	/// HTML fragment for the post, using the Swiftarr Web UI's front end. Fragment is built using the same semantic data available in the other fields in this struct.
	/// Please don't try parsing this to gather data. This field is here so the Javascript can insert HTML that matches what the HTTP endpoints render.
	var html: String?
}

extension SocketFezPostData {
	init(post: FezPostData) {
		self.postID = post.postID
		self.author = post.author
		self.text = post.text
		self.reactions = post.reactions
		self.reactionRevision = post.reactionRevision
		self.timestamp = post.timestamp
		self.image = post.image
	}

	init(post: FezPost, author: UserHeader) throws {
		self.postID = try post.requireID()
		self.author = author
		self.text = post.text
		self.reactions = []
		self.timestamp = post.createdAt ?? Date()
		self.image = post.image
	}
}

/// Informs chat socket clients that reactions on an existing post changed.
struct SocketFezReactionData: Content {
	/// Distinguishes reaction updates from new-post messages, which also include reactions.
	var reactionUpdate: Bool = true
	/// The post whose reactions changed.
	var postID: Int
	/// The complete, grouped reaction state for that post.
	var reactions: [ReactionData]
	/// Revision corresponding to the grouped reactions.
	var reactionRevision: Int = 0
	/// Rendered reaction badge fragment for website clients.
	var html: String? = nil
}

/// Informs Fez WebSocket clients of a change in Fez membership.
///
/// If joined is FALSE, the user has left the fez. Although seamail sockets use the same endpoint (seamail threads are Fezzes internally),
/// this mesage will never be sent to Seamail threads as membership is fixed at creation time.
///
/// Fez socket message handlers will receive this message as a JSON string when a user joins/leaves the fez, or is added/removed by the fez owner.
///
/// See:
/// * `WS /api/v3/fez/:fezID/socket`
struct SocketFezMemberChangeData: Content {
	/// The user that joined/left.
	var user: UserHeader
	/// TRUE if this is a join.
	var joined: Bool
	/// HTML fragment for the action, using the Swiftarr Web UI's front end. Fragment is built using the same semantic data available in the other fields in this struct.
	/// Please don't try parsing this to gather data. This field is here so the Javascript can insert HTML that matches what the HTTP endpoints render.
	var html: String?
}

/// Informs Notification WebSocket clients of a new notification.
///
/// Each notification is delivered as a JSON string, containing a type of announcement and a string appropriate for displaying to the user.
/// The string will be of the form, "User @authorName wrote a forum post that mentioned you."
struct SocketNotificationData: Content {
	enum NotificationTypeData: Content, CaseIterable, Equatable {
// Notifies Everyone
		/// A server-wide announcement has just been added.
		case announcement
		
// Added to Chat - only fires when someone else adds you to their chat
// Note: I'm specifically not making notifications for "Removed From Chat" because: it can feel mean to receive that notification, and
// there's nowhere for the notification to take the user. 
		///  Only for 'open' seamails. The owner of the chata has added this user.
		case addedToSeamail
		/// The creator of the LFG has added this user.
		case addedToLFG
		/// The creator of the event has added this user.
		case addedToPrivateEvent
		/// A Private Event the user has joined has been canceled.
		case privateEventCanceled
		/// An LFG the user has joined has been canceled.
		case lfgCanceled
		
// New Chat Messages
		/// A participant in a Chat the user is a member of has posted a new message.
		case fezUnreadMsg
		/// A participant in a Seamail thread the user is a member of has posted a new message.
		case seamailUnreadMsg
		/// An invitee to a Private Event has posted a new chat message in the event's chat.
		case privateEventUnreadMsg

// Starting Soon
		/// An event the user is following is about to start.
		case followedEventStarting
		/// An LFG the user has joined is about to start.
		case joinedLFGStarting
		/// A Personal Event the user has created or was added to is about to start.
		case personalEventStarting

// @mentions and Alertwords
		/// A user has posted a Forum Post that contains a word this user has set as an alertword.
		case alertwordPost
		/// A user has posted a Forum Post that @mentions this user.
		case forumMention
		
// Phonecalls
		/// Someone is trying to call this user via KrakenTalk.'
		case incomingPhoneCall
		/// The callee answered the call, possibly on another device.
		case phoneCallAnswered
		/// Caller hung up while phone was rining, or other party ended the call in progress, or callee declined
		case phoneCallEnded
		
// Micro Karaoke
		/// A Micro Karaoke song the user contributed to is ready for viewing. .
		case microKaraokeSongReady

// Mod Stuff
		/// A new or edited forum post that now @mentions @moderator.
		case moderatorForumMention
		/// A new or edited forum post that now @mentions @twitarrteam.
		case twitarrTeamForumMention
		/// A new or edited forum post that now @mentions @CommunitySupport.
		case communitySupportForumMention
		
	}
	/// The type of event that happened. See `SocketNotificationData.NotificationTypeData` for values.
	var type: NotificationTypeData
	/// A string describing what happened, suitable for adding to a notification alert.
	var info: String
	/// An ID of an Announcement, Fez, Twarrt, ForumPost, or Event.
	var contentID: String
	/// An ID of a related parent object, when one exists. For `.forumMention`, `.moderatorForumMention`, `.twitarrTeamForumMention`,
	/// and `.alertwordPost` this is the ID of the Forum containing the post. Nil for all other types.
	var secondaryContentID: String?
	/// Matches the `id` of the `Notification` row this event was logged under (see `GET /api/v3/notification/log`).
	/// Lets clients de-dupe a live push against a later fetch of the notification log. Nil for phone call signaling
	/// messages, which aren't logged.
	var notificationID: UUID?
	/// The user who wrote the content that triggered this notification, for notifications about authored content such as
	/// posts. For content posted as @moderator or @TwitarrTeam, this is that account. Nil when there's no author.
	var author: UserHeader?
	/// For .incomingPhoneCall notifications, the caller.
	var caller: UserHeader?
	/// For .incomingPhoneCall notification,s the caller's IP addresses. May be nil, in which case the receiver opens a server socket instead.
	var callerAddress: PhoneSocketServerAddress?
}

extension SocketNotificationData.NotificationTypeData {
	/// Maps the server-internal `NotificationType` to the socket-facing `NotificationTypeData` case clients see.
	init(_ type: NotificationType) {
		switch type {
		case .announcement: self = .announcement

		case .addedToChat(_, let chatType) where chatType.isSeamailType: self = .addedToSeamail
		case .addedToChat(_, let chatType) where chatType.isLFGType: self = .addedToLFG
		case .addedToChat(_, let chatType) where chatType.isPrivateEventType: self = .addedToPrivateEvent
		case .addedToChat: self = .addedToSeamail

		case .chatUnreadMsg(_, let chatType) where chatType.isSeamailType: self = .seamailUnreadMsg
		case .chatUnreadMsg(_, let chatType) where chatType.isLFGType: self = .fezUnreadMsg
		case .chatUnreadMsg(_, let chatType) where chatType.isPrivateEventType: self = .privateEventUnreadMsg
		case .chatUnreadMsg: self = .seamailUnreadMsg

		case .chatCanceled(_, let chatType) where chatType.isLFGType: self = .lfgCanceled
		case .chatCanceled(_, let chatType) where chatType.isPrivateEventType: self = .privateEventCanceled
		case .chatCanceled: self = .lfgCanceled

		// nextFollowedEventTime and nextJoinedLFGTime are not a socket event, so is this OK?
		case .nextFollowedEventTime: self = .followedEventStarting
		case .followedEventStarting: self = .followedEventStarting
		case .nextJoinedLFGTime: self = .joinedLFGStarting
		case .joinedLFGStarting: self = .joinedLFGStarting
		case .personalEventStarting: self = .personalEventStarting

		case .alertwordPost: self = .alertwordPost
		case .forumMention: self = .forumMention
		case .moderatorForumMention: self = .moderatorForumMention
		case .twitarrTeamForumMention: self = .twitarrTeamForumMention
		case .communitySupportForumMention: self = .communitySupportForumMention

		case .microKaraokeSongReady: self = .microKaraokeSongReady
		}
	}

	/// A stable string key for this case, used only for database storage (see `Notification.type`).
	///
	/// This is NOT the wire format: over JSON this enum encodes as `{"caseName": {}}` via Swift's synthesized
	/// Codable for an associated-value-less enum (see `SocketNotificationPayloadTests`), and existing clients
	/// depend on that shape, so `NotificationTypeData` must not gain a `RawValue`.
	var databaseKey: String {
		String(describing: self)
	}

	/// Reconstructs a case from its `databaseKey`. Returns nil if the string doesn't match any known case
	/// (e.g. the case was renamed after the row was written).
	init?(databaseKey: String) {
		guard let match = Self.allCases.first(where: { $0.databaseKey == databaseKey }) else {
			return nil
		}
		self = match
	}
}

extension SocketNotificationData {
	init(_ type: NotificationType, info: String, id: String, notificationID: UUID? = nil, author: UserHeader? = nil) {
		self.type = NotificationTypeData(type)
		self.info = info
		self.contentID = id
		self.secondaryContentID = type.secondaryObjectID()
		self.notificationID = notificationID
		self.author = author
	}

	// Creates an incoming phone call notification
	init(callID: UUID, caller: UserHeader, callerAddr: PhoneSocketServerAddress?) {
		self.type = .incomingPhoneCall
		self.info = caller.username
		self.contentID = callID.uuidString
		self.caller = caller
		self.callerAddress = callerAddr
	}

	init(forCallEnded: UUID) {
		type = .phoneCallEnded
		contentID = forCallEnded.uuidString
		info = ""
	}

	init(forCallAnswered: UUID) {
		type = .phoneCallAnswered
		contentID = forCallAnswered.uuidString
		info = ""
	}
}

/// Notifies the recipient of a phone call the IP addr of the caller, so the recipient can open a direct-connect WebSocket
/// to the caller (who must have started a WebSocket Server to receive the incoming connection).
struct PhoneSocketServerAddress: Codable {
	var ipV4Addr: String?
	var ipV6Addr: String?
}

/// Sent at the start of a phone call. Used as a handshake.
struct PhoneSocketStartData: Codable {
	var phonecallStartTime: Date = Date()
}
