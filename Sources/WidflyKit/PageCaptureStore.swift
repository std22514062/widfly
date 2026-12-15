import Foundation

/// Saves snapshots of results pages that couldn't be read, so they can be turned
/// into test fixtures. Keeps only the newest `limit` files.
public struct PageCaptureStore {
    public let directory: URL
    public let limit: Int

    public init(directory: URL, limit: Int = 10) {
        self.directory = directory
        self.limit = max(1, limit)
    }

    /// `Documents/Captures` in the app's container, visible in the Files app.
    public static func appDefault() -> PageCaptureStore? {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return nil
        }
        return PageCaptureStore(directory: documents.appendingPathComponent("Captures", isDirectory: true))
    }

    /// Only failures to read a loaded page are worth keeping; a captcha page or a
    /// network error says nothing about the page layout.
    public static func shouldCapture(_ error: Error) -> Bool {
        guard let error = error as? SkyscannerScraperError else { return false }
        switch error {
        case .pageNotRecognized, .priceNotFound, .baggageFilterUnavailable, .timedOut:
            return true
        case .webViewUnavailable, .navigationFailed, .captchaOrBlocked:
            return false
        }
    }

    /// Writes `html` as `yyyyMMdd-HHmmss-<label>.html` (UTC), then removes the oldest captures beyond the limit.
    @discardableResult
    public func save(html: String, label: String, at date: Date) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(Self.timestamp(date))-\(Self.sanitized(label)).html")
        try html.write(to: url, atomically: true, encoding: .utf8)
        try prune()
        return url
    }

    private func prune() throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".html") }
            .sorted()
        for name in names.dropLast(limit) {
            try FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }

    private static func sanitized(_ label: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        let kept = String(label.unicodeScalars.filter { allowed.contains($0) })
        return kept.isEmpty ? "page" : String(kept.prefix(60))
    }
}
