import Foundation
import CoreLocation

/// What was recorded of a day, to put the ends of a missing way on: a spot near a track or a
/// place is taken to be on it, and says when it was passed.
struct RecordedTrail: Sendable {
    struct Fix: Sendable {
        let coordinate: CLLocationCoordinate2D
        let at: Date
    }

    struct Stop: Sendable {
        let name: String
        let coordinate: CLLocationCoordinate2D
        let arrival: Date
        /// Nil for a place that hasn't been left, or one known only from a photo.
        let departure: Date?
    }

    struct Spot: Sendable {
        let coordinate: CLLocationCoordinate2D
        /// When the way sets off from here, or gets here. Nil if that isn't known.
        let at: Date?
        /// The place it is, if it is one.
        let name: String?
    }

    enum Side: Sendable { case start, end }

    let lines: [[Fix]]
    let stops: [Stop]
    /// Where the record stops, and where it picks up again: the likeliest ends.
    private let breaksOff: [Fix]
    private let picksUp: [Fix]

    static let empty = RecordedTrail(lines: [], stops: [])

    init(lines: [[Fix]], stops: [Stop]) {
        let lines = lines.filter { $0.count > 1 }.sorted { $0[0].at < $1[0].at }
        self.lines = lines
        self.stops = stops
        // Two stretches that meet, where walking turned into a ride, are no break; nor is a
        // stretch that ends at a place, or sets off from one.
        func meets(_ a: Fix, _ b: CLLocationCoordinate2D, _ at: Date?) -> Bool {
            guard let at else { return false }
            return abs(a.at.timeIntervalSince(at)) < 600 && Self.distance(a.coordinate, b) < 150
        }
        breaksOff = lines.compactMap(\.last).filter { last in
            !lines.contains { meets(last, $0[0].coordinate, $0[0].at) } && !stops.contains { meets(last, $0.coordinate, $0.arrival) }
        }
        picksUp = lines.map { $0[0] }.filter { first in
            !lines.contains { meets(first, $0[$0.count - 1].coordinate, $0[$0.count - 1].at) } && !stops.contains { meets(first, $0.coordinate, $0.departure) }
        }
    }

    /// The recorded spot within `reach` metres of `point`. A place or a break is taken before the
    /// middle of a track, and of the times a street was passed the one that goes with `other`,
    /// when the way's other end is.
    func spot(near point: CLLocationCoordinate2D, reach: Double, side: Side, other: Date?) -> Spot? {
        var found: [(spot: Spot, away: Double)] = []
        for stop in stops {
            let away = Self.distance(stop.coordinate, point)
            guard away <= reach else { continue }
            found.append((Spot(coordinate: stop.coordinate, at: side == .start ? stop.departure : stop.arrival, name: stop.name), away / reach - 0.6))
        }
        for fix in side == .start ? breaksOff : picksUp {
            let away = Self.distance(fix.coordinate, point)
            guard away <= reach else { continue }
            found.append((Spot(coordinate: fix.coordinate, at: fix.at, name: nil), away / reach - 0.5))
        }
        for line in lines {
            for pass in Self.passes(of: line, near: point, reach: reach) {
                found.append((Spot(coordinate: pass.fix.coordinate, at: pass.fix.at, name: nil), pass.away / reach))
            }
        }
        /// Out of order with the other end it can hardly be meant; between two passes of the
        /// same street, the one nearer in time.
        func cost(_ candidate: (spot: Spot, away: Double)) -> Double {
            guard let other, let at = candidate.spot.at else { return candidate.away }
            let between = side == .start ? other.timeIntervalSince(at) : at.timeIntervalSince(other)
            return candidate.away + (between < 0 ? 2 : min(between / 86_400, 1) * 0.5)
        }
        return found.min { cost($0) < cost($1) }?.spot
    }

    /// Each time a track comes within `reach` of `point`, at its nearest.
    private static func passes(of line: [Fix], near point: CLLocationCoordinate2D, reach: Double) -> [(fix: Fix, away: Double)] {
        let north = 111_320.0, east = 111_320.0 * cos(point.latitude * .pi / 180)
        func local(_ c: CLLocationCoordinate2D) -> SIMD2<Double> {
            SIMD2((c.longitude - point.longitude) * east, (c.latitude - point.latitude) * north)
        }
        var passes: [(fix: Fix, away: Double)] = []
        var nearest: (fix: Fix, away: Double)?
        for (a, b) in zip(line, line.dropFirst()) {
            let p = local(a.coordinate), d = local(b.coordinate) - p
            let square = (d * d).sum()
            let share = square == 0 ? 0 : min(1, max(0, -(p * d).sum() / square))
            let at = p + d * share, away = (at * at).sum().squareRoot()
            guard away <= reach else {
                if let nearest { passes.append(nearest) }
                nearest = nil
                continue
            }
            if away < nearest?.away ?? .infinity {
                let spot = CLLocationCoordinate2D(latitude: a.coordinate.latitude + (b.coordinate.latitude - a.coordinate.latitude) * share,
                                                  longitude: a.coordinate.longitude + (b.coordinate.longitude - a.coordinate.longitude) * share)
                nearest = (Fix(coordinate: spot, at: a.at.addingTimeInterval(b.at.timeIntervalSince(a.at) * share)), away)
            }
        }
        if let nearest { passes.append(nearest) }
        return passes
    }

    private static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}
