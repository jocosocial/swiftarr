import XCTest

@testable import swiftarr

class CommunitySupportPageURLTests: XCTestCase {

	func testReportsPageURLConvertsPageIndexToRowOffset() {
		XCTAssertEqual(
			SiteCommunitySupportController.reportsPageURL(page: 0, limit: 50, status: nil),
			"/communitysupport/reports?start=0&limit=50"
		)
		XCTAssertEqual(
			SiteCommunitySupportController.reportsPageURL(page: 2, limit: 50, status: nil),
			"/communitysupport/reports?start=100&limit=50"
		)
	}

	func testReportsPageURLKeepsStatusFilter() {
		XCTAssertEqual(
			SiteCommunitySupportController.reportsPageURL(page: 1, limit: 25, status: "open"),
			"/communitysupport/reports?start=25&limit=25&status=open"
		)
	}

	func testLogPageURLConvertsPageIndexToRowOffset() {
		XCTAssertEqual(
			SiteCommunitySupportController.logPageURL(page: 3, limit: 50),
			"/communitysupport/log?start=150&limit=50"
		)
	}
}
