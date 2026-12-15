import XCTest

@MainActor
final class PageScriptHarnessTests: XCTestCase {
    func testEvaluatesScriptAgainstLoadedHTML() async throws {
        let harness = PageScriptHarness()
        let result = try await harness.evaluate(
            "document.getElementById('x').textContent",
            onHTML: #"<p id="x">42</p>"#
        )
        XCTAssertEqual(result as? String, "42")
    }
}
