import Foundation
import CoreLocation

/// The one card the top of today's page has room for, besides the recording status.
enum TodayCard: Equatable {
    case tripSuggestion, onThisDay, echo

    /// A trip to start or end first, then an earlier year on this day, then an echo. The echo
    /// comes last and is only asked for when nothing else is shown: picking one uses up the week's.
    static func pick(tripSuggestion: Bool, onThisDay: Bool) -> TodayCard {
        if tripSuggestion { return .tripSuggestion }
        if onThisDay { return .onThisDay }
        return .echo
    }
}

/// The line that closes a day's timeline: how many places, and how long away from home.
struct EveningSummary: Equatable {
    /// Distinct places other than home.
    let places: Int
    /// Time not at home between the day's first and last record; nil when the day has no time
    /// at home to measure it against.
    let timeOut: TimeInterval?

    struct Visit {
        let start: Date
        let end: Date
        let coordinate: CLLocationCoordinate2D
        let isHome: Bool
    }

    /// Visits within this distance of each other are the same place, gone back to.
    static let samePlace: CLLocationDistance = 150

    /// `moves` are the stretches travelled, as start and end. Everything is clipped to `day`
    /// and to `now`.
    static func make(visits: [Visit], moves: [DateInterval], day: DateInterval, now: Date = Date()) -> EveningSummary? {
        let end = min(day.end, now)
        guard end > day.start else { return nil }
        let window = DateInterval(start: day.start, end: end)
        func clipped(_ start: Date, _ finish: Date) -> DateInterval? {
            let a = max(start, window.start), b = min(max(finish, start), window.end)
            return b > a ? DateInterval(start: a, end: b) : nil
        }

        func location(_ visit: Visit) -> CLLocation { CLLocation(latitude: visit.coordinate.latitude, longitude: visit.coordinate.longitude) }
        // With no place marked as home, home is where the night was spent: the place of a stay
        // running over the day's start or end, and any other stay there.
        let nights = visits.filter { $0.start <= day.start || $0.end >= day.end }.map(location)
        let marked = visits.contains(where: \.isHome)
        func isHome(_ visit: Visit) -> Bool {
            marked ? visit.isHome : nights.contains { $0.distance(from: location(visit)) < samePlace }
        }

        var places: [CLLocation] = []
        for visit in visits where !isHome(visit) && clipped(visit.start, visit.end) != nil {
            let here = location(visit)
            if !places.contains(where: { $0.distance(from: here) < samePlace }) { places.append(here) }
        }

        let home = visits.filter(isHome).compactMap { clipped($0.start, $0.end) }
        var timeOut: TimeInterval?
        if !home.isEmpty {
            let all = visits.compactMap { clipped($0.start, $0.end) } + moves.compactMap { clipped($0.start, $0.end) }
            if let first = all.map(\.start).min(), let last = all.map(\.end).max() {
                timeOut = max(0, last.timeIntervalSince(first) - covered(home))
            }
        }
        guard !places.isEmpty || (timeOut ?? 0) >= 60 else { return nil }
        return EveningSummary(places: places.count, timeOut: timeOut)
    }

    /// The length of the union of the intervals, so overlapping stays at home count once.
    private static func covered(_ intervals: [DateInterval]) -> TimeInterval {
        var total: TimeInterval = 0
        var current: DateInterval?
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            if let open = current, interval.start <= open.end {
                current = DateInterval(start: open.start, end: max(open.end, interval.end))
            } else {
                if let open = current { total += open.duration }
                current = interval
            }
        }
        return total + (current?.duration ?? 0)
    }

    /// "9 hours" for a long day, "1 hr 40 min" for a short one: to the hour once it's past three.
    static func rounded(_ time: TimeInterval) -> TimeInterval {
        time >= 3 * 3600 ? (time / 3600).rounded() * 3600 : max((time / 600).rounded() * 600, 600)
    }

    /// Whether the line is shown: on a past day, or on today once the evening has come.
    static func isDue(day: Date, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard calendar.isDate(day, inSameDayAs: now) else { return day < now }
        return calendar.component(.hour, from: now) >= 21
    }
}

/// Which entry of the timeline the map should light up: the one crossing a line a third of
/// the way down the part of the screen the list shows through.
enum TimelineFocus {
    /// `frames` are each entry's top and bottom in the scrolling content; `probe` is the line,
    /// in the same space. The entry the line falls in, else the nearest.
    static func entry(frames: [String: ClosedRange<CGFloat>], probe: CGFloat) -> String? {
        if let hit = frames.first(where: { $0.value.contains(probe) }) { return hit.key }
        return frames.min { distance($0.value, probe) < distance($1.value, probe) }?.key
    }

    private static func distance(_ range: ClosedRange<CGFloat>, _ y: CGFloat) -> CGFloat {
        y < range.lowerBound ? range.lowerBound - y : y - range.upperBound
    }
}
