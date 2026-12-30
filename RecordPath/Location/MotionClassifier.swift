import Foundation
import CoreMotion
import CoreLocation

/// Works out how a stretch of track was travelled, using the motion coprocessor when
/// available and falling back to speed. A stretch can hold more than one way of travelling
/// (walk to the stop, ride the bus, walk home), so it's split where the way changes.
final class MotionClassifier {
    private let manager = CMMotionActivityManager()
    private let pedometer = CMPedometer()

    /// One part of a track travelled one way. Neighbouring legs share their boundary point,
    /// so the line on the map stays unbroken.
    struct Leg {
        let points: [TrackPoint]
        let mode: MovementMode
    }

    /// What the motion coprocessor said from a moment on; nil when it was unsure or still.
    struct Reading {
        let start: Date
        let mode: MovementMode?
        /// The chip was sure the phone wasn't moving.
        var still = false
    }

    /// A stretch of moving the motion chip saw, for a time GPS has nothing for.
    struct Journey: Equatable {
        let start: Date
        let end: Date
        /// How it mostly moved; nil when the chip only knew it was moving.
        let mode: MovementMode?
    }

    private enum Tuning {
        /// Speeds are judged over this long either side of a point, so one fast fix or a red
        /// light doesn't change the answer.
        static let window: TimeInterval = 30
        /// A leg this short in both time and distance is folded into its neighbour: crossing
        /// a car park is part of the drive, a pause at a bus stop part of the ride.
        static let minimumLegDuration: TimeInterval = 120
        static let minimumLegDistance: Double = 300
        /// Faster than this, nobody is on foot (25 km/h).
        static let notOnFoot: Double = 7
        /// Faster than this nobody walks (11 km/h), and faster than this nobody runs (20 km/h):
        /// the motion chip calling it a walk then means wheels, usually a bicycle's.
        static let notWalking: Double = 3
        static let notRunning: Double = 5.5
        /// Faster than this, nobody is on a bicycle (43 km/h).
        static let notOnBike: Double = 12
        /// A ride whose quicker moments pass this (30 km/h) was in something with an engine.
        static let bikeBursts: Double = 8.5
        /// Between two drives, a slow stretch this fast or faster (16 km/h) is traffic, not a bike.
        static let trafficPace: Double = 4.5
        /// Still for less than this between two stretches of moving is one journey.
        static let journeyPause: TimeInterval = 5 * 60
        /// Slower than this (2 km/h) with no word of walking from the motion chip, nobody is
        /// going anywhere: a stop at a station, a red light, a jam. It belongs to whatever
        /// came before and after, not to a walk.
        static let pause: Double = 0.6
        /// Fewer steps a second than this is not a walk (people walk at about two a second):
        /// the motion chip felt the train sway, or GPS wandered while the phone sat still.
        static let walkingSteps: Double = 0.4
        /// A "walk" this short between two stretches of one ride, with no step count to go by,
        /// is the GPS wandering at a stop (often underground): changing trains takes longer.
        static let blipDuration: TimeInterval = 120
        static let blipDistance: Double = 150
        /// Faster than this on the ground (162 km/h), with fixes all the way, is a train: no
        /// car goes that fast here. Faster than this (360 km/h) is a plane.
        static let train: Double = 45
        static let plane: Double = 100
        /// 120 km/h. A car on a motorway can go this fast too, so a ride at this pace is a
        /// train only when it set off from or arrived at a railway station, and only when it
        /// kept the pace for minutes on end, the way trains do and overtaking cars don't.
        static let fastRail: Double = 33.3
        static let fastStretch: TimeInterval = 5 * 60
        /// Faster than this on the way (450 km/h) is a plane even without airports at the
        /// ends: the fastest maglev tops out below it.
        static let onlyByAir: Double = 125
        /// Nobody flies less than this (20 km). A "flight" shorter than that is the GPS
        /// jumping: two fixes a few hundred metres apart, a fraction of a second between them.
        static let shortestFlight: Double = 20_000
    }

    static let vehicles: Set<MovementMode> = [.cycling, .automotive, .subway, .train, .boat]
    static let fastRail = Tuning.fastRail
    static let fastStretch = Tuning.fastStretch
    static let onlyByAir = Tuning.onlyByAir
    static let shortestFlight = Tuning.shortestFlight

    func legs(of points: [TrackPoint]) async -> [Leg] {
        guard let first = points.first, let last = points.last, points.count >= 2 else {
            return [Leg(points: points, mode: Self.mode(forSpeeds: points.map(\.speed)))]
        }
        let readings = await history(from: first.timestamp.addingTimeInterval(-120), to: last.timestamp)
        let legs = Self.legs(of: points, readings: readings)
        // A walk is only a walk with steps in it. Asked only of walks beside a ride.
        var rates: [Double?] = []
        for (index, leg) in legs.enumerated() {
            let besideRide = [index - 1, index + 1].contains { legs.indices.contains($0) && Self.vehicles.contains(legs[$0].mode) }
            guard leg.mode == .walking, besideRide, let start = leg.points.first?.timestamp, let end = leg.points.last?.timestamp else {
                rates.append(nil); continue
            }
            rates.append(await stepRate(from: start, to: end))
        }
        return Self.ridesThroughStepless(legs, stepRates: rates)
    }

    /// When the chip was sure the phone lay still, and when it felt it move, while a stretch was recorded.
    func felt(during points: [TrackPoint]) async -> TrackSettler.Felt {
        guard let first = points.first, let last = points.last else { return .init() }
        return Self.felt(await history(from: first.timestamp.addingTimeInterval(-600), to: last.timestamp), until: last.timestamp)
    }

    static func felt(_ readings: [Reading], until end: Date) -> TrackSettler.Felt {
        let sorted = readings.sorted { $0.start < $1.start }
        var felt = TrackSettler.Felt()
        for (index, reading) in sorted.enumerated() where reading.still || reading.mode != nil {
            let until = min(index + 1 < sorted.count ? sorted[index + 1].start : end, end)
            guard until > reading.start else { continue }
            // A car at a red light is both a car and still: for the GPS it's the second that counts.
            if reading.still { felt.still.append(DateInterval(start: reading.start, end: until)) }
            else { felt.moving.append(DateInterval(start: reading.start, end: until)) }
        }
        return felt
    }

    /// Steps a second between two moments, from the step count iOS keeps for a week whether or
    /// not the app was running; nil when it can't be read.
    func stepRate(from start: Date, to end: Date) async -> Double? {
        let duration = end.timeIntervalSince(start)
        guard duration > 0 else { return nil }
        return await Self.steps(from: start, to: end, with: pedometer).map { Double($0) / duration }
    }

    /// Steps the phone counted between two moments (kept by iOS for a week), nil when it can't say.
    static func steps(from start: Date, to end: Date, with pedometer: CMPedometer) async -> Int? {
        guard end > start, CMPedometer.isStepCountingAvailable(),
              CMPedometer.authorizationStatus() != .denied,
              Date().timeIntervalSince(start) < 7 * 86_400 else { return nil }
        return await withCheckedContinuation { continuation in
            pedometer.queryPedometerData(from: start, to: end) { data, _ in
                continuation.resume(returning: data?.numberOfSteps.intValue)
            }
        }
    }

    /// Whether the motion chip felt a ride (a car, a train, a bicycle) in the last few minutes.
    /// GPS goes quiet underground and can look like a stop; this says it wasn't one. Walking
    /// doesn't count: people walk about inside a place with no signal too.
    func isRiding(within window: TimeInterval = 180) async -> Bool {
        let now = Date()
        let readings = await history(from: now.addingTimeInterval(-window - 30 * 60), to: now)
        return Self.isRiding(readings, since: now.addingTimeInterval(-window), now: now)
    }

    static func isRiding(_ readings: [Reading], since: Date, now: Date) -> Bool {
        let sorted = readings.sorted { $0.start < $1.start }
        return sorted.indices.contains { index in
            let end = index + 1 < sorted.count ? sorted[index + 1].start : now
            guard end > since, let mode = sorted[index].mode, !sorted[index].still else { return false }
            return [.automotive, .cycling].contains(mode)
        }
    }

    /// The single way a stretch was mostly travelled.
    func mode(from start: Date, to end: Date, points: [TrackPoint]) async -> MovementMode {
        let legs = await legs(of: points)
        return legs.max { TrackPoint.distance(of: $0.points) < TrackPoint.distance(of: $1.points) }?.mode
            ?? Self.mode(forSpeeds: points.map(\.speed))
    }

    /// When the phone was on the move between two moments, from the motion history iOS keeps
    /// for a week whether or not the app was running.
    func journey(from start: Date, to end: Date) async -> Journey? {
        let readings = await history(from: start.addingTimeInterval(-600), to: end)
        return Self.journey(in: readings, from: start, to: end)
    }

    /// Whether the phone has set off from a place: the motion chip has felt walking, running,
    /// cycling or a ride for most of the last two minutes, and still does. Asked while settled,
    /// every few seconds once something is felt and each minute in any case, so leaving is
    /// noticed on the way, not when the geofence finally fires hundreds of metres later.
    /// `surely` takes hardly a pause in it: asked that often, every round of the kitchen would
    /// wake the GPS otherwise.
    func hasSetOff(surely: Bool = false) async -> Bool {
        let now = Date()
        let readings = await history(from: now.addingTimeInterval(-30 * 60), to: now)
        return Self.hasSetOff(readings, now: now, window: surely ? 75 : 120)
    }

    static func hasSetOff(_ readings: [Reading], now: Date, window: TimeInterval = 120, needed: TimeInterval = 60) -> Bool {
        let sorted = readings.sorted { $0.start < $1.start }
        guard let latest = sorted.last, latest.mode != nil, !latest.still else { return false }
        let since = now.addingTimeInterval(-window)
        var moving: TimeInterval = 0
        for (index, reading) in sorted.enumerated() where reading.mode != nil && !reading.still {
            let end = index + 1 < sorted.count ? sorted[index + 1].start : now
            guard end > since else { continue }
            // Nobody drives or cycles across the room, and in a minute they'd be half a kilometre
            // down the road: a ride counts twice.
            moving += end.timeIntervalSince(max(reading.start, since)) * (Self.isRide(reading.mode) ? 2 : 1)
        }
        return moving >= needed
    }

    private static func isRide(_ mode: MovementMode?) -> Bool { mode == .automotive || mode == .cycling }

    /// Says so whenever the chip begins to feel a walk or a ride, until told to stop. It costs
    /// nothing while the phone lies still.
    func watch(_ onMoving: @escaping @MainActor () -> Void) {
        guard CMMotionActivityManager.isActivityAvailable(), CMMotionActivityManager.authorizationStatus() == .authorized else { return }
        manager.startActivityUpdates(to: .main) { activity in
            guard let activity else { return }
            let reading = Self.reading(activity)
            guard reading.mode != nil, !reading.still else { return }
            MainActor.assumeIsolated { onMoving() }
        }
    }

    func stopWatching() { manager.stopActivityUpdates() }

    /// Whether the phone is moving right now, as far as the motion chip can tell. GPS goes quiet
    /// on a train underground; the chip still feels the ride.
    func isMoving() async -> Bool {
        let readings = await history(from: Date().addingTimeInterval(-30 * 60), to: Date())
        guard let latest = readings.max(by: { $0.start < $1.start }) else { return false }
        return latest.mode != nil && latest.mode != .unknown
    }

    private func history(from start: Date, to end: Date) async -> [Reading] {
        guard CMMotionActivityManager.isActivityAvailable(),
              CMMotionActivityManager.authorizationStatus() != .denied else { return [] }
        let activities: [CMMotionActivity] = await withCheckedContinuation { continuation in
            manager.queryActivityStarting(from: start, to: end, to: .main) { activities, _ in
                continuation.resume(returning: activities ?? [])
            }
        }
        return activities.map(Self.reading)
    }

    private static func reading(_ activity: CMMotionActivity) -> Reading {
        let mode: MovementMode? =
            activity.confidence == .low ? nil :
            activity.automotive ? .automotive :
            activity.cycling ? .cycling :
            activity.running ? .running :
            activity.walking ? .walking : nil
        return Reading(start: activity.startDate, mode: mode, still: activity.stationary && activity.confidence != .low)
    }

    // MARK: Working it out

    /// The longest stretch of moving between two moments. Stops shorter than a few minutes
    /// (a subway station, a red light) count as part of it.
    static func journey(in readings: [Reading], from start: Date, to end: Date) -> Journey? {
        let sorted = readings.sorted { $0.start < $1.start }
        var spans: [(start: Date, end: Date, modes: [MovementMode: TimeInterval])] = []
        for (index, reading) in sorted.enumerated() {
            guard let mode = reading.mode, !reading.still else { continue }
            let from = max(reading.start, start)
            let to = min(index + 1 < sorted.count ? sorted[index + 1].start : end, end)
            guard to > from else { continue }
            if let last = spans.last, from.timeIntervalSince(last.end) < Tuning.journeyPause {
                spans[spans.count - 1].end = to
                spans[spans.count - 1].modes[mode, default: 0] += to.timeIntervalSince(from)
            } else {
                spans.append((from, to, [mode: to.timeIntervalSince(from)]))
            }
        }
        guard let longest = spans.max(by: { $0.end.timeIntervalSince($0.start) < $1.end.timeIntervalSince($1.start) }),
              longest.end.timeIntervalSince(longest.start) >= Tuning.minimumLegDuration else { return nil }
        let mode = longest.modes.max { $0.value < $1.value }?.key
        return Journey(start: longest.start, end: longest.end, mode: mode)
    }

    static func legs(of points: [TrackPoint], readings: [Reading]) -> [Leg] {
        guard points.count >= 2 else { return [Leg(points: points, mode: mode(forSpeeds: points.map(\.speed)))] }
        let sorted = readings.sorted { $0.start < $1.start }
        let said = chipModes(for: points, readings: sorted)
        let speeds = windowSpeeds(points)
        let labels = labels(for: points, said: said, speeds: speeds)
        var runs = withoutJumps(runs(of: labels), points: points)
        runs = withoutPauses(runs, points: points)
        runs = merged(runs, points: points)
        runs = checked(runs, said: said, speeds: speeds)
        return runs.enumerated().map { index, run in
            // Each leg ends where the next begins.
            let end = index + 1 < runs.count ? runs[index + 1].range.lowerBound : points.count - 1
            return Leg(points: Array(points[run.range.lowerBound...max(end, run.range.lowerBound)]), mode: run.mode)
        }
    }

    /// A way of travelling for every point: what the motion coprocessor said at that moment,
    /// overruled where the speed makes it impossible.
    static func labels(for points: [TrackPoint], said: [MovementMode?], speeds: [Double]) -> [MovementMode] {
        points.indices.map { index in
            let speed = speeds[index]
            if speed >= Tuning.plane { return .flying }
            if speed >= Tuning.train { return .train }
            switch said[index] {
            case .walking?:
                return speed > Tuning.notOnFoot ? .automotive : speed > Tuning.notWalking ? .cycling : .walking
            case .running?:
                return speed > Tuning.notOnFoot ? .automotive : speed > Tuning.notRunning ? .cycling : .running
            case .cycling?:
                return speed > Tuning.notOnBike ? .automotive : .cycling
            case let mode?:
                return mode
            case nil:
                // Standing still with no steps: a stop on the way, settled by its neighbours.
                return speed < Tuning.pause ? .unknown : mode(forSpeed: speed)
            }
        }
    }

    /// What the motion chip said at each point's moment, if anything.
    static func chipModes(for points: [TrackPoint], readings: [Reading]) -> [MovementMode?] {
        var reading = 0
        return points.map { point in
            let time = point.timestamp
            while reading + 1 < readings.count, readings[reading + 1].start <= time { reading += 1 }
            return readings.indices.contains(reading) && readings[reading].start <= time ? readings[reading].mode : nil
        }
    }

    /// A second look at each leg as a whole. Point by point, a car crawling through town can
    /// pass for a bicycle; over the whole leg it gives itself away by its quick moments, or by
    /// sitting between two drives. Legs the motion chip vouched for as a ride are left alone.
    static func checked(_ runs: [Run], said: [MovementMode?], speeds: [Double]) -> [Run] {
        var runs = runs
        func vouched(_ run: Run) -> Bool { said[run.range].contains(.cycling) }
        func percentile(_ run: Run, _ p: Double) -> Double {
            let sorted = speeds[run.range].sorted()
            return sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))]
        }
        for index in runs.indices where runs[index].mode == .cycling && !vouched(runs[index]) {
            let before = index > 0 ? runs[index - 1].mode : nil
            let after = index + 1 < runs.count ? runs[index + 1].mode : nil
            let betweenDrives = before == .automotive && after == .automotive
            let besideDrive = before == .automotive || after == .automotive
            if percentile(runs[index], 0.85) > Tuning.bikeBursts || betweenDrives
                || (besideDrive && percentile(runs[index], 0.5) > Tuning.trafficPace) {
                runs[index].mode = .automotive
            }
        }
        var joined: [Run] = []
        for run in runs {
            if let last = joined.last, last.mode == run.mode {
                joined[joined.count - 1].range = last.range.lowerBound...run.range.upperBound
            } else {
                joined.append(run)
            }
        }
        return joined
    }

    /// The median speed within the window around each point, from the GPS's own reading where
    /// it gave one and from the distance between fixes where it didn't.
    static func windowSpeeds(_ points: [TrackPoint]) -> [Double] {
        let own: [Double] = points.indices.map { index in
            if points[index].speed > 0 { return points[index].speed }
            guard index > 0 else { return 0 }
            let elapsed = points[index].timestamp.timeIntervalSince(points[index - 1].timestamp)
            return elapsed > 0 ? points[index].location.distance(from: points[index - 1].location) / elapsed : 0
        }
        var low = 0, high = 0
        return points.indices.map { index in
            let time = points[index].timestamp
            while points[low].timestamp < time.addingTimeInterval(-Tuning.window) { low += 1 }
            while high + 1 < points.count, points[high + 1].timestamp <= time.addingTimeInterval(Tuning.window) { high += 1 }
            let window = own[low...max(high, index)].sorted()
            return window[window.count / 2]
        }
    }

    struct Run {
        var range: ClosedRange<Int>
        var mode: MovementMode
    }

    /// Stops go to the way of travelling around them: a stop between two stretches of the same
    /// ride is that ride (a train at a station, a bicycle at a red light, a car in a jam), and
    /// one between two different ways goes to the longer of them.
    static func withoutPauses(_ runs: [Run], points: [TrackPoint]) -> [Run] {
        guard runs.contains(where: { $0.mode == .unknown }) else { return runs }
        guard runs.contains(where: { $0.mode != .unknown }) else {
            return [Run(range: 0...(points.count - 1), mode: mode(forSpeeds: points.map(\.speed)))]
        }
        func duration(_ run: Run) -> TimeInterval {
            let end = min(run.range.upperBound + 1, points.count - 1)
            return points[end].timestamp.timeIntervalSince(points[run.range.lowerBound].timestamp)
        }
        var runs = runs
        for index in runs.indices where runs[index].mode == .unknown {
            let before = runs[..<index].last { $0.mode != .unknown }
            let after = runs[(index + 1)...].first { $0.mode != .unknown }
            switch (before, after) {
            case let (b?, a?): runs[index].mode = b.mode == a.mode || duration(b) >= duration(a) ? b.mode : a.mode
            case let (b?, nil): runs[index].mode = b.mode
            case let (nil, a?): runs[index].mode = a.mode
            default: break
            }
        }
        return joined(runs)
    }

    static func joined(_ runs: [Run]) -> [Run] {
        var joined: [Run] = []
        for run in runs {
            if let last = joined.last, last.mode == run.mode {
                joined[joined.count - 1].range = last.range.lowerBound...run.range.upperBound
            } else {
                joined.append(run)
            }
        }
        return joined
    }

    /// A "walk" beside a ride with next to no steps in it was the ride: standing in a train,
    /// sitting at a red light. It goes to the ride next to it, the longer one if both sides are.
    static func ridesThroughStepless(_ legs: [Leg], stepRates: [Double?]) -> [Leg] {
        guard legs.count > 1, stepRates.count == legs.count else { return legs }
        func duration(_ leg: Leg) -> TimeInterval {
            (leg.points.last?.timestamp ?? .distantPast).timeIntervalSince(leg.points.first?.timestamp ?? .distantPast)
        }
        var modes = legs.map(\.mode)
        for index in legs.indices where legs[index].mode == .walking {
            guard let rate = stepRates[index] else {
                // No steps to go by: only a short blip between two stretches of one ride joins it.
                let leg = legs[index]
                if index > 0, index + 1 < legs.count, legs[index - 1].mode == legs[index + 1].mode,
                   vehicles.contains(legs[index - 1].mode),
                   isBlip(duration: duration(leg), distance: TrackPoint.distance(of: leg.points)) {
                    modes[index] = legs[index - 1].mode
                }
                continue
            }
            guard rate < Tuning.walkingSteps else { continue }
            let before = index > 0 && vehicles.contains(legs[index - 1].mode) ? legs[index - 1] : nil
            let after = index + 1 < legs.count && vehicles.contains(legs[index + 1].mode) ? legs[index + 1] : nil
            switch (before, after) {
            case let (b?, a?): modes[index] = b.mode == a.mode || duration(b) >= duration(a) ? b.mode : a.mode
            case let (b?, nil): modes[index] = b.mode
            case let (nil, a?): modes[index] = a.mode
            default: break
            }
        }
        var result: [Leg] = []
        for (leg, mode) in zip(legs, modes) {
            if let last = result.last, last.mode == mode {
                // Neighbouring legs share their boundary point.
                result[result.count - 1] = Leg(points: last.points + leg.points.dropFirst(), mode: mode)
            } else {
                result.append(Leg(points: leg.points, mode: mode))
            }
        }
        return result
    }

    /// One part of a journey for `journeyModes`: how it was labelled, how long it took and, for
    /// a walk, how many steps a second the phone counted (nil when it couldn't tell).
    struct Part {
        let mode: MovementMode
        let duration: TimeInterval
        var stepRate: Double?
        /// Set by hand: kept as it is, and never part of a ride around it.
        var fixed = false
        /// Metres covered, for telling a GPS blip at a stop from a walk when steps are unknown.
        var distance: Double = .infinity
    }

    static func isBlip(duration: TimeInterval, distance: Double) -> Bool {
        duration < Tuning.blipDuration && distance < Tuning.blipDistance
    }

    /// Whether the motion chip's word for a stretch fits how fast it went: nobody walks at
    /// 30 km/h or cycles at 200, and on a plane the chip often feels a bicycle or a car.
    static func plausible(_ mode: MovementMode, speed: Double) -> Bool {
        switch mode {
        case .walking, .running: return speed <= Tuning.notOnFoot
        case .cycling: return speed <= Tuning.notOnBike
        default: return true
        }
    }

    /// The ways of travelling across a whole journey, from one place to the next. Getting from
    /// one ride to another takes a walk (off the train, across the platform, to the car), so
    /// rides with no real walk between them are one ride: a subway with its stops, a bicycle
    /// at its red lights, a car in its jams. Each such run takes the way it mostly went, and a
    /// run with a flight in it was the flight: nobody gets off a plane mid-air, and what the
    /// chip calls a bicycle or a car on board is the climb, the turbulence or the taxiing.
    static func journeyModes(_ parts: [Part]) -> [MovementMode] {
        func realWalk(_ index: Int) -> Bool {
            let part = parts[index]
            if part.fixed { return true }
            switch part.mode {
            // A boat is its own leg: the drive to the pier and the one after it stay drives.
            case .running, .boat: return true
            case .walking:
                guard let rate = part.stepRate else {
                    // Without a step count only a short blip between two stretches of one ride
                    // is taken for the ride; anything longer stays a walk of its own.
                    let sameRide = index > 0 && index + 1 < parts.count && parts[index - 1].mode == parts[index + 1].mode
                        && vehicles.contains(parts[index - 1].mode)
                    return !(sameRide && isBlip(duration: part.duration, distance: part.distance))
                }
                return rate >= Tuning.walkingSteps
            default: return false
            }
        }
        var modes = parts.map(\.mode)
        var index = 0
        while index < parts.count {
            guard !realWalk(index) else { index += 1; continue }
            var end = index
            while end + 1 < parts.count, !realWalk(end + 1) { end += 1 }
            var time: [MovementMode: TimeInterval] = [:]
            for part in parts[index...end] where vehicles.contains(part.mode) { time[part.mode, default: 0] += part.duration }
            let flew = parts[index...end].contains { $0.mode == .flying }
            if let ride = flew ? .flying : time.max(by: { $0.value < $1.value })?.key {
                for i in index...end { modes[i] = ride }
            }
            index = end + 1
        }
        return modes
    }

    static func runs(of labels: [MovementMode]) -> [Run] {
        var runs: [Run] = []
        for (index, label) in labels.enumerated() {
            if let last = runs.last, last.mode == label {
                runs[runs.count - 1].range = last.range.lowerBound...index
            } else {
                runs.append(Run(range: index...index, mode: label))
            }
        }
        return runs
    }

    /// Plane-fast stretches too short to be a flight are the GPS jumping, not a plane: they
    /// count as stops, so they go to the walk or ride around them.
    static func withoutJumps(_ runs: [Run], points: [TrackPoint]) -> [Run] {
        runs.map { run in
            guard run.mode == .flying else { return run }
            let end = min(run.range.upperBound + 1, points.count - 1)
            let distance = TrackPoint.distance(of: Array(points[run.range.lowerBound...end]))
            return distance < Tuning.shortestFlight ? Run(range: run.range, mode: .unknown) : run
        }
    }

    /// Folds legs too short to be a real change into a neighbour, the shortest first, until
    /// every leg left is a real one.
    static func merged(_ runs: [Run], points: [TrackPoint]) -> [Run] {
        var runs = runs
        func duration(_ run: Run) -> TimeInterval {
            let end = min(run.range.upperBound + 1, points.count - 1)
            return points[end].timestamp.timeIntervalSince(points[run.range.lowerBound].timestamp)
        }
        func distance(_ run: Run) -> Double {
            let end = min(run.range.upperBound + 1, points.count - 1)
            return TrackPoint.distance(of: Array(points[run.range.lowerBound...end]))
        }
        while runs.count > 1 {
            let minor = runs.indices.filter { duration(runs[$0]) < Tuning.minimumLegDuration || distance(runs[$0]) < Tuning.minimumLegDistance }
            guard let shortest = minor.min(by: { duration(runs[$0]) < duration(runs[$1]) }) else { break }
            // Into the longer neighbour; the same way on both sides joins all three.
            let before = shortest > 0 ? shortest - 1 : nil
            let after = shortest + 1 < runs.count ? shortest + 1 : nil
            let target: Int
            switch (before, after) {
            case let (b?, a?): target = duration(runs[b]) >= duration(runs[a]) ? b : a
            case let (b?, nil): target = b
            case let (nil, a?): target = a
            default: return runs
            }
            let lower = min(runs[shortest].range.lowerBound, runs[target].range.lowerBound)
            let upper = max(runs[shortest].range.upperBound, runs[target].range.upperBound)
            runs[target].range = lower...upper
            runs.remove(at: shortest)
            // Neighbours that now travel the same way become one.
            var joined: [Run] = []
            for run in runs {
                if let last = joined.last, last.mode == run.mode {
                    joined[joined.count - 1].range = last.range.lowerBound...run.range.upperBound
                } else {
                    joined.append(run)
                }
            }
            runs = joined
        }
        return runs
    }

    /// The longest time the ride kept above `speed` without dropping below it.
    static func longestStretch(_ points: [TrackPoint], above speed: Double) -> TimeInterval {
        let speeds = windowSpeeds(points)
        var longest: TimeInterval = 0
        var since: Date?
        for (point, pace) in zip(points, speeds) {
            if pace >= speed {
                let start = since ?? point.timestamp
                since = start
                longest = max(longest, point.timestamp.timeIntervalSince(start))
            } else {
                since = nil
            }
        }
        return longest
    }

    /// A ride is a train when it kept 120 km/h or more for minutes on end and began or ended
    /// at a railway station; faster than any car (162 km/h) it is a train wherever it began.
    static func isTrainRide(_ points: [TrackPoint], atRailway: Bool) -> Bool {
        atRailway && longestStretch(points, above: Tuning.fastRail) >= Tuning.fastStretch
    }

    /// Fixes as fast as a plane are a flight only between two airports, or faster than
    /// anything on rails; otherwise it was a fast train.
    static func isFlight(_ points: [TrackPoint], betweenAirports: Bool) -> Bool {
        guard TrackPoint.distance(of: points) >= Tuning.shortestFlight else { return false }
        return betweenAirports || (windowSpeeds(points).max() ?? 0) >= Tuning.onlyByAir
    }

    /// How a long way with no fixes in between (the phone in flight mode, or off) was
    /// travelled: a flight between two airports or faster than any train; otherwise a train
    /// at train speeds and a drive below them.
    static func longWay(speed: Double, betweenAirports: Bool) -> MovementMode {
        if betweenAirports || speed >= Tuning.onlyByAir { return .flying }
        return speed >= Tuning.fastRail ? .train : .automotive
    }

    static func mode(forSpeed speed: Double) -> MovementMode {
        switch speed {
        case Tuning.plane...: return .flying
        case Tuning.train..<Tuning.plane: return .train
        case Tuning.notOnFoot..<Tuning.train: return .automotive
        case 2.6..<Tuning.notOnFoot: return .cycling
        default: return .walking
        }
    }

    static func mode(forSpeeds speeds: [Double]) -> MovementMode {
        let moving = speeds.filter { $0 > 0.3 }.sorted()
        guard !moving.isEmpty else { return .walking }
        return mode(forSpeed: moving[moving.count / 2])
    }
}

/// The line of a flight: the great circle between two airports, which reads as an arc on
/// the map, the way an airline draws its routes.
enum FlightPath {
    static func points(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, start: Date, end: Date) -> [TrackPoint] {
        func vector(_ c: CLLocationCoordinate2D) -> (Double, Double, Double) {
            let lat = c.latitude * .pi / 180, lon = c.longitude * .pi / 180
            return (cos(lat) * cos(lon), cos(lat) * sin(lon), sin(lat))
        }
        let a = vector(from), b = vector(to)
        let angle = acos(max(-1, min(1, a.0 * b.0 + a.1 * b.1 + a.2 * b.2)))
        let distance = angle * 6_371_000
        let count = max(2, min(160, Int(distance / 40_000) + 2))
        let duration = max(end.timeIntervalSince(start), 1)
        let speed = distance / duration
        return (0..<count).map { index in
            let t = Double(index) / Double(count - 1)
            var x = a.0, y = a.1, z = a.2
            if angle > 1e-9 {
                let wa = sin((1 - t) * angle) / sin(angle), wb = sin(t * angle) / sin(angle)
                x = wa * a.0 + wb * b.0; y = wa * a.1 + wb * b.1; z = wa * a.2 + wb * b.2
            }
            let lat = atan2(z, sqrt(x * x + y * y)) * 180 / .pi
            let lon = atan2(y, x) * 180 / .pi
            return TrackPoint(latitude: lat, longitude: lon, altitude: 0, speed: speed, accuracy: 1000,
                              timestamp: start.addingTimeInterval(duration * t))
        }
    }
}
