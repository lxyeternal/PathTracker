import CoreLocation

/// A fix is kept every few metres, so where a path folds back on itself it may turn round between two of them. This
/// notices, and the bend is kept as well: on a mountain path with a hairpin every forty metres a seventh of the way
/// was missing without them.
struct BendFinder {
    /// How far off a bend must be to matter, and how far back from it the phone must have come to be sure of it.
    private static let least: CLLocationDistance = 3
    private static let back: CLLocationDistance = 2

    /// The fix furthest from the point kept last, and when that point was.
    private var furthest: (fix: CLLocation, since: Date)?

    /// The bend, once `location` has clearly come back from it towards `last`, the point kept last.
    mutating func bend(before location: CLLocation, since last: CLLocation) -> CLLocation? {
        // With a poor signal, or standing about, it's the GPS that turns round and not the way.
        guard location.speed >= 0.5, location.horizontalAccuracy <= 10 else { return nil }
        guard let furthest, furthest.since == last.timestamp else {
            self.furthest = (location, last.timestamp)
            return nil
        }
        let out = furthest.fix.distance(from: last), now = location.distance(from: last)
        if now > out {
            self.furthest = (location, last.timestamp)
        } else if out >= max(Self.least, furthest.fix.horizontalAccuracy * 0.5), out - now >= Self.back,
                  location.distance(from: furthest.fix) >= Self.back {
            return furthest.fix
        }
        return nil
    }
}
