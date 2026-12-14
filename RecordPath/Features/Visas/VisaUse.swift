import Foundation

/// The times a visa was used: stays in the countries it covers while it was valid, run
/// together into one entry when they are no more than two days apart.
enum VisaUse {
    struct Visit {
        let arrival: Date
        let departure: Date?
        let city: String?
        let country: String?
    }

    struct Entry: Identifiable, Equatable {
        let start: Date
        /// The day the last stay of the entry ended (today while still there).
        let end: Date
        let cities: [String]
        /// Calendar days from the first day to the last, both counted.
        let days: Int
        var id: Date { start }
    }

    static func entries(_ visits: [Visit], countries: Set<String>, from start: Date, to expiry: Date,
                        now: Date = .now, calendar: Calendar = .current) -> [Entry] {
        let used = visits
            .filter { visit in visit.country.map(countries.contains) ?? false && visit.arrival >= start && visit.arrival <= expiry }
            .sorted { $0.arrival < $1.arrival }
        var entries: [Entry] = []
        var first: Date?
        var last: Date?
        var cities: [String] = []
        func close() {
            guard let first, let last else { return }
            let days = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1
            entries.append(Entry(start: first, end: last, cities: cities, days: days))
        }
        for visit in used {
            let day = calendar.startOfDay(for: visit.arrival)
            let leaves = max(calendar.startOfDay(for: visit.departure ?? now), day)
            if let current = last, day.timeIntervalSince(current) <= 2 * 86_400 {
                last = max(current, leaves)
            } else {
                close()
                first = day
                last = leaves
                cities = []
            }
            if let city = visit.city, !city.isEmpty, !cities.contains(city) { cities.append(city) }
        }
        close()
        return entries
    }
}
