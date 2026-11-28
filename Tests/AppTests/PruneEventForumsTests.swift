import FluentPostgresDriver
import XCTVapor

@testable import swiftarr

// Regression test for issue #676: errors from the category-count saves must propagate out of the
// prune command instead of being swallowed by the task group.
final class PruneEventForumsTests: XCTestCase, SwiftarrBaseTest {

	func testUpdateCategoryCountsPropagatesSaveFailure() async throws {
		try await withApp { app in
			let suffix = UUID().uuidString.prefix(8)
			let category = swiftarr.Category(title: "Prune Fixture \(suffix)", purpose: "test fixture", isEventCategory: true)
			try await category.save(on: app.db)

			let sql = app.db as! SQLDatabase
			try await sql.raw(
				"""
				CREATE FUNCTION prune_test_fail() RETURNS trigger AS $$
				BEGIN RAISE EXCEPTION 'forced category save failure'; END;
				$$ LANGUAGE plpgsql
				"""
			).run()
			try await sql.raw(
				"CREATE TRIGGER prune_test_fail BEFORE UPDATE ON category FOR EACH ROW EXECUTE FUNCTION prune_test_fail()"
			).run()

			do {
				try await PruneEventForumsCommand().updateCategoryCounts(on: app)
				XCTFail("a failed category save should make the command throw")
			}
			catch {}

			try await sql.raw("DROP TRIGGER prune_test_fail ON category").run()
			try await sql.raw("DROP FUNCTION prune_test_fail()").run()
			try await category.delete(force: true, on: app.db)
		}
	}
}
