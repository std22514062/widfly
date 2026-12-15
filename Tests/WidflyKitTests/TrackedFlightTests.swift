import XCTest
@testable import WidflyKit

final class TrackedFlightTests: XCTestCase {
    private let calendar = Calendar.current

    /// 2030-06-15 at noon, so small time shifts stay on the same day.
    private var departure: Date {
        calendar.date(from: DateComponents(year: 2030, month: 6, day: 15, hour: 12))!
    }

    private func makeFetchedFlight() -> TrackedFlight {
        var flight = TrackedFlight(
            origin: "IST",
            destination: "AMS",
            departureDate: departure,
            lastPrice: 5000,
            maxDurationMinutes: 300,
            departureTimeFilter: .morning,
            baggage: .light
        )
        flight.applyFetchedPrice(
            4500,
            currency: "TRY",
            bookingURL: "https://www.skyscanner.com.tr/transport/flights/ist/ams/300615/config/x",
            departureTime: "04:55",
            arrivalTime: "08:10",
            durationMinutes: 255,
            stopsSummary: "Direct",
            airlineName: "Example Air"
        )
        flight.applyError("Timed out")
        return flight
    }

    /// Saves an edit of `makeFetchedFlight()` that changes only the arguments passed in.
    private func edit(
        _ flight: inout TrackedFlight,
        origin: String = "IST",
        destination: String = "AMS",
        departureDate: Date? = nil,
        maxDurationMinutes: Int? = 300,
        baggage: BaggageSelection = .light
    ) {
        flight.updateSearch(
            origin: origin,
            destination: destination,
            departureDate: departureDate ?? departure,
            maxDurationMinutes: maxDurationMinutes,
            baggage: baggage
        )
    }

    private func assertNoFetchedResult(_ flight: TrackedFlight, line: UInt = #line) {
        XCTAssertNil(flight.lastPrice, line: line)
        XCTAssertNil(flight.previousPrice, line: line)
        XCTAssertNil(flight.lastUpdated, line: line)
        XCTAssertNil(flight.lastError, line: line)
        XCTAssertNil(flight.bookingURL, line: line)
        XCTAssertNil(flight.departureTime, line: line)
        XCTAssertNil(flight.arrivalTime, line: line)
        XCTAssertNil(flight.durationMinutes, line: line)
        XCTAssertNil(flight.stopsSummary, line: line)
        XCTAssertNil(flight.airlineName, line: line)
    }

    func testChangingDestinationClearsFetchedResult() {
        var flight = makeFetchedFlight()
        edit(&flight, destination: "JFK")
        XCTAssertEqual(flight.destination, "JFK")
        assertNoFetchedResult(flight)
    }

    func testChangingOriginClearsFetchedResult() {
        var flight = makeFetchedFlight()
        edit(&flight, origin: "SAW")
        XCTAssertEqual(flight.origin, "SAW")
        assertNoFetchedResult(flight)
    }

    func testChangingDepartureDayClearsFetchedResult() {
        var flight = makeFetchedFlight()
        let nextDay = calendar.date(byAdding: .day, value: 1, to: departure)!
        edit(&flight, departureDate: nextDay)
        XCTAssertEqual(flight.departureDate, nextDay)
        assertNoFetchedResult(flight)
    }

    func testFirstFetchAfterRouteChangeReportsNoPriceDelta() {
        var flight = makeFetchedFlight()
        edit(&flight, destination: "JFK")
        flight.applyFetchedPrice(20_000, currency: "TRY")
        XCTAssertNil(flight.priceDelta)
    }

    func testRouteChangeKeepsIdentityAndFilters() {
        let original = makeFetchedFlight()
        var flight = original
        edit(&flight, destination: "JFK")
        XCTAssertEqual(flight.id, original.id)
        XCTAssertEqual(flight.currencyCode, original.currencyCode)
        XCTAssertEqual(flight.maxDurationMinutes, original.maxDurationMinutes)
        XCTAssertEqual(flight.departureTimeFilter, original.departureTimeFilter)
        XCTAssertEqual(flight.baggage, original.baggage)
    }

    func testUnchangedSearchKeepsFetchedResult() {
        let original = makeFetchedFlight()
        var flight = original
        let laterSameDay = calendar.date(byAdding: .hour, value: 2, to: departure)!
        edit(&flight, departureDate: laterSameDay)
        XCTAssertEqual(flight.lastPrice, original.lastPrice)
        XCTAssertEqual(flight.previousPrice, original.previousPrice)
        XCTAssertEqual(flight.bookingURL, original.bookingURL)
        XCTAssertEqual(flight.airlineName, original.airlineName)
    }

    func testChangingMaxDurationClearsFetchedResult() {
        var flight = makeFetchedFlight()
        edit(&flight, maxDurationMinutes: 480)
        XCTAssertEqual(flight.maxDurationMinutes, 480)
        assertNoFetchedResult(flight)
    }

    func testRemovingMaxDurationClearsFetchedResult() {
        var flight = makeFetchedFlight()
        edit(&flight, maxDurationMinutes: nil)
        XCTAssertNil(flight.maxDurationMinutes)
        assertNoFetchedResult(flight)
    }

    func testChangingBaggageClearsFetchedResult() {
        var flight = makeFetchedFlight()
        let cabin = BaggageSelection(includeCabinBag: true)
        edit(&flight, baggage: cabin)
        XCTAssertEqual(flight.baggage, cabin)
        assertNoFetchedResult(flight)
    }

    /// Routes saved before the baggage filter existed have no value, which means light.
    func testSavingMissingBaggageAsLightKeepsFetchedResult() {
        var flight = makeFetchedFlight()
        flight.baggage = nil
        edit(&flight, baggage: .light)
        XCTAssertEqual(flight.lastPrice, 4500)
    }
}
