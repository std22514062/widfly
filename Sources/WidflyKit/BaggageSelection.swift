import Foundation

public struct BaggageSelection: Codable, Equatable, Hashable, Sendable {
    public var includeCabinBag: Bool
    public var includeCheckedBag: Bool

    public init(includeCabinBag: Bool = false, includeCheckedBag: Bool = false) {
        self.includeCabinBag = includeCabinBag
        self.includeCheckedBag = includeCheckedBag
    }

    public static let light = BaggageSelection(includeCabinBag: false, includeCheckedBag: false)

    public var isLight: Bool {
        !includeCabinBag && !includeCheckedBag
    }

    public var shortLabel: String {
        switch (includeCabinBag, includeCheckedBag) {
        case (false, false):
            return "Light · Personal only"
        case (true, false):
            return "Cabin · 8 kg"
        case (false, true):
            return "Checked · 20 kg"
        case (true, true):
            return "Cabin + Checked"
        }
    }

    public var compactLabel: String? {
        switch (includeCabinBag, includeCheckedBag) {
        case (false, false):
            return nil
        case (true, false):
            return "Cabin bag (8 kg)"
        case (false, true):
            return "Checked bag (20 kg)"
        case (true, true):
            return "Cabin + Checked bag"
        }
    }

    public var filterDescription: String {
        switch (includeCabinBag, includeCheckedBag) {
        case (false, false):
            return "Total time including layovers. Lowest base fare with personal item only."
        case (true, false):
            return "Total time including layovers. Prices reflect tickets with overhead cabin baggage."
        case (false, true):
            return "Total time including layovers. Prices reflect tickets with checked hold luggage."
        case (true, true):
            return "Total time including layovers. Prices reflect tickets with both cabin and checked baggage."
        }
    }
}
