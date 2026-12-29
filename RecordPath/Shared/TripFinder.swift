import Foundation
import CoreLocation

/// Finds the trips already in your history: runs of days spent well away from where you lived
/// that year, and from anywhere else you call home. Most come from imported photos ("杭州 ·
/// 2020年8月21日–23日"), so they can be kept as trips with one tap instead of being rebuilt by hand.
enum TripFinder {
    struct Found: Identifiable, Hashable, Sendable {
        let start: Date
        let end: Date
        let title: String
        let cities: [String]
        let countryCode: String?
        /// Whether its main country isn't the person's own.
        var abroad = false
        let places: Int
        let latitude: Double
        let longitude: Double

        var id: String { "\(Int(start.timeIntervalSince1970))-\(Int(end.timeIntervalSince1970))" }
        var interval: DateInterval { DateInterval(start: start, end: max(end, start)) }
        var center: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }

        var days: Int {
            let calendar = Calendar.current
            // The end is midnight after the last day.
            let last = max(start, end.addingTimeInterval(-1))
            return (calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: last)).day ?? 0) + 1
        }
    }

    /// A stay reduced to what finding trips needs.
    struct Visit: Sendable {
        let arrival: Date
        let departure: Date
        let latitude: Double
        let longitude: Double
        let city: String?
        let countryCode: String?
        var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
    }

    static let awayDistance: CLLocationDistance = 80_000

    /// `homes` are the places called home besides where most of the year was spent: days at any
    /// of them are days at home.
    static func find(_ visits: [Visit], homes: [HomeArea] = [], calendar: Calendar = .current) -> [Found] {
        guard !visits.isEmpty else { return [] }
        let survey = Survey(visits, homes: homes, calendar: calendar)
        let homeCountry = Nationality.code ?? Dictionary(grouping: visits.compactMap(\.countryCode), by: { $0 })
            .max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key

        // The days spent away, with what happened on each. Days at home end a trip; a single
        // quiet day in between doesn't.
        var awayDays: [Date: [Survey.Entry]] = [:]
        var homeDays = Set<Date>()
        for entry in survey.entries where !entry.isPassing {
            let day = calendar.startOfDay(for: entry.visit.arrival)
            if entry.isAway { awayDays[day, default: []].append(entry) } else { homeDays.insert(day) }
        }

        var found: [Found] = []
        var run: [Date] = []
        func close() {
            defer { run = [] }
            guard let first = run.first, let last = run.last else { return }
            let away = run.flatMap { awayDays[$0] ?? [] }, members = away.map(\.visit)
            let farthest = away.map(\.distance).max() ?? 0
            // A day out nearby isn't a trip; a day somewhere far is.
            guard run.count >= 2 || farthest > 300_000 else { return }
            let cities = Dictionary(grouping: members.compactMap(\.city), by: { $0 })
                .sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map(\.key)
            let countries = Dictionary(grouping: members.compactMap(\.countryCode), by: { $0 })
                .sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }.map(\.key)
            let lat = members.map(\.latitude).reduce(0, +) / Double(members.count)
            let lon = members.map(\.longitude).reduce(0, +) / Double(members.count)
            let end = calendar.date(byAdding: .day, value: 1, to: last) ?? last
            found.append(Found(start: first, end: end, title: title(cities: cities, countries: countries, home: homeCountry),
                               cities: Array(cities.prefix(4)), countryCode: countries.first,
                               abroad: countries.first.map { $0 != homeCountry } ?? false, places: members.count,
                               latitude: lat, longitude: lon))
        }
        for day in awayDays.keys.sorted() {
            if let previous = run.last {
                let gap = calendar.dateComponents([.day], from: previous, to: day).day ?? 99
                let wentHome = (1..<max(gap, 1)).contains { offset in
                    calendar.date(byAdding: .day, value: offset, to: previous).map(homeDays.contains) ?? false
                }
                // A jump to another part of the world is another trip, even on the next day.
                let apart = centre(of: (awayDays[previous] ?? []).map(\.visit)).distance(from: centre(of: (awayDays[day] ?? []).map(\.visit)))
                let jumped = apart > 2_500_000
                // Quiet days in the same far-off place, with no sign of going home, are still the
                // same stay: a few days without photos in 银川 don't make two trips there.
                let quietStay = gap <= 5 && apart < 100_000
                if (gap > 2 && !quietStay) || wentHome || jumped { close() }
            }
            run.append(day)
        }
        close()
        return found.sorted { $0.start > $1.start }
    }

    /// Every visit in the order they were made, each told from home.
    struct Survey: Sendable {
        struct Entry: Sendable {
            let visit: Visit
            /// How far it was from the nearest place that was home at the time, and where that is.
            let distance: CLLocationDistance
            let home: CLLocation
            /// Whether that is a home the person named, away from where they lived that year.
            let isOtherHome: Bool
            /// Only the way from one home to another: a change of trains, a night halfway.
            var isPassing = false
            var isAway: Bool { distance > awayDistance }
        }

        private(set) var entries: [Entry] = []

        /// Longer than this between two homes is a stop worth calling a trip.
        private static let passing: TimeInterval = 18 * 3600
        /// Longer than this without a record, and where someone came from or went isn't known.
        private static let silence: TimeInterval = 48 * 3600

        init(_ visits: [Visit], homes called: [HomeArea], calendar: Calendar = .current) {
            let lived = TripFinder.homes(visits, calendar: calendar)
            // Where home was that year, or in the nearest year that has one.
            var byYear: [Int: CLLocation] = [:]
            func livedIn(_ year: Int) -> CLLocation? {
                if let known = byYear[year] { return known }
                let home = lived[year] ?? lived.min { (abs($0.key - year), $0.key) < (abs($1.key - year), $1.key) }?.value
                byYear[year] = home
                return home
            }
            entries.reserveCapacity(visits.count)
            for visit in visits.sorted(by: { $0.arrival < $1.arrival }) {
                // With no idea yet where someone lives, a home they named says nothing of where
                // they are away from: they may have put down the town they grew up in alone.
                guard let lived = livedIn(calendar.component(.year, from: visit.arrival)) else { continue }
                let place = visit.location
                var distance = place.distance(from: lived), home = lived, isOther = false
                for area in called where area.counts(at: visit.arrival) {
                    let apart = place.distance(from: area.location)
                    if apart < distance { (distance, home, isOther) = (apart, area.location, area.location.distance(from: lived) > awayDistance) }
                }
                entries.append(Entry(visit: visit, distance: distance, home: home, isOtherHome: isOther))
            }
            if !called.isEmpty { markPassing() }
        }

        private mutating func markPassing() {
            var left: Int?
            var away: [Int] = []
            for index in entries.indices {
                if entries[index].isAway { away.append(index); continue }
                defer { (left, away) = (index, []) }
                guard let left, let first = away.first else { continue }
                let from = entries[left], to = entries[index]
                let start = entries[first].visit.arrival, end = away.map { entries[$0].visit.departure }.max() ?? start
                guard from.home.distance(from: to.home) > awayDistance, end.timeIntervalSince(start) < Self.passing,
                      start.timeIntervalSince(from.visit.departure) < Self.silence, to.visit.arrival.timeIntervalSince(end) < Self.silence else { continue }
                for passed in away { entries[passed].isPassing = true }
            }
        }

        /// Whether these days were nothing but going back to a home in another town: everywhere
        /// between the two moments was one home or another, or on the way between them.
        func wasOnlyHome(_ interval: DateInterval) -> Bool {
            let during = entries.filter { $0.visit.arrival < interval.end && max($0.visit.departure, $0.visit.arrival) > interval.start }
            return during.contains { $0.isOtherHome && !$0.isAway } && during.allSatisfy { !$0.isAway || $0.isPassing }
        }
    }

    private static func centre(of visits: [Visit]) -> CLLocation {
        guard !visits.isEmpty else { return CLLocation(latitude: 0, longitude: 0) }
        return CLLocation(latitude: visits.map(\.latitude).reduce(0, +) / Double(visits.count),
                          longitude: visits.map(\.longitude).reduce(0, +) / Double(visits.count))
    }

    /// Where home was each year: the ~20 km area with the most distinct days.
    static func homes(_ visits: [Visit], calendar: Calendar = .current) -> [Int: CLLocation] {
        var years: [Int: DayAreas] = [:]
        for visit in visits {
            years[calendar.component(.year, from: visit.arrival), default: DayAreas()]
                .add(latitude: visit.latitude, longitude: visit.longitude, on: calendar.startOfDay(for: visit.arrival))
        }
        return years.compactMapValues(\.home)
    }

    /// "杭州之旅", or the country for a trip across several of its cities abroad.
    private static func title(cities: [String], countries: [String], home: String?) -> String {
        if let code = countries.first, code != home, cities.count >= 3 || countries.count > 1 {
            let name = WorldInsights.countryName(code: code, fallback: nil)
            return String(localized: "\(name)之旅", bundle: .appLanguage)
        }
        if let city = cities.first { return String(localized: "\(city)之旅", bundle: .appLanguage) }
        return String(localized: "一次出行", bundle: .appLanguage)
    }
}
