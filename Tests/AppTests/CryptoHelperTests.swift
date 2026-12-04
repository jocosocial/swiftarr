import Foundation
import Testing
@testable import swiftarr

class CryptoHelperTests {

	// Known SHA-256 outputs from RFC 6234 / NIST examples.

	@Test
	func testSHA256_EmptyString() {
		#expect(
			CryptoHelper.sha256Hash(of: "") ==
			"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
		)
	}

	@Test
	func testSHA256_AbcString() {
		#expect(
			CryptoHelper.sha256Hash(of: "abc") ==
			"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
		)
	}

	@Test
	func testSHA256_LongerString() {
		#expect(
			CryptoHelper.sha256Hash(of: "The quick brown fox jumps over the lazy dog") ==
			"d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592"
		)
	}

	@Test
	func testSHA256_Deterministic() {
		let a = CryptoHelper.sha256Hash(of: "swiftarr")
		let b = CryptoHelper.sha256Hash(of: "swiftarr")
		#expect(a == b)
	}

	@Test
	func testSHA256_DifferentInputsProduceDifferentHashes() {
		let a = CryptoHelper.sha256Hash(of: "swiftarr")
		let b = CryptoHelper.sha256Hash(of: "Swiftarr")
		#expect(a != b)
	}

	@Test
	func testSHA256_OutputIsLowercaseHex64Chars() {
		let hash = CryptoHelper.sha256Hash(of: "anything")
		#expect(hash.count == 64)
		#expect(hash == hash.lowercased())
		#expect(hash.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789abcdef").inverted) == nil)
	}
}
