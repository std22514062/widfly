import XCTest
@testable import WidflyKit

/// Runs the price script over every real page saved in `Tests/Fixtures/Captured/`.
///
/// Each `NAME.html` may have a `NAME.json` beside it, for example:
/// `{"maxDurationMinutes": 480, "cabinBag": false, "checkedBag": false,
///   "expectedStatus": "found", "expectedAmount": 3139}`. Every key is optional.
/// Without expectations, the page only has to be recognized (status is not notReady).
@MainActor
final class CapturedPageTests: XCTestCase {
    private struct Sidecar: Decodable {
        var maxDurationMinutes: Int?
        var cabinBag: Bool?
        var checkedBag: Bool?
        var expectedStatus: String?
        var expectedAmount: Decimal?
    }

    static var capturedDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/Captured", isDirectory: true)
    }

    func testCapturedPages() async throws {
        let directory = Self.capturedDirectory
        let pages = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0.hasSuffix(".html") }
            .sorted()
        let harness = PageScriptHarness()

        for name in pages {
            let pageURL = directory.appendingPathComponent(name)
            let sidecarURL = pageURL.deletingPathExtension().appendingPathExtension("json")
            let sidecar = try (try? Data(contentsOf: sidecarURL)).map { try JSONDecoder().decode(Sidecar.self, from: $0) }

            var options = SkyscannerSearchOptions(maxDurationMinutes: sidecar?.maxDurationMinutes)
            options.baggage = BaggageSelection(
                includeCabinBag: sidecar?.cabinBag ?? false,
                includeCheckedBag: sidecar?.checkedBag ?? false
            )

            // Load the page at the address the app would have opened for these options,
            // so the baggage check sees the same fare-attributes the live page had.
            let address = SkyscannerURLBuilder.flightSearchURL(
                origin: "IST",
                destination: "AMS",
                departureDate: Date(timeIntervalSince1970: 1_800_000_000),
                options: options
            )
            try await harness.load(html: String(contentsOf: pageURL, encoding: .utf8), baseURL: address)
            let json = try await harness.evaluate(SkyscannerWebScraper.extractPriceJavaScript(options: options)) as? String
            let status = SkyscannerPriceParser.parseStatus(json: json ?? "", fallbackCurrency: options.currency)

            XCTAssertNotEqual(status, .notReady, "\(name): page was not recognized")
            if let expected = sidecar?.expectedStatus {
                XCTAssertEqual(Self.name(of: status), expected, "\(name): unexpected status \(status)")
            }
            if let expectedAmount = sidecar?.expectedAmount {
                if case .found(let result) = status {
                    XCTAssertEqual(result.amount, expectedAmount, "\(name): wrong amount")
                } else {
                    XCTFail("\(name): expected amount \(expectedAmount), got \(status)")
                }
            }
        }
    }

    private static func name(of status: PageReadStatus) -> String {
        switch status {
        case .found: return "found"
        case .blocked: return "blocked"
        case .noMatch(let reason): return "noMatch.\(reason.rawValue)"
        case .notReady: return "notReady"
        }
    }
}
