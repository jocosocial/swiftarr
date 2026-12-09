import Foundation
import Testing
@testable import swiftarr

/// Saving a schedule item unchanged must not move it (#418): a client reads `startTime`/`endTime` and the zone IDs from the API, and
/// posts them back. Checked for items on every day of every sailing, from every point in the sailing a request could arrive.
struct ShipTimeWriteRoundTripTests {

	/// Moments a request could arrive: before the table starts, a second either side of each change, and mid-way through each zone.
	private func requestTimes(_ set: TimeZoneChangeSet) -> [Date] {
		let points = set.changePoints
		var result = [points[0].startTime.addingTimeInterval(-2 * 86400)]
		for (index, change) in points.enumerated() {
			result.append(change.startTime.addingTimeInterval(-1))
			result.append(change.startTime.addingTimeInterval(1))
			let next = index + 1 < points.count ? points[index + 1].startTime : change.startTime.addingTimeInterval(2 * 86400)
			result.append(change.startTime.addingTimeInterval(next.timeIntervalSince(change.startTime) / 2))
		}
		return result
	}

	/// Stored start times for items at awkward and ordinary times on each day.
	private func storedStarts(_ fixture: SailingFixture) -> [Date] {
		(0..<fixture.lengthInDays).flatMap { day in
			[(0, 30), (1, 30), (2, 30), (14, 0), (23, 30)].map { fixture.portTime(day: day, hour: $0.0, minute: $0.1) }
		}
	}

	/// The wall clock string a client shows and posts back for a display time, in the given zone.
	private func wallClockString(_ date: Date, in zoneID: String) -> String {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.timeZone = TimeZone(identifier: zoneID)
		formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
		return formatter.string(from: date)
	}

	private func content(start: Date, end: Date, kind: ShipTimeKind) -> FezContentData {
		var data = FezContentData(fezType: .personalEvent, title: "Dinner", info: "", startTime: start, endTime: end,
				minCapacity: 0, maxCapacity: 0, initialUsers: [])
		data.$startTime = kind
		data.$endTime = kind
		return data
	}

	/// A wall clock client: show each time in its own zone, post the wall clocks back.
	private func saveAsWallClocks(stored: (Date, Date), _ fixture: SailingFixture, _ set: TimeZoneChangeSet) throws -> (Date, Date) {
		let (start, end) = set.portTimesToDisplayTimes(start: stored.0, end: stored.1)
		// What the API returns as `timeZoneID` and `endTimeZoneID`.
		let startZoneID = set.tzAtTime(start).identifier
		let endZoneID = set.tzAtTime(end).identifier
		let posted = try #require(ShipTimeCoding.portTime(fromWallClock: wallClockString(start, in: startZoneID), portTimeZone: fixture.portZone))
		let postedEnd = try #require(ShipTimeCoding.portTime(fromWallClock: wallClockString(end, in: endZoneID), portTimeZone: fixture.portZone))
		let result = try content(start: posted, end: postedEnd, kind: .wallClock).portTimes(using: set)
		return (try #require(result.startTime), try #require(result.endTime))
	}

	@Test(arguments: SailingFixture.all)
	func wallClockSavesAreStable(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		for stored in storedStarts(fixture) {
			for duration: TimeInterval in [30 * 60, 3 * 3600] {
				let item = (stored, stored.addingTimeInterval(duration))
				let firstSave = try saveAsWallClocks(stored: item, fixture, set)
				// Unchanged, except a time in an hour the ship skipped, which moves forward to the time it was shown at.
				let shown = set.portTimesToDisplayTimes(start: item.0, end: item.1)
				#expect(firstSave.0 == set.displayTimeToPortTime(shown.start))
				#expect(firstSave.1 == set.displayTimeToPortTime(shown.end))
				let pairs: [(before: Date, after: Date)] = [(item.0, firstSave.0), (item.1, firstSave.1)]
				for (before, after) in pairs where before != after {
					#expect(after > before && after.timeIntervalSince(before) <= 3600, "\(fixture.year): \(before) moved to \(after)")
				}
				let secondSave = try saveAsWallClocks(stored: firstSave, fixture, set)
				#expect(secondSave == firstSave, "\(fixture.year): item at \(stored) moved on the second save")
				#expect(secondSave.1 >= secondSave.0)
			}
		}
	}

	/// A client using the old contract correctly: post the wall clock as an instant in the ship's zone at the time of the request.
	@Test(arguments: SailingFixture.all)
	func instantSavesInTheShipsCurrentZoneAreStable(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		for now in requestTimes(set) {
			let zoneNow = set.tzAtTime(now)
			for stored in storedStarts(fixture) {
				let display = set.portTimeToDisplayTime(stored)
				let shown = wallClockString(display, in: set.tzAtTime(display).identifier)
				let posted = try #require(ShipTimeCoding.portTime(fromWallClock: shown, portTimeZone: zoneNow))
				let result = try content(start: posted, end: posted, kind: .instant).portTimes(using: set, now: now)
				#expect(result.startTime == set.displayTimeToPortTime(display), "\(fixture.year): now \(now), item \(stored)")
			}
		}
	}

	/// A client using the old contract by posting back the instant it was given (Tricordarr and the Kraken today). The item moves by the
	/// difference between the ship's offset now and on the item's day. Kept as a record of why wall clocks were added.
	@Test(arguments: SailingFixture.all)
	func instantSavesOfTheReturnedTimeMoveByTheOffsetDifference(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		for now in requestTimes(set) {
			for stored in storedStarts(fixture) {
				let display = set.portTimeToDisplayTime(stored)
				guard set.displayTimeToPortTime(display) == stored else { continue }	// skipped hour
				let result = try content(start: display, end: display, kind: .instant).portTimes(using: set, now: now)
				let offsetNow = set.tzAtTime(now).secondsFromGMT(for: display)
				let offsetThen = set.tzAtTime(display).secondsFromGMT(for: display)
				#expect(result.startTime?.timeIntervalSince(stored) == Double(offsetNow - offsetThen),
						"\(fixture.year): now \(now), item \(stored)")
			}
		}
	}

	@Test
	func mixedKindsAreRejected() {
		let fixture = SailingFixture.year(2027)
		var data = content(start: fixture.portTime(day: 4, hour: 14), end: fixture.portTime(day: 4, hour: 15), kind: .wallClock)
		data.$endTime = .instant
		#expect(throws: (any Error).self) { try data.portTimes(using: try fixture.changeSet()) }
	}

	/// The JSON a client sends for a new 2027 dinner on Wednesday (an AST day), with no zone math at all.
	@Test
	func wallClockJSONIsStoredAsEntered() throws {
		let fixture = SailingFixture.year(2027)
		let json = #"{"fezType":"personalEvent","title":"Dinner","info":"","startTime":"2027-02-24T17:00","endTime":"2027-02-24T18:30:00","minCapacity":0,"maxCapacity":0,"initialUsers":[]}"#
		let data = try ValidatingJSONDecoder().decode(FezContentData.self, from: Data(json.utf8))
		#expect(data.$startTime == .wallClock)
		#expect(data.$endTime == .wallClock)
		let stored = try data.portTimes(using: try fixture.changeSet())
		#expect(stored.startTime == fixture.portTime(day: 4, hour: 17))
		#expect(stored.endTime == fixture.portTime(day: 4, hour: 18, minute: 30))
		#expect(try fixture.changeSet().portTimeToDisplayTime(stored.startTime) == instant("2027-02-24T21:00:00Z"))
	}

	@Test
	func wallClockContentEncodesAsWallClock() throws {
		let fixture = SailingFixture.year(2027)
		let data = content(start: fixture.portTime(day: 4, hour: 17), end: fixture.portTime(day: 4, hour: 18), kind: .wallClock)
		let json = String(decoding: try JSONEncoder().encode(data), as: UTF8.self)
		#expect(json.contains(#""startTime":"2027-02-24T17:00:00""#))
		#expect(json.contains(#""endTime":"2027-02-24T18:00:00""#))
		let decoded = try ValidatingJSONDecoder().decode(FezContentData.self, from: Data(json.utf8))
		#expect(decoded.startTime == data.startTime)
		#expect(decoded.$startTime == .wallClock)
	}
}
