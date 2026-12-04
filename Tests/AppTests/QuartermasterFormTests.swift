import Foundation
import Vapor
import Testing
@testable import swiftarr

// Tests for Quartermaster Phase 4: the Site (Leaf/HTML) layer's Add Item(s)/Edit Item form -> API DTO
// mapping, plus the small tab/filter parsing helpers. Pure Swift -- no DB or network required, matching
// QuartermasterValidationTests (Phase 2).
class QuartermasterFormTests {

	private static let nameSlots: [WritableKeyPath<QuartermasterFormContent, String?>] = [
		\.itemName0, \.itemName1, \.itemName2, \.itemName3, \.itemName4,
		\.itemName5, \.itemName6, \.itemName7, \.itemName8, \.itemName9,
	]
	private static let descriptionSlots: [WritableKeyPath<QuartermasterFormContent, String?>] = [
		\.itemDescription0, \.itemDescription1, \.itemDescription2, \.itemDescription3, \.itemDescription4,
		\.itemDescription5, \.itemDescription6, \.itemDescription7, \.itemDescription8, \.itemDescription9,
	]
	private static let imageSlots: [WritableKeyPath<QuartermasterFormContent, Data?>] = [
		\.itemImage0, \.itemImage1, \.itemImage2, \.itemImage3, \.itemImage4,
		\.itemImage5, \.itemImage6, \.itemImage7, \.itemImage8, \.itemImage9,
	]

	// Builds a form from parallel row arrays, spreading them across the discrete itemNameN /
	// itemDescriptionN / itemImageN slots the way the real multipart form does (see
	// QuartermasterFormContent's doc comment for why these aren't array-typed fields).
	private func makeForm(
		category: String = "have",
		location: String? = "Deck 5",
		hideOwnerName: String? = nil,
		names: [String?],
		descriptions: [String?]? = nil,
		images: [Data?]? = nil,
		currentItemImage: String? = nil,
		removeItemImage: String? = nil
	) -> QuartermasterFormContent {
		var form = QuartermasterFormContent(
			category: category,
			location: location,
			hideOwnerName: hideOwnerName,
			currentItemImage: currentItemImage,
			removeItemImage: removeItemImage
		)
		for (index, name) in names.enumerated() {
			form[keyPath: Self.nameSlots[index]] = name
		}
		if let descriptions {
			for (index, desc) in descriptions.enumerated() {
				form[keyPath: Self.descriptionSlots[index]] = desc
			}
		}
		if let images {
			for (index, data) in images.enumerated() {
				form[keyPath: Self.imageSlots[index]] = data
			}
		}
		return form
	}

	// MARK: - buildItemEntries

	@Test
	func testBuildItemEntries_ZipsNamesAndDescriptions() throws {
		let form = makeForm(names: ["Widget", "Gadget"], descriptions: ["First", "Second"])
		let entries = try form.buildItemEntries()
		#expect(entries.count == 2)
		#expect(entries[0].itemName == "Widget")
		#expect(entries[0].itemDescription == "First")
		#expect(entries[1].itemName == "Gadget")
		#expect(entries[1].itemDescription == "Second")
	}

	@Test
	func testBuildItemEntries_DropsBlankNameRows() throws {
		let form = makeForm(names: ["Widget", "  ", "Gadget"], descriptions: ["a", "b", "c"])
		let entries = try form.buildItemEntries()
		#expect(entries.map { $0.itemName } == ["Widget", "Gadget"])
	}

	@Test
	func testBuildItemEntries_AllBlankNames_Throws() throws {
		let form = makeForm(names: ["", "   ", ""])
		let abort = try #require(throws: Abort.self) { try form.buildItemEntries() }
		#expect(abort.status == .badRequest)
	}

	@Test
	func testBuildItemEntries_BlankDescription_BecomesNil() throws {
		let form = makeForm(names: ["Widget"], descriptions: ["   "])
		let entries = try form.buildItemEntries()
		#expect(entries[0].itemDescription == nil)
	}

	@Test
	func testBuildItemEntries_UnsetDescriptionSlot_TreatedAsBlank() throws {
		// itemDescription1 is left nil, the way a row whose description field the browser omitted
		// (or a freshly-cloned row nobody touched) would submit it.
		let form = makeForm(names: ["Widget", "Gadget"], descriptions: ["Only one"])
		let entries = try form.buildItemEntries()
		#expect(entries[0].itemDescription == "Only one")
		#expect(entries[1].itemDescription == nil)
	}

	@Test
	func testBuildItemEntries_TrimsWhitespace() throws {
		let form = makeForm(names: ["  Widget  "], descriptions: ["  Has spaces  "])
		let entries = try form.buildItemEntries()
		#expect(entries[0].itemName == "Widget")
		#expect(entries[0].itemDescription == "Has spaces")
	}

	@Test
	func testBuildItemEntries_10Rows_Succeeds() throws {
		let names: [String?] = (1...10).map { "Item \($0)" }
		let form = makeForm(names: names)
		let entries = try form.buildItemEntries()
		#expect(entries.count == 10)
	}

	// MARK: - buildItemEntries — images

	@Test
	func testBuildItemEntries_NewImageData_SetsEntryImage() throws {
		let imageBytes = Data([0x01, 0x02, 0x03])
		let form = makeForm(names: ["Widget"], images: [imageBytes])
		let entries = try form.buildItemEntries()
		#expect(entries[0].image?.image == imageBytes)
		#expect(entries[0].image?.filename == nil)
	}

	@Test
	func testBuildItemEntries_EmptyImageData_LeavesEntryImageNil() throws {
		let form = makeForm(names: ["Widget"], images: [Data()])
		let entries = try form.buildItemEntries()
		#expect(entries[0].image == nil)
	}

	@Test
	func testBuildItemEntries_UnsetImageSlot_TreatedAsNoImage() throws {
		// Row 1's itemImage1 slot is left nil, the way a row with no file chosen submits it.
		let form = makeForm(names: ["Widget", "Gadget"], descriptions: ["", ""], images: [Data([0x01])])
		let entries = try form.buildItemEntries()
		#expect(entries[0].image != nil)
		#expect(entries[1].image == nil)
	}

	// MARK: - buildCreateData (Add Item(s) -- batch create)

	@Test
	func testBuildCreateData_HappyPath() throws {
		let form = makeForm(category: "need", location: "  Deck 9  ", hideOwnerName: "on", names: ["Widget"])
		let data = try form.buildCreateData()
		#expect(data.category == .need)
		#expect(data.location == "Deck 9")
		#expect(data.hideOwnerName)
		#expect(data.items.count == 1)
	}

	@Test
	func testBuildCreateData_EmptyLocationAndNoHide_BecomesNilFalse() throws {
		let form = makeForm(location: "", hideOwnerName: nil, names: ["Widget"])
		let data = try form.buildCreateData()
		#expect(data.location == nil)
		#expect(!data.hideOwnerName)
	}

	@Test
	func testBuildCreateData_InvalidCategory_Throws() throws {
		let form = makeForm(category: "bogus", names: ["Widget"])
		let error = try #require(throws: Abort.self) { try form.buildCreateData() }
		#expect(error.status == .badRequest)
	}

	@Test
	func testBuildCreateData_AllBlankNames_Throws() {
		let form = makeForm(names: [""])
		#expect(throws: (any Error).self) { try form.buildCreateData() }
	}

	@Test
	func testBuildCreateData_10Rows_Succeeds() throws {
		let names: [String?] = (1...10).map { "Item \($0)" }
		let form = makeForm(names: names)
		let data = try form.buildCreateData()
		#expect(data.items.count == 10)
	}

	// MARK: - buildContentData (Edit Item -- single-item update, row 0 only)

	@Test
	func testBuildContentData_TakesOnlyFirstRow() throws {
		let form = makeForm(names: ["Widget", "Gadget"], descriptions: ["First", "Second"])
		let data = try form.buildContentData()
		#expect(data.itemName == "Widget")
		#expect(data.itemDescription == "First")
	}

	@Test
	func testBuildContentData_SkipsLeadingBlankRow() throws {
		// If row 0's name were somehow blank, buildItemEntries drops it, so row 1 becomes "first".
		let form = makeForm(names: ["   ", "Gadget"], descriptions: ["", "Second"])
		let data = try form.buildContentData()
		#expect(data.itemName == "Gadget")
	}

	@Test
	func testBuildContentData_BlankName_Throws() {
		let form = makeForm(names: [""])
		#expect(throws: (any Error).self) { try form.buildCreateData() }
	}

	// MARK: - buildContentData — image reconciliation

	@Test
	func testBuildContentData_NoNewFileNoRemove_KeepsExistingImage() throws {
		let form = makeForm(names: ["Widget"], currentItemImage: "existing.jpg")
		let data = try form.buildContentData()
		#expect(data.image?.filename == "existing.jpg")
		#expect(data.image?.image == nil)
	}

	@Test
	func testBuildContentData_NewFile_ReplacesExistingImage() throws {
		let imageBytes = Data([0x01, 0x02])
		let form = makeForm(names: ["Widget"], images: [imageBytes], currentItemImage: "existing.jpg")
		let data = try form.buildContentData()
		#expect(data.image?.image == imageBytes)
	}

	@Test
	func testBuildContentData_RemoveChecked_ClearsImage() throws {
		let form = makeForm(names: ["Widget"], currentItemImage: "existing.jpg", removeItemImage: "on")
		let data = try form.buildContentData()
		#expect(data.image == nil)
	}

	@Test
	func testBuildContentData_RemoveCheckedButNewFileChosen_NewFileWins() throws {
		let imageBytes = Data([0x01, 0x02])
		let form = makeForm(
			names: ["Widget"], images: [imageBytes], currentItemImage: "existing.jpg", removeItemImage: "on"
		)
		let data = try form.buildContentData()
		#expect(data.image?.image == imageBytes)
	}

	@Test
	func testBuildContentData_NoExistingNoNewImage_ImageIsNil() throws {
		let form = makeForm(names: ["Widget"])
		let data = try form.buildContentData()
		#expect(data.image == nil)
	}

	// MARK: - Form -> DTO -> server validation (oversized fields must not bypass the HTML form's
	// client-side-only `maxlength` attributes)

	// `buildCreateData()`/`buildContentData()` just map form fields onto the DTOs -- they don't
	// enforce length limits themselves. The real enforcement happens when the site controller
	// JSON-encodes that DTO and sends it to the API, whose ValidatingJSONDecoder decodes it (see
	// QuartermasterValidationTests in QuartermasterControllerTests.swift). This encodes the built
	// DTO the same way and runs it back through that same decoder, to prove a name/description that
	// only bypasses the browser's `maxlength="100"`/`maxlength="2048"` (e.g. via devtools or a raw
	// HTTP client hitting the site route directly) still gets rejected once it reaches validation.
	private func validationErrors<T: Decodable>(_ type: T.Type, encoding value: some Encodable) throws -> [String] {
		let data = try JSONEncoder().encode(value)
		let result = try ValidatingJSONDecoder().validate(type, from: data)
		return result?.validationFailures.map { $0.errorString } ?? []
	}

	@Test
	func testBuildCreateData_OversizedItemName_FailsServerValidation() throws {
		let name = String(repeating: "a", count: 101)
		let form = makeForm(names: [name])
		let data = try form.buildCreateData()
		let abort = try #require(throws: Abort.self) {try validationErrors(QuartermasterCreateData.self, encoding: data) }
		#expect(abort.status == .badRequest)
		#expect(abort.reason.contains("100 character limit"))
	}

	@Test
	func testBuildCreateData_OversizedItemDescription_FailsServerValidation() throws {
		let desc = String(repeating: "a", count: 2600)
		let form = makeForm(names: ["Widget"], descriptions: [desc])
		let data = try form.buildCreateData()
		let abort = try #require(throws: Abort.self) { try validationErrors(QuartermasterCreateData.self, encoding: data) }
		#expect(abort.status == .badRequest)
		#expect(abort.reason.contains("2048 character limit"))
	}

	@Test
	func testBuildContentData_OversizedItemName_FailsServerValidation() throws {
		let name = String(repeating: "a", count: 101)
		let form = makeForm(names: [name])
		let data = try form.buildContentData()
		let errs = try validationErrors(QuartermasterContentData.self, encoding: data)
		#expect(errs.contains("itemName field has a 100 character limit"))
	}

	@Test
	func testBuildContentData_OversizedItemDescription_FailsServerValidation() throws {
		let desc = String(repeating: "a", count: 2600)
		let form = makeForm(names: ["Widget"], descriptions: [desc])
		let data = try form.buildContentData()
		let errs = try validationErrors(QuartermasterContentData.self, encoding: data)
		#expect(errs.first(where: { $0.contains("2048 character limit") }) != nil)
	}

	// MARK: - QMTab / Owned category filter parsing

	@Test
	func testQMTab_ParsesKnownValues() {
		#expect(QuartermasterListPageContext.QMTab(rawValue: "about") == .about)
		#expect(QuartermasterListPageContext.QMTab(rawValue: "have") == .have)
		#expect(QuartermasterListPageContext.QMTab(rawValue: "need") == .need)
		#expect(QuartermasterListPageContext.QMTab(rawValue: "owned") == .owned)
	}

	@Test
	func testQMTab_UnknownValue_ReturnsNil() {
		#expect(QuartermasterListPageContext.QMTab(rawValue: "bogus") == nil)
	}

	@Test
	func testOwnedCategorySelection_NilRequestedCategory_DefaultsToAll() {
		#expect(QuartermasterListPageContext.categorySelection(from: nil) == "all")
	}

	@Test
	func testOwnedCategorySelection_ExplicitCategory_PassesThrough() {
		#expect(QuartermasterListPageContext.categorySelection(from: "have") == "have")
		#expect(QuartermasterListPageContext.categorySelection(from: "need") == "need")
	}
}
