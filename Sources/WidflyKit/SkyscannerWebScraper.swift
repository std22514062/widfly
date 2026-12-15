import Foundation

#if canImport(WebKit)
import WebKit

public enum SkyscannerScraperError: LocalizedError {
    case webViewUnavailable
    case navigationFailed(String)
    case captchaOrBlocked
    case priceNotFound
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .webViewUnavailable:
            return "Web view could not start."
        case .navigationFailed(let detail):
            return "Page failed to load: \(detail)"
        case .captchaOrBlocked:
            return "Skyscanner blocked access (captcha). Open the app and try again, or wait a few minutes."
        case .priceNotFound:
            return "No flights match your filters for this route."
        case .timedOut:
            return "Timed out while loading the price."
        }
    }
}

@MainActor
public final class SkyscannerWebScraper: NSObject {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<SkyscannerPriceResult, Error>?
    private var pollTask: Task<Void, Never>?
    private var options: SkyscannerSearchOptions = .turkey
    private var startedAt = Date()
    private let headlessTimeout: TimeInterval = 45
    private let interactiveTimeout: TimeInterval = 120
    private let pollIntervalNanoseconds: UInt64 = 2_000_000_000

    private var targetURL: URL?
    private var sawCaptcha = false
    private var redirectRetries = 0
    private let maxRedirectRetries = 2

    private var effectiveTimeout: TimeInterval {
        options.interactive ? interactiveTimeout : headlessTimeout
    }

    public override init() {
        super.init()
    }

    /// Exposes the underlying WKWebView so UI can attach it to a window/view.
    /// Must be called from the main actor.
    public func attachableWebView() -> WKWebView {
        configureWebViewIfNeeded()
    }

    public func fetchLowestPrice(
        origin: String,
        destination: String,
        departureDate: Date,
        options: SkyscannerSearchOptions = .turkey
    ) async throws -> SkyscannerPriceResult {
        self.options = options
        startedAt = .now

        let url = SkyscannerURLBuilder.flightSearchURL(
            origin: origin,
            destination: destination,
            departureDate: departureDate,
            options: options
        )
        self.targetURL = url
        self.sawCaptcha = false
        self.redirectRetries = 0

        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let webView = configureWebViewIfNeeded()

            var request = URLRequest(url: url)
            request.timeoutInterval = effectiveTimeout
            request.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                forHTTPHeaderField: "User-Agent"
            )
            webView.load(request)
            startPolling()
        }
    }

    public func cancel() {
        pollTask?.cancel()
        pollTask = nil
        if let continuation {
            self.continuation = nil
            continuation.resume(throwing: CancellationError())
        }
        webView?.stopLoading()
    }

    @discardableResult
    private func configureWebViewIfNeeded() -> WKWebView {
        if let webView { return webView }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()

        let preferences = WKWebpagePreferences()
        preferences.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences = preferences

        let view = WKWebView(frame: .init(x: 0, y: 0, width: 390, height: 800), configuration: configuration)
        view.customUserAgent =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        view.navigationDelegate = self
        view.isHidden = !options.interactive
        webView = view
        return view
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                if Date().timeIntervalSince(startedAt) > effectiveTimeout {
                    finish(with: .failure(SkyscannerScraperError.timedOut))
                    return
                }
                await evaluatePage()
                try? await Task.sleep(nanoseconds: pollIntervalNanoseconds)
            }
        }
    }

    private func evaluatePage() async {
        guard let webView else { return }
        let currency = options.currency

        do {
            let script = Self.extractPriceJavaScript(
                currency: currency,
                maxDurationMinutes: options.maxDurationMinutes,
                departureTimeFilter: options.departureTimeFilter?.jsToken,
                arrivalTimeFilter: options.arrivalTimeFilter?.jsToken,
                includeCabinBag: options.baggage.includeCabinBag,
                includeCheckedBag: options.baggage.includeCheckedBag
            )
            let value = try await webView.evaluateJavaScript(script)
            let json = value as? String

            let object = json.flatMap {
                try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
            }

            if let object,
               object["blocked"] as? Bool == true {
                if !options.interactive {
                    finish(with: .failure(SkyscannerScraperError.captchaOrBlocked))
                    return
                }
                // In interactive mode, keep polling so user can solve the challenge.
            }

            if let object, let found = object["found"] as? Bool, !found {
                if object["explicitNoFlights"] as? Bool == true {
                    finish(with: .failure(SkyscannerScraperError.priceNotFound))
                    return
                }
            }

            if let json, let result = SkyscannerPriceParser.parse(json: json, fallbackCurrency: currency) {
                finish(with: .success(result))
            }
        } catch {
            // Ignore transient JS errors; polling will retry.
        }
    }

    private func finish(with result: Result<SkyscannerPriceResult, Error>) {
        pollTask?.cancel()
        pollTask = nil
        guard let continuation else { return }
        self.continuation = nil

        switch result {
        case .success(let value):
            continuation.resume(returning: value)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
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

    private static func extractPriceJavaScript(
        currency: String,
        maxDurationMinutes: Int?,
        departureTimeFilter: String?,
        arrivalTimeFilter: String?,
        includeCabinBag: Bool,
        includeCheckedBag: Bool
    ) -> String {
        let configJSON = jsonLiteral([
            "currency": currency,
            "maxMinutes": maxDurationMinutes ?? 0,
            "depFilter": departureTimeFilter ?? "",
            "arrFilter": arrivalTimeFilter ?? "",
            "wantCabinBag": includeCabinBag,
            "wantCheckedBag": includeCheckedBag,
        ])
        return """
    (function() {
      var cfg = \(configJSON);
      var currency = String(cfg.currency || 'TRY');
      var maxMinutes = Number(cfg.maxMinutes) || 0;
      var depFilter = String(cfg.depFilter || '');
      var arrFilter = String(cfg.arrFilter || '');
      var wantCabinBag = Boolean(cfg.wantCabinBag);
      var wantCheckedBag = Boolean(cfg.wantCheckedBag);

      function timeMatches(timeStr, filterToken) {
        if (!filterToken) return true;
        if (!timeStr) return false;
        var parts = timeStr.split(':');
        if (parts.length < 2) return true;
        var h = parseInt(parts[0], 10);
        if (isNaN(h)) return true;
        if (filterToken === 'morning') return h >= 6 && h < 12;
        if (filterToken === 'afternoon') return h >= 12 && h < 18;
        if (filterToken === 'evening') return h >= 18 || h < 6;
        return true;
      }

      function parseAmount(text) {
        if (!text) return null;
        var cleaned = String(text).replace(/[^0-9.,]/g, '');
        if (!cleaned) return null;
        var hasComma = cleaned.indexOf(',') >= 0;
        var hasDot = cleaned.indexOf('.') >= 0;
        if (hasComma && hasDot) {
          var lastComma = cleaned.lastIndexOf(',');
          var lastDot = cleaned.lastIndexOf('.');
          if (lastComma > lastDot) cleaned = cleaned.replace(/\\./g, '').replace(',', '.');
          else cleaned = cleaned.replace(/,/g, '');
        } else if (hasComma) {
          var afterComma = cleaned.split(',').pop();
          var commaCount = (cleaned.match(/,/g) || []).length;
          if (commaCount > 1 || afterComma.length === 3) cleaned = cleaned.replace(/,/g, '');
          else cleaned = cleaned.replace(',', '.');
        } else if (hasDot) {
          var afterDot = cleaned.split('.').pop();
          var dotCount = (cleaned.match(/\\./g) || []).length;
          if (dotCount > 1 || afterDot.length === 3) cleaned = cleaned.replace(/\\./g, '');
        }
        var v = parseFloat(cleaned);
        if (isNaN(v) || v <= 20 || v >= 1000000) return null;
        return v;
      }

      function filterReasonablePrices(prices) {
        if (!prices.length) return prices;
        if (currency === 'TRY') {
          var realistic = prices.filter(function(p) { return p >= 1000; });
          if (realistic.length) return realistic;
        }
        return prices;
      }

      var priceRx = /(?:₺|TL\\b|TRY\\b|\\$|€|£)\\s*[\\d][\\d.,]*|[\\d][\\d.,]*\\s*(?:₺|TL\\b|TRY\\b|\\$|€|£)/gi;
      var noiseLineRx = /tasarruf|save\\s+|indirim|discount|coupon|promo|bugün|today\\s+only|per\\s+month|aylık|gecelik|\\/night|otel|hotel|araç|car\\s*hire|baggage|bagaj|ek\\s*ücret|fee|alarm|chart|grafik|takvim/i;

      function allParsedPrices(text) {
        var out = [];
        if (!text) return out;
        priceRx.lastIndex = 0;
        var matches = text.match(priceRx) || [];
        for (var i = 0; i < matches.length; i++) {
          var v = parseAmount(matches[i]);
          if (v !== null) out.push(v);
        }
        return out;
      }

      function pricesFromLines(text) {
        var out = [];
        var lines = (text || '').split(/\\n+/);
        for (var i = 0; i < lines.length; i++) {
          var line = lines[i].replace(/\\s+/g, ' ').trim();
          if (!line || line.length > 120) continue;
          if (noiseLineRx.test(line)) continue;
          priceRx.lastIndex = 0;
          var matches = line.match(priceRx) || [];
          for (var j = 0; j < matches.length; j++) {
            var v = parseAmount(matches[j]);
            if (v !== null) out.push(v);
          }
        }
        return out;
      }

      function primaryPriceFromPrices(prices) {
        var prs = filterReasonablePrices(prices.slice()).sort(function(a, b) { return a - b; });
        if (!prs.length) return null;
        while (prs.length > 1 && prs[1] / prs[0] > 1.28) {
          prs.shift();
        }
        return prs[0];
      }

      function primaryPriceFromText(text) {
        var linePrices = pricesFromLines(text);
        if (linePrices.length) return primaryPriceFromPrices(linePrices);
        return primaryPriceFromPrices(allParsedPrices(text));
      }

      function resultsRoot() {
        var selectors = [
          '[data-testid="dayview-root"]',
          '[class*="DayView"]',
          '[class*="day-view"]',
          'main'
        ];
        for (var i = 0; i < selectors.length; i++) {
          var el = document.querySelector(selectors[i]);
          if (el) return el;
        }
        return document.body;
      }

      function cardPrimaryPrice(el) {
        if (!el) return null;
        var node = el;
        var depth = 0;
        while (node && node !== document.body && depth <= 4) {
          var linePrices = pricesFromLines(node.textContent || '');
          var rawPrices = linePrices.length ? linePrices : allParsedPrices(node.textContent || '');
          var p = primaryPriceFromPrices(rawPrices);
          if (p !== null) return p;
          node = node.parentElement;
          depth++;
        }
        return null;
      }

      function pickBestEligible(eligible) {
        if (!eligible.length) return null;
        eligible.sort(function(a, b) { return a.amount - b.amount; });
        if (eligible.length === 1) return eligible[0];
        var amounts = eligible.map(function(e) { return e.amount; }).sort(function(a, b) { return a - b; });
        var median = amounts[Math.floor(amounts.length / 2)];
        var cutoff = median * 0.68;
        if (eligible[0].amount < cutoff) {
          for (var i = 0; i < eligible.length; i++) {
            if (eligible[i].amount >= cutoff) return eligible[i];
          }
        }
        return eligible[0];
      }

      // Matches "4 sa. 36 dk.", "4 sa 36 dk", "4 saat 36 dakika", "7h 30m".
      var durRxGlobal = /(\\d+)\\s*(?:saat|sa\\.?|h\\b)\\s*(?:(\\d+)\\s*(?:dakika|dk\\.?|m\\b))?/gi;
      function durationsIn(text) {
        var out = [];
        if (!text) return out;
        durRxGlobal.lastIndex = 0;
        var m;
        while ((m = durRxGlobal.exec(text)) !== null) {
          var h = parseInt(m[1], 10);
          var mins = m[2] ? parseInt(m[2], 10) : 0;
          if (!isNaN(h) && h <= 48) out.push(h * 60 + mins);
        }
        return out;
      }

      var body = document.body ? document.body.innerText : '';

      if (/captcha|robot|px-captcha|are you a person/i.test(body)) {
        return JSON.stringify({ found: false, blocked: true });
      }

      if (wantCabinBag || wantCheckedBag) {
        function toggleBaggageControl(rx) {
          var candidates = document.querySelectorAll('input[type="checkbox"], button[role="checkbox"], label');
          for (var c = 0; c < candidates.length; c++) {
            var el = candidates[c];
            var container = el.tagName === 'INPUT' ? (el.closest('label') || el.parentElement) : el;
            var labelText = ((container && container.textContent) || el.getAttribute('aria-label') || '').trim();
            if (!labelText || labelText.length > 80 || !rx.test(labelText)) continue;
            var input = el.tagName === 'INPUT' ? el : (el.querySelector && el.querySelector('input[type="checkbox"]'));
            if (input) {
              if (!input.checked) { input.click(); return true; }
              return false;
            }
            var pressed = el.getAttribute('aria-checked') === 'true' || el.getAttribute('aria-pressed') === 'true';
            if (!pressed && el.tagName === 'BUTTON') { el.click(); return true; }
            return false;
          }
          return false;
        }
        var toggled = false;
        if (wantCabinBag) toggled = toggleBaggageControl(/kabin\\s*bagaj|el\\s*bagaj|cabin\\s*bag/i) || toggled;
        if (wantCheckedBag) toggled = toggleBaggageControl(/kayıtlı\\s*bagaj|uçak\\s*altı|checked\\s*bag|hold\\s*luggage/i) || toggled;
        if (toggled) {
          return JSON.stringify({ found: false, appliedBaggage: true });
        }
      }

      // Detect "ticket card" leaf containers: elements whose textContent has
      // both a duration and a currency reference, but no child does. These are
      // the smallest DOM nodes that fully describe a single Skyscanner result.
      var durProbe = /\\d+\\s*(?:saat|sa\\.?|h\\b)/i;
      var curProbe = /(?:₺|TL\\b|TRY\\b|\\$|€|£)/i;
      var sortSummaryProbe = /(?:best|cheapest|fastest)\\s+(?:flight|uçuş)|(?:en\\s+iyi|en\\s+ucuz|en\\s+hızlı)|sıralay(?:ın|in)?|sort\\s+by/i;
      var resultCardProbe = /teklif|offer|view\\s*deal|aktarma|aktarmasız|stop|direkt|direct|nonstop/i;
      var elements = document.body ? document.body.querySelectorAll('*') : [];
      var strictCards = [];
      var fallbackCards = [];
      for (var i = 0; i < elements.length; i++) {
        var el = elements[i];
        var t = el.textContent || '';
        if (t.length < 10 || t.length > 2000) continue;
        if (!durProbe.test(t) || !curProbe.test(t)) continue;
        if (sortSummaryProbe.test(t)) continue;
        var hasChildBoth = false;
        var children = el.children;
        for (var j = 0; j < children.length; j++) {
          var ct = children[j].textContent || '';
          if (ct.length < 10 || ct.length > 2000) continue;
          if (durProbe.test(ct) && curProbe.test(ct)) { hasChildBoth = true; break; }
        }
        if (!hasChildBoth) {
          if (resultCardProbe.test(t)) strictCards.push(el);
          else fallbackCards.push(el);
        }
      }
      var cards = strictCards.length ? strictCards : fallbackCards;

      function absoluteURL(href) {
        if (!href) return null;
        try {
          var parsed = new URL(href, window.location.href);
          if (parsed.protocol !== 'https:') return null;
          if (!/(?:^|\\.)skyscanner\\.[a-z.]{2,}$/i.test(parsed.hostname)) return null;
          return parsed.href;
        } catch (e) { return null; }
      }

      function bookingURLFor(el) {
        var node = el;
        while (node && node !== document.body) {
          if (node.tagName === 'A') {
            var own = absoluteURL(node.getAttribute('href'));
            if (own && own.indexOf('/config/') >= 0) return own;
          }
          var descendant = node.querySelector ? node.querySelector('a[href*="/config/"]') : null;
          if (descendant) {
            var desc = absoluteURL(descendant.getAttribute('href'));
            if (desc) return desc;
          }
          node = node.parentElement;
        }
        return null;
      }

      function timesIn(text) {
        var matches = (text || '').match(/\\b(?:[01]?\\d|2[0-3]):[0-5]\\d\\b/g) || [];
        var unique = [];
        for (var i = 0; i < matches.length; i++) {
          if (unique.indexOf(matches[i]) < 0) unique.push(matches[i]);
        }
        return unique;
      }

      function stopsSummaryIn(text) {
        var rawLines = (text || '').split(/\\n+/);
        var lines = [];
        for (var i = 0; i < rawLines.length; i++) {
          var line = rawLines[i].replace(/\\s+/g, ' ').trim();
          if (!line || line.length > 90) continue;
          priceRx.lastIndex = 0;
          if (priceRx.test(line)) { priceRx.lastIndex = 0; continue; }
          if (/aktarma|stop|direct|direkt|nonstop|havaliman|airport|change/i.test(line)) lines.push(line);
        }
        return lines.length ? lines.slice(0, 2).join(' · ') : null;
      }

      function airlineNameIn(text) {
        var known = [
          'AJet',
          'Pegasus Airlines',
          'Turkish Airlines',
          'SunExpress',
          'KLM',
          'Transavia',
          'Lufthansa',
          'British Airways',
          'Air France',
          'Qatar Airways',
          'Emirates',
          'easyJet',
          'Ryanair'
        ];
        for (var i = 0; i < known.length; i++) {
          if ((text || '').indexOf(known[i]) >= 0) return known[i];
        }
        var rawLines = (text || '').split(/\\n+/);
        for (var j = 0; j < rawLines.length; j++) {
          var line = rawLines[j].replace(/\\s+/g, ' ').trim();
          if (!line || line.length > 45) continue;
          if (/airlines?|airways?|jet|express|transavia|pegasus|lufthansa|klm/i.test(line)) return line;
        }
        return null;
      }

      var eligible = [];
      for (var k = 0; k < cards.length; k++) {
        var card = cards[k];
        var ct2 = card.textContent || '';
        var durs = durationsIn(ct2);
        var amount = cardPrimaryPrice(card);
        if (!durs.length) continue;
        var maxDur = Math.max.apply(null, durs);
        if (maxMinutes > 0 && maxDur > maxMinutes) continue;
        if (amount === null) continue;
        var cardTimes = timesIn(ct2);
        var dTime = cardTimes.length > 0 ? cardTimes[0] : null;
        var aTime = cardTimes.length > 1 ? cardTimes[1] : null;
        if (!timeMatches(dTime, depFilter)) continue;
        if (!timeMatches(aTime, arrFilter)) continue;
        
        eligible.push({
          amount: amount,
          currency: currency,
          durationMinutes: maxDur,
          departureTime: cardTimes.length > 0 ? cardTimes[0] : null,
          arrivalTime: cardTimes.length > 1 ? cardTimes[1] : null,
          stopsSummary: stopsSummaryIn(ct2),
          airlineName: airlineNameIn(ct2),
          bookingURL: bookingURLFor(card),
          cardIndex: k
        });
      }

      if (eligible.length) {
        var best = pickBestEligible(eligible);
        best.found = true;
        delete best.cardIndex;
        return JSON.stringify(best);
      }

      var fallbackAmounts = [];
      for (var fb = 0; fb < cards.length; fb++) {
        var fa = cardPrimaryPrice(cards[fb]);
        if (fa !== null) fallbackAmounts.push(fa);
      }
      if (fallbackAmounts.length) {
        var fbBest = primaryPriceFromPrices(fallbackAmounts);
        if (fbBest !== null) {
          return JSON.stringify({
            found: true,
            amount: fbBest,
            currency: currency
          });
        }
      }

      var root = resultsRoot();
      var scopedPrimary = primaryPriceFromText(root ? (root.innerText || '') : body);
      if (scopedPrimary === null) {
        scopedPrimary = primaryPriceFromText(body);
      }
      if (scopedPrimary !== null) {
        return JSON.stringify({
          found: true,
          amount: scopedPrimary,
          currency: currency
        });
      }

      // Check if Skyscanner explicitly says no flights found
      var noFlightsRx = /maalesef|üzgünüz|bulamadık|no\\s*flights|couldn'?t\\s*find|0\\s*sonuç|0\\s*result/i;
      if (noFlightsRx.test(body)) {
        return JSON.stringify({ found: false, explicitNoFlights: true });
      }

      // Results loaded but none matched duration/time filters — fail fast.
      if (cards.length > 0 && (maxMinutes > 0 || depFilter || arrFilter)) {
        return JSON.stringify({ found: false, explicitNoFlights: true });
      }

      return JSON.stringify({ found: false });
    })();
    """
    }
}

extension SkyscannerWebScraper: WKNavigationDelegate {
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if recoverIfBouncedAwayFromTarget(webView: webView) { return }
        Task { await evaluatePage() }
    }

    /// After PerimeterX captcha is solved Skyscanner redirects to "/" instead of
    /// the original flight search URL. Detect that bounce and re-navigate so the
    /// poll loop can actually find prices.
    private func recoverIfBouncedAwayFromTarget(webView: WKWebView) -> Bool {
        guard let targetURL else { return false }
        let current = webView.url?.absoluteString ?? ""
        let isOnFlightPage = current.contains("/transport/flights/")
        let isOnCaptcha = current.contains("/sttc/px/") || current.contains("/px/captcha")
        let isBlank = current.isEmpty || current == "about:blank"

        guard sawCaptcha,
              !isOnFlightPage,
              !isOnCaptcha,
              !isBlank,
              redirectRetries < maxRedirectRetries
        else { return false }

        redirectRetries += 1
        webView.load(URLRequest(url: targetURL))
        return true
    }

    public func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation!,
        withError error: Error
    ) {
        finish(with: .failure(SkyscannerScraperError.navigationFailed(error.localizedDescription)))
    }

    public func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
            return
        }
        finish(with: .failure(SkyscannerScraperError.navigationFailed(error.localizedDescription)))
    }

    public func webView(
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

        let rawURL = url.absoluteString
        let lowered = rawURL.lowercased()
        let isCaptcha = lowered.contains("captcha") || lowered.contains("/px/")
        if isCaptcha { sawCaptcha = true }

        if isCaptcha && !options.interactive {
            finish(with: .failure(SkyscannerScraperError.captchaOrBlocked))
            decisionHandler(.cancel)
            return
        }

        if navigationAction.targetFrame?.isMainFrame != false, !isAboutBlank {
            guard Self.isAllowedNavigationURL(url) else {
                decisionHandler(.cancel)
                return
            }
        }

        decisionHandler(.allow)
    }

    private static func isAllowedNavigationURL(_ url: URL) -> Bool {
        if SkyscannerBookingURL.isAllowedSkyscannerURL(url) {
            return true
        }
        guard let host = url.host?.lowercased() else { return false }
        let challengeSuffixes = [
            "px-cdn.net",
            "px-cloud.net",
            "perimeterx.net",
            "humansecurity.com",
            "hcaptcha.com",
            "arkoselabs.com",
            "recaptcha.net",
            "gstatic.com",
        ]
        return challengeSuffixes.contains { suffix in
            host == suffix || host.hasSuffix(".\(suffix)")
        }
    }
}

#else

public enum SkyscannerScraperError: LocalizedError {
    case webViewUnavailable

    public var errorDescription: String? {
        "WebKit is not available on this platform."
    }
}

@MainActor
public final class SkyscannerWebScraper: NSObject {
    public func fetchLowestPrice(
        origin: String,
        destination: String,
        departureDate: Date,
        options: SkyscannerSearchOptions = .turkey
    ) async throws -> SkyscannerPriceResult {
        throw SkyscannerScraperError.webViewUnavailable
    }

    public func cancel() {}
}

#endif
