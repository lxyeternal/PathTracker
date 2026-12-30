import Foundation
import CoreLocation

/// A country, province or city the atlas can be narrowed to: the days spent there and
/// roughly where it is. A road belongs to it when it was travelled on one of those days,
/// inside that area.
struct RoutePlace: Identifiable, Hashable {
    enum Level: Int, CaseIterable { case country, province, city }

    let level: Level
    let id: String
    let name: String
    /// Runs of consecutive days there, oldest first; each ends at the midnight after its last day.
    let visits: [DateInterval]
    let box: AtlasBox

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.visits == rhs.visits }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var days: Int { visits.reduce(0) { $0 + Int(($1.duration / 86_400).rounded()) } }

    /// The visit a moment falls in, if any.
    func visit(at date: Date) -> DateInterval? {
        var low = 0, high = visits.count
        while low < high {
            let mid = (low + high) / 2
            if visits[mid].end <= date { low = mid + 1 } else { high = mid }
        }
        return low < visits.count && visits[low].start <= date ? visits[low] : nil
    }

    /// A flight in or out crosses the place without being a road in it.
    func contains(_ line: AtlasLine) -> Bool {
        line.mode != .flying && visit(at: line.start) != nil && box.intersects(line.box)
    }

    /// How far around the visits a road still counts as being there, in degrees.
    private static func reach(_ level: Level) -> Double {
        switch level {
        case .country: 0.6
        case .province: 0.35
        case .city: 0.2
        }
    }

    /// Every place there are visits in, the most lived-in first.
    static func all(from stays: [Stay], now: Date = .now, calendar: Calendar = .current) -> [RoutePlace] {
        var drafts: [String: Draft] = [:]
        let cityNames = CityNames.canonical(for: stays)
        for stay in stays {
            guard let code = stay.countryCode else { continue }
            let days = days(from: stay.arrival, to: stay.departure ?? now, calendar)
            var keys: [(String, Level, String)] = [("country|\(code)", .country, WorldInsights.countryName(code: code, fallback: stay.country))]
            if let province = Province.containing(countryCode: code, region: stay.region, city: stay.city) {
                keys.append(("province|\(province.id)", .province, province.name))
            }
            if let key = CityNames.key(stay), let city = cityNames[key] {
                keys.append(("city|\(code)|\(city)", .city, city))
            }
            for (key, level, name) in keys {
                var draft = drafts[key] ?? Draft(level: level, name: name)
                draft.days.formUnion(days)
                draft.coordinates.append(stay.coordinate)
                drafts[key] = draft
            }
        }
        return drafts.map { $1.place(id: $0, calendar) }.sorted { ($0.days, $1.name) > ($1.days, $0.name) }
    }

    /// One of them alone, from the places in it: the way into its roads from its own page.
    static func one(_ level: Level, id: String, name: String, marks: [PlaceDigest], now: Date = .now, calendar: Calendar = .current) -> RoutePlace? {
        guard !marks.isEmpty else { return nil }
        var draft = Draft(level: level, name: name)
        for mark in marks {
            draft.days.formUnion(days(from: mark.arrival, to: mark.departure ?? now, calendar))
            draft.coordinates.append(mark.coordinate)
        }
        return draft.place(id: id, calendar)
    }

    private struct Draft {
        var level: Level
        var name: String
        var days: Set<Date> = []
        var coordinates: [CLLocationCoordinate2D] = []

        func place(id: String, _ calendar: Calendar) -> RoutePlace {
            var visits: [DateInterval] = []
            for day in days.sorted() {
                let end = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
                if let last = visits.last, last.end >= day {
                    visits[visits.count - 1] = DateInterval(start: last.start, end: end)
                } else {
                    visits.append(DateInterval(start: day, end: end))
                }
            }
            return RoutePlace(level: level, id: id, name: name, visits: visits, box: AtlasBox(coordinates, padding: reach(level)))
        }
    }

    private static func days(from arrival: Date, to departure: Date, _ calendar: Calendar) -> [Date] {
        var days: [Date] = []
        var day = calendar.startOfDay(for: arrival)
        let last = max(departure, arrival)
        while day <= last, days.count < 3_660 {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return days
    }
}
