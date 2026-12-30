import CoreLocation
import Foundation
import Testing
@testable import RecordPath

/// A stretch just recorded is put right before it's kept: what the GPS made up goes, and what somebody really walked stays.
struct SettlingTests {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)
    private static let north = 111_195.0, east = 111_195.0 * cos(31.2 * .pi / 180)

    /// A fix so many metres east and north of a street corner in Shanghai.
    private func fix(_ seconds: Double, _ east: Double, _ north: Double, speed: Double = 1.3, accuracy: Double = 5) -> TrackPoint {
        TrackPoint(latitude: 31.2 + north / Self.north, longitude: 121.4 + east / Self.east, altitude: 5, speed: speed,
                   accuracy: accuracy, timestamp: start.addingTimeInterval(seconds))
    }

    private func spot(_ point: TrackPoint) -> (east: Double, north: Double) {
        ((point.longitude - 121.4) * Self.east, (point.latitude - 31.2) * Self.north)
    }

    /// Straight east at a walk, a fix every eight seconds.
    private func walk(from seconds: Double = 0, at east: Double = 0, fixes: Int = 20) -> [TrackPoint] {
        (0..<fixes).map { fix(seconds + Double($0) * 8, east + Double($0) * 10.4, 0) }
    }

    /// Thrown about indoors, the same way each time the test runs.
    private func wandering(from seconds: Double, at east: Double, for duration: Double, by metres: Double) -> [TrackPoint] {
        stride(from: 0, to: duration, by: 15).enumerated().map { index, time in
            let turn = Double(index) * 2.4, far = metres * (0.4 + 0.6 * abs(sin(Double(index) * 1.7)))
            return fix(seconds + time, east + far * cos(turn), far * sin(turn), speed: 0.1, accuracy: 18)
        }
    }

    private func isInOrder(_ way: [TrackPoint]) -> Bool {
        let times = way.map(\.timestamp)
        return times == times.sorted()
    }

    private func still(_ from: Double, _ to: Double) -> TrackSettler.Felt {
        TrackSettler.Felt(still: [DateInterval(start: start.addingTimeInterval(from), end: start.addingTimeInterval(to))])
    }

    @Test func roughFixesGoWhereBetterOnesFollow() {
        // Waking up, the GPS first says streets away, then nearer, then right.
        let waking = [fix(0, 180, 90, speed: 0, accuracy: 65), fix(5, 60, 40, accuracy: 35)] + walk(from: 10)
        let settled = TrackSettler.settled(waking)
        #expect(settled.count == 20)
        #expect(settled.first?.timestamp == start.addingTimeInterval(10))
        // Rough all the way, there's nothing better to go by: they all stay.
        let tunnel = (0..<10).map { fix(Double($0) * 20, Double($0) * 300, 0, speed: 15, accuracy: 60) }
        #expect(TrackSettler.withoutRoughFixes(tunnel).count == 10)
    }

    @Test func aLeapAcrossTheRoadGoesAndADetourStays() {
        var leaping = walk()
        leaping[9] = fix(72, 93, 70)
        leaping[10] = fix(80, 104, 74)
        let settled = TrackSettler.settled(leaping)
        #expect(settled.count == 18)
        #expect(settled.allSatisfy { abs(spot($0).north) < 1 })
        // Up a side street and back at a walk is somewhere somebody went.
        let detour = walk(fixes: 5) + [fix(48, 41.6, 20), fix(64, 41.6, 40), fix(80, 41.6, 60), fix(96, 41.6, 40), fix(112, 41.6, 20)]
            + walk(from: 128, at: 41.6, fixes: 5)
        #expect(TrackSettler.withoutLeaps(detour).count == detour.count)
    }

    @Test func aRestIsOneSpotHowLongSoever() {
        // With the chip sure of the rest, however far the fixes are thrown; without it, as far as they usually are indoors.
        for (felt, metres) in [(still(80, 985), 35.0), (TrackSettler.Felt(), 25)] {
            let day = walk(fixes: 10) + wandering(from: 80, at: 100, for: 900, by: metres) + walk(from: 985, at: 104, fixes: 10)
            #expect(TrackPoint.distance(of: day) > 2_000)
            let settled = TrackSettler.settled(day, felt: felt)
            #expect(TrackPoint.distance(of: settled) < 210)
            #expect(settled.first?.timestamp == day.first?.timestamp && settled.last?.timestamp == day.last?.timestamp)
            #expect(isInOrder(settled))
        }
        // Nothing but a phone on a desk: no way at all is left.
        #expect(TrackPoint.distance(of: TrackSettler.settled(wandering(from: 0, at: 0, for: 600, by: 30), felt: still(-60, 600))) <= 15)
    }

    @Test func roundASmallParkIsStillAWalk() {
        // Twenty minutes round and round within 45 m, on foot all the while.
        let laps = (0..<150).map { step in
            let turn = Double(step) * 10.4 / 45
            return fix(Double(step) * 8, 45 * cos(turn), 45 * sin(turn))
        }
        let before = TrackPoint.distance(of: laps)
        #expect(abs(TrackPoint.distance(of: TrackSettler.settled(laps)) - before) < 0.02 * before)
        // The chip taking a rowing boat for a phone at rest doesn't stop the boat.
        let boat = (0..<40).map { fix(Double($0) * 10, Double($0) * 8, 0, speed: 0.8) }
        #expect(TrackPoint.distance(of: TrackSettler.settled(boat, felt: still(0, 400))) > 300)
    }

    /// A fix as the phone gives it, with the speed the GPS measured.
    private func location(_ seconds: Double, _ east: Double, _ north: Double, speed: Double, accuracy: Double = 5) -> CLLocation {
        let point = fix(seconds, east, north)
        return CLLocation(coordinate: point.coordinate, altitude: 5, horizontalAccuracy: accuracy, verticalAccuracy: 5, course: 0,
                          speed: speed, timestamp: point.timestamp)
    }

    /// What is kept of a way walked along these corners with a fix every second, and how much of it there was.
    private func recorded(along corners: [(east: Double, north: Double)], speed: Double = 0.9, accuracy: Double = 5,
                          keepsBends: Bool = true) -> (kept: [CLLocation], share: Double) {
        var fixes: [CLLocation] = [], length = 0.0
        for (from, to) in zip(corners, corners.dropFirst()) {
            let leg = hypot(to.east - from.east, to.north - from.north), steps = Int(leg / speed)
            for step in 0..<steps {
                let share = Double(step) / Double(steps)
                fixes.append(location(Double(fixes.count), from.east + (to.east - from.east) * share, from.north + (to.north - from.north) * share,
                                      speed: speed, accuracy: accuracy))
            }
            length += leg
        }
        var bends = BendFinder(), kept = [fixes[0]]
        for location in fixes.dropFirst() {
            if LocationEngine.hasMoved(to: location, from: kept.last, maxAccuracy: 65, minStep: 8) {
                kept.append(location)
            } else if keepsBends, let bend = bends.bend(before: location, since: kept[kept.count - 1]) {
                kept.append(bend)
            }
        }
        return (kept, zip(kept, kept.dropFirst()).reduce(0) { $0 + $1.0.distance(from: $1.1) } / length)
    }

    /// Up a mountain in hairpins this long.
    private func hairpins(_ leg: Double) -> [(east: Double, north: Double)] {
        (0..<30).map { (east: $0.isMultiple(of: 2) ? 0 : leg, north: Double($0) * 9) }
    }

    @Test func aPathFoldingBackKeepsItsBends() {
        // Of every length, so that the bends fall at every distance from the point kept last.
        let legs = Array(stride(from: 33.0, through: 48, by: 1))
        let with = legs.map { recorded(along: hairpins($0)) }, without = legs.map { recorded(along: hairpins($0), keepsBends: false) }
        #expect(with.map(\.share).reduce(0, +) / Double(legs.count) > 0.96)
        #expect(without.map(\.share).reduce(0, +) / Double(legs.count) < 0.93)
        for (kept, plain) in zip(with, without) {
            #expect(kept.share > 0.9 && kept.share < 1.005 && kept.share > plain.share - 0.001)
            #expect(kept.kept.map(\.timestamp) == kept.kept.map(\.timestamp).sorted())
        }
    }

    @Test func nothingElseCountsAsABend() {
        // Straight on and round a street corner there is none.
        let street = [(east: 0.0, north: 0.0), (east: 200, north: 0), (east: 200, north: 150)]
        #expect(recorded(along: street).kept.count == recorded(along: street, keepsBends: false).kept.count)
        // With a poor signal it's as likely the GPS that turned round, and somebody waiting at the kerb goes nowhere.
        #expect(recorded(along: hairpins(39), accuracy: 14).kept.count == recorded(along: hairpins(39), accuracy: 14, keepsBends: false).kept.count)
        #expect(recorded(along: hairpins(39)).kept.count > recorded(along: hairpins(39), keepsBends: false).kept.count)
        var bends = BendFinder()
        let kerb = location(0, 0, 0, speed: 0)
        for second in 1...60 {
            let wandered = location(Double(second), 6 * sin(Double(second) / 5), 0, speed: 0.1)
            #expect(bends.bend(before: wandered, since: kerb) == nil)
        }
    }

    @Test func cornersStayWhereTheSignalIsGood() {
        let corner = (0..<10).map { fix(Double($0) * 8, Double($0) * 10.4, 0) } + (1..<10).map { fix(72 + Double($0) * 8, 93.6, Double($0) * 10.4) }
        for (before, after) in zip(corner, TrackSettler.settled(corner)) {
            #expect(TrackCleaner.distance(before, after) < 1.5)
        }
    }

    @Test func tremblingBetweenTallBuildingsIsSteadied() {
        let trembling = (0..<40).map { step in
            fix(Double(step) * 8, Double(step) * 10.4, 14 * sin(Double(step) * 2.1), accuracy: 28)
        }
        let settled = TrackSettler.settled(trembling)
        #expect(settled.count == trembling.count)
        let straight = 39 * 10.4
        #expect(TrackPoint.distance(of: trembling) > 1.7 * straight)
        #expect(TrackPoint.distance(of: settled) < 1.25 * straight)
        #expect(zip(trembling, settled).allSatisfy { TrackCleaner.distance($0, $1) <= TrackSettler.Tuning.steadied + 0.1 })
    }

    @Test func aFastTrainIsLeftAlone() {
        let train = (0..<200).map { fix(Double($0) * 1, Double($0) * 78, Double($0) * 6, speed: 78, accuracy: 6) }
        let settled = TrackSettler.settled(train)
        #expect(settled.count == train.count)
        #expect(abs(TrackPoint.distance(of: settled) - TrackPoint.distance(of: train)) < 5)
    }

    @Test func theLineGoesOnFromWhereItEnded() {
        var on = walk()
        on[0] = fix(0, 0, 9, accuracy: 30)
        #expect(TrackSettler.settled(on, joined: true).first == on[0])
        #expect(TrackSettler.settled(on).first != on[0])
        // Resting there as well: the line goes to the spot of the rest from where it was.
        let resting = wandering(from: 0, at: 0, for: 400, by: 30) + walk(from: 410, at: 4)
        let settled = TrackSettler.settled(resting, felt: still(-60, 405), joined: true)
        #expect(settled.first == resting[0])
        #expect(isInOrder(settled))
        #expect(TrackPoint.distance(of: settled) < 270)
        // Too short to say anything about, or all in one place, nothing breaks.
        #expect(TrackSettler.settled([]).isEmpty)
        #expect(TrackSettler.settled(Array(on.prefix(2))) == Array(on.prefix(2)))
    }

    @Test func aStretchTakesItsNewWayWhole() {
        let chunk = TrackChunk(points: walk(), mode: .walking, tripID: nil)
        let other = walk(from: 40, at: 500, fixes: 8)
        chunk.take(other)
        let made = TrackChunk(points: other, mode: .walking, tripID: nil)
        #expect(chunk.pointCount == 8 && chunk.distance == made.distance)
        #expect(chunk.startDate == made.startDate && chunk.endDate == made.endDate)
        #expect(chunk.minLongitude == made.minLongitude && chunk.maxLongitude == made.maxLongitude)
        #expect(chunk.points.count == 8 && chunk.mode == .walking)
    }

    // MARK: What the motion chip felt

    @Test func readingsLastUntilTheNext() {
        typealias Reading = MotionClassifier.Reading
        func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }
        let felt = MotionClassifier.felt([Reading(start: at(60), mode: nil, still: true), Reading(start: at(0), mode: .walking),
                                          Reading(start: at(300), mode: nil), Reading(start: at(320), mode: .automotive),
                                          Reading(start: at(400), mode: .automotive, still: true)], until: at(500))
        #expect(felt.moving == [DateInterval(start: at(0), end: at(60)), DateInterval(start: at(320), end: at(400))])
        // At a red light in a car is at rest.
        #expect(felt.still == [DateInterval(start: at(60), end: at(300)), DateInterval(start: at(400), end: at(500))])
    }

    @Test func aRideIsNoticedSoonerThanAWalk() {
        typealias Reading = MotionClassifier.Reading
        let now = start
        func off(_ mode: MovementMode, for seconds: Double) -> Bool {
            MotionClassifier.hasSetOff([Reading(start: now.addingTimeInterval(-900), mode: nil, still: true),
                                        Reading(start: now.addingTimeInterval(-seconds), mode: mode)], now: now)
        }
        #expect(off(.automotive, for: 32) && off(.cycling, for: 32))
        #expect(!off(.automotive, for: 20))
        #expect(!off(.walking, for: 45) && off(.walking, for: 65))
        // Round the kitchen and back, a minute of steps with a pause in them: enough for the look taken each minute, not
        // for the one every ten seconds.
        let cooking = [Reading(start: now.addingTimeInterval(-900), mode: nil, still: true), Reading(start: now.addingTimeInterval(-110), mode: .walking),
                       Reading(start: now.addingTimeInterval(-70), mode: nil, still: true), Reading(start: now.addingTimeInterval(-30), mode: .walking)]
        #expect(MotionClassifier.hasSetOff(cooking, now: now) && !MotionClassifier.hasSetOff(cooking, now: now, window: 75))
    }
}
