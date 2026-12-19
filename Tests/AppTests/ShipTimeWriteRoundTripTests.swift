import Foundation
import Testing
@testable import swiftarr

/// Saving an LFG or personal event unchanged must not move it (#418), and creating one at the time a client shows must put it there.
/// Checked for items on every day of every sailing, at ordinary and awkward times, on both passes of an hour the clocks repeat, for
/// each way clients send times, from every point in the sailing a request could arrive.
struct ShipTimeWriteRoundTripTests {
	/// An LFG or personal event as it's stored.
	struct Item: Equatable, CustomStringConvertible {
		var start: Date
		var secondPass: Bool
		var length: TimeInterval
		var description: String { "\(start)\(secondPass ? " (second pass)" : ""), \(Int(length / 60)) min" }
	}

	/// How clients send times.
	enum Client: CaseIterable {
		/// Shows each time as a wall clock in the zone the API gave for it, and posts the wall clocks back with those zone IDs.
		case wallClockWithZones
		/// The web site's form: a wall clock start, as shown, plus a duration in minutes. No zone.
		case webForm
		/// The old contract, followed correctly: the shown wall clock as an instant in the ship's zone at the time of the request, and
		/// the end as start + duration (Tricordarr builds the end that way).
		case instantInShipZoneNow
		/// The real instants, with the zone ID of the start.
		case instantWithZone

		var sendsZone: Bool { self == .wallClockWithZones || self == .instantWithZone }
	}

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

	/// TRUE if the real time `real` is the second time that night the ship's clocks show its wall clock, in an hour a change repeats.
	private func isSecondPass(_ real: Date, _ set: TimeZoneChangeSet) -> Bool {
		let occurrences = set.occurrences(ofPortTime: set.displayTimeToPortTime(real))
		guard occurrences.count > 1 else {
			return false
		}
		return abs(real.timeIntervalSince(occurrences[1])) < abs(real.timeIntervalSince(occurrences[0]))
	}

	/// Items on every day, at ordinary and awkward times, on both passes where there are two, of several lengths.
	private func items(_ fixture: SailingFixture, _ set: TimeZoneChangeSet) -> [Item] {
		var result: [Item] = []
		for day in 0..<fixture.lengthInDays {
			for (hour, minute) in [(0, 30), (1, 0), (1, 30), (1, 59), (2, 0), (2, 30), (3, 0), (14, 0), (23, 30)] {
				let start = fixture.portTime(day: day, hour: hour, minute: minute)
				let passes = set.occurrences(ofPortTime: start).count > 1 ? [false, true] : [false]
				for secondPass in passes {
					for length: TimeInterval in [30 * 60, 3600, 3 * 3600] {
						result.append(Item(start: start, secondPass: secondPass, length: length))
					}
				}
			}
		}
		return result
	}

	/// What the API returns for an item: its real start and end.
	private func shown(_ item: Item, _ set: TimeZoneChangeSet) -> (start: Date, end: Date) {
		let times = set.displayTimes(start: item.start, end: item.start.addingTimeInterval(item.length), startSecondPass: item.secondPass)
		return (times.start, times.end!)
	}

	private final class WallClocks {
		private var formatters: [String: DateFormatter] = [:]
		func string(_ date: Date, in zone: TimeZone) -> String {
			if let formatter = formatters[zone.identifier] {
				return formatter.string(from: date)
			}
			let formatter = DateFormatter()
			formatter.locale = Locale(identifier: "en_US_POSIX")
			formatter.timeZone = zone
			formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
			formatters[zone.identifier] = formatter
			return formatter.string(from: date)
		}
	}

	private func content(start: Date, end: Date, kind: ShipTimeKind, zoneID: String? = nil, endZoneID: String? = nil) -> FezContentData {
		var data = FezContentData(fezType: .personalEvent, title: "Dinner", info: "", startTime: start, endTime: end,
				minCapacity: 0, maxCapacity: 0, initialUsers: [])
		data.$startTime = kind
		data.$endTime = kind
		data.timeZoneID = zoneID
		data.endTimeZoneID = endZoneID
		return data
	}

	/// A wall clock request as a client sends it, decoded as the API decodes it (with this sailing's port timezone).
	private func wallClockContent(start: String, end: String, zoneID: String? = nil, endZoneID: String? = nil,
			_ fixture: SailingFixture) throws -> FezContentData {
		var json = #"{"fezType":"personalEvent","title":"Dinner","info":"","startTime":"\#(start)","endTime":"\#(end)","minCapacity":0,"maxCapacity":0,"initialUsers":[]"#
		if let zoneID { json += #","timeZoneID":"\#(zoneID)""# }
		if let endZoneID { json += #","endTimeZoneID":"\#(endZoneID)""# }
		let decoder = JSONDecoder()
		decoder.userInfo[ShipTimeCoding.portTimeZoneKey] = fixture.portZone
		let data = try decoder.decode(FezContentData.self, from: Data((json + "}").utf8))
		#expect(data.$startTime == .wallClock && data.$endTime == .wallClock)
		return data
	}

	/// What `client` posts for an item it shows at `shown`, at real time `now`.
	private func post(_ client: Client, _ shown: (start: Date, end: Date), _ fixture: SailingFixture, _ set: TimeZoneChangeSet,
			now: Date, _ clocks: WallClocks) throws -> FezContentData {
		// What the API returns as `timeZoneID` and `endTimeZoneID`.
		let startZone = set.tzAtTime(shown.start)
		let endZone = set.tzAtTime(shown.end)
		let startWall = clocks.string(shown.start, in: startZone)
		let length = shown.end.timeIntervalSince(shown.start)
		switch client {
		case .wallClockWithZones:
			return try wallClockContent(start: startWall, end: clocks.string(shown.end, in: endZone), zoneID: startZone.identifier,
					endZoneID: endZone.identifier, fixture)
		case .webForm:
			// The site adds the duration to the form's wall clock (as a port time) and sends the result as wall clocks.
			let start = try #require(ShipTimeCoding.portTime(fromWallClock: startWall, portTimeZone: fixture.portZone))
			let end = start.addingTimeInterval((length / 60).rounded() * 60)
			return try wallClockContent(start: startWall, end: clocks.string(end, in: fixture.portZone), fixture)
		case .instantInShipZoneNow:
			let start = try #require(ShipTimeCoding.portTime(fromWallClock: startWall, portTimeZone: set.tzAtTime(now)))
			return content(start: start, end: start.addingTimeInterval(length), kind: .instant)
		case .instantWithZone:
			return content(start: shown.start, end: shown.end, kind: .instant, zoneID: startZone.identifier)
		}
	}

	private func save(_ data: FezContentData, _ set: TimeZoneChangeSet, now: Date, existing: Item?) throws -> Item {
		let times = try data.scheduleTimes(using: set, now: now, existing: existing.map { ($0.start, $0.secondPass) })
		let start = try #require(times.startTime)
		let end = try #require(times.endTime)
		return Item(start: start, secondPass: times.startSecondPass, length: end.timeIntervalSince(start))
	}

	/// Load an item, save it back unchanged: it's shown at exactly the same start and end, whichever way the client sends times and
	/// whenever it does. Saving it again stores exactly the same thing.
	@Test(arguments: SailingFixture.all)
	func savingUnchangedKeepsTheTimes(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		let clocks = WallClocks()
		for now in requestTimes(set) {
			for item in items(fixture, set) {
				let before = shown(item, set)
				for client in Client.allCases {
					let saved = try save(try post(client, before, fixture, set, now: now, clocks), set, now: now, existing: item)
					let after = shown(saved, set)
					#expect(after.start == before.start && after.end == before.end,
							"\(fixture.year), \(client), now \(now): \(item) moved to \(saved)")
					let again = try save(try post(client, after, fixture, set, now: now, clocks), set, now: now, existing: saved)
					#expect(again == saved, "\(fixture.year), \(client), now \(now): \(saved) moved again to \(again)")
				}
			}
		}
	}

	/// Create an item at the time a client shows: it lands there, and lasts as long as the client said. A client that sends the zone
	/// gets exactly the pass it asked for. One that doesn't gets the first pass of a repeated hour, unless that had already begun when it
	/// asked: then the second, as nobody schedules something for a time that's started.
	@Test(arguments: SailingFixture.all)
	func creatingAtTheShownTimePutsItThere(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		let clocks = WallClocks()
		for now in requestTimes(set) {
			for item in items(fixture, set) {
				let wanted = shown(item, set)
				for client in Client.allCases {
					let created = try save(try post(client, wanted, fixture, set, now: now, clocks), set, now: now, existing: nil)
					#expect(created.length == wanted.end.timeIntervalSince(wanted.start), "\(fixture.year), \(client): \(item)")
					#expect(created.start == set.displayTimeToPortTime(wanted.start), "\(fixture.year), \(client): \(item)")
					let occurrences = set.occurrences(ofPortTime: created.start)
					let expectedPass = occurrences.count < 2 ? false
							: client.sendsZone ? item.secondPass : (occurrences[0] <= now && now < occurrences[1])
					#expect(created.secondPass == expectedPass, "\(fixture.year), \(client), now \(now): \(item)")
				}
			}
		}
	}

	/// An LFG that starts half an hour before a clock change and lasts an hour lasts an hour, whichever way the change goes.
	@Test(arguments: SailingFixture.all)
	func lfgsKeepTheirLengthAcrossEveryChange(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		let clocks = WallClocks()
		var checked = 0
		let sailing = try fixture.sailing()
		// Changes during the sailing. (2023's table also has New York's November change, which no zone ID can split: both passes are
		// America/New_York.)
		for change in set.changePoints where sailing.isDuringSailing(change.startTime) {
			let realStart = change.startTime.addingTimeInterval(-1800)
			let item = Item(start: set.displayTimeToPortTime(realStart), secondPass: isSecondPass(realStart, set), length: 3600)
			// Port time can't hold a ship hour the port zone skips (New York springing forward while the ship is on AST, 2023 and
			// 2025), so nothing can be scheduled in it.
			guard shown(item, set).start == realStart else { continue }
			checked += 1
			for client in Client.allCases {
				let created = try save(try post(client, (realStart, realStart.addingTimeInterval(3600)), fixture, set, now: realStart.addingTimeInterval(-86400), clocks),
						set, now: realStart.addingTimeInterval(-86400), existing: nil)
				let times = shown(created, set)
				#expect(times.end.timeIntervalSince(times.start) == 3600, "\(fixture.year), \(client), change at \(change.startTime)")
			}
		}
		#expect(checked >= set.changePoints.filter { sailing.isDuringSailing($0.startTime) }.count - 1)
	}

	/// Tricordarr today posts back the instant it was given, with no zone. Saving an edit that sends the start back unchanged keeps the
	/// item where it was, on its pass, wherever the ship is now; the length is whatever was posted.
	@Test(arguments: SailingFixture.all)
	func instantEchoesOfTheReturnedTimeLeaveAnEditedItemWhereItWas(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		var checked = 0
		for now in requestTimes(set) {
			for item in items(fixture, set) {
				let display = shown(item, set)
				guard set.displayTimeToPortTime(display.start) == item.start || item.secondPass else { continue }	// skipped hour
				let result = try content(start: display.start, end: display.end, kind: .instant)
						.scheduleTimes(using: set, now: now, existing: (item.start, item.secondPass))
				#expect(result.startTime == item.start, "\(fixture.year): now \(now), item \(item)")
				#expect(result.startSecondPass == item.secondPass, "\(fixture.year): now \(now), item \(item)")
				#expect(result.endTime?.timeIntervalSince(try #require(result.startTime)) == item.length)
				checked += 1
			}
		}
		#expect(checked > 0)
	}

	/// A different start than the one the API returned is read the old way: in the ship's zone at the time of the request.
	@Test
	func anInstantThatIsntTheReturnedStartIsStillReadInTheShipsZoneNow() throws {
		let fixture = SailingFixture.year(2027)
		let set = try fixture.changeSet()
		let item = Item(start: fixture.portTime(day: 4, hour: 14), secondPass: false, length: 3600)
		let display = shown(item, set)
		let moved = display.start.addingTimeInterval(1800)
		let now = instant("2027-02-26T15:00:00Z")
		let result = try content(start: moved, end: moved.addingTimeInterval(3600), kind: .instant)
				.scheduleTimes(using: set, now: now, existing: (item.start, item.secondPass))
		#expect(result.startTime == set.wallClockToPortTime(moved, in: set.tzAtTime(now)))
	}

	/// Tricordarr today posts back the instant it was given, with no zone, when it creates an item. The item moves by the difference
	/// between the ship's offset now and on the item's day. Kept as a record of why wall clocks and zone IDs were added.
	@Test(arguments: SailingFixture.all)
	func instantSavesOfTheReturnedTimeMoveByTheOffsetDifference(_ fixture: SailingFixture) throws {
		let set = try fixture.changeSet()
		for now in requestTimes(set) {
			for item in items(fixture, set) where !item.secondPass && item.length == 3600 {
				let display = shown(item, set)
				guard set.displayTimeToPortTime(display.start) == item.start else { continue }	// skipped hour
				let result = try content(start: display.start, end: display.end, kind: .instant).scheduleTimes(using: set, now: now)
				let offsetNow = set.tzAtTime(now).secondsFromGMT(for: display.start)
				let offsetThen = set.tzAtTime(display.start).secondsFromGMT(for: display.start)
				#expect(result.startTime?.timeIntervalSince(item.start) == Double(offsetNow - offsetThen),
						"\(fixture.year): now \(now), item \(item)")
				#expect(result.endTime?.timeIntervalSince(try #require(result.startTime)) == 3600)
			}
		}
	}

	@Test
	func mixedKindsAreRejected() {
		let fixture = SailingFixture.year(2027)
		var data = content(start: fixture.portTime(day: 4, hour: 14), end: fixture.portTime(day: 4, hour: 15), kind: .wallClock)
		data.$endTime = .instant
		#expect(throws: (any Error).self) { try data.scheduleTimes(using: try fixture.changeSet()) }
	}

	@Test
	func unknownZonesAreRejected() {
		let fixture = SailingFixture.year(2027)
		let start = fixture.portTime(day: 4, hour: 14)
		for (zone, endZone) in [("Mars/Olympus_Mons", nil), (nil, "AST"), ("EST", nil), ("GMT-4", nil), ("America/New_York", "")]
				as [(String?, String?)] {
			let data = content(start: start, end: start.addingTimeInterval(3600), kind: .wallClock, zoneID: zone, endZoneID: endZone)
			#expect(throws: (any Error).self) { try data.scheduleTimes(using: try fixture.changeSet()) }
		}
	}

	/// Zone names devices really report are accepted, including ones Foundation resolves but leaves out of its list of known identifiers.
	@Test(arguments: ["America/Puerto_Rico", "Asia/Kolkata", "Etc/UTC", "US/Eastern", "UTC"])
	func realZoneNamesAreAccepted(_ zoneID: String) throws {
		let fixture = SailingFixture.year(2027)
		let start = fixture.portTime(day: 4, hour: 14)
		let data = content(start: start, end: start.addingTimeInterval(3600), kind: .wallClock, zoneID: zoneID, endZoneID: zoneID)
		let times = try data.scheduleTimes(using: try fixture.changeSet())
		#expect(times.startTime == start)
	}

	/// Wall clocks 1:30 to 1:45 AM, but the start on the second pass and the end on the first: the end is before the start.
	@Test
	func zonesThatPutTheEndBeforeTheStartAreRejected() {
		let fixture = SailingFixture.year(2027)
		let data = content(start: fixture.portTime(day: 5, hour: 1, minute: 30), end: fixture.portTime(day: 5, hour: 1, minute: 45),
				kind: .wallClock, zoneID: "America/New_York", endZoneID: "America/Puerto_Rico")
		#expect(throws: (any Error).self) { try data.scheduleTimes(using: try fixture.changeSet()) }
	}

	/// A zone that isn't the ship's then doesn't pick a pass, and doesn't move anything.
	@Test
	func aZoneTheShipIsntInIsIgnored() throws {
		let fixture = SailingFixture.year(2027)
		let set = try fixture.changeSet()
		let start = fixture.portTime(day: 4, hour: 14)
		let data = content(start: start, end: start.addingTimeInterval(3600), kind: .wallClock, zoneID: "Asia/Tokyo",
				endZoneID: "Europe/London")
		let times = try data.scheduleTimes(using: set)
		#expect(times == FezScheduleTimes(startTime: start, startSecondPass: false, endTime: start.addingTimeInterval(3600)))
	}

	/// The JSON a client sends for a new 2027 dinner on Wednesday (an AST day), with no zone math at all.
	@Test
	func wallClockJSONIsStoredAsEntered() throws {
		let fixture = SailingFixture.year(2027)
		let json = #"{"fezType":"personalEvent","title":"Dinner","info":"","startTime":"2027-02-24T17:00","endTime":"2027-02-24T18:30:00","minCapacity":0,"maxCapacity":0,"initialUsers":[]}"#
		let data = try ValidatingJSONDecoder().decode(FezContentData.self, from: Data(json.utf8))
		#expect(data.$startTime == .wallClock)
		#expect(data.$endTime == .wallClock)
		let stored = try data.scheduleTimes(using: try fixture.changeSet())
		#expect(stored.startTime == fixture.portTime(day: 4, hour: 17))
		#expect(stored.endTime == fixture.portTime(day: 4, hour: 18, minute: 30))
		#expect(try fixture.changeSet().portTimeToDisplayTime(try #require(stored.startTime)) == instant("2027-02-24T21:00:00Z"))
	}

	/// The JSON an app sends for the second 1:30 AM on Thursday, the night the clocks go back.
	@Test
	func zoneIDsInJSONPickThePass() throws {
		let fixture = SailingFixture.year(2027)
		let json = #"{"title":"Late game","description":"Cards","startTime":"2027-02-25T01:30","endTime":"2027-02-25T02:30","timeZoneID":"America/New_York","endTimeZoneID":"America/New_York","participants":[]}"#
		let data = try ValidatingJSONDecoder().decode(PersonalEventContentData.self, from: Data(json.utf8))
		#expect(data.timeZoneID == "America/New_York")
		let stored = try FezContentData(privateEvent: data).scheduleTimes(using: try fixture.changeSet(), now: instant("2027-02-24T16:00:00Z"))
		#expect(stored.startSecondPass)
		let shown = try fixture.changeSet().displayTimes(start: try #require(stored.startTime), end: stored.endTime, startSecondPass: true)
		#expect(shown.start == instant("2027-02-25T06:30:00Z"))
		#expect(shown.end == instant("2027-02-25T07:30:00Z"))
	}

	/// 1:30 AM on the first pass (AST), lasting 45 minutes, ends at 1:15 AM on the second (EST): earlier on the clock than the start.
	@Test
	func anEndInTheSecondPassMayBeEarlierOnTheClockThanTheStart() throws {
		let fixture = SailingFixture.year(2027)
		let set = try fixture.changeSet()
		let json = #"{"title":"Late game","description":"Cards","startTime":"2027-02-25T01:30","endTime":"2027-02-25T01:15","timeZoneID":"America/Puerto_Rico","endTimeZoneID":"America/New_York","participants":[]}"#
		let data = try ValidatingJSONDecoder().decode(PersonalEventContentData.self, from: Data(json.utf8))
		let stored = try FezContentData(privateEvent: data).scheduleTimes(using: set, now: instant("2027-02-24T16:00:00Z"))
		#expect(stored.startSecondPass == false)
		let shown = set.displayTimes(start: try #require(stored.startTime), end: stored.endTime, startSecondPass: false)
		#expect(shown.start == instant("2027-02-25T05:30:00Z"))
		#expect(shown.end == instant("2027-02-25T06:15:00Z"))

		// With no end zone the same clocks are an end before the start.
		let unzoned = #"{"title":"Late game","description":"Cards","startTime":"2027-02-25T01:30","endTime":"2027-02-25T01:15","participants":[]}"#
		#expect(throws: (any Error).self) { try ValidatingJSONDecoder().decode(PersonalEventContentData.self, from: Data(unzoned.utf8)) }
		// And an end that's still before the start once the zone has placed it is rejected, by the same rule.
		let backwards = #"{"title":"Late game","description":"Cards","startTime":"2027-02-25T01:30","endTime":"2027-02-25T01:15","timeZoneID":"America/New_York","endTimeZoneID":"America/Puerto_Rico","participants":[]}"#
		let backwardsData = try ValidatingJSONDecoder().decode(PersonalEventContentData.self, from: Data(backwards.utf8))
		#expect(throws: (any Error).self) { try FezContentData(privateEvent: backwardsData).scheduleTimes(using: set, now: instant("2027-02-24T16:00:00Z")) }
	}

	@Test
	func wallClockContentEncodesAsWallClock() throws {
		let fixture = SailingFixture.year(2027)
		var data = content(start: fixture.portTime(day: 4, hour: 17), end: fixture.portTime(day: 4, hour: 18), kind: .wallClock)
		data.timeZoneID = "America/Puerto_Rico"
		let json = String(decoding: try JSONEncoder().encode(data), as: UTF8.self)
		#expect(json.contains(#""startTime":"2027-02-24T17:00:00""#))
		#expect(json.contains(#""endTime":"2027-02-24T18:00:00""#))
		#expect(json.contains(#""timeZoneID":"America\/Puerto_Rico""#))
		let decoded = try ValidatingJSONDecoder().decode(FezContentData.self, from: Data(json.utf8))
		#expect(decoded.startTime == data.startTime)
		#expect(decoded.$startTime == .wallClock)
		#expect(decoded.timeZoneID == "America/Puerto_Rico")
	}
}
