import XCTest
@testable import WidflyKit

final class PageCaptureStoreTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PageCaptureStoreTests-\(UUID().uuidString)")
            .appendingPathComponent("Captures")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
    }

    private func savedNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    func testSaveCreatesMissingDirectory() throws {
        let store = PageCaptureStore(directory: directory)
        let url = try store.save(html: "<p>x</p>", label: "IST-AMS-timedOut", at: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "<p>x</p>")
    }

    func testSaveKeepsOnlyNewestTen() throws {
        let store = PageCaptureStore(directory: directory, limit: 10)
        for minute in 0..<12 {
            try store.save(html: "<p>\(minute)</p>", label: "m\(minute)", at: Date(timeIntervalSince1970: TimeInterval(minute * 60)))
        }
        let names = try savedNames()
        XCTAssertEqual(names.count, 10)
        XCTAssertFalse(names.contains { $0.hasSuffix("-m0.html") })
        XCTAssertFalse(names.contains { $0.hasSuffix("-m1.html") })
        XCTAssertTrue(names.contains { $0.hasSuffix("-m11.html") })
    }

    func testLabelIsSanitized() throws {
        let store = PageCaptureStore(directory: directory)
        let url = try store.save(html: "", label: "IST/AMS ../x", at: Date(timeIntervalSince1970: 0))
        let stem = url.deletingPathExtension().lastPathComponent
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, directory.standardizedFileURL)
        XCTAssertTrue(stem.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-").contains($0) }, stem)
    }

    func testShouldCaptureOnlyReadingFailures() {
        XCTAssertTrue(PageCaptureStore.shouldCapture(SkyscannerScraperError.pageNotRecognized))
        XCTAssertTrue(PageCaptureStore.shouldCapture(SkyscannerScraperError.priceNotFound))
        XCTAssertTrue(PageCaptureStore.shouldCapture(SkyscannerScraperError.timedOut))
        XCTAssertTrue(PageCaptureStore.shouldCapture(SkyscannerScraperError.baggageFilterUnavailable))
        XCTAssertFalse(PageCaptureStore.shouldCapture(SkyscannerScraperError.captchaOrBlocked))
        XCTAssertFalse(PageCaptureStore.shouldCapture(SkyscannerScraperError.navigationFailed("offline")))
        XCTAssertFalse(PageCaptureStore.shouldCapture(CancellationError()))
    }
}
