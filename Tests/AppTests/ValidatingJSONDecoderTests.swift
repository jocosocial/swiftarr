import Testing
@testable import swiftarr

class ValidatingJSONDecoderTests {

	// MARK: - Test fixtures

	private struct PlainPayload: Decodable {
		let name: String
		let count: Int
	}

	private struct ValidatedPayload: Decodable, RCFValidatable {
		let name: String
		let count: Int

		func runValidations(using decoder: ValidatingDecoder) throws {
			let tester = try decoder.validator(keyedBy: CodingKeys.self)
			tester.validateStrLen(name, min: 3, max: 10, forKey: .name)
			tester.validate(count >= 0, forKey: .count, or: "count must be non-negative")
		}

		enum CodingKeys: String, CodingKey { case name, count }
	}

	// MARK: - Decode without validation

	@Test
	func testValidate_NonValidatable_ReturnsNil() throws {
		let json = #"{"name":"foo","count":3}"#.data(using: .utf8)!
		let result = try ValidatingJSONDecoder().validate(PlainPayload.self, from: json)
		#expect(result == nil)
	}

	// MARK: - Validatable payload — happy path

	@Test
	func testValidate_AllRulesPass_ReturnsNil() throws {
		let json = #"{"name":"foo","count":3}"#.data(using: .utf8)!
		let result = try ValidatingJSONDecoder().validate(ValidatedPayload.self, from: json)
		#expect(result == nil)
	}

	// MARK: - Validatable payload — failures

	@Test
	func testValidate_StringTooShort_ReturnsValidationError() throws {
		let json = #"{"name":"a","count":3}"#.data(using: .utf8)!
		let result = try #require(try ValidatingJSONDecoder().validate(ValidatedPayload.self, from: json))
		#expect(result.validationFailures.count == 1)
		#expect(result.validationFailures.first?.field == "name")
	}

	@Test
	func testValidate_StringTooLong_ReturnsValidationError() throws {
		let json = #"{"name":"thisIsTooLongAName","count":3}"#.data(using: .utf8)!
		let result = try #require(try ValidatingJSONDecoder().validate(ValidatedPayload.self, from: json))
		#expect(result.validationFailures.first?.field == "name")
	}

	@Test
	func testValidate_PredicateFails_ReturnsValidationError() throws {
		let json = #"{"name":"foo","count":-5}"#.data(using: .utf8)!
		let result = try #require(try ValidatingJSONDecoder().validate(ValidatedPayload.self, from: json))
		#expect(result.validationFailures.first?.errorString == "count must be non-negative")
	}

	@Test
	func testValidate_MultipleFailures_AllReported() throws {
		let json = #"{"name":"a","count":-1}"#.data(using: .utf8)!
		let result = try #require(try ValidatingJSONDecoder().validate(ValidatedPayload.self, from: json))
		#expect(result.validationFailures.count == 2)
	}

	// MARK: - Decode failure (not a validation failure)

	@Test
	func testValidate_MissingRequiredKey_ThrowsDecodeError() {
		let json = #"{"count":3}"#.data(using: .utf8)!
		#expect(throws: DecodingError.self) { try ValidatingJSONDecoder().validate(ValidatedPayload.self, from: json) }
	}

	@Test
	func testValidate_MalformedJSON_ThrowsDecodeError() {
		let json = "{not json}".data(using: .utf8)!
		#expect(throws: (any Error).self) { try ValidatingJSONDecoder().validate(PlainPayload.self, from: json) }
	}

	// MARK: - decode(_:from:)

	@Test
	func testDecode_HappyPath_ReturnsTypedValue() throws {
		let json = #"{"name":"foo","count":3}"#.data(using: .utf8)!
		let decoded = try ValidatingJSONDecoder().decode(PlainPayload.self, from: json)
		#expect(decoded.name == "foo")
		#expect(decoded.count == 3)
	}

	@Test
	func testDecode_MalformedJSON_Throws() {
		let json = "{not json}".data(using: .utf8)!
		#expect(throws: (any Error).self) { try ValidatingJSONDecoder().decode(PlainPayload.self, from: json) }
	}

	// MARK: - validateStrLenOptional fixtures + tests

	private struct OptionalStringPayload: Decodable, RCFValidatable {
		let nickname: String?

		func runValidations(using decoder: ValidatingDecoder) throws {
			let tester = try decoder.validator(keyedBy: CodingKeys.self)
			tester.validateStrLenOptional(nickname, nilOkay: true, min: 3, max: 10, forKey: .nickname)
		}

		enum CodingKeys: String, CodingKey { case nickname }
	}

	private struct RequiredStringPayload: Decodable, RCFValidatable {
		let nickname: String?

		func runValidations(using decoder: ValidatingDecoder) throws {
			let tester = try decoder.validator(keyedBy: CodingKeys.self)
			tester.validateStrLenOptional(nickname, nilOkay: false, min: 3, max: 10, forKey: .nickname)
		}

		enum CodingKeys: String, CodingKey { case nickname }
	}

	@Test
	func testValidateStrLenOptional_NilWithNilOkay_ReturnsNil() throws {
		let json = #"{"nickname":null}"#.data(using: .utf8)!
		let result = try ValidatingJSONDecoder().validate(OptionalStringPayload.self, from: json)
		#expect(result == nil)
	}

	@Test
	func testValidateStrLenOptional_EmptyStringTreatedAsNil() throws {
		// Empty string short-circuits the length check the same way nil does.
		let json = #"{"nickname":""}"#.data(using: .utf8)!
		let result = try ValidatingJSONDecoder().validate(OptionalStringPayload.self, from: json)
		#expect(result == nil)
	}

	@Test
	func testValidateStrLenOptional_TooShort_ReturnsValidationError() throws {
		let json = #"{"nickname":"a"}"#.data(using: .utf8)!
		let result = try #require(try ValidatingJSONDecoder().validate(OptionalStringPayload.self, from: json))
		#expect(result.validationFailures.first?.field == "nickname")
	}

	@Test
	func testValidateStrLenOptional_TooLong_ReturnsValidationError() throws {
		let json = #"{"nickname":"thisIsTooLongANickname"}"#.data(using: .utf8)!
		let result = try #require(try ValidatingJSONDecoder().validate(OptionalStringPayload.self, from: json))
		#expect(result.validationFailures.first?.field == "nickname")
	}

	@Test
	func testValidateStrLenOptional_NilWithNilOkayFalse_ReturnsValidationError() throws {
		let json = #"{"nickname":null}"#.data(using: .utf8)!
		let result = try #require(try ValidatingJSONDecoder().validate(RequiredStringPayload.self, from: json))
		#expect(result.validationFailures.first?.field == "nickname")
	}
}
