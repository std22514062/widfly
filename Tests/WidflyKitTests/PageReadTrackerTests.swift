import XCTest
@testable import WidflyKit

final class PageReadTrackerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 0)
    private let result = SkyscannerPriceResult(amount: 3139, currency: "TRY")

    private func at(_ seconds: TimeInterval) -> Date {
        t0.addingTimeInterval(seconds)
    }

    private func tracker(interactive: Bool = true, overallTimeout: TimeInterval = 120) -> PageReadTracker {
        PageReadTracker(interactive: interactive, startedAt: t0, overallTimeout: overallTimeout)
    }

    func testFoundSucceedsImmediately() {
        var tracker = tracker()
        XCTAssertEqual(tracker.decide(.found(result), at: at(2)), .succeed(result))
    }

    func testNoMatchWaitsForHold() {
        var tracker = tracker()
        XCTAssertEqual(tracker.decide(.noMatch(.filters), at: at(2)), .keepPolling)
        XCTAssertEqual(tracker.decide(.noMatch(.filters), at: at(6)), .keepPolling)
        XCTAssertEqual(tracker.decide(.noMatch(.filters), at: at(10)), .fail(.priceNotFound))
    }

    func testLateMatchingResultWins() {
        var tracker = tracker()
        XCTAssertEqual(tracker.decide(.noMatch(.filters), at: at(2)), .keepPolling)
        XCTAssertEqual(tracker.decide(.found(result), at: at(7)), .succeed(result))
    }

    func testNoMatchClockRestartsAfterOtherStatus() {
        var tracker = tracker()
        XCTAssertEqual(tracker.decide(.noMatch(.filters), at: at(2)), .keepPolling)
        XCTAssertEqual(tracker.decide(.applyingBaggage, at: at(6)), .keepPolling)
        XCTAssertEqual(tracker.decide(.noMatch(.filters), at: at(8)), .keepPolling)
        XCTAssertEqual(tracker.decide(.noMatch(.filters), at: at(12)), .keepPolling)
        XCTAssertEqual(tracker.decide(.noMatch(.filters), at: at(16)), .fail(.priceNotFound))
    }

    func testNotReadyBeforePageLoadNeverFailsAsUnrecognized() {
        var tracker = tracker()
        XCTAssertEqual(tracker.decide(.notReady, at: at(60)), .keepPolling)
        XCTAssertEqual(tracker.decide(.notReady, at: at(119)), .keepPolling)
        XCTAssertEqual(tracker.decide(.notReady, at: at(121)), .fail(.timedOut))
    }

    func testNotReadyThirtySecondsAfterLoadIsUnrecognized() {
        var tracker = tracker()
        tracker.targetPageLoaded(at: at(5))
        XCTAssertEqual(tracker.decide(.notReady, at: at(34)), .keepPolling)
        XCTAssertEqual(tracker.decide(.notReady, at: at(36)), .fail(.pageNotRecognized))
    }

    func testCaptchaPausesUnrecognizedClock() {
        var tracker = tracker(interactive: true)
        tracker.targetPageLoaded(at: at(5))
        for second in stride(from: 6.0, through: 60.0, by: 2.0) {
            XCTAssertEqual(tracker.decide(.blocked, at: at(second)), .keepPolling)
        }
        XCTAssertEqual(tracker.decide(.notReady, at: at(80)), .keepPolling)
        XCTAssertEqual(tracker.decide(.notReady, at: at(91)), .fail(.pageNotRecognized))
    }

    func testHeadlessCaptchaFailsImmediately() {
        var tracker = tracker(interactive: false, overallTimeout: 45)
        XCTAssertEqual(tracker.decide(.blocked, at: at(3)), .fail(.captchaOrBlocked))
    }

    func testPageNotRecognizedMessage() {
        XCTAssertEqual(
            SkyscannerScraperError.pageNotRecognized.errorDescription,
            "Couldn't read the results page. Skyscanner may have changed it."
        )
    }

    func testMissingBaggageFilterFailsWithItsOwnError() {
        var tracker = tracker()
        XCTAssertEqual(tracker.decide(.noMatch(.baggageUnavailable), at: at(2)), .keepPolling)
        XCTAssertEqual(tracker.decide(.noMatch(.baggageUnavailable), at: at(10)), .fail(.baggageFilterUnavailable))
    }

    func testBaggageFilterUnavailableMessage() {
        XCTAssertEqual(
            SkyscannerScraperError.baggageFilterUnavailable.errorDescription,
            "Couldn't apply your baggage choice on Skyscanner, so no price was saved."
        )
    }
}
