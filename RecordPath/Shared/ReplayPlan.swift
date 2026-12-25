import CoreLocation
import Foundation
import MapKit
import simd

/// A replay worked out in full before it begins: where the traveller is at every sixtieth of a
/// second, which way it faces, how fast its legs or wheels go, and where the map looks from. The
/// whole way being known, it slows into a bend it is coming to, turns through it and not at it,
/// and the map drifts ahead of a turn where one that only chased the last fix would swing after it.
struct ReplayPlan: Sendable {
    /// A line of the map as it was recorded.
    struct Recorded: Sendable {
        var mode: MovementMode
        /// Nothing was recorded between its ends; drawn finer than the rest.
        var inferred = false
        var coordinates: [CLLocationCoordinate2D]
        var times: [Date]
    }

    /// One way of travelling, from where it began to where it ended.
    struct Leg: Sendable {
        let mode: MovementMode
        let inferred: Bool
        /// The way gone, in points of the map at even steps, its corners as round as its traveller turns.
        let way: [SIMD2<Double>]
        /// When each was passed, in seconds since the reference date.
        let times: [Double]
        /// The same way for the map to draw, without the points it can do without.
        let line: [MKMapPoint]
    }

    /// One sixtieth of a second.
    struct Moment: Equatable, Sendable {
        var leg = 0
        /// How far along its leg, counted in the way's points.
        var reach = 0.0
        var place = SIMD2<Double>.zero
        /// Which way it faces, in degrees from north.
        var facing = 0.0
        var phase = 0.0
        var gait = 0.0
        var bank = 0.0
        /// Between two legs, or at the end of the last.
        var rests = false
        /// Coming on or going off, where one way of travelling hands over to the next.
        var presence = 1.0
        /// The moment of the day, in seconds since the reference date.
        var clock = 0.0
        /// Where the map looks, and from how high: the logarithm of its distance in metres.
        var centre = SIMD2<Double>.zero
        var height = 0.0
    }

    /// A line recorded at the same time as another, by a watch beside a phone: drawn once so many legs are over.
    struct Aside: Sendable {
        let line: [MKMapPoint]
        let inferred: Bool
        let after: Int
    }

    let legs: [Leg]
    let aside: [Aside]
    let duration: TimeInterval
    /// When the map is seen from far up, in seconds: from the foot of the climb until just after it is down again.
    let highs: [ClosedRange<Double>]
    /// When, lower down, it is seen from further and further off, until a second after: that uncovers ground at every edge.
    let rises: [ClosedRange<Double>]
    private let moments: [Moment]

    static let rate = 60.0
    /// How many points on the screen a metre is, times how many metres off the map is seen from, on a phone of the usual size.
    static let lens = 1_630.0
    static let world = MKMapSize.world.width
    /// From which a whole ocean is in view.
    private static let highest = 20_000_000.0
    /// Neither the map nor a picture of it has more of the world from top to bottom, in its points.
    static let tallest = 1.43e8

    /// How each way of travelling is shown.
    private struct Manner {
        /// From how high, in metres, when nothing asks for more.
        var height: Double
        /// How fast across the screen at most, in points a second; the map is seen from higher rather than rushed over.
        var pace: Double
        /// How wide it turns, and half its length, in points.
        var round: Double, half: Double
        /// Ground covered in one stride or turn of the pedals, in points, and the most of those in a second.
        var stride: Double, cadence: Double
        /// How much a sharp corner holds it up.
        var brake: Double
    }

    private static func manner(_ mode: MovementMode) -> Manner {
        switch mode {
        case .walking: Manner(height: 2_000, pace: 95, round: 6, half: 6, stride: 50, cadence: 1.8, brake: 0.35)
        case .running: Manner(height: 2_000, pace: 135, round: 7, half: 7, stride: 80, cadence: 2, brake: 0.35)
        case .cycling: Manner(height: 2_800, pace: 150, round: 11, half: 12, stride: 74, cadence: 1.6, brake: 0.7)
        case .automotive: Manner(height: 5_000, pace: 185, round: 14, half: 13, stride: 27, cadence: 6, brake: 1.1)
        case .subway: Manner(height: 8_500, pace: 190, round: 24, half: 14, stride: 27, cadence: 6, brake: 0.6)
        case .train: Manner(height: 13_000, pace: 200, round: 26, half: 16, stride: 27, cadence: 6, brake: 0.5)
        case .boat: Manner(height: 9_000, pace: 125, round: 20, half: 18, stride: 260, cadence: 0.6, brake: 0.5)
        case .flying: Manner(height: 1_300_000, pace: 170, round: 24, half: 20, stride: 600, cadence: 0.4, brake: 0.3)
        case .unknown: Manner(height: 5_000, pace: 170, round: 10, half: 8, stride: 160, cadence: 0.8, brake: 0.5)
        }
    }

    // MARK: Making it

    private struct Track {
        var mode: MovementMode
        var inferred: Bool
        var points: [SIMD2<Double>]
        var times: [Double]
        var metres = 0.0
    }

    init?(_ recorded: [Recorded]) {
        let (tracks, aside) = Self.tracks(recorded)
        guard !tracks.isEmpty else { return nil }
        let spans = Self.spans(tracks)
        var heights = Self.heights(tracks, spans)
        /// How far, in metres, each leg begins from where the one before ended.
        let gaps = zip(tracks, tracks.dropFirst()).map { simd_distance($0.points[$0.points.count - 1], $1.points[0]) * Self.metres(at: $1.points[0].y) }
        // Climbing to where a leg is seen from takes part of its time: seen from higher still, if the rest of it would rush by.
        for _ in 0..<4 {
            let paces = Self.paces(tracks, spans: spans, heights: heights, gaps: gaps)
            heights = zip(heights, zip(paces, tracks)).map { min($0 * max(1, min($1.0 / (Self.manner($1.1.mode).pace * 1.15), 2.5)), Self.highest) }
        }
        legs = zip(tracks, heights).map { Self.leg($0, height: $1) }
        self.aside = aside.map { line in
            Aside(line: line.coordinates.map(MKMapPoint.init), inferred: line.inferred,
                  after: tracks.count { $0.times[0] < line.times[line.times.count - 1].timeIntervalSinceReferenceDate })
        }
        moments = Self.moments(legs, spans: spans, heights: heights, gaps: gaps)
        duration = Double(moments.count - 1) / Self.rate
        highs = Self.highs(moments)
        rises = Self.rises(moments, but: highs)
    }

    /// Metres in one point of the map, that far down it.
    static func metres(at y: Double) -> Double { 40_075_016.7 / world / cosh(.pi * (1 - 2 * y / world)) }

    private static func smooth(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// The lines in the order they were travelled, those that carry straight on joined up. One
    /// recorded while another already was is left aside.
    private static func tracks(_ recorded: [Recorded]) -> ([Track], [Recorded]) {
        var tracks: [Track] = [], aside: [Recorded] = []
        let usable = recorded.filter { $0.coordinates.count > 1 && $0.coordinates.count == $0.times.count }
        for line in usable.sorted(by: { $0.times[0] < $1.times[0] }) {
            var points: [SIMD2<Double>] = [], times: [Double] = []
            let over = tracks.last?.times.last ?? -.infinity
            var last = tracks.last?.points.last
            for (coordinate, time) in zip(line.coordinates, line.times.map(\.timeIntervalSinceReferenceDate)) {
                let point = MKMapPoint(coordinate)
                var here = SIMD2(point.x, point.y)
                // The short way round the world, whichever side of the date line that is.
                if let last { here.x = last.x + (here.x - last.x).remainder(dividingBy: world) }
                points.append(here)
                times.append(max(time, times.last ?? time))
                last = here
            }
            // It takes over where it was when the one before ended. The parts of one journey share the point
            // they meet at, though its time, stored as so long after each part's own start, differs by a hair.
            guard let first = times.firstIndex(where: { $0 >= over }) else { aside.append(line); continue }
            if first > 0 {
                let share = (over - times[first - 1]) / (times[first] - times[first - 1])
                points.replaceSubrange(..<first, with: [points[first - 1] + (points[first] - points[first - 1]) * share])
                times.replaceSubrange(..<first, with: [over])
            }
            let metres = zip(points, points.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) * Self.metres(at: $1.0.y) }
            guard points.count > 1, metres > 5 else { aside.append(line); continue }
            if let before = tracks.last, before.mode == line.mode, before.inferred == line.inferred, times[0] - before.times[before.times.count - 1] < 90,
               simd_distance(points[0], before.points[before.points.count - 1]) * Self.metres(at: points[0].y) < max(120, before.metres * 0.02) {
                tracks[tracks.count - 1].points += points
                tracks[tracks.count - 1].times += times
                tracks[tracks.count - 1].metres += metres
            } else {
                tracks.append(Track(mode: line.mode, inferred: line.inferred, points: points, times: times, metres: metres))
            }
        }
        return (tracks, aside)
    }

    /// Seconds for each leg: enough to follow it by eye from as near as is good for it. A long day
    /// is told quicker than a short one, its longest legs giving up the most, and none is over
    /// before it is seen.
    private static func spans(_ tracks: [Track]) -> [Double] {
        let wished = tracks.map { track in
            let manner = manner(track.mode), long = track.metres * lens / (manner.height * manner.pace)
            // Hours in a train or in the air, much of a muchness, are seen from higher rather than for longer.
            let most: Double = switch track.mode {
            case .flying: 10
            case .train, .subway, .boat: 13
            default: 17
            }
            return min(long < 8 ? long : 8 * (1 + log(long / 8)), most)
        }
        let sum = wished.reduce(0, +), room = tracks.count > 24 ? 44.0 : 20.0
        let total = sum < 14 ? max(sum, 4.5) : 14 + room * (1 - exp(-(sum - 14) / 34))
        func least(_ track: Track) -> Double { min(track.mode == .flying ? 5.5 : 1.5, 0.75 * max(total, 18) / Double(tracks.count)) }
        var low = 0.0, high = 1_000.0
        func shared(_ part: Double) -> [Double] { zip(wished, tracks).map { max(least($1), part * pow($0, 0.72)) } }
        for _ in 0..<50 {
            let middle = (low + high) / 2
            if shared(middle).reduce(0, +) > total { high = middle } else { low = middle }
        }
        return shared(low)
    }

    /// From how high each leg is seen: near, unless it would then rush by.
    private static func heights(_ tracks: [Track], _ spans: [Double]) -> [Double] {
        zip(tracks, spans).map { track, span in
            let manner = manner(track.mode)
            return min(max(manner.height, track.metres * lens / (manner.pace * max(span - 0.5, 0.6))), highest)
        }
    }

    /// How far on the screen the next leg begins from the end of one.
    private static func gap(after leg: Int, _ heights: [Double], _ gaps: [Double]) -> Double { gaps[leg] * lens / max(heights[leg], heights[leg + 1]) }

    /// Too far off to see both at once: the map goes over there on a flight of its own.
    private static let far = 260.0

    /// How far below its own height a leg is seen from at a time, as a logarithm. Where two legs
    /// differ, the change is made during the one seen from higher: a plane climbs away from the
    /// airport, and comes down to the next street.
    private static func below(_ leg: Int, _ heights: [Double], _ gaps: [Double], _ t: Double, of whole: Double) -> Double {
        func change(to other: Int, _ away: Double) -> Double {
            guard heights.indices.contains(other), gap(after: min(leg, other), heights, gaps) < far else { return 0 }
            let drop = log(heights[leg] / heights[other])
            return drop > 0.01 ? drop * (1 - smooth(away / min(0.5 + 0.3 * drop, whole * 0.42))) : 0
        }
        return max(change(to: leg - 1, t), change(to: leg + 1, whole - t))
    }

    /// Over to somewhere far off: up until both ends are in sight, across, and down again, with as
    /// much going by on the screen at every moment (the path of van Wijk and Nuij).
    private struct Flight {
        let duration: Double
        private let wide: Double, start: Double, whole: Double, ground: Double
        /// The width of a view of the map, for its height.
        private static let width = 402 / lens, bend = 2.0.squareRoot()

        init(from: Double, to: Double, ground: Double) {
            let a = from * Self.width, b = to * Self.width, p = Self.bend * Self.bend, u = ground
            (wide, self.ground) = (a, u)
            start = -asinh((b * b - a * a + p * p * u * u) / (2 * a * p * u))
            whole = (-asinh((b * b - a * a - p * p * u * u) / (2 * b * p * u)) - start) / Self.bend
            duration = 0.6 + min(3.6, whole / 3.4)
        }

        /// How much of the ground is behind, and the height as a logarithm, that share of the time in.
        func at(_ share: Double) -> (gone: Double, height: Double) {
            let x = min(max(share, 0), 1), s = whole * x * x * x * (x * (6 * x - 15) + 10), p = Self.bend * Self.bend
            return (wide / p * (cosh(start) * tanh(Self.bend * s + start) - sinh(start)) / ground, log(wide * cosh(start) / cosh(Self.bend * s + start) / Self.width))
        }
    }

    /// Setting off and pulling up gently.
    private static func ease(_ t: Double, of whole: Double) -> Double {
        let pull = min(0.45, whole / 3)
        return 0.04 + 0.96 * smooth(t / pull) * smooth((whole - t) / pull)
    }

    /// How fast each leg would cross the screen, in points a second.
    private static func paces(_ tracks: [Track], spans: [Double], heights: [Double], gaps: [Double]) -> [Double] {
        tracks.indices.map { i in
            let steps = 60, sum = (0..<steps).reduce(0) { sum, step in
                let t = (Double(step) + 0.5) / Double(steps) * spans[i]
                return sum + exp(-below(i, heights, gaps, t, of: spans[i])) * ease(t, of: spans[i])
            }
            return tracks[i].metres * lens / (heights[i] * sum / Double(steps) * spans[i])
        }
    }

    private static func leg(_ track: Track, height: Double) -> Leg {
        let manner = manner(track.mode), middle = track.points[track.points.count / 2]
        /// Points of the map to one of the screen.
        let unit = height / (lens * metres(at: middle.y))
        let (way, times) = rounded(track.points, track.times, step: 2.5 * unit, corner: manner.round * unit, clock: 26 * unit)
        return Leg(mode: track.mode, inferred: track.inferred, way: way, times: times,
                   line: thinned(way, within: 0.3 * unit).map { MKMapPoint(x: $0.x, y: $0.y) })
    }

    /// The fewest of the line's points that stay that close to all of them.
    static func thinned(_ line: [SIMD2<Double>], within: Double) -> [SIMD2<Double>] {
        guard line.count > 2 else { return line }
        var keep = [Bool](repeating: false, count: line.count), spans = [(0, line.count - 1)]
        keep[0] = true
        keep[line.count - 1] = true
        while let (from, to) = spans.popLast() {
            guard to - from > 1 else { continue }
            let a = line[from], way = line[to] - a, long = simd_length_squared(way)
            var worst = 0.0, at = from
            for i in (from + 1)..<to {
                let along = long > 0 ? min(max(simd_dot(line[i] - a, way) / long, 0), 1) : 0
                let off = simd_distance(line[i], a + way * along)
                if off > worst { (worst, at) = (off, i) }
            }
            guard worst > within else { continue }
            keep[at] = true
            spans += [(from, at), (at, to)]
        }
        return line.indices.filter { keep[$0] }.map { line[$0] }
    }

    /// The line at even steps, its corners rounded and its clock evened out. Both ends stay where they were.
    static func rounded(_ line: [SIMD2<Double>], _ times: [Double], step: Double, corner: Double, clock: Double) -> (way: [SIMD2<Double>], times: [Double]) {
        func even(_ points: [SIMD3<Double>]) -> [SIMD3<Double>] {
            var along = [0.0]
            for (a, b) in zip(points, points.dropFirst()) { along.append(along[along.count - 1] + simd_length(SIMD2(b.x - a.x, b.y - a.y))) }
            let whole = along[along.count - 1], count = max(2, min(6_000, Int((whole / step).rounded(.up)) + 1))
            var i = 0
            return (0..<count).map { k in
                let s = whole * Double(k) / Double(count - 1)
                while i < points.count - 2, along[i + 1] < s { i += 1 }
                let long = along[i + 1] - along[i]
                return points[i] + (points[i + 1] - points[i]) * (long > 0 ? min(max((s - along[i]) / long, 0), 1) : 0)
            }
        }
        /// Averaged with its neighbours; beyond the ends the line is carried on by its own mirror image, which holds them still.
        func soft(_ points: [SIMD3<Double>], _ wide: Double) -> [SIMD3<Double>] {
            let count = points.count
            let gap = zip(points, points.dropFirst()).reduce(0) { $0 + simd_length(SIMD2($1.1.x - $1.0.x, $1.1.y - $1.0.y)) } / Double(count - 1)
            let reach = gap > 0 ? min(count - 1, Int((3 * wide / gap).rounded(.up))) : 0
            guard reach > 0 else { return points }
            let weights = (0...reach).map { exp(-0.5 * pow(Double($0) * gap / wide, 2)) }
            let sum = 2 * weights.reduce(0, +) - weights[0]
            return (0..<count).map { i in
                var total = points[i] * weights[0]
                for d in 1...reach {
                    let before = i >= d ? points[i - d] : 2 * points[0] - points[d - i]
                    let after = i + d < count ? points[i + d] : 2 * points[count - 1] - points[2 * (count - 1) - i - d]
                    total += (before + after) * weights[d]
                }
                return total / sum
            }
        }
        let first = even(zip(line, times).map { SIMD3($0.x, $0.y, $1) })
        let way = soft(first, corner), slow = soft(first, clock)
        let done = even(zip(way, slow).map { SIMD3($0.x, $0.y, $1.z) })
        return (done.map { SIMD2($0.x, $0.y) }, done.map(\.z))
    }

    /// A leg, or the beat between two of them.
    private struct Beat {
        var leg: Int
        var rest = false
        var flight: Flight?
        /// The next goes another way, or from somewhere else: one goes off and the other comes on.
        var swaps = false
        var from = 0, to = 0
    }

    private static func moments(_ legs: [Leg], spans: [Double], heights: [Double], gaps: [Double]) -> [Moment] {
        // The beats, in sixtieths. Between legs whoever arrived stands a moment.
        var beats: [Beat] = [], count = 0
        func add(_ beat: Beat, _ seconds: Double) {
            var beat = beat
            beat.from = count
            count += max(2, Int((seconds * rate).rounded()))
            beat.to = count
            beats.append(beat)
        }
        for i in legs.indices {
            add(Beat(leg: i), spans[i])
            guard i + 1 < legs.count else { break }
            let gap = gap(after: i, heights, gaps), flight = gap < far ? nil : Flight(from: heights[i], to: heights[i + 1], ground: gaps[i])
            let swaps = legs[i].mode != legs[i + 1].mode || gap > 60
            add(Beat(leg: i, rest: true, flight: flight, swaps: swaps), flight?.duration ?? (gap > 60 ? 0.5 + 0.3 * log(1 + gap / 60) : swaps ? 0.5 : 0.4))
        }
        add(Beat(leg: legs.count - 1, rest: true), 0.5)
        count += 1

        var height = [Double](repeating: 0, count: count)
        for beat in beats {
            let whole = Double(beat.to - beat.from) / rate
            for k in beat.from...min(beat.to, count - 1) {
                let t = Double(k - beat.from) / rate
                height[k] = beat.flight?.at(t / whole).height ?? (beat.rest ? log(min(heights[beat.leg], heights[min(beat.leg + 1, legs.count - 1)]))
                                                                            : log(heights[beat.leg]) - below(beat.leg, heights, gaps, t, of: whole))
            }
        }
        height = blurred(height, 0.12 * rate)

        var moments = [Moment](repeating: Moment(), count: count)
        for beat in beats {
            let range = beat.from...min(beat.to, count - 1), whole = Double(beat.to - beat.from) / rate
            // As much ground in each sixtieth as looks the same from that high, setting off and pulling up gently.
            var gone = [0.0]
            for k in range.dropFirst() { gone.append(gone[gone.count - 1] + exp(height[k]) * ease((Double(k - beat.from) - 0.5) / rate, of: whole)) }
            let sum = max(gone[gone.count - 1], .ulpOfOne)
            let leg = legs[beat.leg]
            if beat.rest {
                let end = leg.way[leg.way.count - 1], next = min(beat.leg + 1, legs.count - 1), last = next == beat.leg
                let start = last ? end : legs[next].way[0]
                let from = leg.times[leg.times.count - 1], to = last ? from : legs[next].times[0]
                for (i, k) in range.enumerated() {
                    let t = Double(i) / rate, after = !last && t > whole / 2
                    moments[k].rests = true
                    moments[k].leg = after ? next : beat.leg
                    moments[k].reach = after ? 0 : Double(leg.way.count - 1)
                    // Across a small gap one goes off here and the other comes on there.
                    let near = beat.swaps && simd_distance(start, end) * metres(at: end.y) * lens < 60 * exp(height[k])
                    moments[k].place = end + (start - end) * (near ? (after ? 1 : 0) : beat.flight?.at(t / whole).gone ?? gone[i] / sum)
                    moments[k].clock = from + (to - from) * smooth(t / whole)
                    if beat.swaps { moments[k].presence = after ? smooth((t - whole + 0.24) / 0.22) : 1 - smooth(t / 0.18) }
                }
                continue
            }
            let effort = effort(of: leg, unit: heights[beat.leg] / (lens * metres(at: leg.way[0].y)))
            var at = 0
            for (i, k) in range.enumerated() {
                let wanted = gone[i] / sum * effort[effort.count - 1]
                while at < effort.count - 2, effort[at + 1] < wanted { at += 1 }
                let long = effort[at + 1] - effort[at], share = long > 0 ? min(max((wanted - effort[at]) / long, 0), 1) : 0
                moments[k].leg = beat.leg
                moments[k].reach = Double(at) + share
                moments[k].place = leg.way[at] + (leg.way[at + 1] - leg.way[at]) * share
                moments[k].clock = leg.times[at] + (leg.times[at + 1] - leg.times[at]) * share
            }
        }

        turn(&moments, legs, heights, height)
        // The map's centre goes the way the traveller does, only smoother, and never lets them drift far off.
        let x = blurred(moments.map(\.place.x), 0.42 * rate), y = blurred(moments.map(\.place.y), 0.42 * rate)
        for k in moments.indices {
            let place = moments[k].place, ground = metres(at: place.y)
            // The larger the map is drawn towards the poles, the less high up it has its fill of the world. From top
            // to bottom it takes in 30 degrees.
            height[k] = min(height[k], log(0.92 * tallest * ground / (2 * tan(.pi / 12))))
            let scale = lens * ground / exp(height[k]), off = (SIMD2(x[k], y[k]) - place) * scale
            var centre = place + off / (1 + simd_length(off) / 44) / scale
            // Beyond the ends of the world it doesn't go.
            let half = tan(.pi / 12) * exp(height[k]) / ground
            centre.y = min(max(centre.y, half), world - half)
            (moments[k].centre, moments[k].height) = (centre, height[k])
        }
        return moments
    }

    /// As high as this a whole country is in view. A logarithm, as heights are.
    static let high = log(500_000.0)

    private static func highs(_ moments: [Moment]) -> [ClosedRange<Double>] {
        var highs: [ClosedRange<Double>] = [], k = 0
        while k < moments.count {
            guard moments[k].height > high else { k += 1; continue }
            var foot = k
            while foot > 0, moments[foot - 1].height < moments[foot].height - 0.0005 { foot -= 1 }
            while k + 1 < moments.count, moments[k + 1].height > high || moments[k + 1].height < moments[k].height - 0.0005 { k += 1 }
            let end = min(Double(k) / rate + 1, Double(moments.count - 1) / rate)
            if let last = highs.last, last.upperBound > Double(foot) / rate {
                highs[highs.count - 1] = last.lowerBound...end
            } else {
                highs.append(Double(foot) / rate...end)
            }
            k += 1
        }
        return highs
    }

    private static func rises(_ moments: [Moment], but highs: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        var foot = 0
        return moments.indices.dropFirst().compactMap { k in
            guard k == moments.count - 1 || moments[k].height < moments[k - 1].height + 0.0005 else { return nil }
            defer { foot = k }
            let rise = Double(foot) / rate...min(Double(k) / rate + 1, Double(moments.count - 1) / rate)
            return moments[k - 1].height - moments[foot].height > log(1.25) && !highs.contains { $0.overlaps(rise) } ? rise : nil
        }
    }

    /// How much of the leg's time each point along it takes: chiefly its length, a little more at a
    /// bend, and a little for where the person really was slow, so a pause is a pause and not a stop.
    private static func effort(of leg: Leg, unit: Double) -> [Double] {
        let count = leg.way.count, manner = manner(leg.mode)
        let spacing = simd_distance(leg.way[0], leg.way[count - 1 > 0 ? 1 : 0]) / unit
        let window = max(1, Int((20 / max(spacing, 0.5)).rounded()))
        let whole = max(leg.times[count - 1] - leg.times[0], .ulpOfOne)
        var effort = [0.0]
        for i in 1..<count {
            let before = leg.way[i] - leg.way[max(i - window, 0)], after = leg.way[min(i + window, count - 1)] - leg.way[i]
            let bend = simd_length(before) > 0 && simd_length(after) > 0 ? acos(min(max(simd_dot(simd_normalize(before), simd_normalize(after)), -1), 1)) : 0
            let slow = (leg.times[i] - leg.times[i - 1]) / whole * Double(count - 1)
            effort.append(effort[i - 1] + 0.8 * (1 + manner.brake * min(1, bend / 1.4)) + 0.2 * max(0, slow))
        }
        return effort
    }

    /// Which way the traveller faces, how it leans and how its legs go, from where it has been put.
    private static func turn(_ moments: inout [Moment], _ legs: [Leg], _ heights: [Double], _ height: [Double]) {
        let count = moments.count
        var facing = [Double](repeating: 0, count: count)
        var last: Double?
        for k in 0..<count {
            let leg = legs[moments[k].leg], manner = manner(leg.mode)
            let unit = heights[moments[k].leg] / (lens * metres(at: moments[k].place.y))
            let spacing = max(simd_distance(leg.way[0], leg.way[1]), .ulpOfOne)
            // From its back wheels to its front ones, both on the way.
            let half = min(max(manner.half * unit / spacing, 0.5), Double(leg.way.count - 1) / 2)
            let way = point(leg.way, moments[k].reach + half) - point(leg.way, moments[k].reach - half)
            var angle = simd_length(way) > spacing * 0.2 ? atan2(way.x, -way.y) * 180 / .pi : last ?? 0
            if let last { angle = last + (angle - last).remainder(dividingBy: 360) }
            facing[k] = angle
            last = angle
        }
        // Eased over a few sixtieths, though not from one traveller to the next.
        var from = 0
        while from < count {
            var to = from
            while to + 1 < count, !(moments[to].leg != moments[to + 1].leg && moments[to + 1].presence < 0.5) { to += 1 }
            let mode = legs[moments[from].leg].mode
            let eased = blurred(Array(facing[from...to]), (mode == .walking || mode == .running ? 0.10 : 0.085) * rate)
            for k in from...to { facing[k] = eased[k - from] }
            from = to + 1
        }
        var speed = [Double](repeating: 0, count: count), rates = speed
        for k in 1..<count where moments[k].leg == moments[k - 1].leg {
            let manner = manner(legs[moments[k].leg].mode)
            let scale = lens * metres(at: moments[k].place.y) / exp(height[k])
            speed[k] = min(simd_distance(moments[k].place, moments[k - 1].place) * scale * rate, manner.pace * 1.6)
            rates[k] = (facing[k] - facing[k - 1]).remainder(dividingBy: 360) * rate
        }
        speed[0] = speed[min(1, count - 1)]
        speed = blurred(speed, 0.05 * rate)
        rates = blurred(rates, 0.09 * rate)
        var phase = 0.0
        for k in 0..<count {
            let manner = manner(legs[moments[k].leg].mode)
            // A step for the ground it covers, up to about as many as legs can make: the day goes by faster than anyone walks.
            let steps = speed[k] / (manner.stride * manner.cadence)
            phase += manner.cadence * steps / pow(1 + pow(steps, 4), 0.25) / rate
            moments[k].facing = facing[k]
            moments[k].phase = phase
            moments[k].gait = 1 - exp(-speed[k] / 32)
            moments[k].bank = max(-1, min(1, rates[k] / 260)) * moments[k].gait
        }
    }

    /// A point between two of the way's, or straight on past its ends.
    static func point(_ way: [SIMD2<Double>], _ reach: Double) -> SIMD2<Double> {
        let i = min(max(Int(reach.rounded(.down)), 0), way.count - 2)
        return way[i] + (way[i + 1] - way[i]) * (reach - Double(i))
    }

    /// Averaged with its neighbours over about so many sixtieths either way; its ends stay put.
    private static func blurred(_ values: [Double], _ wide: Double) -> [Double] {
        let count = values.count, reach = min(count - 1, Int((3 * wide).rounded(.up)))
        guard reach > 0 else { return values }
        let weights = (0...reach).map { exp(-0.5 * pow(Double($0) / wide, 2)) }, sum = 2 * weights.reduce(0, +) - weights[0]
        return (0..<count).map { i in
            var total = values[i] * weights[0]
            for d in 1...reach {
                let before = i >= d ? values[i - d] : 2 * values[0] - values[d - i]
                let after = i + d < count ? values[i + d] : 2 * values[count - 1] - values[2 * (count - 1) - i - d]
                total += (before + after) * weights[d]
            }
            return total / sum
        }
    }

    // MARK: Reading it

    /// Where things stand so many seconds in.
    func moment(at seconds: Double) -> Moment {
        let at = min(max(seconds * Self.rate, 0), Double(moments.count - 1)), i = min(Int(at), moments.count - 2), share = at - Double(i)
        let a = moments[i], b = moments[i + 1]
        guard a.leg == b.leg, a.rests == b.rests || share == 0 else { return share < 0.5 ? a : b }
        func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * share }
        var between = a
        between.reach = mix(a.reach, b.reach)
        between.place = a.place + (b.place - a.place) * share
        between.facing = a.facing + (b.facing - a.facing).remainder(dividingBy: 360) * share
        between.phase = mix(a.phase, b.phase)
        between.gait = mix(a.gait, b.gait)
        between.bank = mix(a.bank, b.bank)
        between.presence = mix(a.presence, b.presence)
        between.clock = mix(a.clock, b.clock)
        between.centre = a.centre + (b.centre - a.centre) * share
        between.height = mix(a.height, b.height)
        return between
    }

    /// How many legs the map draws whole by then: a leg's line is handed over two sixtieths of a
    /// second before its traveller is done, for that is how long the map takes to show it.
    func done(at seconds: Double) -> Int {
        let soon = moment(at: seconds + 2 / Self.rate)
        return soon.leg + (soon.rests && soon.reach > 0 ? 1 : 0)
    }
}

extension CLLocationCoordinate2D {
    /// A place on the map's flat sheet, however many times round the world it has gone.
    init(sheet point: SIMD2<Double>) {
        let world = ReplayPlan.world, x = point.x - (point.x / world).rounded(.down) * world
        self = MKMapPoint(x: x, y: point.y).coordinate
    }
}
