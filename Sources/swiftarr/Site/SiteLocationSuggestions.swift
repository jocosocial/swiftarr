import Vapor

extension SiteControllerUtils {
	/// The `displayName` of each visible location, for the location suggestions in create/edit forms. Suggestions are optional,
	/// so if the API call fails the form still works with an empty list.
	func locationSuggestions(_ req: Request) async -> [String] {
		guard let response = try? await apiQuery(req, endpoint: "/locations", passThroughQuery: false),
				let locations = try? response.content.decode([LocationData].self)
		else {
			return []
		}
		return locations.map { $0.displayName }
	}
}
