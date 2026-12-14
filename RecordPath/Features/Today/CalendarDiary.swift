import Foundation

/// What the day calendar reads like a diary with: the trips that join days together, the days
/// a city or country was first set foot in, and a line about the day picked.
enum CalendarDiary {
    /// A trip, by its first and last calendar day.
    struct TripSpan: Hashable {
        let first: Date
        let last: Date
        let title: String
    }

    /// One week row's piece of a trip band. Columns count from the row's first weekday.
    struct BandSegment: Hashable {
        let row: Int
        let firstColumn: Int
        let lastColumn: Int
        /// Rounded where the trip itself starts or ends; flat where it runs on to the next row
        /// or into the next month.
        let roundedStart: Bool
        let roundedEnd: Bool
    }

    /// How one day cell draws its part of a band.
    struct BandPiece: Hashable {
        let roundedStart: Bool
        let roundedEnd: Bool
    }

    /// The saved trips, then the found ones no saved trip covers.
    static func spans(saved: [(start: Date, end: Date, title: String)], found: [(start: Date, end: Date, title: String)],
                      calendar: Calendar = .current) -> [TripSpan] {
        func span(_ trip: (start: Date, end: Date, title: String)) -> TripSpan {
            // An end at midnight belongs to the day before.
            let last = max(trip.start, trip.end.addingTimeInterval(-1))
            return TripSpan(first: calendar.startOfDay(for: trip.start), last: calendar.startOfDay(for: last), title: trip.title)
        }
        let kept = saved.map(span)
        let others = found.map(span).filter { candidate in
            !kept.contains { $0.first <= candidate.last && candidate.first <= $0.last }
        }
        return kept + others
    }

    /// The pieces of each trip that fall in a month laid out from `month` (its first day) after
    /// `leading` blank cells, one per week row it touches.
    static func segments(for span: TripSpan, month: Date, leading: Int, calendar: Calendar = .current) -> [BandSegment] {
        guard let count = calendar.range(of: .day, in: .month, for: month)?.count,
              let from = calendar.dateComponents([.day], from: month, to: span.first).day,
              let to = calendar.dateComponents([.day], from: month, to: span.last).day,
              to >= 0, from < count else { return [] }
        let firstIndex = max(from, 0), lastIndex = min(to, count - 1)
        var segments: [BandSegment] = []
        var start = firstIndex
        while start <= lastIndex {
            let row = (leading + start) / 7
            let rowEnd = min(lastIndex, row * 7 + 6 - leading)
            segments.append(BandSegment(row: row, firstColumn: (leading + start) % 7, lastColumn: (leading + rowEnd) % 7,
                                        roundedStart: start == from, roundedEnd: rowEnd == to))
            start = rowEnd + 1
        }
        return segments
    }

    /// Each cell index (blanks included) under a band, and how it draws its part.
    static func pieces(for spans: [TripSpan], month: Date, leading: Int, calendar: Calendar = .current) -> [Int: BandPiece] {
        var pieces: [Int: BandPiece] = [:]
        for span in spans {
            for segment in segments(for: span, month: month, leading: leading, calendar: calendar) {
                for column in segment.firstColumn...segment.lastColumn {
                    pieces[segment.row * 7 + column] = BandPiece(roundedStart: segment.roundedStart && column == segment.firstColumn,
                                                                 roundedEnd: segment.roundedEnd && column == segment.lastColumn)
                }
            }
        }
        return pieces
    }

    /// The trip a day belongs to, if any.
    static func trip(on day: Date, in spans: [TripSpan], calendar: Calendar = .current) -> TripSpan? {
        let day = calendar.startOfDay(for: day)
        return spans.first { $0.first <= day && day <= $0.last }
    }

    // MARK: First visits

    /// A first visit marked on a day: a new country outranks a new city.
    enum FirstVisit: Hashable {
        case country(code: String)
        case city(name: String, countryCode: String?, latitude: Double, longitude: Double)
    }

    /// The day of each first visit: the first entry into each country, and each city's stamp.
    static func firstVisits(entries: [Stamp], cities: [Stamp], calendar: Calendar = .current) -> [Date: FirstVisit] {
        var days: [Date: FirstVisit] = [:]
        for stamp in cities.sorted(by: { $0.date < $1.date }) {
            let day = calendar.startOfDay(for: stamp.date)
            guard days[day] == nil, let name = stamp.city else { continue }
            days[day] = .city(name: name, countryCode: stamp.countryCode, latitude: stamp.latitude, longitude: stamp.longitude)
        }
        var seen = Set<String>()
        for stamp in entries.sorted(by: { $0.date < $1.date }) where stamp.kind == .entry {
            guard let code = stamp.countryCode, seen.insert(code).inserted else { continue }
            days[calendar.startOfDay(for: stamp.date)] = .country(code: code)
        }
        return days
    }

    // MARK: The glance line

    struct Place {
        let name: String
        let arrival: Date
        let duration: TimeInterval
    }

    /// "复旦大学 · 外滩 · 静安公寓 · 12.4 公里": the day's places in the order they came, the
    /// longest few when there were many, then how far was travelled. Empty with nothing to say.
    static func glance(places: [Place], distance: Double, limit: Int = 3) -> String {
        var byName: [String: Place] = [:]
        var order: [String] = []
        for place in places.sorted(by: { $0.arrival < $1.arrival }) {
            let name = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            if let existing = byName[name] {
                byName[name] = Place(name: name, arrival: existing.arrival, duration: existing.duration + place.duration)
            } else {
                byName[name] = place
                order.append(name)
            }
        }
        let longest = Set(order.sorted { (byName[$0]?.duration ?? 0) > (byName[$1]?.duration ?? 0) }.prefix(limit))
        var parts = order.filter(longest.contains)
        if distance >= 50 { parts.append(Format.distance(distance)) }
        return parts.joined(separator: " · ")
    }

    /// The day's share of a track that may run past midnight on either side.
    static func share(of distance: Double, from start: Date, to end: Date, in day: DateInterval) -> Double {
        let length = end.timeIntervalSince(start)
        guard length > 0 else { return day.contains(start) ? distance : 0 }
        let inside = min(end, day.end).timeIntervalSince(max(start, day.start))
        return distance * min(max(inside / length, 0), 1)
    }
}
