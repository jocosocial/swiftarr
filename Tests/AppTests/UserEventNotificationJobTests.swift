import Foundation
import Testing

@testable import swiftarr

// Regression tests for issue #666: the upcoming event/LFG reminder job matched start times by exact equality, so a
// reminder offset that isn't a whole number of minutes never matched minute-aligned events.
final class UserEventNotificationJobTests {
	private let tick = Date(timeIntervalSinceReferenceDate: 799_999_980)

	@Test
	func testNinetySecondOffsetFindsMinuteAlignedStart() {
		for offset in [90.0, 30.0, 61.0, 600.0, 600.5] {
			// Over a run of ticks, every minute-aligned start is found by exactly one tick.
			let start = tick.addingTimeInterval(3600)
			let hits = (0..<120).filter { minute in
				let window = UserEventNotificationJob.startTimeWindow(from: tick.addingTimeInterval(Double(minute) * 60), offsetSeconds: offset)
				return window.contains(start)
			}
			#expect(hits.count == 1, "offset \(offset) should notify a minute-aligned start exactly once")
		}
	}

	@Test
	func testNinetySecondOffsetNotifiesOnTheExpectedTick() {
		let start = tick.addingTimeInterval(3600)
		let hitMinute = (0..<120).first { minute in
			UserEventNotificationJob.startTimeWindow(from: tick.addingTimeInterval(Double(minute) * 60), offsetSeconds: 90).contains(start)
		}
		#expect(hitMinute == 59, "start at +3600s with a 90s offset should be notified by the tick at +3540s")
	}

	@Test
	func testWholeMinuteOffsetStillMatchesExactTick() {
		let window = UserEventNotificationJob.startTimeWindow(from: tick, offsetSeconds: 600)
		#expect(window.contains(tick.addingTimeInterval(600)))
		#expect(!window.contains(tick.addingTimeInterval(660)))
		#expect(!window.contains(tick.addingTimeInterval(599)))
	}

	@Test
	func testSubMinuteStartTimesFallInExactlyOneWindow() {
		let start = tick.addingTimeInterval(3600 + 30)
		let hits = (0..<120).filter { minute in
			UserEventNotificationJob.startTimeWindow(from: tick.addingTimeInterval(Double(minute) * 60), offsetSeconds: 90).contains(start)
		}
		#expect(hits == [59], "a start at +3630s is notified by the tick at +3540s, 90s ahead")
		#expect(hits.count == 1)
	}
}
