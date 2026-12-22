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
        layout(places, cell: cell, limit: limit).lights
    }

    /// The light a place at `coordinate` falls in, on a grid of `size` degrees.
    static func key(_ coordinate: CLLocationCoordinate2D, size: Double) -> Int64 {
        Int64((coordinate.latitude / size).rounded(.down)) &* 1_000_003 &+ Int64((coordinate.longitude / size).rounded(.down))
    }

    /// The lights, and the size of the grid they came out on, so other places can be told
    /// which light they belong to.
    static func layout(_ places: [(coordinate: CLLocationCoordinate2D, visits: Int)], cell: Double, limit: Int) -> (size: Double, lights: [GlobeLight]) {
        var size = cell
        while true {
            var byCell: [Int64: (coordinate: CLLocationCoordinate2D, top: Int, visits: Int)] = [:]
            for place in places {
                let key = key(place.coordinate, size: size)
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
                return (size, byCell.map { key, light in
                    GlobeLight(id: key, coordinate: light.coordinate, visits: light.visits,
                               strength: strength(visits: light.visits, busiest: busiest))
                }
                .sorted { $0.visits < $1.visits })
            }
            size *= 2
        }
    }
}

/// The globe as it stood at the end of each year: how many visits each of today's lights had
/// gathered by then. A light with none is a place not yet reached.
struct GlobeYears: Equatable {
    /// Every year from the first recorded to `now`'s, gaps included, so a slider over them
    /// moves at an even pace through time.
    let years: [Int]
    /// Per light, its visits by the end of each of `years`, in the same order.
    private let tally: [Int64: [Int]]

    static let empty = GlobeYears(years: [], tally: [:])

    private init(years: [Int], tally: [Int64: [Int]]) {
        self.years = years
        self.tally = tally
    }

    /// `places` are single visits, each where and when it began; `size` is the grid the
    /// lights were laid out on. A visit outside every light is left out.
    init(places: [(coordinate: CLLocationCoordinate2D, date: Date)], lights: [GlobeLight], size: Double,
         now: Date = Date(), calendar: Calendar = .current) {
        guard let first = places.map(\.date).min() else { self = .empty; return }
        let start = calendar.component(.year, from: first)
        let end = max(start, calendar.component(.year, from: now))
        let ids = Set(lights.map(\.id))
        var counts: [Int64: [Int]] = [:]
        for place in places {
            let id = GlobeLight.key(place.coordinate, size: size)
            guard ids.contains(id) else { continue }
            let index = min(end, calendar.component(.year, from: place.date)) - start
            guard index >= 0 else { continue }
            counts[id, default: Array(repeating: 0, count: end - start + 1)][index] += 1
        }
        // Running totals: what each light had by the end of each year.
        for id in counts.keys {
            var sum = 0
            counts[id] = counts[id]!.map { sum += $0; return sum }
        }
        years = Array(start...end)
        tally = counts
    }

    /// Worth a control only with more than one year to look back over.
    var spansYears: Bool { years.count > 1 }

    /// How many of `light`'s visits had been made by the end of `year`; nil is now, all of them.
    func visits(_ light: GlobeLight, by year: Int?) -> Int {
        guard let year, let first = years.first else { return light.visits }
        guard year >= first else { return 0 }
        guard let row = tally[light.id] else { return 0 }
        return min(light.visits, row[min(year - first, row.count - 1)])
    }
}

/// Where a tap on the globe lands.
enum GlobeTap {
    /// Whether `coordinate` is on the side of the Earth facing a camera over `center`, far
    /// enough from the rim to be seen and touched: within `limit` degrees of arc.
    static func faces(_ coordinate: CLLocationCoordinate2D, from center: CLLocationCoordinate2D, limit: Double = 78) -> Bool {
        let rad = Double.pi / 180
        let a = coordinate.latitude * rad, b = center.latitude * rad
        let cosine = sin(a) * sin(b) + cos(a) * cos(b) * cos((coordinate.longitude - center.longitude) * rad)
        return acos(max(-1, min(1, cosine))) / rad <= limit
    }

    /// The light nearest a tap at `point`, if one is within `radius` points of it. Lights are a
    /// few points across, so the reach is generous and the closest wins.
    static func nearest<ID>(to point: CGPoint, among lights: [(id: ID, point: CGPoint)], within radius: CGFloat) -> ID? {
        lights
            .map { ($0.id, hypot($0.point.x - point.x, $0.point.y - point.y)) }
            .filter { $0.1 <= radius }
            .min { $0.1 < $1.1 }?.0
    }

    /// The city a light stands for: the nearest city to it, within `meters`.
    static func city(at coordinate: CLLocationCoordinate2D, in cities: [CitySummary], within meters: CLLocationDistance = 150_000) -> CitySummary? {
        let here = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return cities
            .map { ($0, here.distance(from: CLLocation(latitude: $0.center.onMap.latitude, longitude: $0.center.onMap.longitude))) }
            .filter { $0.1 <= meters }
            .min { $0.1 < $1.1 }?.0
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

    /// Written only when it has changed. Any write to the defaults, even of the same value, has
    /// every page with a stored setting draw itself again; the globe among them, which then
    /// remembered its cities again, and so on for as long as the app was open.
    static func save(_ cities: Set<String>, to defaults: UserDefaults = .standard) {
        guard load(defaults) != cities else { return }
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
