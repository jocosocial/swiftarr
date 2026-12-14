@testable import swiftarr
import Foundation
import Testing

struct PhotostreamQueryTests {
	@Test("Photostream query options retain the author filter")
	func byUserFilter() {
		let userID = UUID()

		let options = PhotostreamQuery(byUser: userID)

		#expect(options.byUser == userID)
	}
}
