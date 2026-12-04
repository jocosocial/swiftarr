import Testing
@testable import swiftarr

class DisabledFeaturesGroupTests {

	// MARK: - isFeatureDisabled

	@Test
	func testIsFeatureDisabled_EmptyGroup_ReturnsFalse() {
		let group = DisabledFeaturesGroup(value: [:])
		#expect(!group.isFeatureDisabled(.forums))
		#expect(!group.isFeatureDisabled(.forums, inApp: .swiftarr))
	}

	@Test
	func testIsFeatureDisabled_FeatureDisabledForAllApps_ReturnsTrue() {
		let group = DisabledFeaturesGroup(value: [.all: [.forums]])
		#expect(group.isFeatureDisabled(.forums))
		#expect(group.isFeatureDisabled(.forums, inApp: .swiftarr))
	}

	@Test
	func testIsFeatureDisabled_AllFeaturesDisabledForAllApps_ReturnsTrue() {
		let group = DisabledFeaturesGroup(value: [.all: [.all]])
		#expect(group.isFeatureDisabled(.forums))
		#expect(group.isFeatureDisabled(.seamail, inApp: .tricordarr))
	}

	@Test
	func testIsFeatureDisabled_FeatureDisabledForSpecificApp_ReturnsTrueForThatApp() {
		let group = DisabledFeaturesGroup(value: [.swiftarr: [.forums]])
		#expect(group.isFeatureDisabled(.forums, inApp: .swiftarr))
	}

	@Test
	func testIsFeatureDisabled_FeatureDisabledForSpecificApp_ReturnsFalseForOtherApp() {
		let group = DisabledFeaturesGroup(value: [.swiftarr: [.forums]])
		#expect(!group.isFeatureDisabled(.forums, inApp: .tricordarr))
	}

	@Test
	func testIsFeatureDisabled_FeatureDisabledForApp_ReturnsFalseWhenNoAppGiven() {
		// Per-app disables don't apply when the caller didn't specify which app they're asking about.
		let group = DisabledFeaturesGroup(value: [.swiftarr: [.forums]])
		#expect(!group.isFeatureDisabled(.forums))
	}

	@Test
	func testIsFeatureDisabled_AllFeaturesDisabledForSpecificApp_ReturnsTrueForThatApp() {
		let group = DisabledFeaturesGroup(value: [.swiftarr: [.all]])
		#expect(group.isFeatureDisabled(.forums, inApp: .swiftarr))
		#expect(group.isFeatureDisabled(.seamail, inApp: .swiftarr))
	}

	@Test
	func testIsFeatureDisabled_DifferentFeatureNotInDisabledList_ReturnsFalse() {
		let group = DisabledFeaturesGroup(value: [.all: [.forums]])
		#expect(!group.isFeatureDisabled(.seamail))
	}

	// MARK: - buildDisabledFeatureArray

	@Test
	func testBuildDisabledFeatureArray_EmptyGroup_ReturnsEmptyArray() {
		let group = DisabledFeaturesGroup(value: [:])
		#expect(group.buildDisabledFeatureArray().count == 0)
	}

	@Test
	func testBuildDisabledFeatureArray_FlattensAppFeaturePairs() {
		let group = DisabledFeaturesGroup(value: [
			.swiftarr: [.forums, .seamail],
			.tricordarr: [.schedule],
		])
		let array = group.buildDisabledFeatureArray()
		#expect(array.count == 3)
		// Order is non-deterministic since Set iteration order is unspecified — assert as a set.
		let pairs = Set(array.map { "\($0.appName.rawValue):\($0.featureName.rawValue)" })
		#expect(pairs == [
			"swiftarr:forums",
			"swiftarr:seamail",
			"tricordarr:schedule",
		])
	}
}
