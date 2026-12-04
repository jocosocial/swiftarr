import Testing
@testable import swiftarr

// Tests for the RCFValidatable conformances on user-facing request structs.
// These exercise the validation logic by feeding JSON through ValidatingJSONDecoder.
class UserStructValidationTests {

	private let decoder = ValidatingJSONDecoder()

	private func validationErrors<T: Decodable>(_ type: T.Type, _ json: String) throws -> [String] {
		let data = json.data(using: .utf8)!
		let result = try decoder.validate(type, from: data)
		return result?.validationFailures.map { $0.errorString } ?? []
	}

	// MARK: - UserPasswordData

	@Test
	func testUserPassword_Valid() throws {
		let errs = try validationErrors(
			UserPasswordData.self,
			#"{"currentPassword":"old","newPassword":"newPass1"}"#
		)
		#expect(errs == [])
	}

	@Test
	func testUserPassword_TooShort_FlagsMin() throws {
		let errs = try validationErrors(
			UserPasswordData.self,
			#"{"currentPassword":"old","newPassword":"\#(String(repeating: "a", count: passwordLengthRange.lowerBound - 1))"}"#
		)
		#expect(errs.contains(passwordLengthError))
	}

	@Test
	func testUserPassword_TooLong_FlagsMax() throws {
		let longPw = String(repeating: "a", count: passwordLengthRange.upperBound + 1)
		let errs = try validationErrors(
			UserPasswordData.self,
			#"{"currentPassword":"old","newPassword":"\#(longPw)"}"#
		)
		#expect(errs.contains(passwordLengthError))
	}

	// MARK: - UserUsernameData

	@Test
	func testUsername_Valid() throws {
		let errs = try validationErrors(UserUsernameData.self, #"{"username":"skyler"}"#)
		#expect(errs == [])
	}

	@Test
	func testUsername_ValidWithSeparator() throws {
		let errs = try validationErrors(UserUsernameData.self, #"{"username":"sky.ler"}"#)
		#expect(errs == [])
	}

	@Test
	func testUsername_TooShort() throws {
		let errs = try validationErrors(UserUsernameData.self, #"{"username":"a"}"#)
		#expect(errs.contains("username has a 2 character minimum"))
	}

	@Test
	func testUsername_TooLong() throws {
		let long = String(repeating: "a", count: 51)
		let errs = try validationErrors(UserUsernameData.self, #"{"username":"\#(long)"}"#)
		#expect(errs.contains("username has a 50 character limit"))
	}

	@Test
	func testUsername_InvalidCharacters() throws {
		let errs = try validationErrors(UserUsernameData.self, #"{"username":"sky ler"}"#)
		#expect(errs.contains(where: { $0.starts(with: "username can only contain alphanumeric") }))
	}

	@Test
	func testUsername_StartsWithSeparator() throws {
		let errs = try validationErrors(UserUsernameData.self, #"{"username":".skyler"}"#)
		#expect(errs.contains("username must start with a letter or number"))
	}

	@Test
	func testUsername_EndsWithSeparator() throws {
		let errs = try validationErrors(UserUsernameData.self, #"{"username":"skyler."}"#)
		#expect(errs.contains(where: { $0.starts(with: "Username separator chars") }))
	}

	// MARK: - UserVerifyData

	@Test
	func testUserVerify_Valid6Char() throws {
		let errs = try validationErrors(UserVerifyData.self, #"{"verification":"abc123"}"#)
		#expect(errs == [])
	}

	@Test
	func testUserVerify_ValidWithSpace() throws {
		let errs = try validationErrors(UserVerifyData.self, #"{"verification":"abc 123"}"#)
		#expect(errs == [])
	}

	@Test
	func testUserVerify_SevenAlphanumeric_Fails() throws {
		let errs = try validationErrors(UserVerifyData.self, #"{"verification":"abc1234"}"#)
		#expect(errs.count == 1)
	}

	@Test
	func testUserVerify_TooShort_Fails() throws {
		let errs = try validationErrors(UserVerifyData.self, #"{"verification":"abc"}"#)
		#expect(errs.count == 1)
	}

	@Test
	func testUserVerify_TooLong_Fails() throws {
		let errs = try validationErrors(UserVerifyData.self, #"{"verification":"abc12345"}"#)
		#expect(errs.count == 1)
	}

	// MARK: - UserCreateData

	private func userCreateJSON(
		username: String = "skyler",
		password: String = "newpass1",
		verification: String? = nil
	) -> String {
		var fields = [
			#""username":"\#(username)""#,
			#""password":"\#(password)""#,
		]
		if let v = verification {
			fields.append(#""verification":"\#(v)""#)
		}
		return "{" + fields.joined(separator: ",") + "}"
	}

	@Test
	func testUserCreate_Valid_NoVerification() throws {
		#expect(try validationErrors(UserCreateData.self, userCreateJSON()) == [])
	}

	@Test
	func testUserCreate_Valid_WithVerification() throws {
		let json = userCreateJSON(verification: "abc123")
		#expect(try validationErrors(UserCreateData.self, json) == [])
	}

	@Test
	func testUserCreate_Valid_VerificationWithSpaces_NormalizedThenAccepted() throws {
		// "abc 123" → "abc123" after lowercased + space-strip; 6 alphanumeric → valid
		let json = userCreateJSON(verification: "abc 123")
		#expect(try validationErrors(UserCreateData.self, json) == [])
	}

	@Test
	func testUserCreate_PasswordTooShort() throws {
		let errs = try validationErrors(UserCreateData.self, userCreateJSON(password: "abc"))
		#expect(errs.contains(passwordLengthError))
	}

	@Test
	func testUserCreate_BadUsername_PropagatesUsernameValidations() throws {
		let errs = try validationErrors(UserCreateData.self, userCreateJSON(username: "x"))
		#expect(errs.contains("username has a 2 character minimum"))
	}

	@Test
	func testUserCreate_VerificationWrongLength_Fails() throws {
		let json = userCreateJSON(verification: "abc1234")
		let errs = try validationErrors(UserCreateData.self, json)
		#expect(errs.contains(where: { $0.contains("Malformed registration code") }))
	}

	@Test
	func testUserCreate_VerificationNonAlphanumeric_Fails() throws {
		let json = userCreateJSON(verification: "abc-12")
		let errs = try validationErrors(UserCreateData.self, json)
		#expect(errs.contains(where: { $0.contains("Malformed registration code") }))
	}

	// MARK: - UserUsernameLookupData

	private func usernameLookupJSON(registrationCode: String = "abc123", recoveryKey: String = "password1") -> String {
		#"{"registrationCode":"\#(registrationCode)","recoveryKey":"\#(recoveryKey)"}"#
	}

	@Test
	func testUsernameLookup_ValidPassword() throws {
		#expect(try validationErrors(UserUsernameLookupData.self, usernameLookupJSON()) == [])
	}

	@Test
	func testUsernameLookup_ValidRecoveryKey() throws {
		#expect(
			try validationErrors(UserUsernameLookupData.self, usernameLookupJSON(recoveryKey: "word word word")) ==
			[]
		)
	}

	@Test
	func testUsernameLookup_SpacedRegistrationCode_Accepted() throws {
		#expect(
			try validationErrors(UserUsernameLookupData.self, usernameLookupJSON(registrationCode: "abc 123")) ==
			[]
		)
	}

	@Test
	func testUsernameLookup_MalformedRegistrationCode() throws {
		let errs = try validationErrors(UserUsernameLookupData.self, usernameLookupJSON(registrationCode: "abc"))
		#expect(errs.contains(where: { $0.contains("Malformed registration code") }))
	}

	@Test
	func testUsernameLookup_RecoveryKeyTooShort() throws {
		let errs = try validationErrors(UserUsernameLookupData.self, usernameLookupJSON(recoveryKey: "abcde"))
		#expect(errs.contains("password/recovery code has a 6 character minimum"))
	}

	@Test
	func testUsernameLookup_RegistrationCodeAsBothFactors_Rejected() throws {
		let errs = try validationErrors(
			UserUsernameLookupData.self,
			usernameLookupJSON(registrationCode: "abc123", recoveryKey: "abc123")
		)
		#expect(errs.contains("recovery key cannot be a registration code; provide your password or recovery key"))
	}

	@Test
	func testUsernameLookup_DifferentRegistrationCodeAsSecondFactor_Rejected() throws {
		let errs = try validationErrors(
			UserUsernameLookupData.self,
			usernameLookupJSON(registrationCode: "abc123", recoveryKey: "xyz789")
		)
		#expect(errs.contains("recovery key cannot be a registration code; provide your password or recovery key"))
	}

	@Test
	func testUsernameLookup_SpacedRegistrationCodeAsSecondFactor_Rejected() throws {
		let errs = try validationErrors(
			UserUsernameLookupData.self,
			usernameLookupJSON(registrationCode: "abc123", recoveryKey: "ABC 123")
		)
		#expect(errs.contains("recovery key cannot be a registration code; provide your password or recovery key"))
	}

	// MARK: - User.storedVerificationValues

	@Test
	func testStoredVerificationValues_IncludesSpentAndUnspentForms() {
		#expect(User.storedVerificationValues(for: "AbC 123") == ["abc123", "*abc123"])
		#expect(User.storedVerificationValues(for: "*abc123") == ["abc123", "*abc123"])
	}
}
