import Foundation

/// One day of a trip as a page of its album: which day it is, the places reached that day in
/// order, and the cities it passed through.
struct TripAlbumDay: Identifiable {
    /// From 1.
    let number: Int
    /// The start of the calendar day.
    let date: Date
    /// The day, cut to the trip: the first starts when the trip does, the last ends with it.
    let interval: DateInterval
    let places: [Stay]
    let cities: [String]
    var id: Date { date }
}

/// A trip told day by day.
enum TripAlbum {
    /// The places the trip spent time at, oldest first: the one it left from and the one it
    /// came home to only touch its ends, so they are left out.
    static func stays(_ stays: [Stay], in trip: DateInterval, now: Date = Date()) -> [Stay] {
        stays.filter { $0.arrival < trip.end && ($0.departure ?? now) > trip.start }
            .sorted { $0.arrival < $1.arrival }
    }

    /// Every calendar day of the trip. A day lists the places arrived at on it; a day spent
    /// wholly at one place (a rest day at the hotel) lists that place.
    static func days(of trip: DateInterval, stays: [Stay], now: Date = Date(), calendar: Calendar = .current) -> [TripAlbumDay] {
        let tripStays = self.stays(stays, in: trip, now: now)
        let names = CityNames.canonical(for: tripStays)
        return calendar.days(in: trip).enumerated().map { index, day in
            let whole = calendar.dayInterval(for: day)
            let start = max(whole.start, trip.start)
            let interval = DateInterval(start: start, end: max(start, min(whole.end, trip.end)))
            let present = tripStays.filter { $0.arrival < interval.end && ($0.departure ?? now) > interval.start }
            let arrived = present.filter { $0.arrival >= interval.start }
            return TripAlbumDay(number: index + 1, date: day, interval: interval,
                                places: arrived.isEmpty ? present : arrived,
                                cities: cities(of: present, names: names))
        }
    }

    /// The cities in the order they were reached, each once, by the names the rest of the app
    /// gives them.
    static func cities(of stays: [Stay], names: [String: String]? = nil) -> [String] {
        let names = names ?? CityNames.canonical(for: stays)
        var seen = Set<String>()
        return stays.sorted { $0.arrival < $1.arrival }.compactMap { stay -> String? in
            guard let city = stay.city else { return nil }
            let name = CityNames.key(stay).flatMap { names[$0] } ?? city
            return seen.insert(name).inserted ? name : nil
        }
    }

    /// The countries in the order they were reached, each once.
    static func countries(of stays: [Stay]) -> [String] {
        var seen = Set<String>()
        return stays.sorted { $0.arrival < $1.arrival }.compactMap(\.countryCode).filter { seen.insert($0).inserted }
    }

    /// Which day a photo taken at `date` belongs on. One from just before or after the trip
    /// (added by hand, its time a guess) goes on the nearest end rather than being lost.
    static func dayIndex(for date: Date, in days: [TripAlbumDay]) -> Int? {
        guard !days.isEmpty else { return nil }
        if let index = days.firstIndex(where: { date >= $0.interval.start && date < $0.interval.end }) { return index }
        return date < days[0].interval.start ? 0 : days.count - 1
    }
}
