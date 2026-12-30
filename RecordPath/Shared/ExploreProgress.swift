import Foundation
import Observation

/// How much of the world, or of China, has been seen: the counts under the globe on Places,
/// a share explored and the distance travelled there.
struct ExploreProgress: Equatable {
    enum Scope: String, CaseIterable, Identifiable {
        case world, china
        var id: String { rawValue }
    }

    /// China as the province seals have it: the mainland, Hong Kong, Macao and Taiwan.
    static let chinaCodes: Set<String> = ["CN", "HK", "MO", "TW"]

    /// The China page is for people from there: by nationality, or, unset, the country they've
    /// spent most time in, or, before anything is recorded, the phone's region. Everyone else
    /// sees the world alone.
    static func showsChina(home: String?) -> Bool {
        guard let code = home ?? Locale.current.region?.identifier else { return true }
        return chinaCodes.contains(code)
    }
    static let chinaProvinces = 34
    /// Every city `ChinaCities` lists: 333 prefectures, the 30 counties and cities provinces run directly, and 4
    /// municipalities on the mainland, Hong Kong, Macao, and Taiwan's 22 cities and counties.
    static let chinaCities = 391
    static let equator = 40_075_000.0
    /// East to west, the Pamirs to where the Heilongjiang meets the Ussuri.
    static let acrossChina = 5_200_000.0

    var scope: Scope
    /// Countries and regions for the world, provinces for China.
    var regions = 0
    var cities = 0
    var sights = 0
    var days = 0
    /// What the share is counted in, and out of how many.
    var reached = 0
    var total = 1
    var distance = 0.0

    var share: Double { total > 0 ? min(1, Double(reached) / Double(total)) : 0 }
    /// Times around the equator, or across China.
    var laps: Double { distance / (scope == .world ? Self.equator : Self.acrossChina) }

    /// "0.8%" under ten percent, "22%" above: the first places shouldn't read as nothing.
    var shareText: String {
        share.formatted(.percent.precision(.fractionLength(share > 0 && share < 0.1 ? 1 : 0)).locale(appLocale))
    }

    var lapsText: String {
        laps.formatted(.number.precision(.fractionLength(laps < 10 ? 1 : 0)).locale(appLocale))
    }

    init(scope: Scope) { self.scope = scope }

    init(scope: Scope, world: WorldInsights, provinces: Int, chinaCities: Int, countryTotal: Int, distance: Double) {
        self.scope = scope
        self.distance = distance
        switch scope {
        case .world:
            regions = world.countries.count
            cities = world.cityCount
            sights = world.landmarks.count
            days = world.trackedDays
            reached = regions
            total = countryTotal
        case .china:
            let inChina = world.countries.filter { Self.chinaCodes.contains($0.code) }
            regions = provinces
            // Told by `ChinaCities`, as the list of them does: a county-level city or a town under its own name isn't one more.
            cities = chinaCities
            sights = world.landmarks.count { $0.countryCode.map(Self.chinaCodes.contains) ?? false }
            days = inChina.reduce(into: Set<Date>()) { $0.formUnion($1.days) }.count
            reached = cities
            total = Self.chinaCities
        }
    }

    /// Everything travelled, and the part of it on the ground in China.
    static func distances(lines: [AtlasLine], stays: [Stay]) -> [Scope: Double] {
        let china = RoutePlace.all(from: stays).filter { place in
            place.level == .country && chinaCodes.contains { place.id == "country|\($0)" }
        }
        return distances(lines: lines, china: china)
    }

    private static func distances(lines: [AtlasLine], china: [RoutePlace]) -> [Scope: Double] {
        var totals: [Scope: Double] = [.world: 0, .china: 0]
        for line in lines {
            totals[.world, default: 0] += line.distance
            if china.contains(where: { $0.contains(line) }) { totals[.china, default: 0] += line.distance }
        }
        return totals
    }

    /// The distances as they stood at the end of each of `years`: only what was travelled by then.
    static func distances(lines: [AtlasLine], stays: [Stay], years: [Int], calendar: Calendar = .current) -> [Int: [Scope: Double]] {
        let china = RoutePlace.all(from: stays).filter { place in
            place.level == .country && chinaCodes.contains { place.id == "country|\($0)" }
        }
        var result: [Int: [Scope: Double]] = [:]
        for year in years {
            guard let end = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) else { continue }
            result[year] = distances(lines: lines.filter { $0.start < end }, china: china)
        }
        return result
    }
}

/// How far all the roads go, in the world and in China: the line under the globe, and the widgets'. Every road is held
/// against every place for it, which is over a moment after the page has opened; until then it's what it came to last time.
@MainActor
@Observable
final class Travelled {
    static let shared = Travelled()

    private(set) var distances: [ExploreProgress.Scope: Double]
    @ObservationIgnored private let kept = KeptFile<[String: Double]>("travelled.json", empty: [:])
    /// The roads and places `distances` was last worked out from.
    @ObservationIgnored private var workedOutFrom = ""

    private init() {
        distances = Dictionary(uniqueKeysWithValues: kept.value.compactMap { key, metres in
            ExploreProgress.Scope(rawValue: key).map { ($0, metres) }
        })
    }

    func update() async {
        let atlas = RouteAtlas.shared, summaries = PlaceSummaries.shared
        await atlas.load()
        let lines = atlas.lines, from = "\(lines.count)-\(summaries.stays.count)"
        guard from != workedOutFrom, let made = await summaries.compute({ ExploreProgress.distances(lines: lines, stays: $0) }),
              !Task.isCancelled else { return }
        workedOutFrom = from
        distances = made
        kept.value = Dictionary(uniqueKeysWithValues: made.map { ($0.key.rawValue, $0.value) })
    }

    func forget() {
        distances = [:]
        workedOutFrom = ""
        kept.remove()
    }
}
