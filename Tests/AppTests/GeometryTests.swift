import Testing
import RealModule
@testable import swiftarr

class GeometryTests {

	// MARK: - 6-character hex (RRGGBB)

	@Test
	func testColor_SixCharHex_NoPrefix() throws {
		let color = try Color(hex: "ff0000")
		#expect(color.redComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
		#expect(color.greenComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.blueComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.alphaComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
	}

	@Test
	func testColor_SixCharHex_WithHashPrefix() throws {
		let color = try Color(hex: "#00ff00")
		#expect(color.redComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.greenComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
		#expect(color.blueComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.alphaComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
	}

	// MARK: - 8-character hex with trailing alpha (RRGGBBAA)

	@Test
	func testColor_EightCharHex_TrailingAlpha() throws {
		let color = try Color(hex: "ff000080")
		#expect(color.redComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
		#expect(color.greenComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.blueComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.alphaComponent.isApproximatelyEqual(to: 128.0 / 255.0, absoluteTolerance: 0.001))
	}

	// MARK: - 8-character hex with leading alpha (AARRGGBB)

	@Test
	func testColor_EightCharHex_LeadingAlpha() throws {
		let color = try Color(hex: "80ff0000", leadingAlpha: true)
		#expect(color.alphaComponent.isApproximatelyEqual(to: 128.0 / 255.0, absoluteTolerance: 0.001))
		#expect(color.redComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
		#expect(color.greenComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.blueComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
	}

	// MARK: - 3-character short hex (RGB → RRGGBB)

	@Test
	func testColor_ThreeCharShortHex() throws {
		let color = try Color(hex: "f00")
		#expect(color.redComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
		#expect(color.greenComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.blueComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.alphaComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
	}

	// MARK: - 4-character short hex with trailing alpha (RGBA → RRGGBBAA)

	@Test
	func testColor_FourCharShortHex_TrailingAlpha() throws {
		let color = try Color(hex: "f008")
		#expect(color.redComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
		#expect(color.alphaComponent.isApproximatelyEqual(to: Double(0x88) / 255.0, absoluteTolerance: 0.001))
	}

	// MARK: - Invalid input

	@Test
	func testColor_InvalidLengthThrows() throws {
		let error = try #require(throws: ImageError.self) { try Color(hex: "ff") }
		guard case ImageError.invalidColor = error else {
			Issue.record("Expected ImageError.invalidColor, got \(error)")
			return
		}
	}

	@Test
	func testColor_InvalidCharactersThrow() throws {
		let error = try #require(throws: ImageError.self) { try Color(hex: "zzzzzz") }
		guard case ImageError.invalidColor = error else {
			Issue.record("Expected ImageError.invalidColor, got \(error)")
			return
		}
	}

	@Test
	func testColor_EmptyStringThrows() throws {
		let error = try #require(throws: ImageError.self) { try Color(hex: "") }
		guard case ImageError.invalidColor = error else {
			Issue.record("Expected ImageError.invalidColor, got \(error)")
			return
		}
	}

	// MARK: - Boundary values

	@Test
	func testColor_AllBlack() throws {
		let color = try Color(hex: "000000")
		#expect(color.redComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.greenComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.blueComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
	}

	@Test
	func testColor_AllWhite() throws {
		let color = try Color(hex: "ffffff")
		#expect(color.redComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
		#expect(color.greenComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
		#expect(color.blueComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
	}

	// MARK: - Color int initializer (RGBA layout)

	@Test
	func testColor_IntInit_RGBA() {
		// 0xFF000080: R=FF, G=00, B=00, A=80
		let color = Color(hex: 0xFF000080)
		#expect(color.redComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
		#expect(color.greenComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.blueComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.alphaComponent.isApproximatelyEqual(to: 128.0 / 255.0, absoluteTolerance: 0.001))
	}

	@Test
	func testColor_IntInit_RGBA_Opaque() {
		// 0x00FF00FF: R=00, G=FF, B=00, A=FF (fully opaque green)
		let color = Color(hex: 0x00FF00FF)
		#expect(color.redComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.greenComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
		#expect(color.blueComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.alphaComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
	}

	// MARK: - Color int initializer (ARGB layout)

	@Test
	func testColor_IntInit_ARGB() {
		// 0x80FF0000 leadingAlpha=true: A=80, R=FF, G=00, B=00
		let color = Color(hex: 0x80FF0000, leadingAlpha: true)
		#expect(color.alphaComponent.isApproximatelyEqual(to: 128.0 / 255.0, absoluteTolerance: 0.001))
		#expect(color.redComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
		#expect(color.greenComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
		#expect(color.blueComponent.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.001))
	}

	// MARK: - Color basic initializer + constants

	@Test
	func testColor_BasicInit() {
		let color = Color(red: 0.25, green: 0.5, blue: 0.75, alpha: 1.0)
		#expect(color.redComponent.isApproximatelyEqual(to: 0.25, absoluteTolerance: 0.001))
		#expect(color.greenComponent.isApproximatelyEqual(to: 0.5, absoluteTolerance: 0.001))
		#expect(color.blueComponent.isApproximatelyEqual(to: 0.75, absoluteTolerance: 0.001))
		#expect(color.alphaComponent.isApproximatelyEqual(to: 1.0, absoluteTolerance: 0.001))
	}

	@Test
	func testColor_NamedConstants() {
		#expect(Color.red.redComponent == 1.0)
		#expect(Color.green.greenComponent == 1.0)
		#expect(Color.blue.blueComponent == 1.0)
		#expect(Color.black.redComponent == 0.0)
		#expect(Color.black.greenComponent == 0.0)
		#expect(Color.black.blueComponent == 0.0)
		#expect(Color.white.redComponent == 1.0)
		#expect(Color.white.greenComponent == 1.0)
		#expect(Color.white.blueComponent == 1.0)
	}

	// MARK: - Angle

	@Test
	func testAngle_RadiansInit() {
		let angle = Angle(radians: .pi)
		#expect(angle.radians.isApproximatelyEqual(to: .pi, absoluteTolerance: 0.0001))
		#expect(angle.degrees.isApproximatelyEqual(to: 180.0, absoluteTolerance: 0.0001))
	}

	@Test
	func testAngle_DegreesInit() {
		let angle = Angle(degrees: 90)
		#expect(angle.degrees.isApproximatelyEqual(to: 90.0, absoluteTolerance: 0.0001))
		#expect(angle.radians.isApproximatelyEqual(to: .pi / 2.0, absoluteTolerance: 0.0001))
	}

	@Test
	func testAngle_DegreesSetter_UpdatesRadians() {
		var angle = Angle(degrees: 0)
		angle.degrees = 360
		#expect(angle.radians.isApproximatelyEqual(to: 2 * .pi, absoluteTolerance: 0.0001))
	}

	@Test
	func testAngle_Zero() {
		#expect(Angle.zero.radians.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.0001))
		#expect(Angle.zero.degrees.isApproximatelyEqual(to: 0.0, absoluteTolerance: 0.0001))
	}

	@Test
	func testAngle_StaticFactories() {
		#expect(Angle.radians(.pi).degrees.isApproximatelyEqual(to: 180.0, absoluteTolerance: 0.0001))
		#expect(Angle.degrees(180).radians.isApproximatelyEqual(to: .pi, absoluteTolerance: 0.0001))
	}

	// MARK: - Point / Size / Rectangle

	@Test
	func testPoint_Int32InitMatchesIntInit() {
		let pInt = Point(x: 5, y: 10)
		let p32 = Point(x: Int32(5), y: Int32(10))
		#expect(pInt.x == p32.x)
		#expect(pInt.y == p32.y)
	}

	@Test
	func testRectangle_ConvenienceInitMatchesPointSizeInit() {
		let r1 = Rectangle(point: Point(x: 1, y: 2), size: Size(width: 3, height: 4))
		let r2 = Rectangle(x: 1, y: 2, width: 3, height: 4)
		#expect(r1.point.x == r2.point.x)
		#expect(r1.point.y == r2.point.y)
		#expect(r1.size.width == r2.size.width)
		#expect(r1.size.height == r2.size.height)
	}
}
