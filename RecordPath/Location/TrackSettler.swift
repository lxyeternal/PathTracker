import Foundation

/// A stretch just recorded, put right before it's kept. GPS errs in ways that show on the map: the first fixes after it
/// wakes are streets away, a reflection throws one across the road and back, and a phone lying on a desk wanders round
/// the room for as long as it's asked. Each of these gives itself away, by its own accuracy, by a speed nobody was going,
/// or by the motion chip feeling nothing at all. Between tall buildings the rest still trembles from side to side, and is
/// steadied there by reading the way forwards and backwards at once. Where the signal is good a way stays as it was drawn:
/// steadying it as well cut the corners off a run through the streets.
enum TrackSettler {
    /// What the motion chip felt while the stretch was recorded: sure the phone lay still, or sure that it moved.
    struct Felt: Equatable {
        var still: [DateInterval] = []
        var moving: [DateInterval] = []
    }

    enum Tuning {
        /// A fix this many times rougher than the ones round it, and rougher than this in metres, says nothing they don't.
        static let timesRougher: Double = 2.5
        static let rough: Double = 20
        /// Fixes further apart than this in time or distance have too much unknown between them to do without one.
        static let near: TimeInterval = 60
        static let nearBy: Double = 200
        /// How far a leap out and back must go, and how much faster than the way was going, to be the GPS and not a person.
        static let leap: Double = 20
        static let timesFaster: Double = 3
        static let longestLeap = 4
        /// The least that counts as resting: with the chip sure of it, and with only the fixes themselves to go by.
        static let rest: TimeInterval = 20
        static let restUnfelt: TimeInterval = 90
        /// How far apart the fixes of one rest may lie: this far, or this many times their own accuracy. Indoors they're
        /// thrown from one end of a building to the other, and with the chip sure of the rest that much is let pass.
        static let wander: Double = 55
        static let timesAccuracy: Double = 2.4
        static let wanderFelt: Double = 110
        /// Slower than this it isn't on its way anywhere; with the chip sure of the rest, a faster fix than that may
        /// still be the GPS.
        static let slow: Double = 0.7
        static let slowFelt: Double = 2
        /// The chip takes a moment to notice that a walk has begun; those last steps aren't part of the rest.
        static let noticing: TimeInterval = 10
        /// Without the chip, wandering is told from walking by its going nowhere: this much path for the ground gained.
        static let tangled: Double = 2.5
        /// Resting, the ground gained in the end is next to nothing, or gained this slowly. A rowing boat glides along with
        /// the chip feeling nothing either, but it gets somewhere.
        static let nowhere: Double = 12
        static let drift: Double = 0.35
        /// How quickly a way may change its pace or turn, in metres a second gained each second, and the share of its
        /// speed that a ride may: more follows every tremble, less cuts corners.
        static let turning: Double = 1.2
        static let turningRide: Double = 0.3
        /// This much of a fix's accuracy is an error it shares with the ones round it, which steadying can't find.
        static let shared: Double = 8
        /// A fix is moved no further than its own accuracy, and never more than this.
        static let steadied: Double = 20
        /// Nothing for this long, and what came before says little about what comes after.
        static let silence: TimeInterval = 60
    }

    /// `joined`: the first point ends the stretch before, whose line must go on from exactly there.
    static func settled(_ points: [TrackPoint], felt: Felt = Felt(), joined: Bool = false) -> [TrackPoint] {
        guard points.count > 2 else { return points }
        return steadied(rested(withoutLeaps(withoutRoughFixes(points, joined: joined)), felt: felt, joined: joined), joined: joined)
    }

    // MARK: Fixes that say nothing

    /// Takes out a rough fix with good ones close by, before or after it: the first fixes of a stretch, from the cell
    /// towers while the GPS is still waking, and the odd one under a bridge.
    static func withoutRoughFixes(_ points: [TrackPoint], joined: Bool = false) -> [TrackPoint] {
        guard points.count > 2 else { return points }
        var kept: [TrackPoint] = []
        for (index, point) in points.enumerated() {
            guard point.accuracy > Tuning.rough, !(joined && index == 0) else { kept.append(point); continue }
            let better = point.accuracy / Tuning.timesRougher
            func isBetter(_ other: TrackPoint?) -> Bool {
                guard let other, other.accuracy > 0, other.accuracy <= better else { return false }
                return abs(other.timestamp.timeIntervalSince(point.timestamp)) <= Tuning.near
                    && TrackCleaner.distance(other, point) <= Tuning.nearBy + point.accuracy
            }
            // The next few: the GPS sharpens over several fixes as it wakes.
            let after = points[(index + 1)...].prefix(4).contains { isBetter($0) }
            let before = isBetter(kept.last)
            // At the start only what follows can stand in for it, at the end only what came before.
            let replaced = kept.isEmpty ? after : index == points.count - 1 ? before : before && after
            if !replaced { kept.append(point) }
        }
        return kept.count > 1 ? kept : points
    }

    // MARK: Leaps

    /// Takes out a few fixes thrown to one side and straight back, faster both ways than the way was going.
    static func withoutLeaps(_ points: [TrackPoint]) -> [TrackPoint] {
        guard points.count > 2 else { return points }
        var kept = [points[0]]
        var index = 1
        while index < points.count {
            let start = kept[kept.count - 1]
            let count = leap(from: start, before: kept.count > 1 ? kept[kept.count - 2] : nil, at: index, in: points)
            if count == 0 { kept.append(points[index]) }
            index += max(count, 1)
        }
        return kept
    }

    private static func leap(from start: TrackPoint, before: TrackPoint?, at index: Int, in points: [TrackPoint]) -> Int {
        let first = points[index]
        let out = TrackCleaner.distance(start, first)
        guard out >= Tuning.leap else { return 0 }
        for count in 1...Tuning.longestLeap where index + count < points.count {
            let last = points[index + count - 1], after = points[index + count]
            let back = TrackCleaner.distance(last, after), across = TrackCleaner.distance(start, after)
            guard back >= Tuning.leap, across < 0.6 * min(out, back) || across < Tuning.leap else { continue }
            let time = max(after.timestamp.timeIntervalSince(start.timestamp), 1)
            // How fast it was really going: what the GPS itself measured either side, and the ground covered in the end.
            var pace = max(across / time, start.speed, after.speed, 1.4)
            if let before {
                pace = max(pace, TrackCleaner.distance(before, start) / max(start.timestamp.timeIntervalSince(before.timestamp), 1))
            }
            let limit = pace * Tuning.timesFaster + 3
            if out / max(first.timestamp.timeIntervalSince(start.timestamp), 1) > limit,
               back / max(after.timestamp.timeIntervalSince(last.timestamp), 1) > limit { return count }
        }
        return 0
    }

    // MARK: Rest

    /// Fixes gathered while the phone lay still become one spot, held from the first of them to the last: the middle of
    /// them all, the sharper ones counting for more.
    static func rested(_ points: [TrackPoint], felt: Felt, joined: Bool = false) -> [TrackPoint] {
        guard points.count > 2 else { return points }
        var result: [TrackPoint] = []
        var index = 0
        while index < points.count {
            guard let end = rest(from: index, in: points, felt: felt) else {
                result.append(points[index])
                index += 1
                continue
            }
            let run = points[index...end]
            var spot = middle(run)
            if joined, index == 0 {
                result.append(points[0])
                spot.timestamp = points[1].timestamp
            }
            result.append(spot)
            spot.timestamp = points[end].timestamp
            result.append(spot)
            index = end + 1
        }
        return result
    }

    /// The last point of a rest that begins at `start`, as long a one as holds together; nil when none does.
    private static func rest(from start: Int, in points: [TrackPoint], felt: Felt) -> Int? {
        guard points[start].speed < Tuning.slow else { return nil }
        var end = start, path = 0.0
        var worst = points[start].accuracy
        var found: Int?
        while end + 1 < points.count {
            let next = points[end + 1]
            let isFelt = felt.still.contains { $0.contains(next.timestamp) }
            // One brisk fix may be the GPS as well; two in a row are somebody leaving.
            let brisk = isFelt ? Tuning.slowFelt : Tuning.slow
            if next.speed >= brisk, end + 2 >= points.count || points[end + 2].speed >= brisk { break }
            let reach = max(isFelt ? Tuning.wanderFelt : Tuning.wander, Tuning.timesAccuracy * max(worst, next.accuracy))
            guard points[start...end].allSatisfy({ TrackCleaner.distance($0, next) <= reach }) else { break }
            path += TrackCleaner.distance(points[end], next)
            worst = max(worst, next.accuracy)
            end += 1
            let span = DateInterval(start: points[start].timestamp, end: max(points[end].timestamp, points[start].timestamp))
            let gained = TrackCleaner.distance(points[start], points[end])
            let goesNowhere = gained <= Tuning.nowhere || gained <= Tuning.drift * span.duration
            let resting = seconds(of: felt.still, in: span, earlier: Tuning.noticing), moving = seconds(of: felt.moving, in: span)
            if resting > 0 || moving > 0 {
                // The chip has a say: nearly all of it still, and hardly a step in it.
                if goesNowhere, span.duration >= Tuning.rest, resting >= 0.7 * (span.duration - Tuning.noticing),
                   moving <= 0.1 * span.duration { found = end }
                if moving > max(8, 0.25 * span.duration) { break }
            } else if goesNowhere, span.duration >= Tuning.restUnfelt, end - start >= 3, path >= Tuning.tangled * gained {
                found = end
            }
        }
        return found
    }

    /// How much of `span` falls into any of `parts`, each taken to have ended a little sooner than was noticed.
    private static func seconds(of parts: [DateInterval], in span: DateInterval, earlier: TimeInterval = 0) -> TimeInterval {
        parts.reduce(0) { total, part in
            let from = max(part.start, span.start), to = min(part.end.addingTimeInterval(part.end > span.end ? 0 : -earlier), span.end)
            return total + max(0, to.timeIntervalSince(from))
        }
    }

    private static func middle(_ run: ArraySlice<TrackPoint>) -> TrackPoint {
        var spot = run[run.startIndex]
        var weights = 0.0, latitude = 0.0, longitude = 0.0, altitude = 0.0
        for point in run {
            let weight = 1 / pow(max(point.accuracy, 3), 2)
            weights += weight
            latitude += point.latitude * weight
            longitude += point.longitude * weight
            altitude += point.altitude * weight
        }
        spot.latitude = latitude / weights
        spot.longitude = longitude / weights
        spot.altitude = altitude / weights
        spot.speed = 0
        spot.accuracy = run.map(\.accuracy).min() ?? spot.accuracy
        return spot
    }

    // MARK: Trembling

    /// Every fix brought towards where the ones before and after it say it was, by as much as its own accuracy leaves
    /// open: a Kalman filter that takes the pace as steady, run forwards and then back (Rauch, Tung and Striebel).
    static func steadied(_ points: [TrackPoint], joined: Bool = false) -> [TrackPoint] {
        guard points.count > 3, let origin = points.first else { return points }
        let perDegree = 111_195.0, scale = max(cos(origin.latitude * .pi / 180), 0.01) * perDegree
        func east(_ point: TrackPoint) -> Double { (point.longitude - origin.longitude).remainder(dividingBy: 360) * scale }
        let trust = points.indices.map { index -> Double in
            if index == 0, joined { return 0.01 }
            return pow(max(points[index].accuracy - Tuning.shared, 1) / 1.5, 2)
        }
        let times = points.indices.dropFirst().map { max(points[$0].timestamp.timeIntervalSince(points[$0 - 1].timestamp), 0.5) }
        let turning = points.map { max(Tuning.turning, $0.speed * Tuning.turningRide) }
        let x = steadied(points.map(east), trust: trust, times: times, turning: turning)
        let y = steadied(points.map { ($0.latitude - origin.latitude) * perDegree }, trust: trust, times: times, turning: turning)
        var result = points
        for index in points.indices where !(index == 0 && joined) {
            var dx = x[index] - east(points[index]), dy = y[index] - (points[index].latitude - origin.latitude) * perDegree
            let moved = (dx * dx + dy * dy).squareRoot(), most = min(max(points[index].accuracy, 0), Tuning.steadied)
            if moved > most { dx *= most / moved; dy *= most / moved }
            result[index].longitude = points[index].longitude + dx / scale
            result[index].latitude = points[index].latitude + dy / perDegree
        }
        return result
    }

    /// One axis of it, in metres.
    private static func steadied(_ measured: [Double], trust: [Double], times: [TimeInterval], turning: [Double]) -> [Double] {
        /// Where it is and how fast it goes, with how unsure each is and how the two go together.
        struct State { var at: Double, pace: Double, a: Double, b: Double, c: Double }
        let fresh = 100.0
        var expected: [State] = [], known: [State] = []
        var state = State(at: measured[0], pace: 0, a: trust[0], b: 0, c: fresh)
        for index in measured.indices {
            if index > 0 {
                let t = times[index - 1], q = turning[index] * turning[index]
                // After a silence the pace of before is worth nothing.
                if t > Tuning.silence { (state.pace, state.b, state.c) = (0, 0, fresh) }
                state = State(at: state.at + state.pace * t, pace: state.pace,
                              a: state.a + 2 * t * state.b + t * t * state.c + q * t * t * t / 3,
                              b: state.b + t * state.c + q * t * t / 2, c: state.c + q * t)
            }
            expected.append(state)
            let error = measured[index] - state.at, total = state.a + trust[index]
            let gain = state.a / total, paceGain = state.b / total
            state = State(at: state.at + gain * error, pace: state.pace + paceGain * error,
                          a: (1 - gain) * state.a, b: (1 - gain) * state.b, c: state.c - paceGain * state.b)
            known.append(state)
        }
        var result = known.map(\.at)
        var next = known[known.count - 1]
        for index in stride(from: measured.count - 2, through: 0, by: -1) {
            let t = times[index], here = known[index], ahead = expected[index + 1]
            let determinant = ahead.a * ahead.c - ahead.b * ahead.b
            guard t <= Tuning.silence, determinant > 1e-9 else { next = here; continue }
            let p1 = here.a + t * here.b, p2 = here.b, p3 = here.b + t * here.c, p4 = here.c
            let g1 = (p1 * ahead.c - p2 * ahead.b) / determinant, g2 = (p2 * ahead.a - p1 * ahead.b) / determinant
            let g3 = (p3 * ahead.c - p4 * ahead.b) / determinant, g4 = (p4 * ahead.a - p3 * ahead.b) / determinant
            let off = next.at - ahead.at, faster = next.pace - ahead.pace
            next = State(at: here.at + g1 * off + g2 * faster, pace: here.pace + g3 * off + g4 * faster, a: here.a, b: here.b, c: here.c)
            result[index] = next.at
        }
        return result
    }
}
