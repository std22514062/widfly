import Foundation

public struct SkyscannerSearchOptions: Sendable {
    public var marketHost: String
    public var locale: String
    public var currency: String
    public var adults: Int
    public var interactive: Bool
    /// Maximum total flight duration (including layovers) in minutes. `nil` disables the filter.
    public var maxDurationMinutes: Int?
    public var departureTimeFilter: TimeFilter?
    public var arrivalTimeFilter: TimeFilter?
    public var baggage: BaggageSelection

    public init(
        marketHost: String = "www.skyscanner.com.tr",
        locale: String = "tr-TR",
        currency: String = "TRY",
        adults: Int = 1,
        interactive: Bool = false,
        maxDurationMinutes: Int? = nil,
        departureTimeFilter: TimeFilter? = nil,
        arrivalTimeFilter: TimeFilter? = nil,
        baggage: BaggageSelection = .light
    ) {
        self.marketHost = marketHost
        self.locale = locale
        self.currency = currency
        self.adults = max(1, adults)
        self.interactive = interactive
        self.maxDurationMinutes = maxDurationMinutes
        self.departureTimeFilter = departureTimeFilter
        self.arrivalTimeFilter = arrivalTimeFilter
        self.baggage = baggage
    }

    public static let turkey = SkyscannerSearchOptions()

    public static var turkeyInteractive: SkyscannerSearchOptions {
        SkyscannerSearchOptions(interactive: true)
    }
}

public enum SkyscannerURLBuilder {
  public static func flightSearchURL(
    origin: String,
    destination: String,
    departureDate: Date,
    options: SkyscannerSearchOptions = .turkey
  ) -> URL {
    let from = sanitizeIATACode(origin)
    let to = sanitizeIATACode(destination)
    let yymmdd = datePathComponent(departureDate)
    var components = URLComponents()
    components.scheme = "https"
    components.host = sanitizedHost(options.marketHost)
    components.path = "/transport/flights/\(from)/\(to)/\(yymmdd)/"
    components.queryItems = [
      URLQueryItem(name: "adults", value: "\(options.adults)"),
      URLQueryItem(name: "adultsv2", value: "\(options.adults)"),
      URLQueryItem(name: "cabinclass", value: "economy"),
      URLQueryItem(name: "children", value: "0"),
      URLQueryItem(name: "infants", value: "0"),
      URLQueryItem(name: "preferdirects", value: "false"),
      URLQueryItem(name: "rtn", value: "0"),
      URLQueryItem(name: "currency", value: options.currency),
      URLQueryItem(name: "locale", value: options.locale),
    ]
    if let fareAttributes = fareAttributes(for: options.baggage) {
      components.queryItems?.append(URLQueryItem(name: "fare-attributes", value: fareAttributes))
    }
    return components.url ?? URL(string: "https://www.skyscanner.com.tr/")!
  }

  /// Skyscanner's baggage filter, as its own filter panel writes it into the address.
  static func fareAttributes(for baggage: BaggageSelection) -> String? {
    var tokens: [String] = []
    if baggage.includeCheckedBag { tokens.append("checked-bag") }
    if baggage.includeCabinBag { tokens.append("cabin-bag") }
    return tokens.isEmpty ? nil : tokens.joined(separator: ",")
  }

  private static func sanitizeIATACode(_ raw: String) -> String {
    String(raw.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.prefix(8))
  }

  private static func sanitizedHost(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    var test = URLComponents()
    test.scheme = "https"
    test.host = trimmed
    if let url = test.url, SkyscannerBookingURL.isAllowedSkyscannerURL(url) {
      return trimmed
    }
    return "www.skyscanner.com.tr"
  }

  private static func datePathComponent(_ date: Date) -> String {
    let calendar = Calendar(identifier: .gregorian)
    let y = calendar.component(.year, from: date) % 100
    let m = calendar.component(.month, from: date)
    let d = calendar.component(.day, from: date)
    return String(format: "%02d%02d%02d", y, m, d)
  }
}
