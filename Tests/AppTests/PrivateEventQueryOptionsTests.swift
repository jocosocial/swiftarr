import XCTVapor
@testable import swiftarr

class PrivateEventQueryOptionsTests: XCTestCase {

	func testUnfilteredNextPageStaysOnPrivateEventList() {
		let options = PrivateEventQueryOptions(search: nil, start: nil, limit: 50, onlynew: nil)
		XCTAssertEqual(options.buildQuery(baseURL: "/privateevent/list", startOffset: 50), "/privateevent/list?start=50&limit=50")
	}

	func testFilteredNextPagePreservesSearch() {
		let options = PrivateEventQueryOptions(search: "dinner", start: 0, limit: 25, onlynew: true)
		XCTAssertEqual(
			options.buildQuery(baseURL: "/privateevent/list", startOffset: 25),
			"/privateevent/list?search=dinner&start=25&limit=25&onlynew=true"
		)
	}
}
