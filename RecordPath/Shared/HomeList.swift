import Foundation
import CoreLocation
import SwiftData

/// One home as its page lists it: set in Settings, marked on a place's own page, or both.
struct HomeEntry: Identifiable, Hashable, Sendable {
    /// Of the one set in Settings, if it was.
    let homeID: UUID?
    let name: String
    let latitude: Double
    let longitude: Double
    var place: String?
    var city: String?
    var countryCode: String?
    /// Nights slept there while the app was recording.
    var nights = 0
    var isArea = false

    var id: String { homeID?.uuidString ?? "\(name)|\(latitude)|\(longitude)" }
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }

    /// Whether a home set in Settings is this one. A town put down first and the building
    /// marked later, under the same name, are one home.
    func covers(_ home: Home) -> Bool {
        if home.id == homeID { return true }
        guard !isArea else { return false }
        let apart = home.location.distance(from: location)
        if home.isArea { return home.name == name && apart <= HomeBases.awayDistance }
        return apart <= KnownPlaces.radius || (home.name == name && apart <= KnownPlaces.homeReach)
    }
}

/// What the homes page shows, worked out from every visit in the background.
struct HomeList: Sendable {
    /// Somewhere the person slept, which may be a home of theirs.
    struct Place: Identifiable, Hashable, Sendable {
        let name: String
        let city: String?
        let countryCode: String?
        let latitude: Double
        let longitude: Double
        let nights: Int
        var id: String { "\(latitude)|\(longitude)" }
        var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
        var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
        /// The same building.
        func isBy(_ other: Place) -> Bool { location.distance(from: other.location) <= KnownPlaces.radius }
    }

    private(set) var homes: [HomeEntry] = []
    /// Where they live as the app worked it out, for as long as no home is set there.
    private(set) var usual: Place?
    /// Places slept at that are no home yet, the most nights first.
    private(set) var places: [Place] = []
    /// Trips kept that were nothing but going back to one of the homes.
    private(set) var visits: Set<UUID> = []

    init() {}

    init(stays: [Stay], homes set: [Home], trips: [(id: UUID, interval: DateInterval)] = [], now: Date = Date()) {
        let cityNames = CityNames.canonical(for: stays)
        func city(_ stay: Stay) -> String? { CityNames.key(stay).flatMap { cityNames[$0] } ?? stay.city }

        // The places marked as home, each under its name.
        var marked = Clusters(reach: KnownPlaces.homeReach)
        var slept = Clusters(reach: KnownPlaces.radius)
        for stay in stays.map({ (stay: $0, length: $0.duration) }).sorted(by: { $0.length > $1.length }).map(\.stay) {
            let nights = stay.isRecalled ? 0 : Self.nights(stay, now: now)
            if stay.categoryRaw == "home" {
                marked.add(stay, nights: nights, named: stay.customName ?? "")
            } else if nights > 0 {
                slept.add(stay, nights: nights, named: "")
            }
        }

        var left = marked.all
        for home in set where !home.isArea {
            var entry = HomeEntry(homeID: home.id, name: home.name, latitude: home.latitude, longitude: home.longitude,
                                  place: home.place, city: home.city, countryCode: home.countryCode)
            let here = left.indices.filter { entry.covers(Home(name: left[$0].name, latitude: left[$0].latitude, longitude: left[$0].longitude)) }
            // With visits there that never got the home's name.
            entry.nights = here.reduce(0) { $0 + left[$1].nights }
                + slept.all.filter { $0.location.distance(from: entry.location) <= KnownPlaces.radius }.reduce(0) { $0 + $1.nights }
            for index in here.reversed() { left.remove(at: index) }
            homes.append(entry)
        }
        homes += left.map {
            HomeEntry(homeID: nil, name: $0.stay.displayName, latitude: $0.latitude, longitude: $0.longitude,
                      place: $0.stay.placeName ?? $0.stay.street, city: city($0.stay), countryCode: $0.stay.countryCode, nights: $0.nights)
        }
        for home in set where home.isArea && !homes.contains(where: { $0.covers(home) }) {
            homes.append(HomeEntry(homeID: home.id, name: home.name, latitude: home.latitude, longitude: home.longitude,
                                   place: home.place, city: home.city, countryCode: home.countryCode, isArea: true))
        }
        // Where most nights were spent comes first; ones never slept at keep the order they were set in.
        homes = homes.enumerated().sorted { ($0.element.nights, $1.offset) > ($1.element.nights, $0.offset) }.map(\.element)

        let areas = HomeArea.all(marked: stays, set: set)
        let known = homes.filter { !$0.isArea }.map(\.location)
        places = slept.all.filter { place in !Self.isElsewhere(place.stay, nights: place.nights) && !known.contains { $0.distance(from: place.location) <= KnownPlaces.radius } }
            .map { Place(name: $0.stay.displayName, city: city($0.stay), countryCode: $0.stay.countryCode,
                         latitude: $0.latitude, longitude: $0.longitude, nights: $0.nights) }
            .sorted { ($0.nights, $1.id) > ($1.nights, $0.id) }

        let lately = stays.filter { $0.arrival >= now.addingTimeInterval(-60 * 86_400) }
        if let area = HomeBases.usual(among: lately),
           !areas.contains(where: { $0.counts(at: now) && $0.location.distance(from: area) <= TripFinder.awayDistance }) {
            func isNear(_ location: CLLocation) -> Bool { location.distance(from: area) <= HomeBases.awayDistance }
            usual = places.first { isNear($0.location) }
                ?? lately.first { isNear($0.location) && $0.city != nil }
                .map { Place(name: $0.displayName, city: city($0), countryCode: $0.countryCode, latitude: $0.latitude, longitude: $0.longitude, nights: 0) }
        }

        if !trips.isEmpty, !areas.isEmpty {
            let survey = TripFinder.Survey(stays.map {
                TripFinder.Visit(arrival: $0.arrival, departure: $0.departure ?? $0.arrival, latitude: $0.latitude, longitude: $0.longitude, city: nil, countryCode: nil)
            }, homes: areas)
            visits = Set(trips.filter { survey.wasOnlyHome($0.interval) }.map(\.id))
        }
    }

    /// The places to offer when a home is added: those slept at more than once.
    var suggestions: [Place] { Array(places.filter { $0.nights > 1 }.prefix(6)) }

    /// Where they slept most close by: the pin of a whole compound can stand a few hundred metres
    /// from the building they live in.
    func bed(near location: CLLocation) -> Place? { places.first { $0.location.distance(from: location) <= KnownPlaces.homeReach } }

    /// The homes by name for a line in Settings, or the city the person lives in while there
    /// are none.
    static func summary(in container: ModelContainer) async -> [String] {
        await Task.detached(priority: .userInitiated) {
            let context = ModelContext(container)
            let marked = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.categoryRaw == "home" }))) ?? []
            let names = (Homes.stored.map(\.name) + marked.sorted { $0.arrival > $1.arrival }.map(\.displayName)).removingDuplicates()
            guard names.isEmpty else { return names }
            let since = Date().addingTimeInterval(-60 * 86_400)
            let lately = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival >= since }, sortBy: [SortDescriptor(\.arrival, order: .reverse)]))) ?? []
            guard let usual = HomeBases.usual(among: lately) else { return [] }
            return [lately.first { $0.city != nil && $0.location.distance(from: usual) <= 20_000 }?.city].compactMap { $0 }
        }.value
    }

    /// How many times it was three in the morning, by the place's own clock, during a visit.
    static func nights(_ stay: Stay, now: Date = Date()) -> Int {
        let end = stay.departure ?? now
        guard end > stay.arrival, end.timeIntervalSince(stay.arrival) > 3 * 3600 else { return 0 }
        let offset = TimeInterval((stay.timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .current).secondsFromGMT(for: stay.arrival))
        func day(_ date: Date) -> Int { Int(((date.timeIntervalSince1970 + offset - 3 * 3600) / 86_400).rounded(.down)) }
        return max(0, day(end) - day(stay.arrival))
    }

    /// Somewhere slept at that is no home by what it is: a hotel, a night train's station, an
    /// airport, the office. A map can take a flat for the shop below it, so not after many nights.
    private static func isElsewhere(_ stay: Stay, nights: Int) -> Bool {
        nights < 10 && [.hotel, .airport, .transport, .work, .health].contains(stay.category)
    }

    /// Visits gathered by where they were, the longest ones first as their middles.
    private struct Clusters {
        struct Place {
            let name: String
            let stay: Stay
            let latitude: Double
            let longitude: Double
            var nights: Int
            var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
        }

        let reach: CLLocationDistance
        private(set) var all: [Place] = []

        init(reach: CLLocationDistance) { self.reach = reach }

        mutating func add(_ stay: Stay, nights: Int, named name: String) {
            let latitude = stay.latitude, longitude = stay.longitude, location = stay.location
            // Compared by degrees first: working out a real distance costs far more.
            let high = reach / 111_000, wide = high / max(0.1, cos(latitude * .pi / 180))
            if let index = all.firstIndex(where: {
                abs($0.latitude - latitude) <= high && abs($0.longitude - longitude) <= wide && $0.name == name && $0.location.distance(from: location) <= reach
            }) {
                all[index].nights += nights
            } else {
                all.append(Place(name: name, stay: stay, latitude: latitude, longitude: longitude, nights: nights))
            }
        }
    }
}
