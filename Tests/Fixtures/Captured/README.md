# Captured Skyscanner pages

`CapturedPageTests` runs the price script over every `.html` file in this folder.

## Adding a page

- **From the Mac:** `swift run widfly-scraper IST AMS 2027-01-20 --save-page Tests/Fixtures/Captured/ist-ams.html`
- **From the app:** a refresh that fails because the page couldn't be read saves the page to
  Files → On My iPhone → Widfly → Captures. Copy it here.

## Expectations

A page can have a `NAME.json` next to `NAME.html`. Every key is optional:

```json
{
  "maxDurationMinutes": 480,
  "cabinBag": false,
  "checkedBag": false,
  "expectedStatus": "found",
  "expectedAmount": 3139
}
```

`expectedStatus` is one of `found`, `blocked`, `noMatch.filters`, `noMatch.noFlights`,
`noMatch.baggageUnavailable`, `applyingBaggage` or `notReady`. Without a `.json`, the page
only has to be recognized.

## Not committed by default

Pages here are Skyscanner's content, and this repository may become public, so `.gitignore`
keeps everything in this folder except this README out of git. Commit a page only on purpose,
with `git add -f`.
