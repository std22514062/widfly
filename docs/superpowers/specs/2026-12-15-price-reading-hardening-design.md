# Price reading hardening: design

Date: 2026-12-15. Status: approved by the user in chat ("do all three").

## Why

Widfly gets every fare by reading Skyscanner's results page in a web view. That page is not ours and changes without notice. Today, when reading goes wrong, the app either shows a wrong price as if it were right, or waits two minutes and says "Timed out". The user can't trust a fare and can't tell what broke. The goal is that a shown fare always matches the route's filters, a failure says which kind of failure it is, and a layout change can be fixed against real saved pages instead of guesswork.

## Goals

1. **Never save a fare that ignored the route's filters.** If no result matches the max duration, departure/arrival window or baggage choice, the refresh fails with "no flights match your filters" and the previous fare stays.
2. **Tell failures apart.** The four outcomes are: captcha/bot check, no matching flights, page not recognized (the layout probably changed), and timeout (the page never finished loading). "Page not recognized" is reported about 30 seconds after the results page loads, not after 120 seconds.
3. **Real pages as test samples.** Failed refreshes in the app, and runs of the CLI with a flag, save the results page to a file. Tests on the Mac load such a file into a web view, run the same page-reading script, and check the result.

## Non-goals

- Picking the fare differently when matching results exist. `pickBestEligible` and the price heuristics stay as they are; they get tests, not changes.
- Background refresh, notifications, an official API.
- Translating the UI. Error texts stay in English like the rest of the app.

## Anti-goals

- No outcome may be reported as "no match" while results are still loading. A refresh that used to succeed must not start failing because the first poll came too early.
- Someone solving a captcha must not get "page not recognized".
- No raw Skyscanner page is committed to the repository without the user's yes.

## Approaches considered

1. **Keep the in-page JavaScript and test it in a real WKWebView on macOS. Chosen.** Tests run the exact script the app runs, against saved pages. It needs no new dependencies. The risk is that WKWebView inside `swift test` hangs, so a smoke test proves it works before anything else is built on it. If it hangs, the fixtures run through the `widfly-scraper` CLI, which already hosts a web view in an `NSApplication`.
2. **Port the reading logic to Swift and parse saved HTML with a parser library.** Rejected: it adds a dependency, the results page is rendered client-side so raw HTML differs from what the app sees, and two implementations would drift.
3. **Use an official flight-price API.** Rejected for now: it doesn't fix today's app, and it matters mainly for a public release, which isn't planned yet.

## Design

**Page script** (`SkyscannerWebScraper.extractPriceJavaScript`):
- Remove both fallbacks after the eligible-card step: the "any card's price" fallback and the whole-page text scan.
- Return a status the Swift side can act on:
  - `found`, with the fare details, when a card matches.
  - `blocked`.
  - `noMatch` when result cards exist but none matches the filters, or the page says there are no flights.
  - `applyingBaggage` after clicking a baggage control.
  - `notReady` when no result cards are found.
- Report baggage honestly. A requested baggage control that can't be found counts as an unmet filter (`noMatch` with a reason), not as success at the light fare. "Already checked" and "not found" are no longer the same result.

**Decision logic** is a pure Swift function, so it can be tested without WebKit. It takes the decoded script result plus timing (time since the results page loaded, how long the current verdict has held, whether a captcha was seen) and returns one of: keep polling, succeed, or fail with an error.
- `noMatch` must hold for about 8–10 seconds of consecutive polls before it fails, because results arrive gradually.
- `notReady` for 30 seconds after the target page has finished loading fails as `pageNotRecognized`.
- That 30-second timer starts on the target page's load, restarts after the captcha-bounce reload, and doesn't run while the page reports `blocked` in interactive mode.
- The overall timeout stays as the last resort.

**Errors** (`SkyscannerScraperError`):
- Keep `captchaOrBlocked`, `priceNotFound` (shown as "no flights match your filters"), `timedOut` and `navigationFailed`.
- Add `pageNotRecognized`: "Couldn't read the results page. Skyscanner may have changed it."

**Page capture:**
- The scraper can return a cleaned snapshot of the current page: the rendered `outerHTML` with `<script>`, `<noscript>` and `<iframe>` removed.
- The CLI gets `--save-page <path>`, which writes the snapshot whatever the outcome.
- The app writes a snapshot to `Documents/Captures/` when a refresh fails with `pageNotRecognized`, `priceNotFound` or `timedOut`. It doesn't write one for captcha pages, and it keeps only the 10 newest captures.
- `project.yml` enables `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` so the files show in the Files app and in Finder.

**Tests:**
- A WKWebView harness with page JavaScript off: `evaluateJavaScript` still runs our script.
- Hand-written HTML fixtures in the test target cover: matching card, all cards too long, departure window miss, baggage control missing, a page that says there are no flights, captcha text, and an unrelated page.
- Unit tests cover the decision function.
- Real captured pages go in a gitignored `Tests/Fixtures/Captured/` folder. A test runs over whatever is there, and the user decides which ones to commit.

## Calls made by the builder (Claude), not discussed with the user

- The ~8–10 s stable "no match" window and the 30 s "page not recognized" limit.
- Removing the card-price fallback even for routes without filters. If no card yields duration and price together, the page is not understood well enough to trust a number.
- Treating a missing baggage control as an unmet filter.
- The capture folder, the limit of 10 captures and the CLI flag name.

## Follow-up: baggage through the search address (approved 2026-12-15)

The live check found that the script never applied baggage. Skyscanner's baggage checkboxes only render inside the "Filtre" panel, so the script found nothing to click. Exploring the live site showed the filter lives in the address:

| Choice | Query parameter |
|---|---|
| Cabin bag | `fare-attributes=cabin-bag` |
| Checked bag | `fare-attributes=checked-bag` |
| Both | `fare-attributes=checked-bag,cabin-bag` (the order Skyscanner itself writes) |

A freshly loaded page with the parameter opens with the matching checkbox ticked and filtered results (IST–AMS 2027-01-20: 89 → 87 results).

**Design:**
- `SkyscannerURLBuilder.flightSearchURL` adds `fare-attributes` when the baggage selection isn't light. The refresh and the "open on Skyscanner" link both use it.
- The script no longer clicks anything. When baggage is requested, it checks that the page's own address carries every requested token, and reports `noMatch(baggageUnavailable)` if one is missing, e.g. after a redirect dropped it.
- `applyingBaggage` is removed, since nothing produces it any more.

**Approaches considered:**
- Clicking through the Filtre panel. Rejected as fragile: the panel's content depends on screen width, and that is exactly why the old code failed.
- Address parameter. Chosen: it is Skyscanner's own shareable search address.
