import SwiftUI
import CoreLocation

/// One light on the footprints globe: every place in about a degree of the Earth seen as a single
/// glow, as bright as all the visits in it together.
struct GlobeLight: Identifiable, Equatable {
    let id: Int64
    let coordinate: CLLocationCoordinate2D
    let visits: Int
    /// 0 for a place seen once, 1 for the most lived-in places.
    let strength: Double

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.visits == rhs.visits && lhs.strength == rhs.strength }

    /// How bright a light with `visits` is, on a log scale: the first visits count the most and a
    /// thousand more add little. `busiest` is the most any light on the globe has; it sets the top
    /// of the scale, kept between ten visits (so a short history isn't all at full brightness) and
    /// a thousand (so a long one still lets a city of a few dozen visits shine).
    static func strength(visits: Int, busiest: Int) -> Double {
        guard visits > 1 else { return 0 }
        let top = Double(min(max(busiest, 10), 1000))
        return min(1, log(Double(visits)) / log(top))
    }

    /// At most `limit` lights over the globe, each the sum of the places in its cell, placed on the
    /// busiest of them so it sits on the city rather than between its suburbs. The grid coarsens
    /// until they fit.
    static func lights(_ places: [(coordinate: CLLocationCoordinate2D, visits: Int)], cell: Double, limit: Int) -> [GlobeLight] {
        var size = cell
        while true {
            var byCell: [Int64: (coordinate: CLLocationCoordinate2D, top: Int, visits: Int)] = [:]
            for place in places {
                let key = Int64((place.coordinate.latitude / size).rounded(.down)) &* 1_000_003
                    &+ Int64((place.coordinate.longitude / size).rounded(.down))
                if var light = byCell[key] {
                    light.visits += place.visits
                    if place.visits > light.top { light.top = place.visits; light.coordinate = place.coordinate }
                    byCell[key] = light
                } else {
                    byCell[key] = (place.coordinate, place.visits, place.visits)
                }
            }
            if byCell.count <= limit || size > 20 {
                let busiest = byCell.values.map(\.visits).max() ?? 1
                return byCell.map { key, light in
                    GlobeLight(id: key, coordinate: light.coordinate, visits: light.visits,
                               strength: strength(visits: light.visits, busiest: busiest))
                }
                .sorted { $0.visits < $1.visits }
            }
            size *= 2
        }
    }
}

/// Which cities the globe has shown before, so a city that has just appeared on it can be
/// greeted once with a ring of light.
enum GlobeMemory {
    static let key = "footprintGlobe.shownCities"

    /// The cities in `current` the globe hasn't shown. Nothing is new the first time the globe
    /// remembers anything (`shown` is nil), so updating the app doesn't ring every city at once.
    static func newCities(current: [String], shown: Set<String>?) -> Set<String> {
        guard let shown else { return [] }
        return Set(current).subtracting(shown)
    }

    /// What to remember once the globe has shown `current`. Cities that have gone (their days
    /// deleted) stay remembered, so they don't ring again if they come back.
    static func remembered(current: [String], shown: Set<String>?) -> Set<String> {
        (shown ?? []).union(current)
    }

    static func load(_ defaults: UserDefaults = .standard) -> Set<String>? {
        (defaults.array(forKey: key) as? [String]).map(Set.init)
    }

    static func save(_ cities: Set<String>, to defaults: UserDefaults = .standard) {
        defaults.set(cities.sorted(), forKey: key)
    }
}

/// A thin gold ring that spreads out once from a city that has just appeared on the globe, and
/// fades. With reduced motion it only fades in place. Driven by the clock rather than an
/// animation, since a map's annotations don't reliably animate their first appearance.
struct GlobeHalo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()

    static let duration = 1.1

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: false)) { context in
            let t = min(1, max(0, context.date.timeIntervalSince(start) / (reduceMotion ? 1.4 : Self.duration)))
            // Eases out: quick to leave the city, slow to fade at its widest.
            let eased = 1 - pow(1 - t, 3)
            Circle()
                .stroke(FootprintNight.glow.opacity(0.9 * (1 - t)), lineWidth: 1.2 - 0.5 * eased)
                .frame(width: 54, height: 54)
                .scaleEffect(reduceMotion ? 0.45 : 0.12 + 0.88 * eased)
                .shadow(color: FootprintNight.glow.opacity(0.5 * (1 - t)), radius: 3)
        }
        .frame(width: 60, height: 60)
        .allowsHitTesting(false)
    }
}
