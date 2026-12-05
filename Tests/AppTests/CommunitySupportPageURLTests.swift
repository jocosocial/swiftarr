import Testing

@testable import swiftarr

class CommunitySupportPageURLTests {

	@Test
	func testReportsPageURLConvertsPageIndexToRowOffset() {
		#expect(
			SiteCommunitySupportController.reportsPageURL(page: 0, limit: 50, status: nil) ==
			"/communitysupport/reports?start=0&limit=50"
		)
		#expect(
			SiteCommunitySupportController.reportsPageURL(page: 2, limit: 50, status: nil) ==
			"/communitysupport/reports?start=100&limit=50"
		)
	}

	@Test
	func testReportsPageURLKeepsStatusFilter() {
		#expect(
			SiteCommunitySupportController.reportsPageURL(page: 1, limit: 25, status: "open") ==
			"/communitysupport/reports?start=25&limit=25&status=open"
		)
	}

	@Test
	func testLogPageURLConvertsPageIndexToRowOffset() {
		#expect(
			SiteCommunitySupportController.logPageURL(page: 3, limit: 50) ==
			"/communitysupport/log?start=150&limit=50"
		)
	}
}
