import Foundation
import Observation

@MainActor
@Observable
final class GlassesSettings {
    enum Look: String, CaseIterable {
        case black
        case light
    }

    static let shared = GlassesSettings()
    static let textScales: ClosedRange<Double> = 0.7...2
    static let sensitivities: ClosedRange<Double> = 0.5...4

    var look: Look { didSet { defaults.set(look.rawValue, forKey: Key.look) } }
    var textScale: Double { didSet { defaults.set(textScale, forKey: Key.textScale) } }
    var sensitivity: Double { didSet { defaults.set(sensitivity, forKey: Key.sensitivity) } }
    var naturalScrolling: Bool { didSet { defaults.set(naturalScrolling, forKey: Key.naturalScrolling) } }

    @ObservationIgnored private let defaults: UserDefaults

    private enum Key {
        static let look = "glasses-look"
        static let textScale = "glasses-text-scale"
        static let sensitivity = "glasses-pointer-sensitivity"
        static let naturalScrolling = "glasses-natural-scrolling"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        look = defaults.string(forKey: Key.look).flatMap(Look.init(rawValue:)) ?? .black
        textScale = Self.stored(Key.textScale, in: Self.textScales, default: 1, defaults: defaults)
        sensitivity = Self.stored(Key.sensitivity, in: Self.sensitivities, default: 1.6, defaults: defaults)
        naturalScrolling = defaults.object(forKey: Key.naturalScrolling) as? Bool ?? true
    }

    private static func stored(
        _ key: String, in range: ClosedRange<Double>, default fallback: Double, defaults: UserDefaults
    ) -> Double {
        guard let value = defaults.object(forKey: key) as? Double, value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}
