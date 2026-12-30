import Foundation
import CoreLocation
import SwiftUI

/// One week, Monday to Sunday, told from what was recorded in it: how far, where, and how it
/// compares with the week before. Worked out from the footprints each time it's shown, so
/// every week there has ever been is there to look back on without being kept anywhere.
struct WeekRecap: Sendable {
    struct Place: Identifiable, Sendable {
        let name: String
        let city: String?
        let time: TimeInterval
        /// Not somewhere been before this week.
        let isNew: Bool
        let day: Date
        var id: String { name }
    }

    struct City: Sendable {
        let name: String
        let time: TimeInterval
        let latitude: Double, longitude: Double

        func kilometers(to other: City) -> Double {
            hypot(latitude - other.latitude, (longitude - other.longitude) * cos(latitude * .pi / 180)) * 111.32
        }
    }

    let week: DateInterval
    /// Ground travel: one flight would otherwise dwarf the rest of the week.
    let distance: Double
    let flown: Double
    /// Monday first.
    let daily: [Double]
    let modes: [(mode: MovementMode, distance: Double)]
    /// The most time first.
    let places: [Place]
    let previousDistance: Double
    /// The cities it was spent in, the most time first.
    var cities: [City] = []

    var isEmpty: Bool { distance == 0 && flown == 0 && places.isEmpty }
    var newPlaces: Int { places.filter(\.isNew).count }

    /// Weeks start on Monday, as the weekly notification counts them.
    static var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    static func week(containing date: Date) -> DateInterval {
        calendar.dateInterval(of: .weekOfYear, for: date) ?? DateInterval(start: calendar.startOfDay(for: date), duration: 7 * 86_400)
    }

    /// The last week that has ended.
    static func lastWeek(now: Date = Date()) -> DateInterval {
        week(containing: week(containing: now).start.addingTimeInterval(-3600))
    }

    /// Every week with something in it, the latest first. The week under way isn't over, so
    /// it isn't one of them.
    static func weeks(stays: [Stay], lines: [AtlasLine], now: Date = Date()) -> [DateInterval] {
        let current = week(containing: now).start
        var starts = Set<Date>()
        for stay in stays where !stay.isRecalled { starts.insert(week(containing: stay.arrival).start) }
        for line in lines { starts.insert(week(containing: line.start).start) }
        return starts.filter { $0 < current }.sorted(by: >).map { week(containing: $0) }
    }

    static func make(week: DateInterval, stays: [Stay], lines: [AtlasLine], cityNames: [String: String] = [:]) -> WeekRecap {
        let calendar = calendar
        let inWeek = lines.filter { week.start <= $0.start && $0.start < week.end }
        var daily = Array(repeating: 0.0, count: 7)
        var modes: [MovementMode: Double] = [:]
        var flown = 0.0
        for line in inWeek {
            guard line.mode != .flying else { flown += line.distance; continue }
            let index = calendar.dateComponents([.day], from: week.start, to: calendar.startOfDay(for: line.start)).day ?? 0
            daily[min(max(index, 0), 6)] += line.distance
            modes[line.mode, default: 0] += line.distance
        }
        let previousStart = week.start.addingTimeInterval(-7 * 86_400)
        let previous = lines.filter { previousStart <= $0.start && $0.start < week.start && $0.mode != .flying }
            .reduce(0) { $0 + $1.distance }

        // Places by name: a week of mornings at the office is one place, with all its hours.
        let recorded = stays.filter { !$0.isRecalled }
        let before = recorded.filter { $0.arrival < week.start }
        let seenBefore = Set(before.map(\.displayName))
        var grouped: [String: (city: String?, time: TimeInterval, day: Date)] = [:]
        var cities: [String: City] = [:]
        for stay in recorded where stay.arrival < week.end && (stay.departure ?? Date()) > week.start {
            let from = max(stay.arrival, week.start), to = min(stay.departure ?? Date(), week.end)
            if let key = CityNames.key(stay), let city = cityNames[key] ?? stay.city {
                cities[city] = City(name: city, time: (cities[city]?.time ?? 0) + max(0, to.timeIntervalSince(from)),
                                    latitude: cities[city]?.latitude ?? stay.latitude, longitude: cities[city]?.longitude ?? stay.longitude)
            }
            let name = stay.displayName
            let earlier = grouped[name]
            grouped[name] = (earlier?.city ?? stay.city, (earlier?.time ?? 0) + max(0, to.timeIntervalSince(from)),
                             earlier.map { min($0.day, from) } ?? from)
        }
        let places = grouped
            .map { Place(name: $0.key, city: $0.value.city == $0.key ? nil : $0.value.city, time: $0.value.time,
                         isNew: !seenBefore.contains($0.key) && !before.isEmpty, day: calendar.startOfDay(for: $0.value.day)) }
            .sorted { $0.time > $1.time }

        return WeekRecap(week: week, distance: daily.reduce(0, +), flown: flown, daily: daily,
                         modes: modes.map { ($0.key, $0.value) }.sorted { $0.distance > $1.distance },
                         places: places, previousDistance: previous, cities: cities.values.sorted { $0.time > $1.time })
    }

    /// "12月1日–7日": the days alone. The year goes in a heading over the weeks.
    static func title(_ week: DateInterval) -> String {
        let last = week.end.addingTimeInterval(-1)
        guard calendar.isDate(week.start, equalTo: last, toGranularity: .year) else {
            // Over New Year the range would spell out both years; the heading above has the year.
            let day = Date.FormatStyle.dateTime.month().day().locale(appLocale)
            let to = appLocalization.hasPrefix("zh") ? "至" : appLocalization == "ja" ? "～" : " – "
            return "\(week.start.formatted(day))\(to)\(last.formatted(day))"
        }
        return (week.start..<last).formatted(.interval.month().day().locale(appLocale))
    }

    /// The year a week belongs to: the one most of its days are in.
    static func year(of week: DateInterval) -> Int {
        calendar.component(.year, from: week.start.addingTimeInterval(3 * 86_400))
    }
}

/// A week as its page of the journal: where it was, and what in it wasn't like every other week.
struct WeekStory: Sendable, Identifiable {
    /// A week mostly spent at home is told by its days; one away by the cities it went to.
    let away: [WeekRecap.City]
    /// The places that set it apart, those seldom gone to first.
    let places: [String]
    let start: Date
    let distance: Double
    /// Its roads on the ground, where the week was.
    let roads: [AtlasLine]
    let recap: WeekRecap

    var id: Date { start }

    /// What the map shows of a week away whose roads weren't recorded.
    var spots: [CLLocationCoordinate2D] {
        roads.isEmpty ? away.prefix(3).map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude).onMap } : []
    }

    /// What its map shows, told apart from any other: a road or a city more, and the picture kept of it is drawn again.
    var looks: String {
        var hash = StableHash()
        for road in roads {
            hash.mix(road.start)
            hash.mix(road.distance)
        }
        for spot in spots {
            hash.mix(spot.latitude)
            hash.mix(spot.longitude)
        }
        return String(hash.value, radix: 36)
    }

    /// "东京 · 京都".
    var cities: String? { away.isEmpty ? nil : away.prefix(3).map(\.name).joined(separator: " · ") }

    /// How many weeks before and after say what an ordinary one was at the time.
    private static let around = 13
    /// Less than this in a city is changing trains there.
    private static let least: TimeInterval = 4 * 3600

    /// All the weeks, in the order given: what is usual is judged by the weeks around each.
    static func tell(_ recaps: [WeekRecap], lines: [AtlasLine]) -> [WeekStory] {
        var byWeek: [Date: [AtlasLine]] = [:]
        for line in lines where line.mode != .flying { byWeek[WeekRecap.week(containing: line.start).start, default: []].append(line) }
        return recaps.indices.map { index in
            let recap = recaps[index], near = recaps[max(0, index - around)...min(recaps.count - 1, index + around)]
            var time: [String: (time: TimeInterval, city: WeekRecap.City)] = [:]
            for city in near.flatMap(\.cities) { time[city.name] = ((time[city.name]?.time ?? 0) + city.time, time[city.name]?.city ?? city) }
            let home = time.values.max { $0.time < $1.time }?.city
            // A town next door isn't away.
            let away = recap.cities.filter { city in home.map { $0.name != city.name && $0.kilometers(to: city) > 60 } == true && city.time >= least }

            var weeks: [String: Int] = [:]
            var spent: [String: TimeInterval] = [:]
            for place in near.flatMap(\.places) {
                weeks[place.name, default: 0] += 1
                spent[place.name, default: 0] += place.time
            }
            // Home goes without saying.
            let dwelling = spent.max { $0.value < $1.value }?.key
            let out = recap.places.filter { $0.name != dwelling }
            let seldom = out.filter { Double(weeks[$0.name] ?? 0) <= max(1, Double(near.count) * 0.5) }
                .sorted { ($0.isNew ? 0 : 1, weeks[$0.name] ?? 0, -$0.time) < ($1.isNew ? 0 : 1, weeks[$1.name] ?? 0, -$1.time) }
            let told = seldom.isEmpty ? out : seldom
            return WeekStory(away: away, places: told.prefix(4).map(\.name), start: recap.week.start, distance: recap.distance,
                             roads: roads(byWeek[recap.week.start] ?? [], away: away, home: home), recap: recap)
        }
    }

    /// The roads of one part of the world, those away from home in a week away: a flight between
    /// two cities would leave both as specks.
    private static func roads(_ lines: [AtlasLine], away: [WeekRecap.City], home: WeekRecap.City?) -> [AtlasLine] {
        var pool = lines
        if let home, !away.isEmpty {
            let there = lines.filter { hypot(Double($0.box.minLat + $0.box.maxLat) / 2 - home.latitude, Double($0.box.minLon + $0.box.maxLon) / 2 - home.longitude) > 0.35 }
            // None recorded there: the cities are shown instead, not the roads at home.
            pool = there
        }
        var parts: [(box: AtlasBox, distance: Double, lines: [AtlasLine])] = []
        for line in pool {
            var part = (box: line.box, distance: line.distance, lines: [line])
            // Within some 20 km of each other they're one part.
            for index in parts.indices.reversed() where parts[index].box.grown(by: 0.2).intersects(part.box) {
                let other = parts.remove(at: index)
                part = (part.box.union(other.box), part.distance + other.distance, other.lines + part.lines)
            }
            parts.append(part)
        }
        return parts.max { $0.distance < $1.distance }?.lines ?? []
    }
}

private extension AtlasBox {
    func grown(by degrees: Float) -> AtlasBox { AtlasBox(minLat: minLat - degrees, maxLat: maxLat + degrees, minLon: minLon - degrees, maxLon: maxLon + degrees) }
    func union(_ other: AtlasBox) -> AtlasBox {
        AtlasBox(minLat: min(minLat, other.minLat), maxLat: max(maxLat, other.maxLat), minLon: min(minLon, other.minLon), maxLon: max(maxLon, other.maxLon))
    }
}
