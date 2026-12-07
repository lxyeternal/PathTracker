import Foundation
import CoreLocation

/// One week, Monday to Sunday, told from what was recorded in it: how far, where, and how it
/// compares with the week before. Worked out from the footprints each time it's shown, so
/// every week there has ever been is there to look back on without being kept anywhere.
struct WeekRecap {
    struct Place: Identifiable {
        let name: String
        let city: String?
        let time: TimeInterval
        /// Not somewhere been before this week.
        let isNew: Bool
        let day: Date
        var id: String { name }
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

    static func make(week: DateInterval, stays: [Stay], lines: [AtlasLine]) -> WeekRecap {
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
        for stay in recorded where stay.arrival < week.end && (stay.departure ?? Date()) > week.start {
            let from = max(stay.arrival, week.start), to = min(stay.departure ?? Date(), week.end)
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
                         places: places, previousDistance: previous)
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
