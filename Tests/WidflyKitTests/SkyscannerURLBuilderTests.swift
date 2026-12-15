import XCTest
@testable import WidflyKit

final class SkyscannerURLBuilderTests: XCTestCase {
    private let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2027, month: 1, day: 20, hour: 12))!

    private func fareAttributes(_ baggage: BaggageSelection) -> String? {
        let url = SkyscannerURLBuilder.flightSearchURL(
            origin: "IST",
            destination: "AMS",
            departureDate: date,
            options: SkyscannerSearchOptions(baggage: baggage)
        )
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return items.first { $0.name == "fare-attributes" }?.value
    }

    func testLightBaggageAddsNoFareAttributes() {
        XCTAssertNil(fareAttributes(.light))
    }

    func testCabinBagAddsFareAttribute() {
        XCTAssertEqual(fareAttributes(BaggageSelection(includeCabinBag: true)), "cabin-bag")
    }

    func testCheckedBagAddsFareAttribute() {
        XCTAssertEqual(fareAttributes(BaggageSelection(includeCheckedBag: true)), "checked-bag")
    }

    func testBothBagsAddBothFareAttributes() {
        XCTAssertEqual(
            fareAttributes(BaggageSelection(includeCabinBag: true, includeCheckedBag: true)),
            "checked-bag,cabin-bag"
        )
    }
}
