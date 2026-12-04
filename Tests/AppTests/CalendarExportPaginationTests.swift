import Testing

@testable import swiftarr

// Day Planner calendar export must follow the API paginator past the first page. Pure Swift -- no DB or network.
class CalendarExportPaginationTests {

	// Mimics /fez/joined: pages of `limit` items out of `fixture`, with the overall total on every page.
	private func fetchAll(fixture: [Int], limit: Int = 50, requestedStarts: inout [Int]) async throws -> [Int] {
		var starts = [Int]()
		let result = try await SitePrivateEventController.collectAllPages { start in
			starts.append(start)
			return (Array(fixture.dropFirst(start).prefix(limit)), fixture.count)
		}
		requestedStarts = starts
		return result
	}

	@Test
	func testExportsAll51JoinedEvents() async throws {
		var starts = [Int]()
		let result = try await fetchAll(fixture: Array(0..<51), requestedStarts: &starts)
		#expect(result == Array(0..<51))
		#expect(starts == [0, 50])
	}

	@Test
	func testExactPageBoundaryDoesNotRequestExtraPage() async throws {
		var starts = [Int]()
		let result = try await fetchAll(fixture: Array(0..<50), requestedStarts: &starts)
		#expect(result.count == 50)
		#expect(starts == [0])
	}

	@Test
	func testEmptyResult() async throws {
		var starts = [Int]()
		let result = try await fetchAll(fixture: [], requestedStarts: &starts)
		#expect(result.isEmpty)
		#expect(starts == [0])
	}

	@Test
	func testOverstatedTotalTerminates() async throws {
		var calls = 0
		let result = try await SitePrivateEventController.collectAllPages { start -> ([Int], Int) in
			calls += 1
			return (start < 3 ? [1, 2, 3] : [], 1000)
		}
		#expect(result.count == 3)
		#expect(calls == 2)
	}
}
