import Testing
@testable import swiftarr

class ThemeCookieTests {

	@Test
	func testResolveTheme_NilDefaultsToAuto() {
		#expect(TrunkContext.resolveTheme(from: nil) == "auto")
	}

	@Test
	func testResolveTheme_EmptyDefaultsToAuto() {
		#expect(TrunkContext.resolveTheme(from: "") == "auto")
	}

	@Test
	func testResolveTheme_AutoIsValid() {
		#expect(TrunkContext.resolveTheme(from: "auto") == "auto")
	}

	@Test
	func testResolveTheme_LightIsValid() {
		#expect(TrunkContext.resolveTheme(from: "light") == "light")
	}

	@Test
	func testResolveTheme_DarkIsValid() {
		#expect(TrunkContext.resolveTheme(from: "dark") == "dark")
	}

	@Test
	func testResolveTheme_GarbageDefaultsToAuto() {
		#expect(TrunkContext.resolveTheme(from: "javascript:alert(1)") == "auto")
	}

	@Test
	func testResolveTheme_CaseSensitive() {
		// We accept only lowercase canonical values; "DARK" should fall back to auto.
		#expect(TrunkContext.resolveTheme(from: "DARK") == "auto")
	}
}
