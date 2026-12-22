import Foundation
import CoreLocation
import SwiftData
import Observation

/// Five long views of everyday life, from the person's own records: how far the everyday
/// reaches, the cities of the most days, the way travelled most, the places not been to
/// lately, and how the main city and everyday way changed from year to year. Each is nil or
/// empty when the records can't say it truly.
struct LifeStories: Sendable {
    /// A stay reduced to what the stories read, so they can be worked out anywhere.
    struct Visit: Sendable {
        var arrival: Date
        var departure: Date
        var latitude: Double
        var longitude: Double
        /// The place's own name (not a street or a city standing in for one); nil when it has none.
        var place: String?
        /// The city under the name the app shows for it.
        var city: String?
        /// From a photo or put in by hand: somewhere been, but nothing about the way there.
        var recalled = false
        /// The stay it was read from, for a picture of the place.
        var id: PersistentIdentifier?

        var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
    }

    /// How far from the middle of everyday life most days stayed, in the latest year with
    /// enough days, beside the year before it when that one has enough too.
    struct Radius: Sendable, Equatable {
        struct Reach: Sendable, Equatable {
            var year: Int
            /// The distance from home that holds four days in five.
            var meters: Double
            var days: Int
        }
        /// The farthest point of a day, as seen from home.
        struct Point: Sendable, Equatable {
            var bearing: Double
            var meters: Double
        }
        var current: Reach
        var previous: Reach?
        var points: [Point]
        /// The middle of it all, latitude and longitude as recorded; what the map is centred on.
        var home: SIMD2<Double>?
    }

    struct CityDays: Sendable, Equatable {
        var name: String
        var days: Int
    }

    struct Route: Sendable, Equatable {
        var from: String
        var to: String
        var times: Int
        /// The latest of these journeys that was recorded, in map coordinates; empty when none was.
        var path: [SIMD2<Float>]
        /// The two places, for a straight line when no journey between them was recorded.
        var ends: [SIMD2<Float>]
        /// From one end to the other, as the crow flies.
        var span: Double
    }

    struct Lapsed: Sendable, Equatable {
        var name: String
        var city: String?
        /// Days with a visit.
        var visits: Int
        var last: Date
        var latitude = 0.0
        var longitude = 0.0
        /// The last stay there.
        var stay: PersistentIdentifier?
    }

    struct Year: Sendable, Equatable {
        var year: Int
        var city: String
        var cityDays: Int
        var route: (from: String, to: String, times: Int)?

        static func == (a: Year, b: Year) -> Bool {
            a.year == b.year && a.city == b.city && a.cityDays == b.cityDays
                && a.route?.from == b.route?.from && a.route?.to == b.route?.to && a.route?.times == b.route?.times
        }
    }

    var radius: Radius?
    var cities: [CityDays] = []
    var route: Route?
    var lapsed: [Lapsed] = []
    var years: [Year] = []

    var isEmpty: Bool { radius == nil && cities.isEmpty && route == nil && lapsed.isEmpty && years.isEmpty }

    init(visits: [Visit], lines: [AtlasLine] = [], now: Date = Date(), calendar: Calendar = .current) {
        radius = Self.radius(visits, now: now, calendar: calendar)
        cities = Self.cities(visits, now: now, calendar: calendar)
        route = Self.route(visits, lines: lines)
        lapsed = Self.lapsed(visits, now: now, calendar: calendar)
        years = Self.years(visits, now: now, calendar: calendar)
    }

    // MARK: Days

    /// Every calendar day a visit touches; a long stay counts each of its days, up to a month.
    static func days(of visit: Visit, now: Date, calendar: Calendar) -> [Date] {
        let end = min(max(visit.departure, visit.arrival), now)
        return Array(calendar.days(in: DateInterval(start: visit.arrival, end: max(end, visit.arrival))).prefix(31))
    }

    // MARK: Life radius

    /// Days a year needs before its radius says anything.
    static let radiusDays = 14
    /// The share of days the radius holds.
    static let radiusShare = 0.8

    static func radius(_ visits: [Visit], now: Date, calendar: Calendar) -> Radius? {
        // Only recorded days: a year known from photos alone has no everyday to measure.
        let recorded = visits.filter { !$0.recalled }
        let byYear = Dictionary(grouping: recorded) { calendar.component(.year, from: $0.arrival) }
        func reach(_ year: Int) -> (reach: Radius.Reach, points: [Radius.Point], home: CLLocation)? {
            guard let inYear = byYear[year], let home = home(of: inYear) else { return nil }
            var farthest: [Date: (meters: Double, visit: Visit)] = [:]
            for visit in inYear {
                let meters = visit.location.distance(from: home)
                for day in days(of: visit, now: now, calendar: calendar) where calendar.component(.year, from: day) == year {
                    if (farthest[day]?.meters ?? -1) < meters { farthest[day] = (meters, visit) }
                }
            }
            guard farthest.count >= radiusDays else { return nil }
            let sorted = farthest.values.map(\.meters).sorted()
            let index = min(sorted.count - 1, max(0, Int((Double(sorted.count) * radiusShare).rounded(.up)) - 1))
            let points = farthest.keys.sorted().compactMap { day -> Radius.Point? in
                guard let entry = farthest[day], entry.meters > 0 else { return nil }
                return Radius.Point(bearing: bearing(from: home.coordinate, to: entry.visit.location.coordinate), meters: entry.meters)
            }
            return (Radius.Reach(year: year, meters: sorted[index], days: farthest.count), points, home)
        }
        // The latest year with enough days: in early January, last year still speaks.
        for year in byYear.keys.sorted(by: >) {
            guard let current = reach(year) else { continue }
            return Radius(current: current.reach, previous: reach(year - 1)?.reach, points: current.points,
                          home: SIMD2(current.home.coordinate.latitude, current.home.coordinate.longitude))
        }
        return nil
    }

    /// Where the most time was spent, by ~200 m squares, as `HomeBase` finds it.
    static func home(of visits: [Visit]) -> CLLocation? {
        var time: [Int64: (TimeInterval, Visit)] = [:]
        for visit in visits {
            let key = Int64((visit.latitude / 0.002).rounded(.down)) &* 1_000_003 &+ Int64((visit.longitude / 0.002).rounded(.down))
            let duration = min(max(visit.departure.timeIntervalSince(visit.arrival), 0), 3 * 86_400)
            time[key] = ((time[key]?.0 ?? 0) + duration, time[key]?.1 ?? visit)
        }
        // As long in two places: always the same one of them.
        return time.max { ($0.value.0, $0.key) < ($1.value.0, $1.key) }?.value.1.location
    }

    static func bearing(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let φ1 = a.latitude * .pi / 180, φ2 = b.latitude * .pi / 180
        let Δλ = (b.longitude - a.longitude) * .pi / 180
        let y = sin(Δλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(Δλ)
        return atan2(y, x)
    }

    // MARK: City time

    static func cityDays(_ visits: [Visit], now: Date, calendar: Calendar) -> [CityDays] {
        var days: [String: Set<Date>] = [:]
        for visit in visits {
            guard let city = visit.city else { continue }
            days[city, default: []].formUnion(Self.days(of: visit, now: now, calendar: calendar))
        }
        return days.map { CityDays(name: $0.key, days: $0.value.count) }
            .sorted { $0.days != $1.days ? $0.days > $1.days : $0.name < $1.name }
    }

    /// The five cities of the most days; only once there are two to rank.
    static func cities(_ visits: [Visit], now: Date, calendar: Calendar) -> [CityDays] {
        let all = cityDays(visits, now: now, calendar: calendar)
        return all.count >= 2 ? Array(all.prefix(5)) : []
    }

    // MARK: Places

    /// A named place: visits under the same name within a few hundred metres of each other.
    struct Place {
        var name: String
        var city: String?
        var latitude: Double
        var longitude: Double
        var visits: [Visit] = []
        var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
    }

    /// Visits with a place's own name, grouped into places; each visit's place by index.
    static func places(_ visits: [Visit]) -> (places: [Place], index: [Int?]) {
        var places: [Place] = []
        var byName: [String: [Int]] = [:]
        var index: [Int?] = Array(repeating: nil, count: visits.count)
        for (i, visit) in visits.enumerated() {
            guard let name = visit.place else { continue }
            let near = byName[name]?.first { places[$0].location.distance(from: visit.location) < 300 }
            if let near {
                places[near].visits.append(visit)
                index[i] = near
            } else {
                places.append(Place(name: name, city: visit.city, latitude: visit.latitude, longitude: visit.longitude, visits: [visit]))
                byName[name, default: []].append(places.count - 1)
                index[i] = places.count - 1
            }
        }
        return (places, index)
    }

    // MARK: Most travelled

    /// A journey between places `a` and `b` (a < b), `forward` when it went from `a` to `b`.
    struct Trip {
        var a: Int
        var b: Int
        var forward: Bool
        var left: Date
        var arrived: Date
    }

    /// Journeys between two places, either way, from one recorded stay to the next.
    static func journeys(_ visits: [Visit]) -> (places: [Place], trips: [Trip]) {
        let recorded = visits.filter { !$0.recalled }.sorted { $0.arrival < $1.arrival }
        let (places, index) = places(recorded)
        var trips: [Trip] = []
        for i in recorded.indices.dropFirst() {
            guard let from = index[i - 1], let to = index[i], from != to else { continue }
            let left = recorded[i - 1].departure, arrived = recorded[i].arrival
            // A gap of more than six hours is a hole in the record, not a journey.
            guard arrived >= left, arrived.timeIntervalSince(left) < 6 * 3600,
                  places[from].location.distance(from: places[to].location) > 200 else { continue }
            trips.append(Trip(a: min(from, to), b: max(from, to), forward: from < to, left: left, arrived: arrived))
        }
        return (places, trips)
    }

    /// Times a way must be travelled before it's the one most travelled.
    static let routeTimes = 3

    static func route(_ visits: [Visit], lines: [AtlasLine]) -> Route? {
        let (places, trips) = journeys(visits)
        guard let best = topPair(trips) else { return nil }
        let (a, b) = (places[best.a], places[best.b])
        let both = trips.filter { $0.a == best.a && $0.b == best.b }
        var path: [SIMD2<Float>] = []
        for trip in both.reversed().prefix(20) where path.count < 2 {
            path = lines.filter { $0.mode != .flying && $0.start >= trip.left.addingTimeInterval(-60) && $0.start < trip.arrived }
                .flatMap { $0.levels.first ?? [] }
        }
        // The place left from most often comes first.
        let (first, second) = both.count(where: \.forward) * 2 >= both.count ? (a, b) : (b, a)
        let ends = [first, second].map { SIMD2(Float($0.latitude), Float($0.longitude)) }
        return Route(from: first.name, to: second.name, times: best.times, path: path, ends: ends,
                     span: a.location.distance(from: b.location))
    }

    private static func topPair(_ trips: [Trip]) -> (a: Int, b: Int, times: Int)? {
        var counts: [Int64: (a: Int, b: Int, times: Int, last: Date)] = [:]
        for trip in trips {
            let key = Int64(trip.a) << 32 | Int64(trip.b)
            let earlier = counts[key]
            counts[key] = (trip.a, trip.b, (earlier?.times ?? 0) + 1, max(earlier?.last ?? .distantPast, trip.arrived))
        }
        guard let best = counts.values.max(by: { $0.times != $1.times ? $0.times < $1.times : $0.last < $1.last }),
              best.times >= routeTimes else { return nil }
        return (best.a, best.b, best.times)
    }

    // MARK: Not been in a while

    /// Days of visits that make a place one you used to go to often.
    static let lapsedVisits = 5
    /// And how long since the last before it counts as a while.
    static let lapsedDays = 60

    static func lapsed(_ visits: [Visit], now: Date, calendar: Calendar) -> [Lapsed] {
        let (places, _) = places(visits)
        let found = places.compactMap { place -> Lapsed? in
            let days = Set(place.visits.map { calendar.startOfDay(for: $0.arrival) }).sorted()
            guard days.count >= lapsedVisits, let first = days.first, let last = days.last else { return nil }
            // Often over weeks, not five days of one holiday.
            let span = calendar.dateComponents([.day], from: first, to: last).day ?? 0
            let since = calendar.dateComponents([.day], from: last, to: calendar.startOfDay(for: now)).day ?? 0
            let usual = Double(span) / Double(days.count - 1)
            guard span >= 21, since >= lapsedDays, Double(since) >= usual * 4 else { return nil }
            let latest = place.visits.max { $0.arrival < $1.arrival }
            return Lapsed(name: place.name, city: place.city, visits: days.count, last: latest?.arrival ?? last,
                          latitude: place.latitude, longitude: place.longitude, stay: latest?.id)
        }
        return Array(found.sorted { $0.visits != $1.visits ? $0.visits > $1.visits : $0.last > $1.last }.prefix(3))
    }

    // MARK: How life changed

    /// Days the main city needs in a year before that year is part of the story.
    static let yearCityDays = 14

    static func years(_ visits: [Visit], now: Date, calendar: Calendar) -> [Year] {
        let byYear = Dictionary(grouping: visits) { calendar.component(.year, from: $0.arrival) }
        let years = byYear.keys.sorted(by: >).compactMap { year -> Year? in
            let inYear = byYear[year] ?? []
            guard let main = cityDays(inYear, now: now, calendar: calendar).first, main.days >= yearCityDays else { return nil }
            let (places, trips) = journeys(inYear)
            let route = topPair(trips).map { (from: places[$0.a].name, to: places[$0.b].name, times: $0.times) }
            return Year(year: year, city: main.name, cityDays: main.days, route: route)
        }
        return years.count >= 2 ? Array(years.prefix(4)) : []
    }
}

/// The stories, worked out on a background context whenever the places or the roads change,
/// and kept so the page shows the last of them at once.
@MainActor
@Observable
final class LifeStoriesCache {
    static let shared = LifeStoriesCache()

    private(set) var stories: LifeStories?
    @ObservationIgnored private var key = ""
    @ObservationIgnored private var running: Task<Void, Never>?

    private init() {}

    func update(container: ModelContainer, revision: Int, lines: [AtlasLine]) {
        let key = "\(revision)-\(lines.count)"
        guard key != self.key else { return }
        self.key = key
        running?.cancel()
        running = Task {
            let stories = await Task.detached(priority: .utility) {
                LifeStories(visits: Self.visits(in: ModelContext(container)), lines: lines)
            }.value
            guard !Task.isCancelled else { return }
            self.stories = stories
        }
    }

    nonisolated static func visits(in context: ModelContext) -> [LifeStories.Visit] {
        let stays = (try? context.fetch(FetchDescriptor<Stay>())) ?? []
        let names = CityNames.canonical(for: stays)
        return stays.map { stay in
            LifeStories.Visit(arrival: stay.arrival, departure: stay.departure ?? Date(), latitude: stay.latitude,
                              longitude: stay.longitude, place: stay.customName ?? stay.placeName,
                              city: CityNames.key(stay).flatMap { names[$0] } ?? stay.city, recalled: stay.isRecalled,
                              id: stay.persistentModelID)
        }
    }
}
