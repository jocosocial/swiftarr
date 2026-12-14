import Vapor

/// The platform a `ClientApp` runs on. A client app may be available on several platforms.
/// Clients: Be sure to anticipate server values not listed here.
enum ClientAppPlatform: String, CaseIterable, Codable, Sendable {
	case web
	case ios
	case android
	/// Anything that isn't a website, iOS, or Android app (desktop apps, bots, etc.)
	case other

	/// `.label` returns a consumer-friendly display name.
	var label: String {
		switch self {
		case .web: return "Web"
		case .ios: return "iOS"
		case .android: return "Android"
		case .other: return "Other"
		}
	}
}
