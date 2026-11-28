import XCTVapor

@testable import swiftarr

// Day Planner calendar export must follow the API paginator past the first page. Pure Swift -- no DB or network.
class CalendarExportPaginationTests: XCTestCase {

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

	func testExportsAll51JoinedEvents() async throws {
		var starts = [Int]()
		let result = try await fetchAll(fixture: Array(0..<51), requestedStarts: &starts)
		XCTAssertEqual(result, Array(0..<51))
		XCTAssertEqual(starts, [0, 50])
	}

	func testExactPageBoundaryDoesNotRequestExtraPage() async throws {
		var starts = [Int]()
		let result = try await fetchAll(fixture: Array(0..<50), requestedStarts: &starts)
		XCTAssertEqual(result.count, 50)
		XCTAssertEqual(starts, [0])
	}

	func testEmptyResult() async throws {
		var starts = [Int]()
		let result = try await fetchAll(fixture: [], requestedStarts: &starts)
		XCTAssertTrue(result.isEmpty)
		XCTAssertEqual(starts, [0])
	}

	func testOverstatedTotalTerminates() async throws {
		var calls = 0
		let result = try await SitePrivateEventController.collectAllPages { start -> ([Int], Int) in
			calls += 1
			return (start < 3 ? [1, 2, 3] : [], 1000)
		}
		XCTAssertEqual(result.count, 3)
		XCTAssertEqual(calls, 2)
	}
}
