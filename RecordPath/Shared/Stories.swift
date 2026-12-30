import Foundation
import CoreLocation
import SwiftData

/// Where the person lives, as the history tells it: the place they called home (of several, the
/// one they are mostly at), or else the place they spent the most time at.
struct HomeBase: Sendable {
    let latitude: Double
    let longitude: Double
    let countryCode: String?
    let city: String?

    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }

    /// Home's city under the same name `CityNames.canonical` gives the stays, so "Shanghai"
    /// and "上海" are the same place when they're compared.
    func cityName(in names: [String: String]) -> String? {
        city.map { names["\(countryCode ?? "")|\($0)"] ?? $0 }
    }

    static func find(in stays: [Stay], now: Date = Date()) -> HomeBase? {
        let marked = stays.filter { $0.categoryRaw == "home" }
        guard let newest = marked.max(by: { $0.arrival < $1.arrival }) else { return mostTime(in: stays).map(HomeBase.init) }
        // Someone may have marked only the home they grew up in and live elsewhere, or have two.
        // Home is the one near which they have mostly been these two months, or else this year;
        // where that is nowhere near one, it's the place they are mostly at there.
        for days in [60.0, 365.0] {
            let since = now.addingTimeInterval(-days * 86_400)
            guard let usual = HomeBases.usual(among: stays.filter { $0.arrival >= since }) else { continue }
            func isNear(_ stay: Stay) -> Bool { stay.location.distance(from: usual) <= HomeBases.awayDistance }
            if let home = mostTime(in: marked.filter { $0.arrival >= since && isNear($0) }) { return HomeBase(home) }
            if days == 365, let home = mostTime(in: stays.filter(isNear)) { return HomeBase(home) }
        }
        return HomeBase(newest)
    }

    /// ~200 m cells, weighted by time spent; photo visits have no length and don't count.
    private static func mostTime(in stays: [Stay]) -> Stay? {
        var time: [Int64: (TimeInterval, Stay)] = [:]
        for stay in stays where !stay.isRecalled {
            let key = Int64((stay.latitude / 0.002).rounded(.down)) &* 1_000_003 &+ Int64((stay.longitude / 0.002).rounded(.down))
            let duration = min(stay.duration, 3 * 86_400)
            time[key] = ((time[key]?.0 ?? 0) + duration, time[key]?.1 ?? stay)
        }
        // Two places with as much time: always the same one of them.
        return time.max { ($0.value.0, $0.key) < ($1.value.0, $1.key) }?.value.1
    }
}

private extension HomeBase {
    init(_ stay: Stay) {
        self.init(latitude: stay.latitude, longitude: stay.longitude, countryCode: stay.countryCode, city: stay.city)
    }
}

// MARK: Firsts

/// A first in the person's life as the app has seen it: the first time abroad, in a country,
/// in a city or at a place worth a lifetime. Only places: a history brought in from photos
/// knows where someone was, not their first flight or first night away, and calling the first
/// one it happens to hold "the first" would be wrong.
struct LifeFirst: Identifiable, Sendable {
    enum Kind: String, Sendable {
        case beginning, abroad, country, city, mustSee

        var symbol: String {
            switch self {
            case .beginning: "sparkles"
            case .abroad: "airplane.departure"
            case .country: "flag.fill"
            case .city: "building.2.fill"
            case .mustSee: "star.fill"
            }
        }
    }

    let kind: Kind
    let date: Date
    let title: String
    let place: String?
    /// For a place worth a lifetime, which one, for its photograph.
    var mustSeeID: String? = nil
    /// Where and until when it was, to find a photo the person took there.
    var latitude: Double? = nil
    var longitude: Double? = nil
    var until: Date? = nil
    var countryCode: String? = nil
    var id: String { "\(kind.rawValue)|\(title)|\(date.timeIntervalSince1970)" }
}

/// The furthest places in each direction, and from home.
struct LifeExtremes: Sendable {
    struct Point: Sendable {
        let name: String
        /// The country, with its flag.
        let detail: String
        let latitude: Double
        let longitude: Double
        let date: Date
        var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    }

    var north: Point?
    var south: Point?
    var east: Point?
    var west: Point?
    var farthest: Point?
    var farthestDistance: Double = 0
}

enum LifeFirsts {
    /// `country` is the person's own: going anywhere else is going abroad. The town of any home
    /// (`homes` are the ones set in Settings) is no city they came to for the first time.
    static func find(stays: [Stay], home: HomeBase?, country: String?, homes: [Home] = [],
                     basics: PlaceBasics? = nil) -> (firsts: [LifeFirst], extremes: LifeExtremes) {
        let ordered = stays.sorted { $0.arrival < $1.arrival }
        var firsts: [LifeFirst] = []
        var extremes = LifeExtremes()
        guard let first = ordered.first else { return ([], extremes) }
        func name(_ stay: Stay) -> String { [stay.displayName, stay.city].compactMap { $0 }.removingDuplicates().joined(separator: " · ") }
        /// A first that happened at a stay, with where and how long, for its picture.
        func make(_ kind: LifeFirst.Kind, _ stay: Stay, title: String, place: String?) -> LifeFirst {
            LifeFirst(kind: kind, date: stay.arrival, title: title, place: place, latitude: stay.latitude,
                      longitude: stay.longitude, until: stay.departure, countryCode: stay.countryCode)
        }

        firsts.append(make(.beginning, first, title: String(localized: "故事从这里开始", bundle: .appLanguage), place: name(first)))

        // Countries and cities, in the order they first happened.
        let homeCountry = country ?? home?.countryCode
        var countries = Set<String>(), cities = Set<String>()
        var wentAbroad = false
        let basics = basics ?? PlaceBasics(stays)
        let cityNames = basics.cityNames, passingThrough = basics.passingThrough
        var homeCities = Set([home?.cityName(in: cityNames)].compactMap { $0 })
        for stay in ordered where stay.categoryRaw == "home" { if let city = CityNames.key(stay).flatMap({ cityNames[$0] }) { homeCities.insert(city) } }
        for home in homes { if let city = home.city { homeCities.insert(cityNames["\(home.countryCode ?? "")|\(city)"] ?? city) } }
        for stay in ordered {
            let counted = !passingThrough.contains(stay.persistentModelID)
            if counted, let code = stay.countryCode, countries.insert(code).inserted, code != homeCountry, homeCountry != nil {
                let country = appLocale.regionName(code) ?? stay.country ?? code
                let title = wentAbroad
                    ? String(localized: "第一次到\(country)", bundle: .appLanguage)
                    : String(localized: "第一次出国，去了\(country)", bundle: .appLanguage)
                firsts.append(make(wentAbroad ? .country : .abroad, stay, title: title, place: stay.city))
                wentAbroad = true
            }
            if counted, let key = CityNames.key(stay), let city = cityNames[key], !homeCities.contains(city),
               cities.insert("\(stay.countryCode ?? "")|\(city)").inserted, stay.countryCode == homeCountry || homeCountry == nil {
                firsts.append(make(.city, stay, title: String(localized: "第一次到\(city)", bundle: .appLanguage), place: nil))
            }
        }

        // Places worth a lifetime.
        let visits = stays.map { MustSee.Visit(latitude: $0.latitude, longitude: $0.longitude, arrival: $0.arrival, countryCode: $0.countryCode) }
        let places = MustSee.china + MustSee.world
        for (id, date) in MustSee.firstVisits(places, visits: visits) {
            guard let place = places.first(where: { $0.id == id }) else { continue }
            firsts.append(LifeFirst(kind: .mustSee, date: date,
                                    title: String(localized: "第一次到\(place.localizedName)", bundle: .appLanguage),
                                    place: place.localizedRegion, mustSeeID: place.id))
        }

        // The ends of the map.
        // A sight by its name, anywhere else by its town: a street number says nothing here.
        func point(_ stay: Stay) -> LifeExtremes.Point {
            let title = (stay.isLandmark ? stay.placeName : nil) ?? stay.customName ?? stay.city ?? stay.displayName
            let country = stay.countryCode.map { appLocale.regionName($0) ?? $0 } ?? stay.country ?? ""
            return LifeExtremes.Point(name: title, detail: "\(String.flag(for: stay.countryCode)) \(country)".trimmingCharacters(in: .whitespaces),
                                      latitude: stay.latitude, longitude: stay.longitude, date: stay.arrival)
        }
        if let s = stays.max(by: { $0.latitude < $1.latitude }) { extremes.north = point(s) }
        if let s = stays.min(by: { $0.latitude < $1.latitude }) { extremes.south = point(s) }
        if let s = stays.max(by: { $0.longitude < $1.longitude }) { extremes.east = point(s) }
        if let s = stays.min(by: { $0.longitude < $1.longitude }) { extremes.west = point(s) }
        if let home, let far = stays.max(by: { $0.location.distance(from: home.location) < $1.location.distance(from: home.location) }) {
            extremes.farthest = point(far)
            extremes.farthestDistance = far.location.distance(from: home.location)
        }
        return (firsts.sorted { $0.date < $1.date }, extremes)
    }
}

// MARK: Portrait

/// What kind of traveller the past year says the person is, with the numbers behind it.
struct TravellerPortrait: Sendable {
    enum Archetype: String, CaseIterable, Sendable {
        case nightWalker, earlyRiser, cityCollector, globetrotter, explorer, homebody, rider, wanderer, commuter, slowWalker

        var title: String {
            switch self {
            case .nightWalker: String(localized: "夜行的散步者", bundle: .appLanguage)
            case .earlyRiser: String(localized: "早起的人", bundle: .appLanguage)
            case .cityCollector: String(localized: "城市收藏家", bundle: .appLanguage)
            case .globetrotter: String(localized: "世界旅人", bundle: .appLanguage)
            case .explorer: String(localized: "好奇的探索者", bundle: .appLanguage)
            case .homebody: String(localized: "恋家的人", bundle: .appLanguage)
            case .rider: String(localized: "风一样的骑行者", bundle: .appLanguage)
            case .wanderer: String(localized: "用双脚丈量的人", bundle: .appLanguage)
            case .commuter: String(localized: "城市的通勤者", bundle: .appLanguage)
            case .slowWalker: String(localized: "慢慢走的人", bundle: .appLanguage)
            }
        }

        var symbol: String {
            switch self {
            case .nightWalker: "moon.stars.fill"
            case .earlyRiser: "sunrise.fill"
            case .cityCollector: "building.2.crop.circle.fill"
            case .globetrotter: "globe.asia.australia.fill"
            case .explorer: "binoculars.fill"
            case .homebody: "house.fill"
            case .rider: "bicycle"
            case .wanderer: "figure.walk"
            case .commuter: "tram.fill"
            case .slowWalker: "leaf.fill"
            }
        }

        /// Gradient for the card, top to bottom.
        var colors: [(Double, Double, Double)] {
            switch self {
            case .nightWalker: [(0.16, 0.14, 0.42), (0.45, 0.28, 0.66)]
            case .earlyRiser: [(1.0, 0.62, 0.38), (1.0, 0.84, 0.55)]
            case .cityCollector: [(0.36, 0.30, 0.86), (0.62, 0.52, 1.0)]
            case .globetrotter: [(0.05, 0.42, 0.78), (0.32, 0.74, 0.95)]
            case .explorer: [(0.09, 0.55, 0.45), (0.45, 0.82, 0.6)]
            case .homebody: [(0.85, 0.42, 0.35), (1.0, 0.72, 0.55)]
            case .rider: [(0.0, 0.55, 0.62), (0.32, 0.86, 0.80)]
            case .wanderer: [(0.18, 0.55, 0.28), (0.55, 0.82, 0.42)]
            case .commuter: [(0.15, 0.32, 0.62), (0.42, 0.6, 0.9)]
            case .slowWalker: [(0.42, 0.5, 0.36), (0.72, 0.78, 0.58)]
            }
        }
    }

    /// Shares of the year's ground travel, 0…1.
    var night = 0.0
    var early = 0.0
    var onFoot = 0.0
    var cycling = 0.0
    var riding = 0.0
    /// Share of places first seen in the past three months.
    var newPlaces = 0.0
    /// Share of the past three months' time spent at home.
    var atHome = 0.0
    var cities = 0
    var countries = 0
    var distance = 0.0
    /// The year's ground travel by the hour of the day it set out in: 24 shares, midnight first.
    var hours = [Double](repeating: 0, count: 24)

    var ranked: [Archetype] {
        let scores: [(Archetype, Double)] = [
            (.nightWalker, night / 0.3), (.earlyRiser, early / 0.2), (.cityCollector, Double(cities) / 15),
            (.globetrotter, Double(countries) / 8), (.explorer, newPlaces / 0.4), (.homebody, atHome / 0.7),
            (.rider, cycling / 0.3), (.wanderer, onFoot / 0.5), (.commuter, riding / 0.65),
        ]
        let fitting = scores.filter { $0.1 >= 1 }.sorted { $0.1 > $1.1 }.map(\.0)
        return fitting.isEmpty ? [.slowWalker] : fitting
    }

    var archetype: Archetype { ranked[0] }
    var traits: [Archetype] { Array(ranked.dropFirst().prefix(2)) }

    /// One line on why, in the person's own numbers.
    var reason: String {
        func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0)).locale(appLocale)) }
        return switch archetype {
        case .nightWalker: String(localized: "过去一年 \(percent(night)) 的路，是晚上九点以后走的。", bundle: .appLanguage)
        case .earlyRiser: String(localized: "过去一年 \(percent(early)) 的路，是早上八点以前走的。", bundle: .appLanguage)
        case .cityCollector: String(localized: "过去一年去了 \(cities) 座城市，每一座都留下了你的名字。", bundle: .appLanguage)
        case .globetrotter: String(localized: "过去一年走过 \(countries) 个国家和地区，世界在你脚下变小了。", bundle: .appLanguage)
        case .explorer: String(localized: "最近三个月去的地方，\(percent(newPlaces)) 是第一次去。", bundle: .appLanguage)
        case .homebody: String(localized: "最近三个月，\(percent(atHome)) 的时间在家。家是最好的地方。", bundle: .appLanguage)
        case .rider: String(localized: "过去一年 \(percent(cycling)) 的路是骑车走的，风一直在你身边。", bundle: .appLanguage)
        case .wanderer: String(localized: "过去一年 \(percent(onFoot)) 的路是一步一步走出来的。", bundle: .appLanguage)
        case .commuter: String(localized: "过去一年 \(percent(riding)) 的路在车上和地铁里，城市在窗外流过。", bundle: .appLanguage)
        case .slowWalker: String(localized: "不急不忙，每一段路都慢慢走。", bundle: .appLanguage)
        }
    }

    init() {}

    init(stays: [Stay], chunks: [TrackChunk], home: HomeBase?, now: Date = Date(), basics: PlaceBasics? = nil) {
        let calendar = Calendar.current
        let yearAgo = now.addingTimeInterval(-365 * 86_400)
        let ground = chunks.filter { $0.startDate >= yearAgo && $0.mode != .flying }
        let total = ground.reduce(0) { $0 + $1.distance }
        distance = total
        if total > 0 {
            func share(_ include: (TrackChunk) -> Bool) -> Double { ground.filter(include).reduce(0) { $0 + $1.distance } / total }
            for chunk in ground { hours[calendar.component(.hour, from: chunk.startDate)] += chunk.distance / total }
            night = share { let h = calendar.component(.hour, from: $0.startDate); return h >= 21 || h < 4 }
            early = share { (4..<8).contains(calendar.component(.hour, from: $0.startDate)) }
            onFoot = share { $0.mode == .walking || $0.mode == .running }
            cycling = share { $0.mode == .cycling }
            riding = share { $0.mode == .automotive || $0.mode == .subway || $0.mode == .train || $0.mode == .boat }
        }
        let basics = basics ?? PlaceBasics(stays)
        let cityNames = basics.cityNames
        let year = stays.filter { $0.arrival >= yearAgo && !basics.passingThrough.contains($0.persistentModelID) }
        cities = Set(year.compactMap { CityNames.key($0).flatMap { cityNames[$0] } }).count
        countries = Set(year.compactMap(\.countryCode)).count

        let quarterAgo = now.addingTimeInterval(-90 * 86_400)
        let recent = stays.filter { $0.arrival >= quarterAgo && !$0.isRecalled }
        if !recent.isEmpty {
            func cell(_ stay: Stay) -> Int64 {
                Int64((stay.latitude / 0.002).rounded(.down)) &* 1_000_003 &+ Int64((stay.longitude / 0.002).rounded(.down))
            }
            let before = Set(stays.filter { $0.arrival < quarterAgo }.map(cell))
            // Without history from before the past three months, everything looks new.
            if !before.isEmpty {
                let places = Set(recent.map(cell))
                newPlaces = Double(places.subtracting(before).count) / Double(places.count)
            }
            if let home {
                let time = recent.reduce(0) { $0 + min($1.duration, 3 * 86_400) }
                // At any of their homes, not only the one they live in.
                let homeTime = recent.filter { $0.categoryRaw == "home" || $0.location.distance(from: home.location) < 200 }.reduce(0) { $0 + min($1.duration, 3 * 86_400) }
                atHome = time > 0 ? homeTime / time : 0
            }
        }
    }
}

// MARK: Echoes

/// A quiet pattern in the person's life, said once: coming back to a city at the same time of
/// year, or a place they used to go to often and haven't for a while.
struct Echo: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    /// A day to open for the memory behind it.
    let day: Date?
}

enum Echoes {
    static func find(stays: [Stay], home: HomeBase?, now: Date = Date(), cityNames: [String: String]? = nil) -> [Echo] {
        var echoes: [Echo] = []
        let calendar = Calendar.current
        let cityNames = cityNames ?? CityNames.canonical(for: stays)
        func city(_ stay: Stay) -> String? { CityNames.key(stay).flatMap { cityNames[$0] } ?? stay.city }

        // Back in a city at the same time of year.
        if let today = stays.first(where: { calendar.isDate($0.arrival, inSameDayAs: now) || ($0.departure == nil && !$0.isRecalled) }),
           let here = city(today), here != home?.cityName(in: cityNames) {
            let year = calendar.component(.year, from: now)
            var years: [Int] = []
            var memory: Date?
            for back in 1...20 {
                guard let then = calendar.date(byAdding: .year, value: -back, to: now) else { break }
                let window = DateInterval(start: then.addingTimeInterval(-20 * 86_400), end: then.addingTimeInterval(20 * 86_400))
                guard let visit = stays.first(where: { window.contains($0.arrival) && city($0) == here }) else { break }
                years.append(year - back)
                memory = memory ?? visit.arrival
            }
            if let memory, !years.isEmpty {
                let title = years.count == 1
                    ? String(localized: "去年的这个时候，你也在\(here)", bundle: .appLanguage)
                    : String(localized: "这是你连续第 \(years.count + 1) 年在这个时节来\(here)", bundle: .appLanguage)
                echoes.append(Echo(id: "return|\(here)|\(year)", title: title,
                                   detail: String(localized: "有些地方，会在每年差不多的时候把你叫回来。", bundle: .appLanguage),
                                   symbol: "arrow.trianglehead.2.clockwise.rotate.90", day: calendar.startOfDay(for: memory)))
            }
        }

        // A place often visited, then not for a while.
        func cell(_ stay: Stay) -> Int64 {
            Int64((stay.latitude / 0.002).rounded(.down)) &* 1_000_003 &+ Int64((stay.longitude / 0.002).rounded(.down))
        }
        var byPlace: [Int64: [Stay]] = [:]
        for stay in stays where !stay.isRecalled { byPlace[cell(stay), default: []].append(stay) }
        let candidates = byPlace.values.compactMap { visits -> (Stay, Int, Date)? in
            guard visits.count >= 6, let last = visits.map(\.arrival).max() else { return nil }
            let months = Set(visits.map { calendar.dateComponents([.year, .month], from: $0.arrival) })
            guard months.count >= 3, now.timeIntervalSince(last) > 90 * 86_400, now.timeIntervalSince(last) < 730 * 86_400 else { return nil }
            let place = visits.max { $0.arrival < $1.arrival }!
            if let home, place.location.distance(from: home.location) < 300 { return nil }
            return (place, visits.count, last)
        }
        if let (place, count, last) = candidates.max(by: { $0.1 < $1.1 }) {
            let months = max(3, calendar.dateComponents([.month], from: last, to: now).month ?? 3)
            let lastText = last.formatted(.dateTime.year().month().day().locale(appLocale))
            echoes.append(Echo(id: "absence|\(cell(place))|\(Int(last.timeIntervalSince1970))",
                               title: String(localized: "你已经 \(months) 个月没去\(place.displayName)了", bundle: .appLanguage),
                               detail: String(localized: "以前你常去，一共去过 \(count) 次。最后一次是 \(lastText)。", bundle: .appLanguage),
                               symbol: "hourglass", day: calendar.startOfDay(for: last)))
        }
        return echoes
    }
}

/// Decides which echo, if any, to say: at most one a week, each only once, gone once dismissed.
@MainActor
enum EchoSchedule {
    private static let currentKey = "echo.current", shownKey = "echo.shownAt", seenKey = "echo.seen"

    static func pick(from echoes: [Echo], now: Date = Date()) -> Echo? {
        let defaults = UserDefaults.standard
        let seen = Set(defaults.stringArray(forKey: seenKey) ?? [])
        let shownAt = defaults.object(forKey: shownKey) as? Date
        // Today's echo stays for the day until it's closed.
        if let current = defaults.string(forKey: currentKey), let shownAt, Calendar.current.isDate(shownAt, inSameDayAs: now) {
            return echoes.first { $0.id == current }
        }
        if let shownAt, now.timeIntervalSince(shownAt) < 7 * 86_400 { return nil }
        guard let echo = echoes.first(where: { !seen.contains($0.id) }) else { return nil }
        defaults.set(echo.id, forKey: currentKey)
        defaults.set(now, forKey: shownKey)
        // An array, not the slice suffix gives back: UserDefaults can't store a slice and throws.
        defaults.set(Array(Array(seen.union([echo.id])).suffix(200)), forKey: seenKey)
        return echo
    }

    static func dismiss() {
        UserDefaults.standard.removeObject(forKey: currentKey)
    }
}
