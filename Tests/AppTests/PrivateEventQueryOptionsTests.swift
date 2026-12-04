import Testing
@testable import swiftarr

class PrivateEventQueryOptionsTests {

	@Test
	func testUnfilteredNextPageStaysOnPrivateEventList() {
		let options = PrivateEventQueryOptions(search: nil, start: nil, limit: 50, onlynew: nil)
		#expect(options.buildQuery(baseURL: "/privateevent/list", startOffset: 50) == "/privateevent/list?start=50&limit=50")
	}

	@Test
	func testFilteredNextPagePreservesSearch() {
		let options = PrivateEventQueryOptions(search: "dinner", start: 0, limit: 25, onlynew: true)
		#expect(
			options.buildQuery(baseURL: "/privateevent/list", startOffset: 25) ==
			"/privateevent/list?search=dinner&start=25&limit=25&onlynew=true"
		)
	}
}
