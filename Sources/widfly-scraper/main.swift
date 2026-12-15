import Foundation
import WidflyKit

#if os(macOS)
import AppKit
import WebKit

@MainActor
func run() async {
    let args = Array(CommandLine.arguments.dropFirst())
    guard args.count >= 3 else {
        fputs(
            """
            Usage:   widfly-scraper <ORIGIN> <DESTINATION> <YYYY-MM-DD> [--headless] [--max-hours N] [--cabin-bag] [--checked-bag] [--save-page PATH]
            Example: widfly-scraper IST AMS 2026-06-15
                     widfly-scraper IST AMS 2026-06-15 --max-hours 8
                     widfly-scraper IST AMS 2026-06-15 --headless --max-hours 10
                     widfly-scraper IST AMS 2026-06-15 --cabin-bag
                     widfly-scraper IST AMS 2026-06-15 --save-page ~/Desktop/ist-ams.html

            --save-page writes the results page, without scripts, to PATH after the
            fetch, whether it succeeded or not. Saved pages can become test fixtures.

            Defaults: interactive window, max-hours = 8.

            """,
            stderr
        )
        exit(1)
    }

    let origin = args[0].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    let destination = args[1].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    let isValidIATA: (String) -> Bool = { code in
        code.count == 3 && code.unicodeScalars.allSatisfy { CharacterSet.letters.contains($0) && $0.isASCII }
    }
    guard isValidIATA(origin), isValidIATA(destination) else {
        fputs("Invalid airport code. Use 3-letter IATA codes (e.g. IST AMS).\n", stderr)
        exit(1)
    }
    let formatter = DateFormatter()
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    guard let date = formatter.date(from: args[2]) else {
        fputs("Invalid date. Use YYYY-MM-DD.\n", stderr)
        exit(1)
    }

    let headless = args.contains("--headless")
    var maxHours: Double = 8
    if let i = args.firstIndex(of: "--max-hours"), i + 1 < args.count,
       let v = Double(args[i + 1]) {
        maxHours = v
    }
    var savePagePath: String?
    if let i = args.firstIndex(of: "--save-page"), i + 1 < args.count {
        savePagePath = NSString(string: args[i + 1]).expandingTildeInPath
    }
    var options = SkyscannerSearchOptions.turkey
    options.interactive = !headless
    options.maxDurationMinutes = maxHours > 0 ? Int(maxHours * 60) : nil
    options.baggage = BaggageSelection(
        includeCabinBag: args.contains("--cabin-bag"),
        includeCheckedBag: args.contains("--checked-bag")
    )

    let scraper = SkyscannerWebScraper()
    var window: NSWindow?

    if options.interactive {
        let view = scraper.attachableWebView()
        view.isHidden = false
        let rect = NSRect(x: 100, y: 100, width: 480, height: 820)
        let win = NSWindow(
            contentRect: rect,
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Widfly · \(origin) → \(destination)"
        win.contentView = view
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = win
    }

    func savePageIfRequested() async {
        guard let savePagePath else { return }
        guard let html = await scraper.pageSnapshot() else {
            fputs("Could not read the page to save it.\n", stderr)
            return
        }
        do {
            try html.write(toFile: savePagePath, atomically: true, encoding: .utf8)
            fputs("Saved page to \(savePagePath)\n", stderr)
        } catch {
            fputs("Could not save page: \(error.localizedDescription)\n", stderr)
        }
    }

    do {
        let result = try await scraper.fetchLowestPrice(
            origin: origin,
            destination: destination,
            departureDate: date,
            options: options
        )
        await savePageIfRequested()
        window?.orderOut(nil)
        print(PriceFormatting.string(amount: result.amount, currency: result.currency))
        exit(0)
    } catch {
        await savePageIfRequested()
        window?.orderOut(nil)
        fputs("Error: \(error.localizedDescription)\n", stderr)
        exit(2)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
Task { await run() }
app.run()
#else
fatalError("widfly-scraper only runs on macOS.")
#endif
