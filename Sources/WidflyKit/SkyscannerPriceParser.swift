import Foundation

public struct SkyscannerPriceResult: Equatable, Sendable {
    public var amount: Decimal
    public var currency: String
    public var bookingURL: String?
    public var departureTime: String?
    public var arrivalTime: String?
    public var durationMinutes: Int?
    public var stopsSummary: String?
    public var airlineName: String?

    public init(
        amount: Decimal,
        currency: String,
        bookingURL: String? = nil,
        departureTime: String? = nil,
        arrivalTime: String? = nil,
        durationMinutes: Int? = nil,
        stopsSummary: String? = nil,
        airlineName: String? = nil
    ) {
        self.amount = amount
        self.currency = currency
        self.bookingURL = bookingURL
        self.departureTime = departureTime
        self.arrivalTime = arrivalTime
        self.durationMinutes = durationMinutes
        self.stopsSummary = stopsSummary
        self.airlineName = airlineName
    }
}

/// What the price script saw on the page during one poll.
public enum PageReadStatus: Equatable, Sendable {
    /// A result card matched the route's filters.
    case found(SkyscannerPriceResult)
    /// A captcha or bot check is showing.
    case blocked
    /// The results are there, but none can be used.
    case noMatch(NoMatchReason)
    /// The script just clicked a baggage filter; results will reload.
    case applyingBaggage
    /// No result cards are recognizable yet.
    case notReady
}

public enum NoMatchReason: String, Equatable, Sendable {
    /// Results exist, but none matches the duration or time filters.
    case filters
    /// The page says there are no flights.
    case noFlights
    /// The route asks for baggage, but the page has no matching baggage filter.
    case baggageUnavailable
}

public enum SkyscannerPriceParser {
    /// Reads the JSON the price script returns. Unknown or malformed input means not ready.
    public static func parseStatus(json: String, fallbackCurrency: String = "TRY") -> PageReadStatus {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .notReady
        }
        switch object["status"] as? String {
        case "found":
            return parse(json: json, fallbackCurrency: fallbackCurrency).map(PageReadStatus.found) ?? .notReady
        case "blocked":
            return .blocked
        case "applyingBaggage":
            return .applyingBaggage
        case "noMatch":
            let reason = (object["reason"] as? String).flatMap(NoMatchReason.init(rawValue:)) ?? .filters
            return .noMatch(reason)
        default:
            return .notReady
        }
    }

    /// Parses JSON returned from in-page JavaScript extraction.
    public static func parse(json: String, fallbackCurrency: String = "TRY") -> SkyscannerPriceResult? {
        guard let data = json.data(using: .utf8) else { return nil }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let found = object["found"] as? Bool, !found { return nil }

        if let amount = decimal(from: object["amount"]) {
            let currency = (object["currency"] as? String) ?? fallbackCurrency
            let rawBookingURL = nonEmptyString(from: object["bookingURL"])
            let validatedBookingURL: String? = rawBookingURL.flatMap { raw in
                guard let url = URL(string: raw),
                      SkyscannerBookingURL.isAllowedSkyscannerURL(url) else {
                    return nil
                }
                return raw
            }
            return SkyscannerPriceResult(
                amount: amount,
                currency: currency,
                bookingURL: validatedBookingURL,
                departureTime: nonEmptyString(from: object["departureTime"]),
                arrivalTime: nonEmptyString(from: object["arrivalTime"]),
                durationMinutes: int(from: object["durationMinutes"]),
                stopsSummary: nonEmptyString(from: object["stopsSummary"]),
                airlineName: nonEmptyString(from: object["airlineName"])
            )
        }

        return nil
    }

    private static func nonEmptyString(from value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func int(from value: Any?) -> Int? {
        switch value {
        case let number as NSNumber:
            return number.intValue
        case let string as String:
            return Int(string)
        default:
            return nil
        }
    }

    private static func decimal(from value: Any?) -> Decimal? {
        switch value {
        case let number as NSNumber:
            return number.decimalValue
        case let string as String:
            return parseAmountString(string)
        default:
            return nil
        }
    }

    public static func parseAmountString(_ raw: String) -> Decimal? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var digits = trimmed
        let allowed = CharacterSet(charactersIn: "0123456789,.")
        digits = String(digits.unicodeScalars.filter { allowed.contains($0) })
        guard !digits.isEmpty else { return nil }

        let hasComma = digits.contains(",")
        let hasDot = digits.contains(".")

        if hasComma && hasDot {
            if let lastComma = digits.lastIndex(of: ","),
               let lastDot = digits.lastIndex(of: ".") {
                if lastComma > lastDot {
                    digits = digits.replacingOccurrences(of: ".", with: "")
                    digits = digits.replacingOccurrences(of: ",", with: ".")
                } else {
                    digits = digits.replacingOccurrences(of: ",", with: "")
                }
            }
        } else if hasComma {
            let afterComma = digits.split(separator: ",").last.map(String.init) ?? ""
            let commaCount = digits.filter { $0 == "," }.count
            if commaCount > 1 || afterComma.count == 3 {
                digits = digits.replacingOccurrences(of: ",", with: "")
            } else {
                digits = digits.replacingOccurrences(of: ",", with: ".")
            }
        } else if hasDot {
            let afterDot = digits.split(separator: ".").last.map(String.init) ?? ""
            let dotCount = digits.filter { $0 == "." }.count
            if dotCount > 1 || afterDot.count == 3 {
                digits = digits.replacingOccurrences(of: ".", with: "")
            }
        }

        guard let decimal = Decimal(string: digits) else { return nil }
        let value = NSDecimalNumber(decimal: decimal).doubleValue
        guard value > 20, value < 1_000_000 else { return nil }
        return decimal
    }
}
