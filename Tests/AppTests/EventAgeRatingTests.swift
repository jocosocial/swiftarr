import Fluent
import Testing
import Vapor

@testable import swiftarr

extension SharedAppTests {

// Optional age rating on schedule events (issue #489).
class EventAgeRatingTests: SwiftarrBaseTest {

	private func makeEvent(
		_ app: Application,
		title: String,
		ageRating: AgeRating?,
		uid: String
	) async throws -> Event {
		let start = Date()
		let event = Event(
			startTime: start,
			endTime: start.addingTimeInterval(3600),
			title: title,
			description: "fixture",
			location: "Deck 5",
			eventType: .general,
			uid: uid
		)
		event.ageRating = ageRating
		try await event.save(on: app.db)
		return event
	}

	@Test
	func testEventDataIncludesAgeRating() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let rated = try await makeEvent(app, title: "Rated \(suffix)", ageRating: .adultsOnly, uid: "age-rated-\(suffix)")
			let unrated = try await makeEvent(app, title: "Unrated \(suffix)", ageRating: nil, uid: "age-unrated-\(suffix)")
			#expect(try EventData(rated).ageRating == .adultsOnly)
			#expect(try EventData(unrated).ageRating == nil)
		}
	}

	@Test
	func testAgeRatingFilter() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8).lowercased()
			let adults = try await makeEvent(app, title: "Adults \(suffix)", ageRating: .adultsOnly, uid: "age-adults-\(suffix)")
			let all = try await makeEvent(app, title: "All \(suffix)", ageRating: .allAges, uid: "age-all-\(suffix)")
			let none = try await makeEvent(app, title: "None \(suffix)", ageRating: nil, uid: "age-none-\(suffix)")

			try await app.test(
				.GET,
				"/api/v3/events?ageRating=adultsOnly&search=\(suffix)",
				afterResponse: { res async throws in
					try #require(res.status == .ok)
					let events = try res.content.decode([EventData].self)
					#expect(events.contains { $0.eventID == adults.id })
					#expect(!events.contains { $0.eventID == all.id })
					#expect(!events.contains { $0.eventID == none.id })
					#expect(events.first { $0.eventID == adults.id }?.ageRating == .adultsOnly)
				}
			)

			try await app.test(
				.GET,
				"/api/v3/events?ageRating=unrated&search=\(suffix)",
				afterResponse: { res async throws in
					try #require(res.status == .ok)
					let events = try res.content.decode([EventData].self)
					#expect(events.contains { $0.eventID == none.id })
					#expect(!events.contains { $0.eventID == adults.id })
					#expect(!events.contains { $0.eventID == all.id })
				}
			)

			try await app.test(
				.GET,
				"/api/v3/events?ageRating=bogus",
				afterResponse: { res async throws in
					#expect(res.status == .badRequest)
				}
			)
		}
	}
}

}
