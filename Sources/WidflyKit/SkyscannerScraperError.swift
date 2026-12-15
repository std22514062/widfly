import Foundation

public enum SkyscannerScraperError: LocalizedError, Equatable {
    case webViewUnavailable
    case navigationFailed(String)
    case captchaOrBlocked
    case priceNotFound
    case baggageFilterUnavailable
    case pageNotRecognized
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .webViewUnavailable:
            #if canImport(WebKit)
            return "Web view could not start."
            #else
            return "WebKit is not available on this platform."
            #endif
        case .navigationFailed(let detail):
            return "Page failed to load: \(detail)"
        case .captchaOrBlocked:
            return "Skyscanner blocked access (captcha). Open the app and try again, or wait a few minutes."
        case .priceNotFound:
            return "No flights match your filters for this route."
        case .baggageFilterUnavailable:
            return "Couldn't apply your baggage choice on Skyscanner, so no price was saved."
        case .pageNotRecognized:
            return "Couldn't read the results page. Skyscanner may have changed it."
        case .timedOut:
            return "Timed out while loading the price."
        }
    }
}
