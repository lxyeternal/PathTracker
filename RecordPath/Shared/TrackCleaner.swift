import Foundation
import CoreLocation

/// Tidies a track that came from somewhere else. Other apps keep every fix they get, the ones
/// from a far-off cell tower included, and a converter often writes years of days as one long
/// line. Drawn as they are, a walk along the shore sprouts needles out to sea and each day is
/// joined to the next by a straight line.
enum TrackCleaner {
    struct Cleaned: Equatable {
        /// Stretches of continuous movement, oldest first, each at least two points long.
        var segments: [[TrackPoint]] = []
        /// What is left in order, single points too: where it stood still is read from this.
        var kept: [TrackPoint] = []
        /// Points taken out as drift.
        var removed = 0
    }

    enum Tuning {
        /// A leap out and straight back is drift when it is this long and this many times the
        /// steps around it; where the track has only just begun there are no steps to go by.
        static let needle: Double = 150
        static let needleWithoutHistory: Double = 300
        static let stepsAway: Double = 5
        /// How close the way back lands to where the leap began, as a share of the leap.
        static let returnShare: Double = 0.2
        /// Two or three fixes at the far end could be a real visit, so those leaps must also be
        /// faster than the track was moving.
        static let fastLeap: Double = 15
        static let timesFaster: Double = 4
        /// Nothing for this long is a break, not a line.
        static let silence: TimeInterval = 10 * 60
        static let intervalsOfSilence: Double = 6
        /// Faster than anything on the ground, over a real distance: the line stops here.
        static let groundSpeed: Double = 75
        static let teleport: Double = 2_000
        static let teleportSteps: Double = 8
    }

    static func clean(_ points: [TrackPoint]) -> Cleaned {
        let sorted = points
            .filter { abs($0.latitude) <= 90 && abs($0.longitude) <= 180 && ($0.latitude != 0 || $0.longitude != 0) }
            .sorted { $0.timestamp < $1.timestamp }
        var cleaned = Cleaned()
        cleaned.kept.reserveCapacity(sorted.count)

        // The last few steps kept: what "normal" looks like just before a leap.
        var steps: [Double] = [], speeds: [Double] = []
        var index = 0
        while index < sorted.count {
            guard let last = cleaned.kept.last else {
                cleaned.kept.append(sorted[index])
                index += 1
                continue
            }
            let drift = leap(from: last, at: index, in: sorted, step: median(steps), speed: median(speeds),
                             known: steps.count >= 3)
            if drift > 0 {
                cleaned.removed += drift
                index += drift
                continue
            }
            let point = sorted[index]
            let step = distance(last, point)
            steps.append(step)
            speeds.append(step / max(point.timestamp.timeIntervalSince(last.timestamp), 1))
            if steps.count > 8 { steps.removeFirst(); speeds.removeFirst() }
            cleaned.kept.append(point)
            index += 1
        }
        cleaned.segments = split(cleaned.kept)
        return cleaned
    }

    /// How many points from `index` are a leap away and back; 0 when the track just carries on.
    private static func leap(from start: TrackPoint, at index: Int, in points: [TrackPoint],
                             step: Double, speed: Double, known: Bool) -> Int {
        let first = points[index]
        let out = distance(start, first)
        let far = max(known ? Tuning.needle : Tuning.needleWithoutHistory, step * Tuning.stepsAway)
        guard out >= far else { return 0 }
        for count in 1...3 where index + count < points.count {
            let last = points[index + count - 1], after = points[index + count]
            let back = distance(last, after)
            guard back >= far, distance(start, after) <= Tuning.returnShare * min(out, back) else { continue }
            if count == 1 { return 1 }
            // The far end is one spot, reached and left faster than the track was going.
            let spot = points[index..<(index + count)].allSatisfy { distance(first, $0) <= Tuning.returnShare * out }
            let fast = max(Tuning.fastLeap, speed * Tuning.timesFaster)
            let outSpeed = out / max(first.timestamp.timeIntervalSince(start.timestamp), 1)
            let backSpeed = back / max(after.timestamp.timeIntervalSince(last.timestamp), 1)
            if spot, outSpeed >= fast, backSpeed >= fast { return count }
        }
        return 0
    }

    /// Cuts wherever the recording stopped for a while or jumped somewhere it couldn't have got to.
    private static func split(_ points: [TrackPoint]) -> [[TrackPoint]] {
        guard points.count > 1 else { return [] }
        let pairs = Array(zip(points, points.dropFirst()))
        let interval = median(pairs.map { $1.timestamp.timeIntervalSince($0.timestamp) })
        let step = median(pairs.map { distance($0, $1) })
        let silence = max(Tuning.silence, interval * Tuning.intervalsOfSilence)

        var segments: [[TrackPoint]] = []
        var current = [points[0]]
        for (a, b) in pairs {
            let gap = b.timestamp.timeIntervalSince(a.timestamp)
            let leap = distance(a, b)
            let jumped = leap > max(Tuning.teleport, step * Tuning.teleportSteps) && leap / max(gap, 1) > Tuning.groundSpeed
            if gap > silence || jumped {
                segments.append(current)
                current = []
            }
            current.append(b)
        }
        segments.append(current)
        return segments.filter { $0.count > 1 }
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.sorted()[values.count / 2]
    }

    /// Great-circle metres, without the cost of two `CLLocation`s for every pair in years of points.
    static func distance(_ a: TrackPoint, _ b: TrackPoint) -> Double {
        distance(a.latitude, a.longitude, b.latitude, b.longitude)
    }

    static func distance(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dLat = p2 - p1, dLon = (lon2 - lon1) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(p1) * cos(p2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * 6_371_000 * asin(min(1, h.squareRoot()))
    }
}

/// Finds where a track stood still: the places an imported track passed a while at, which
/// become visits and light up their city, province and country like recorded ones. Points go
/// in oldest first, a stretch at a time, so years of tracks never sit in memory together.
struct DwellFinder {
    struct Dwell: Equatable {
        var start: Date
        var end: Date
        var latitude: Double
        var longitude: Double
        var samples: Int
    }

    enum Tuning {
        static let radius: Double = 120
        static let minimum: TimeInterval = 10 * 60
        /// Stepping out for a few minutes doesn't split one visit in two.
        static let mergeGap: TimeInterval = 15 * 60
        /// A recorder that was off for days wasn't standing there all that time.
        static let longestSilence: TimeInterval = 24 * 3_600
        /// Many recorders write nothing while still. When the next point is this close and this
        /// slow to reach, the time before it was spent here. Farther off, the recorder was simply
        /// off: where a day's recording stopped isn't where the night was spent.
        static let crawl: Double = 0.3
        static let reach: Double = 500
    }

    private(set) var dwells: [Dwell] = []
    private var cluster: (latitude: Double, longitude: Double, latSum: Double, lonSum: Double, count: Int, since: Date, last: Date)?

    mutating func add(_ point: TrackPoint) {
        if let current = cluster {
            guard point.timestamp >= current.last else { return }
            if TrackCleaner.distance(current.latitude, current.longitude, point.latitude, point.longitude) <= Tuning.radius,
               point.timestamp.timeIntervalSince(current.last) <= Tuning.longestSilence {
                cluster = (current.latitude, current.longitude, current.latSum + point.latitude, current.lonSum + point.longitude,
                           current.count + 1, current.since, point.timestamp)
                return
            }
            close(next: point)
        }
        cluster = (point.latitude, point.longitude, point.latitude, point.longitude, 1, point.timestamp, point.timestamp)
    }

    mutating func add(_ points: [TrackPoint]) {
        for point in points { add(point) }
    }

    /// Everything found, once the last point is in.
    mutating func finish() -> [Dwell] {
        close(next: nil)
        return dwells
    }

    private mutating func close(next: TrackPoint?) {
        guard let current = cluster else { return }
        cluster = nil
        var end = current.last
        if let next {
            let wait = next.timestamp.timeIntervalSince(current.last)
            let away = TrackCleaner.distance(current.latitude, current.longitude, next.latitude, next.longitude)
            if wait <= Tuning.longestSilence, away <= Tuning.reach, away / max(wait, 1) < Tuning.crawl { end = next.timestamp }
        }
        guard end.timeIntervalSince(current.since) >= Tuning.minimum else { return }
        let dwell = Dwell(start: current.since, end: end, latitude: current.latSum / Double(current.count),
                          longitude: current.lonSum / Double(current.count), samples: current.count)
        if let previous = dwells.last, dwell.start.timeIntervalSince(previous.end) < Tuning.mergeGap,
           TrackCleaner.distance(previous.latitude, previous.longitude, dwell.latitude, dwell.longitude) < Tuning.radius {
            dwells[dwells.count - 1].end = dwell.end
            dwells[dwells.count - 1].samples += dwell.samples
        } else {
            dwells.append(dwell)
        }
    }
}
