import Foundation

public enum SkyscannerBookingURL {
    private static let allowedHostSuffixes = [
        "skyscanner.com.tr",
        "skyscanner.com",
        "skyscanner.net",
        "skyscanner.co.uk",
        "skyscanner.de",
        "skyscanner.fr",
        "skyscanner.es",
        "skyscanner.it",
        "skyscanner.nl",
    ]

    /// Returns true only for HTTPS URLs hosted on an official Skyscanner domain.
    public static func isAllowedSkyscannerURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }
        return allowedHostSuffixes.contains { suffix in
            host == suffix || host.hasSuffix(".\(suffix)")
        }
    }

    /// Returns a stored config URL only when it is a valid Skyscanner HTTPS URL
    /// matching this flight's route and departure date.
    public static func validated(for flight: TrackedFlight) -> URL? {
        guard let raw = flight.bookingURL,
              let url = URL(string: raw),
              isAllowedSkyscannerURL(url),
              url.path.contains("/config/"),
              matches(flight: flight, urlString: raw) else {
            return nil
        }
        return url
    }

    public static func searchURL(for flight: TrackedFlight) -> URL {
        var options = SkyscannerSearchOptions.turkeyInteractive
        options.currency = flight.currencyCode
        options.maxDurationMinutes = flight.maxDurationMinutes
        options.departureTimeFilter = flight.departureTimeFilter
        options.arrivalTimeFilter = flight.arrivalTimeFilter
        options.baggage = flight.effectiveBaggage
        return SkyscannerURLBuilder.flightSearchURL(
            origin: flight.origin,
            destination: flight.destination,
            departureDate: flight.departureDate,
            options: options
        )
    }

    public static func matches(flight: TrackedFlight, urlString: String) -> Bool {
        guard let url = URL(string: urlString),
              isAllowedSkyscannerURL(url) else {
            return false
        }
        let target = url.path.lowercased()
        guard target.contains(flight.origin.lowercased()),
              target.contains(flight.destination.lowercased()) else {
            return false
        }
        return target.contains(datePathComponent(flight.departureDate))
    }

    private static func datePathComponent(_ date: Date) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let y = calendar.component(.year, from: date) % 100
        let m = calendar.component(.month, from: date)
        let d = calendar.component(.day, from: date)
        return String(format: "%02d%02d%02d", y, m, d)
    }
}
