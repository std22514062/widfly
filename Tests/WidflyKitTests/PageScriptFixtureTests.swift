import XCTest
@testable import WidflyKit

/// Runs the real price script against small hand-written pages that copy the
/// structure it looks for on Skyscanner: one element per result card holding
/// times, a duration, an airline and a price.
@MainActor
final class PageScriptFixtureTests: XCTestCase {
    private var harness: PageScriptHarness!

    override func setUp() async throws {
        harness = PageScriptHarness()
    }

    // MARK: - Helpers

    private func card(
        departure: String = "07:00",
        arrival: String = "10:30",
        duration: String = "3 sa. 30 dk.",
        airline: String = "Pegasus Airlines",
        price: String = "₺3.139"
    ) -> String {
        """
        <div class="result">
          <span>\(departure)</span>
          <span>\(arrival)</span>
          <span>\(duration)</span>
          <span>\(airline)</span>
          <span>Aktarmasız</span>
          <span>\(price)</span>
        </div>
        """
    }

    private func page(_ body: String) -> String {
        "<!DOCTYPE html><html><body><main>\n\(body)\n</main></body></html>"
    }

    private func options(
        maxDurationMinutes: Int? = 480,
        departureTimeFilter: TimeFilter? = nil,
        baggage: BaggageSelection = .light
    ) -> SkyscannerSearchOptions {
        SkyscannerSearchOptions(
            maxDurationMinutes: maxDurationMinutes,
            departureTimeFilter: departureTimeFilter,
            baggage: baggage
        )
    }

    private func runScript(_ options: SkyscannerSearchOptions) async throws -> PageReadStatus {
        let script = SkyscannerWebScraper.extractPriceJavaScript(options: options)
        let json = try await harness.evaluate(script) as? String
        return SkyscannerPriceParser.parseStatus(json: json ?? "", fallbackCurrency: options.currency)
    }

    private let departure = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2027, month: 1, day: 20, hour: 12))!

    private func searchURL(_ options: SkyscannerSearchOptions) -> URL {
        SkyscannerURLBuilder.flightSearchURL(origin: "IST", destination: "AMS", departureDate: departure, options: options)
    }

    /// Loads the page at the address the app would open for `loadedAt` (default: the same options).
    private func status(
        of html: String,
        _ options: SkyscannerSearchOptions,
        loadedAt: SkyscannerSearchOptions? = nil
    ) async throws -> PageReadStatus {
        try await harness.load(html: html, baseURL: searchURL(loadedAt ?? options))
        return try await runScript(options)
    }

    private func foundResult(_ status: PageReadStatus, file: StaticString = #filePath, line: UInt = #line) -> SkyscannerPriceResult? {
        guard case .found(let result) = status else {
            XCTFail("Expected .found, got \(status)", file: file, line: line)
            return nil
        }
        return result
    }

    // MARK: - Tests

    func testMatchingCardIsFound() async throws {
        let status = try await status(of: page(card()), options())
        let result = foundResult(status)
        XCTAssertEqual(result?.amount, 3139)
        XCTAssertEqual(result?.departureTime, "07:00")
        XCTAssertEqual(result?.airlineName, "Pegasus Airlines")
    }

    func testCardsOverMaxDurationAreNoMatch() async throws {
        let html = page(card(duration: "9 sa. 0 dk.") + card(duration: "11 sa. 0 dk.", price: "₺2.800"))
        let status = try await status(of: html, options(maxDurationMinutes: 480))
        XCTAssertEqual(status, .noMatch(.filters))
    }

    func testDepartureWindowMissIsNoMatch() async throws {
        let status = try await status(of: page(card(departure: "07:00")), options(departureTimeFilter: .evening))
        XCTAssertEqual(status, .noMatch(.filters))
    }

    func testCheapestMatchingCardWins() async throws {
        let html = page(
            card(duration: "3 sa. 0 dk.", price: "₺12.450")
                + card(departure: "09:15", arrival: "13:15", duration: "4 sa. 0 dk.", price: "₺9.800")
        )
        let status = try await status(of: html, options())
        XCTAssertEqual(foundResult(status)?.amount, 9800)
    }

    func testBaggageInAddressIsAccepted() async throws {
        let both = options(baggage: BaggageSelection(includeCabinBag: true, includeCheckedBag: true))
        let status = try await status(of: page(card()), both)
        XCTAssertEqual(foundResult(status)?.amount, 3139)
    }

    func testBaggageMissingFromAddressIsNoMatch() async throws {
        let cabin = options(baggage: BaggageSelection(includeCabinBag: true))
        let status = try await status(of: page(card()), cabin, loadedAt: options())
        XCTAssertEqual(status, .noMatch(.baggageUnavailable))
    }

    func testPartialBaggageInAddressIsNoMatch() async throws {
        let both = options(baggage: BaggageSelection(includeCabinBag: true, includeCheckedBag: true))
        let cabinOnly = options(baggage: BaggageSelection(includeCabinBag: true))
        let status = try await status(of: page(card()), both, loadedAt: cabinOnly)
        XCTAssertEqual(status, .noMatch(.baggageUnavailable))
    }

    func testNoFlightsMessageIsNoMatch() async throws {
        let status = try await status(of: page("<p>Maalesef bu tarih için uçuş bulamadık</p>"), options())
        XCTAssertEqual(status, .noMatch(.noFlights))
    }

    func testCaptchaTextIsBlocked() async throws {
        let status = try await status(of: page("<p>Are you a person or a robot?</p>"), options())
        XCTAssertEqual(status, .blocked)
    }

    func testUnrelatedPageIsNotReady() async throws {
        let status = try await status(of: page("<p>Otel ₺2.500 gecelik</p>"), options())
        XCTAssertEqual(status, .notReady)
    }

    // MARK: - Snapshot

    func testSnapshotStripsScriptsAndKeepsCards() async throws {
        let html = page(
            card()
                + "<script>var secret = 1;</script>"
                + "<noscript>enable js</noscript>"
                + #"<iframe src="about:blank"></iframe>"#
        )
        let snapshot = try await harness.evaluate(SkyscannerWebScraper.snapshotJavaScript, onHTML: html) as? String

        let text = try XCTUnwrap(snapshot)
        XCTAssertTrue(text.hasPrefix("<!DOCTYPE html>"))
        XCTAssertTrue(text.contains("₺3.139"))
        XCTAssertFalse(text.contains("secret"))
        XCTAssertFalse(text.contains("<noscript"))
        XCTAssertFalse(text.contains("<iframe"))
    }
}
