import Foundation
import NIOCore
import Testing
@testable import swiftarr

// Converting sched.com API speakers into PerformerData for bulk performer import.
class SchedSpeakerTests {

	private func testData(_ name: String) throws -> ByteBuffer {
		let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
			.appendingPathComponent("TestData/\(name)")
		return ByteBuffer(data: try Data(contentsOf: url))
	}

	private func speaker(
		name: String = "Test Speaker",
		about: String? = nil,
		url: String? = nil,
		avatar: String? = nil,
		company: String? = nil,
		position: String? = nil,
		sessions: [String]? = nil
	) -> SchedSpeaker {
		SchedSpeaker(username: "test", name: name, about: about, url: url, avatar: avatar, company: company,
				position: position, sessions: sessions)
	}

	@Test
	func testFixture_DecodesAndLinksToScheduleSessions() throws {
		let speakers = try SchedSpeaker.decodeSpeakers(from: try testData("SchedSpeakers2026.json"))
		let performers = try speakers.map { try $0.makePerformerData() }
		#expect(performers.count == 37)
		performers.forEach { performer in
			#expect(performer.header.isOfficialPerformer)
			#expect(!performer.header.name.isEmpty)
		}

		let sessionUIDs = Set(try SchedSession.decodeSessions(from: try testData("SchedExport2026.json")).map(\.id))
		let refs = performers.flatMap(\.scrapedEventRefs)
		#expect(refs.count == 149)
		refs.forEach { ref in
			#expect(ref.uid.map(sessionUIDs.contains) == true)  // it's Bool? so this comparison isn't spurious
			#expect(ref.startTime == nil)
		}

		let coulton = try #require(performers.first { $0.header.name == "Jonathan Coulton" })
		#expect(coulton.scrapedEventRefs.count == 6)
		#expect(coulton.bio?.hasPrefix("**Jonathan Coulton** is from the Internet.") == true)
		#expect(coulton.website == nil)
		#expect(coulton.pronouns == nil)
		#expect(coulton.xURL == nil)
	}

	@Test
	func testMakePerformerData_MapsFields() throws {
		let performer = try speaker(
			about: "<p>Hello <a href=\"https://x.test\">there</a>.</p>",
			url: "www.example.com",
			avatar: "//avatars.sched.co/a.jpg",
			company: "Paul and Storm",
			position: " ",
			sessions: ["abc"]
		).makePerformerData()
		#expect(performer.bio == "Hello [there](https://x.test).")
		#expect(performer.website == "https://www.example.com")
		#expect(performer.header.photo == "https://avatars.sched.co/a.jpg")
		#expect(performer.organization == "Paul and Storm")
		#expect(performer.title == nil)
		#expect(performer.scrapedEventRefs.map(\.uid) == ["abc"])
	}

	@Test
	func testMakePerformerData_KeepsWebsiteScheme() throws {
		#expect(try speaker(url: "http://www.paulandstorm.com/").makePerformerData().website == "http://www.paulandstorm.com/")
	}

	@Test
	func testMakePerformerData_EmptyFieldsAreNil() throws {
		let performer = try speaker(about: "", url: "", avatar: "", company: "").makePerformerData()
		#expect(performer.bio == nil)
		#expect(performer.website == nil)
		#expect(performer.header.photo == nil)
		#expect(performer.organization == nil)
		#expect(performer.scrapedEventRefs.count == 0)
	}

	@Test
	func testDecodeSpeakers_SchedErrorBodyThrows() {
		#expect(throws: (any Error).self) { try SchedSpeaker.decodeSpeakers(from: ByteBuffer(string: "ERR: Authorization failed.")) }
	}
}
