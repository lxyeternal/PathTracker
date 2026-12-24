import Foundation
import CoreLocation

/// Going from one country to the next, as it was recorded: the last place in the one and the
/// first in the other.
struct Crossing: Hashable, Sendable {
    struct End: Hashable, Sendable {
        let code: String
        let latitude: Double
        let longitude: Double
        var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    }

    let from: End
    let to: End
    let date: Date
}

/// The country most of a year was spent in, whatever the passport says.
struct Residence: Hashable, Sendable {
    let code: String
    let time: TimeInterval

    /// Less than this much of a year on record says where a trip went, not where life was.
    static let settled: TimeInterval = 90 * 86_400

    static func byYear(_ runs: [StampBook.Run], calendar: Calendar = .current) -> [Int: Residence] {
        var time: [Int: [String: TimeInterval]] = [:]
        for run in runs {
            var start = run.start
            while true {
                let year = calendar.component(.year, from: start)
                let next = calendar.dateInterval(of: .year, for: start)?.end ?? run.end
                let end = min(run.end, next)
                time[year, default: [:]][run.code, default: 0] += max(0, end.timeIntervalSince(start))
                guard next < run.end else { break }
                start = next
            }
        }
        return time.compactMapValues { spent in
            spent.max { ($0.value, $1.key) < ($1.value, $0.key) }.map { Residence(code: $0.key, time: $0.value) }
        }
    }
}

extension Crossing {
    /// With this long and nothing on record in between, the two countries aren't one journey.
    static let silence: TimeInterval = 14 * 86_400

    /// Every border crossed, oldest first. Between two countries abroad with a long silence in
    /// between, most likely spent at home, nothing says the one was left for the other.
    static func find(_ runs: [StampBook.Run], residences: [Int: Residence], calendar: Calendar = .current) -> [Crossing] {
        zip(runs, runs.dropFirst()).compactMap { left, entered in
            if entered.start.timeIntervalSince(left.end) > silence {
                let lived = Set([left.end, entered.start].compactMap { residences[calendar.component(.year, from: $0)]?.code })
                guard lived.contains(left.code) || lived.contains(entered.code) else { return nil }
            }
            return Crossing(from: End(code: left.code, latitude: left.last.latitude, longitude: left.last.longitude),
                            to: End(code: entered.code, latitude: entered.first.latitude, longitude: entered.first.longitude),
                            date: entered.start)
        }
    }

    /// Where each country is entered and left: the area used most, the first used winning a tie.
    static func gateways(_ crossings: [Crossing]) -> [String: CLLocationCoordinate2D] {
        var areas: [String: [(end: End, count: Int)]] = [:]
        for end in crossings.flatMap({ [$0.from, $0.to] }) {
            if let index = areas[end.code]?.firstIndex(where: {
                abs($0.end.latitude - end.latitude) < 1.5 && abs($0.end.longitude - end.longitude) < 1.5
            }) {
                areas[end.code]?[index].count += 1
            } else {
                areas[end.code, default: []].append((end, 1))
            }
        }
        return areas.compactMapValues { list in
            let most = list.map(\.count).max()
            return list.first { $0.count == most }?.end.coordinate
        }
    }
}

extension StampBook {
    /// The countries life was lived in, one for each year with enough of it on record; with no
    /// such year, the one with the most time.
    var residences: Set<String> {
        let settled = Set(residenceByYear.values.filter { $0.time >= Residence.settled }.map(\.code))
        guard settled.isEmpty else { return settled }
        return Set([residenceByYear.values.max { $0.time < $1.time }?.code].compactMap { $0 })
    }

    /// The passport of one year alone: its countries, its stamps and the ways travelled in it.
    func year(_ year: Int, countries: Set<String>, calendar: Calendar = .current) -> StampBook {
        var book = self
        book.countries = countries
        book.passport = passport.filter { calendar.component(.year, from: $0.date) == year }
        book.crossings = crossings.filter { calendar.component(.year, from: $0.date) == year }
        book.residenceByYear = residenceByYear.filter { $0.key == year }
        book.routes = AtlasRoute.lay(book.crossings, residences: book.residences)
        return book
    }
}

/// A long way travelled between two cities, once or many times and in either direction.
struct LongLeg: Sendable, Equatable {
    let from: SIMD2<Double>
    let to: SIMD2<Double>
    /// The year it was first travelled.
    let since: Int
    var times = 1

    static let distance: CLLocationDistance = 150_000
    /// Places this near share an end, so a city's airport and its middle send out one line.
    private static let sameCity: CLLocationDistance = 100_000

    private struct Pair: Hashable { let a: Int, b: Int }

    /// The ways between far places in the order they were visited, the most travelled first.
    /// `visits` leaves out places only seen from a plane.
    static func find(_ visits: [TripFinder.Visit], calendar: Calendar = .current) -> [LongLeg] {
        let sorted = visits.sorted { $0.arrival < $1.arrival }
        guard let first = sorted.first else { return [] }
        let homes = TripFinder.homes(sorted, calendar: calendar)
        var ends: [CLLocation] = []
        func end(_ location: CLLocation) -> Int {
            if let near = ends.firstIndex(where: { $0.distance(from: location) < sameCity }) { return near }
            ends.append(location)
            return ends.count - 1
        }
        var legs: [Pair: LongLeg] = [:]
        var here = first.location, node = end(first.location), left = first.departure
        for visit in sorted.dropFirst() {
            defer { left = max(left, visit.departure) }
            guard visit.location.distance(from: here) > distance else { continue }
            let from = node, start = here
            here = visit.location
            node = end(here)
            guard node != from else { continue }
            if visit.arrival.timeIntervalSince(left) > Crossing.silence {
                // Weeks without a record between two far places, neither of them home: the way
                // from the one to the other was most likely by way of home.
                let known = [left, visit.arrival].compactMap { homes[calendar.component(.year, from: $0)] }
                guard known.contains(where: { $0.distance(from: start) < sameCity || $0.distance(from: here) < sameCity }) else { continue }
            }
            let pair = Pair(a: min(from, node), b: max(from, node))
            if legs[pair] != nil {
                legs[pair]?.times += 1
            } else {
                let a = ends[from].coordinate, b = ends[node].coordinate
                legs[pair] = LongLeg(from: SIMD2(a.latitude, a.longitude), to: SIMD2(b.latitude, b.longitude),
                                     since: calendar.component(.year, from: visit.arrival))
            }
        }
        return legs.sorted { ($0.value.times, $1.key.a, $1.key.b) > ($1.value.times, $0.key.a, $0.key.b) }.map(\.value)
    }
}
