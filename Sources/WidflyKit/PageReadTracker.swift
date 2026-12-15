import Foundation

public enum PollDecision: Equatable, Sendable {
    case keepPolling
    case succeed(SkyscannerPriceResult)
    case fail(SkyscannerScraperError)
}

/// Turns the statuses the price script reports on each poll into one decision.
///
/// Results load gradually, so "no match" must hold for a while before it is final.
/// A results page that loaded but shows nothing recognizable for too long probably
/// changed its layout, which is reported apart from a slow or failed load.
public struct PageReadTracker {
    private let interactive: Bool
    private let startedAt: Date
    private let overallTimeout: TimeInterval
    private let noMatchHold: TimeInterval
    private let notRecognizedAfter: TimeInterval

    private var targetLoadedAt: Date?
    private var lastBlockedAt: Date?
    private var noMatchSince: Date?

    public init(
        interactive: Bool,
        startedAt: Date,
        overallTimeout: TimeInterval,
        noMatchHold: TimeInterval = 8,
        notRecognizedAfter: TimeInterval = 30
    ) {
        self.interactive = interactive
        self.startedAt = startedAt
        self.overallTimeout = overallTimeout
        self.noMatchHold = noMatchHold
        self.notRecognizedAfter = notRecognizedAfter
    }

    /// Call when the search results page (not a captcha or the home page) finishes loading.
    public mutating func targetPageLoaded(at date: Date) {
        targetLoadedAt = date
    }

    public mutating func decide(_ status: PageReadStatus, at now: Date) -> PollDecision {
        if case .found(let result) = status {
            return .succeed(result)
        }
        if now.timeIntervalSince(startedAt) > overallTimeout {
            return .fail(.timedOut)
        }

        switch status {
        case .found:
            return .keepPolling
        case .blocked:
            noMatchSince = nil
            guard interactive else { return .fail(.captchaOrBlocked) }
            lastBlockedAt = now
            return .keepPolling
        case .noMatch(let reason):
            let since = noMatchSince ?? now
            noMatchSince = since
            guard now.timeIntervalSince(since) >= noMatchHold else { return .keepPolling }
            return .fail(reason == .baggageUnavailable ? .baggageFilterUnavailable : .priceNotFound)
        case .applyingBaggage:
            noMatchSince = nil
            return .keepPolling
        case .notReady:
            noMatchSince = nil
            guard let loadedAt = targetLoadedAt else { return .keepPolling }
            let clockStart = max(loadedAt, lastBlockedAt ?? loadedAt)
            return now.timeIntervalSince(clockStart) >= notRecognizedAfter ? .fail(.pageNotRecognized) : .keepPolling
        }
    }
}
