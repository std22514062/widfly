import Foundation
import Observation
import WebKit
import WidflyKit

@MainActor
@Observable
final class SkyscannerDetailSession: Identifiable {
    let id = UUID()
    let flight: TrackedFlight

    var statusMessage = "Opening Skyscanner..."
    var resolvedURL: URL?
    var isResolving = false
    var didFail = false

    private var webViewStorage: WKWebView?
    private let navigationGuard = DetailNavigationGuard()
    private var selectionAttempts = 0
    private var pollTask: Task<Void, Never>?

    var webView: WKWebView {
        if let webViewStorage { return webViewStorage }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let preferences = WKWebpagePreferences()
        preferences.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences = preferences

        let view = WKWebView(frame: .init(x: 0, y: 0, width: 390, height: 800), configuration: configuration)
        view.customUserAgent =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        view.navigationDelegate = navigationGuard
        webViewStorage = view
        return view
    }

    init(flight: TrackedFlight) {
        self.flight = flight
    }

    func start() {
        guard !isResolving, resolvedURL == nil else { return }
        isResolving = true
        didFail = false
        selectionAttempts = 0

        if let url = SkyscannerBookingURL.validated(for: flight) {
            statusMessage = "Opening selected flight..."
            resolve(url)
            return
        }

        statusMessage = "Finding selected flight..."
        webView.load(URLRequest(url: SkyscannerBookingURL.searchURL(for: flight)))
        startAutoSelection()
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        isResolving = false
        webView.stopLoading()
    }

    private func startAutoSelection() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            guard let self else { return }

            for _ in 0..<48 {
                if Task.isCancelled { return }

                if self.resolveCurrentDetailURL() { return }
                _ = await self.trySelectMatchingFlight()

                try? await Task.sleep(for: .milliseconds(500))
            }

            self.statusMessage = "Try again"
            self.isResolving = false
            self.didFail = true
            self.webView.stopLoading()
        }
    }

    private func resolveCurrentDetailURL() -> Bool {
        guard let url = webView.url,
              let detailURL = detailURL(from: url) else {
            return false
        }
        resolve(detailURL)
        return true
    }

    private func resolve(_ url: URL) {
        pollTask?.cancel()
        pollTask = nil
        isResolving = false
        didFail = false
        webView.stopLoading()
        resolvedURL = url
    }

    private func detailURL(from url: URL) -> URL? {
        guard SkyscannerBookingURL.isAllowedSkyscannerURL(url) else {
            return nil
        }

        let raw = url.absoluteString
        if url.path.contains("/config/"),
           SkyscannerBookingURL.matches(flight: flight, urlString: raw) {
            return url
        }

        guard let detailsRange = raw.range(of: "#/details/") else {
            return nil
        }

        let suffix = raw[detailsRange.upperBound...]
        guard let rawConfigID = suffix.split(separator: "/").first,
              !rawConfigID.isEmpty else {
            return nil
        }
        let configID = String(rawConfigID)
        let allowedChars = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.:")
        guard !configID.contains(".."),
              configID.unicodeScalars.allSatisfy({ allowedChars.contains($0) }) else {
            return nil
        }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.skyscanner.com.tr"
        components.path = "/transport/flights/\(flight.origin.lowercased())/\(flight.destination.lowercased())/\(datePathComponent(flight.departureDate))/config/\(configID)"
        components.queryItems = [
            URLQueryItem(name: "adults", value: "1"),
            URLQueryItem(name: "adultsv2", value: "1"),
            URLQueryItem(name: "cabinclass", value: "economy"),
            URLQueryItem(name: "children", value: "0"),
            URLQueryItem(name: "infants", value: "0"),
            URLQueryItem(name: "preferdirects", value: "false"),
            URLQueryItem(name: "rtn", value: "0"),
            URLQueryItem(name: "currency", value: flight.currencyCode),
            URLQueryItem(name: "locale", value: "tr-TR"),
        ]

        return components.url
    }

    private func datePathComponent(_ date: Date) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let y = calendar.component(.year, from: date) % 100
        let m = calendar.component(.month, from: date)
        let d = calendar.component(.day, from: date)
        return String(format: "%02d%02d%02d", y, m, d)
    }

    private func trySelectMatchingFlight() async -> Bool {
        guard selectionAttempts < 12 else { return false }
        selectionAttempts += 1

        let script = Self.selectFlightJavaScript(
            departureTime: flight.departureTime,
            arrivalTime: flight.arrivalTime,
            durationMinutes: flight.durationMinutes,
            airlineName: flight.airlineName,
            price: flight.lastPrice
        )

        do {
            let value = try await webView.evaluateJavaScript(script)
            if let urlString = value as? String,
               let url = URL(string: urlString),
               SkyscannerBookingURL.isAllowedSkyscannerURL(url),
               url.path.contains("/config/"),
               SkyscannerBookingURL.matches(flight: flight, urlString: urlString) {
                resolve(url)
                return true
            }

            if let json = value as? String,
               let data = json.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               object["status"] as? String == "clicked" {
                statusMessage = "Opening selected flight..."
                return true
            }
        } catch {
            // Skyscanner is still loading; polling will retry.
        }

        return false
    }

    private static func jsonLiteral(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: []),
              let raw = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return raw
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    private static func selectFlightJavaScript(
        departureTime: String?,
        arrivalTime: String?,
        durationMinutes: Int?,
        airlineName: String?,
        price: Decimal?
    ) -> String {
        let configJSON = jsonLiteral([
            "departure": departureTime ?? "",
            "arrival": arrivalTime ?? "",
            "duration": durationMinutes.map(String.init) ?? "",
            "airline": airlineName ?? "",
            "priceText": price.map { NSDecimalNumber(decimal: $0).stringValue } ?? "",
        ])

        return """
        (function() {
          var cfg = \(configJSON);
          var departure = String(cfg.departure || '');
          var arrival = String(cfg.arrival || '');
          var duration = String(cfg.duration || '');
          var airline = String(cfg.airline || '');
          var priceText = String(cfg.priceText || '');

          function absoluteURL(href) {
            if (!href) return null;
            try {
              var parsed = new URL(href, window.location.href);
              if (parsed.protocol !== 'https:') return null;
              if (!/(?:^|\\.)skyscanner\\.[a-z.]{2,}$/i.test(parsed.hostname)) return null;
              return parsed.href;
            } catch (e) { return null; }
          }

          function durationMatches(text) {
            if (!duration) return true;
            var wanted = parseInt(duration, 10);
            var rx = /(\\d+)\\s*(?:saat|sa\\.?|h\\b)\\s*(?:(\\d+)\\s*(?:dakika|dk\\.?|m\\b))?/gi;
            var m;
            while ((m = rx.exec(text || '')) !== null) {
              var total = parseInt(m[1], 10) * 60 + (m[2] ? parseInt(m[2], 10) : 0);
              if (Math.abs(total - wanted) <= 10) return true;
            }
            return false;
          }

          function priceMatches(text) {
            if (!priceText) return true;
            var digits = (text || '').replace(/[^\\d]/g, '');
            var wanted = priceText.replace(/[^\\d]/g, '');
            if (!wanted || wanted.length < 3) return true;
            return digits.indexOf(wanted) >= 0;
          }

          function airlineMatches(text) {
            if (!airline) return true;
            return (text || '').indexOf(airline) >= 0;
          }

          function configURLIn(node) {
            while (node && node !== document.body) {
              if (node.tagName === 'A') {
                var own = absoluteURL(node.getAttribute('href'));
                if (own && own.indexOf('/config/') >= 0) return own;
              }
              var direct = node.querySelector ? node.querySelector('a[href*="/config/"]') : null;
              if (direct) {
                var directURL = absoluteURL(direct.getAttribute('href'));
                if (directURL) return directURL;
              }
              node = node.parentElement;
            }
            return null;
          }

          function clickDealIn(node) {
            while (node && node !== document.body) {
              var candidates = node.querySelectorAll ? node.querySelectorAll('a, button, [role="button"]') : [];
              for (var i = 0; i < candidates.length; i++) {
                var candidate = candidates[i];
                var text = (candidate.innerText || candidate.textContent || '').replace(/\\s+/g, ' ').trim();
                var href = candidate.getAttribute ? (candidate.getAttribute('href') || '') : '';
                if (href.indexOf('/config/') >= 0 || /teklifleri?\\s*gör|view\\s*deal|select|details|continue/i.test(text)) {
                  candidate.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, view: window }));
                  if (typeof candidate.click === 'function') candidate.click();
                  return true;
                }
              }
              node = node.parentElement;
            }
            return false;
          }

          var elements = document.body ? document.body.querySelectorAll('*') : [];
          for (var i = 0; i < elements.length; i++) {
            var el = elements[i];
            var text = el.textContent || '';
            if (text.length < 20 || text.length > 2500) continue;
            if (departure && text.indexOf(departure) < 0) continue;
            if (arrival && text.indexOf(arrival) < 0) continue;
            if (!durationMatches(text)) continue;
            if (!airlineMatches(text)) continue;
            if (!priceMatches(text)) continue;

            var configURL = configURLIn(el);
            if (configURL) return configURL;
            if (clickDealIn(el)) return JSON.stringify({ status: 'clicked' });
          }

          return JSON.stringify({ status: 'noMatch' });
        })();
        """
    }
}

private final class DetailNavigationGuard: NSObject, WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        let isAboutBlank = url.absoluteString == "about:blank"
        guard scheme == "https" || isAboutBlank else {
            decisionHandler(.cancel)
            return
        }
        if navigationAction.targetFrame?.isMainFrame != false, !isAboutBlank {
            guard SkyscannerBookingURL.isAllowedSkyscannerURL(url) else {
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }
}
