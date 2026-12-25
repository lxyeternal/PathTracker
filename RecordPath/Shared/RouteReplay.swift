import CoreLocation
import MapKit
import Observation
import QuartzCore
import SwiftUI
import simd

/// Plays a day's or a trip's route back in the order it was travelled. Where everybody is at each
/// moment is worked out beforehand (`ReplayPlan`); this runs through it in step with the screen, and
/// each time the screen is drawn moves the traveller, the light behind it and the map.
@MainActor
@Observable
final class RouteReplay {
    /// Nil until there is a route to play: the play button appears with it.
    private(set) var plan: ReplayPlan?
    private(set) var isPlaying = false
    /// Begun, so its bar shows.
    private(set) var isShown = false
    /// Somewhere between the start and the end, playing or paused.
    private(set) var isUnderWay = false
    /// The route is drawn as light, which it still is while the map steps back at the end.
    private(set) var isLit = false
    /// How far through, 0…1, for its bar: told a dozen times a second, not sixty.
    private(set) var progress = 0.0
    /// How many legs are over, and drawn whole by the map.
    private(set) var done = 0
    /// When the latest place it has come to was reached.
    private(set) var arrived = Date.distantPast
    /// Where the traveller is, at every step.
    private(set) var place: CLLocationCoordinate2D?
    /// Where the map looks from, at every step; nil once the user has taken it somewhere else.
    private(set) var view: Look?
    struct Look: Equatable {
        var camera: MapCamera
        /// Just set off with: the map is taken from wherever the user had it.
        var isTaking = false
    }

    /// The whole route as the map frames it, and in what style.
    @ObservationIgnored var route = MKMapRect.null
    @ObservationIgnored var style = MapStyleChoice.standard { didSet { if style != oldValue { backdrops = [:]; picture() } } }
    /// Pictures of what will be seen from far up, for when the map is late with it, by their number among the sights.
    @ObservationIgnored private var backdrops: [Int: Backdrop] = [:]
    @ObservationIgnored private var picturing: Task<Void, Never>?
    /// Until when the map is likely to lose its ground for a moment: getting other pieces, and while pictures are made.
    @ObservationIgnored private var unsettled = 0.0
    /// The light on the legs that are over, as fine as it need be on that scale.
    @ObservationIgnored private var light: (done: Int, scale: Double, paths: ReplayLight)?

    /// What hides the map while it changes for the replay, and since when.
    @ObservationIgnored private(set) lazy var cover = MapCover()
    @ObservationIgnored private var covered = 0.0
    /// The part of the map that is free of bars, in the middle of which it puts the place it looks at. That
    /// goes up as the replay's bar comes in: on the way in it is made up for, or everything would jump.
    @ObservationIgnored var free = CGRect.zero {
        didSet { approach?.off += SIMD2(free.midX - oldValue.midX, free.midY - oldValue.midY) }
    }

    /// Steps since the map was given the last leg that is over.
    @ObservationIgnored private var handed = 0
    /// While the user has the map: how much of the present leg the map draws itself, so that the
    /// line stays when its traveller is off the screen.
    private(set) var traced = 0
    /// As much of the traveller's leg as the map is sure to show by now; the traveller draws the rest.
    @ObservationIgnored private var drawn = 0

    var hasRoute: Bool { plan != nil }

    /// What stands on the map for it, kept from one time its place comes into view to the next.
    @ObservationIgnored private(set) lazy var traveller = TravellerView()
    @ObservationIgnored private var arrivals: [Date] = []
    @ObservationIgnored private var seconds = 0.0
    /// At the start the map goes in from the whole route to the first street before anyone sets off.
    @ObservationIgnored private var lead = 0.0
    @ObservationIgnored private var approach: Approach?
    /// At the end it climbs back to the whole route: the way in to where it ended, gone backwards.
    @ObservationIgnored private var climb: (from: ReplayPlan.Moment, way: Approach)?
    /// Where the map was last seen from, and until when it is being taken.
    @ObservationIgnored private var seen: MapCamera?
    /// Where the screen shows it from as a step begins: the one before the last it was told.
    @ObservationIgnored private var shown: MapCamera?
    @ObservationIgnored private var taking = 0.0
    /// 1 on the move, 0 standing: paused, it comes to a stand rather than freezing in mid step.
    @ObservationIgnored private var stir = 0.0
    @ObservationIgnored private var sought = 0.0
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var last: CFTimeInterval?
    @ObservationIgnored private var told = 0.0
    @ObservationIgnored private var tracedAt = 0.0
    @ObservationIgnored private var leaving: Task<Void, Never>?

    /// How far the map is from where the plan has it, and how that closes.
    private struct Approach {
        /// In points on the screen.
        var off: SIMD2<Double>
        /// In logarithms, and in degrees.
        var height: Double, heading: Double, pitch: Double
        let whole: Double
        /// Going a long way it sets off gently too; keeping up with a finger it starts at once.
        let isFlight: Bool
        let lens: Double
        var passed = 0.0

        init(from camera: MapCamera, to moment: ReplayPlan.Moment, in whole: Double, flight: Bool, on map: CGSize) {
            let here = MKMapPoint(camera.centerCoordinate)
            var off = SIMD2(here.x, here.y) - moment.centre
            off.x = off.x.remainder(dividingBy: ReplayPlan.world)
            lens = MapCamera.lens(map)
            self.off = off * lens * ReplayPlan.metres(at: moment.centre.y) / camera.distance
            (height, heading, pitch) = (log(camera.distance) - moment.height, camera.heading.remainder(dividingBy: 360), camera.pitch)
            (self.whole, isFlight) = (whole, flight)
        }

        /// Many screens off.
        var isFar: Bool { simd_length(off) > 1_500 }

        var left: Double {
            // Told to stay put it stirs by a hair: seen from the very same place, the map goes on
            // showing the lines it has been told to drop.
            if passed < 0 { return 1 + passed / 10_000 }
            let x = min(passed / whole, 1)
            return isFlight ? 1 - Self.cruise(x) : pow(1 - x, 4)
        }

        /// Gathers speed, keeps it and gives it up again. Always gathering or losing it, it would be so
        /// fast half way that the map couldn't keep up.
        private static func cruise(_ x: Double) -> Double {
            let ramp = 0.35
            func gathered(_ t: Double) -> Double { ramp * t * t * t * (1 - t / 2) }
            let gone = x < ramp ? gathered(x / ramp) : x < 1 - ramp ? x - ramp / 2 : 1 - ramp - gathered((1 - x) / ramp)
            return gone / (1 - ramp)
        }
    }

    // MARK: Playing

    /// Works out the replay of these chunks, away from the main thread.
    func load(_ chunks: [TrackChunk], stays: [Stay]) async {
        let lines: [TrackMap.Line] = if let kept = TrackLines.kept(for: chunks) { kept } else { await TrackLines.make(for: chunks) }
        let recorded = lines.map { ReplayPlan.Recorded(mode: $0.mode, inferred: $0.inferred, coordinates: $0.coordinates, times: $0.times) }
        let plan = await Task.detached(priority: .userInitiated) { ReplayPlan(recorded) }.value
        guard !Task.isCancelled else { return }
        arrivals = stays.map(\.arrival).sorted()
        if isShown { stop() }
        self.plan = plan
        light = nil
        guard let plan else { return }
        let scale = traveller.traitCollection.displayScale
        let stage = await Task.detached(priority: .utility) {
            let stage = TravellerStage()
            stage?.ready(Set(plan.legs.map(\.mode)), scale: scale)
            return stage
        }.value
        traveller.stage = stage
    }

    /// Has the pieces of the map fetched that it comes down through to the first street. Going from
    /// one scale to the next faster than they arrive, it would show bare ground between.
    func fetchTheWayIn() async {
        guard var first = plan?.moment(at: 0) else { return }
        let highest = max(seen.map { log($0.distance) } ?? first.height, first.height)
        // Nearest first: that is where it stays.
        for height in stride(from: first.height, through: highest, by: log(4)) where !Task.isCancelled && !isShown {
            first.height = height
            let camera = Self.camera(first, nil)
            _ = await Backdrop.of(camera.view(on: cover.size, middle: middle), scale: camera.scale(on: cover.size), style: style, detail: 3)
        }
    }

    /// Something to take a picture of: from how near it is seen, and when in the replay.
    private struct Sight {
        var rect: MKMapRect
        var scale: Double
        var from: Double, until: Double
        /// At the foot of a climb, where the map itself was in view a moment ago: as fine as that.
        var isFoot = false
    }

    /// Playing, pictures what it will see from far up, a while before it gets there.
    private func picture() {
        picturing?.cancel()
        guard isPlaying else { return }
        picturing = Task {
            let sights = sights
            for (i, sight) in sights.enumerated() where sight.until >= seconds && backdrops[i] == nil {
                // Coming in to the first street takes all there is, and so does going on to another scale.
                while !Task.isCancelled, lead > 0 || seconds < sight.from - 20 || (changesScale && seconds < sight.from - 1) { try? await Task.sleep(for: .seconds(0.1)) }
                guard !Task.isCancelled else { return }
                backdrops = backdrops.filter { sights[$0.key].until > seconds - 1 }
                let begun = CACurrentMediaTime()
                unsettled = .infinity
                let picture = await Backdrop.of(sight.rect, scale: sight.isFoot ? sight.scale : sight.scale / 1.7, style: style, detail: sight.isFoot ? 2 : 1)
                unsettled = CACurrentMediaTime() + 0.6
                guard !Task.isCancelled else { return }
                backdrops[i] = picture
                // The map has pieces to get too: half the time is for those.
                if !isHigh, seconds < sight.from - 3 { try? await Task.sleep(for: .seconds(CACurrentMediaTime() - begun)) }
            }
        }
    }

    /// Whether the map needs the pieces of another scale about now, for all to see.
    private var changesScale: Bool {
        guard let plan, isPlaying, !isHigh else { return false }
        func scale(at seconds: Double) -> Double { log2(Self.camera(plan.moment(at: max(0, seconds)), nil).scale(on: cover.size)).rounded(.down) }
        return scale(at: seconds - 0.4) != scale(at: seconds + 0.8)
    }

    /// The fewest parts of the map that have everything in them that is seen from far up, on the way there and down,
    /// where it is seen from further and further off, and on the way back at the end.
    private var sights: [Sight] {
        guard let plan else { return [] }
        func steps(in range: ClosedRange<Double>) -> [(time: Double, camera: MapCamera)] {
            stride(from: range.lowerBound, through: range.upperBound, by: 1 / 20).map { ($0, Self.camera(plan.moment(at: $0), nil)) }
        }
        let far = plan.highs.flatMap { high in
            let way = steps(in: high), top = way.indices.max { way[$0].camera.distance < way[$1].camera.distance } ?? 0
            // Down is up again backwards.
            return sights(up: way[...top]) + sights(up: way[top...].reversed()).reversed().map { Sight(rect: $0.rect, scale: $0.scale, from: $0.until, until: $0.from, isFoot: $0.isFoot) }
        }
        let all = (far + plan.rises.flatMap { sights(up: steps(in: $0)) }).sorted { $0.from < $1.from }
        guard let back = wayBack(from: Self.camera(plan.moment(at: plan.duration), nil)), back.way.passed > 0, back.from.height + back.way.height > ReplayPlan.high else { return all }
        return all + sights(up: stride(from: back.way.whole, through: 0, by: -1 / 20).map { passed in
            var way = back.way
            way.passed = passed
            return (plan.duration, Self.camera(back.from, way))
        })
    }

    private func sights(up way: some Collection<(time: Double, camera: MapCamera)>) -> [Sight] {
        let size = cover.size
        /// Somewhat more than is seen: the bars shift it when they come and go.
        func sight(_ time: Double, _ camera: MapCamera) -> Sight {
            let scale = camera.scale(on: size)
            return Sight(rect: camera.view(on: size, middle: middle).insetBy(dx: -12 / scale, dy: -30 / scale), scale: scale, from: time, until: time)
        }
        func both(_ a: Sight, _ b: Sight) -> Sight { Sight(rect: a.rect.union(b.rect), scale: max(a.scale, b.scale), from: a.from, until: b.until, isFoot: a.isFoot) }
        return zip(way, way.dropFirst()).reduce(into: []) { sights, step in
            // From one to the next, so that there is one for all that is seen between them.
            var next = both(sight(step.0.time, step.0.camera), sight(step.1.time, step.1.camera))
            next.rect = next.rect.insetBy(dx: 0, dy: max(0, next.rect.height - 0.999 * ReplayPlan.tallest) / 2)
            if let last = sights.last {
                // Somewhat over twice as wide as the nearest view of it, the first less.
                let wider = both(last, next), most = last.isFoot ? 1.6 : 2.4
                if wider.rect.width * wider.scale < most * size.width, wider.rect.height * wider.scale < most * size.height, wider.rect.height < ReplayPlan.tallest {
                    sights[sights.count - 1] = wider
                    return
                }
            } else {
                next.isFoot = true
            }
            sights.append(next)
        }
    }

    /// Where the map puts what it looks at.
    private var middle: CGPoint { CGPoint(x: free.midX, y: free.midY) }

    func toggle() {
        guard let plan else { return }
        if isPlaying {
            // Tapped twice in a row, it plays.
            if lead == 0 || !cover.isLaid { pause() }
            return
        }
        leaving?.cancel()
        climb = nil
        if seconds >= plan.duration { seconds = 0 }
        lead = seconds == 0 ? 1 : 0
        isPlaying = true
        if view == nil || lead > 0 { follow() }
        publish()
        run()
        picture()
    }

    func pause() { isPlaying = false }

    /// Dragging the bar: the replay waits wherever it is let go.
    func seek(to value: Double) {
        pause()
        leaving?.cancel()
        let camera = view?.camera, fresh = !isUnderWay
        climb = nil
        lead = 0
        sought = CACurrentMediaTime()
        progress = min(1, max(0, value))
        isShown = progress > 0
        cover.melt()
        guard let plan else { return }
        seconds = progress * plan.duration
        if fresh { follow() } else if let camera, let moment { close(from: camera, in: max(0.5, 0.7 * abs(log(camera.distance) - moment.height)), flight: false) }
        publish()
        run()
    }

    func stop() {
        pause()
        leaving?.cancel()
        climb = nil
        halt()
        picturing?.cancel()
        backdrops = [:]
        (seconds, progress) = (0, 0)
        (isShown, isUnderWay, isLit) = (false, false, false)
        (view, place) = (nil, nil)
    }

    /// The map goes along with the traveller, from wherever it is now.
    private func follow() {
        guard let moment else { return }
        (traced, drawn) = (0, 0)
        taking = CACurrentMediaTime() + 0.25
        if let seen {
            let from = near(seen, to: moment)
            let height = log(from.distance) - moment.height, whole = lead > 0 ? Self.time(over: height) : max(0.9, 0.7 * abs(height))
            close(from: from, in: whole, flight: true)
            if lead > 0 || from != seen { hide() }
            if lead > 0 { lead = whole - 0.2 }
        } else {
            view = Look(camera: Self.camera(moment, nil), isTaking: true)
        }
    }

    /// From where to go there. Looking at somewhere else altogether, the map would only rush over the ground:
    /// then from where the whole route is in view, or from as high right above it.
    private func near(_ camera: MapCamera, to moment: ReplayPlan.Moment) -> MapCamera {
        func isNear(_ camera: MapCamera) -> Bool { !Approach(from: camera, to: moment, in: 1, flight: true, on: cover.size).isFar }
        if isNear(camera) { return camera }
        if let above, isNear(above) { return above }
        return MapCamera(centerCoordinate: CLLocationCoordinate2D(sheet: moment.centre), distance: max(camera.distance, exp(moment.height)))
    }

    /// Setting off, the map loses its coloured lines and makes room for the bar under a picture of what it
    /// showed, which then melts away. Under one it goes to somewhere far off too.
    private func hide() {
        if cover.lay() { covered = CACurrentMediaTime() }
    }

    /// Over, or given up before anyone set off: the map climbs back to the whole route the way it came
    /// down. Whether it does.
    func climbBack() -> Bool {
        guard let seen, let back = wayBack(from: seen) else { return false }
        climb = back
        taking = CACurrentMediaTime() + 0.25
        if back.way.passed == 0 {
            hide()
            look(from: Self.camera(back.from, back.way))
        }
        if isLit { fade(after: back.way.passed + 0.3) }
        run()
        return true
    }

    /// Not from where the user has turned or tilted it, or gone higher still. From a continent away it is back at once.
    private func wayBack(from camera: MapCamera) -> (from: ReplayPlan.Moment, way: Approach)? {
        guard let above else { return nil }
        var here = ReplayPlan.Moment()
        let low = MKMapPoint(camera.centerCoordinate)
        (here.centre, here.height) = (SIMD2(low.x, low.y), log(camera.distance))
        var way = Approach(from: above, to: here, in: Self.time(over: log(above.distance) - here.height), flight: true, on: cover.size)
        if way.isFar { return (here, way) }
        guard above.distance > camera.distance * 1.05, abs(camera.heading.remainder(dividingBy: 360)) < 1, camera.pitch < 1 else { return nil }
        way.passed = way.whole
        return (here, way)
    }

    /// From where the whole route is in view.
    private var above: MapCamera? {
        guard !route.isNull, free.width > 0 else { return nil }
        let unit = min(max(route.width / free.width, route.height / free.height), ReplayPlan.tallest / max(cover.size.height, 1))
        return MapCamera(centerCoordinate: MKMapPoint(x: route.midX, y: route.midY).coordinate, distance: unit * MapCamera.lens(cover.size) * ReplayPlan.metres(at: route.midY))
    }

    /// The more scales it goes through the longer it takes: the map needs time to show each.
    private static func time(over height: Double) -> Double { 1 + min(2.4, 0.34 * abs(height)) }

    /// The user has taken the map: it stays where they put it.
    func letGo() {
        guard view != nil else { return }
        view = nil
        approach = nil
        climb = nil
        tracedAt = 0
        cover.melt()
    }

    /// Told of every move of the map. Standing still, the traveller's line is drawn to suit it; on
    /// the move it is drawn at each step anyway.
    func mapMoved(to camera: MapCamera, byUser: Bool = false) {
        seen = camera
        guard link == nil, isUnderWay else { return }
        if byUser { letGo() }
        trace()
        draw()
    }

    /// Has the map draw the present leg as far as it has come, until it is given the whole of it.
    private func trace() {
        let now = CACurrentMediaTime()
        guard view == nil, let moment, done == moment.leg else { return }
        let reach = Int(moment.reach)
        if now - tracedAt > 0.045 { drawn = min(traced, reach) }
        guard now - tracedAt > 0.25, traced != reach else { return }
        (tracedAt, traced) = (now, reach)
    }

    // MARK: Each step

    private var moment: ReplayPlan.Moment? {
        guard var moment = plan?.moment(at: seconds) else { return nil }
        // Coming on once the map is nearly in.
        if lead > 0 { moment.presence *= max(0, 1 - max(0, lead - 0.12) / 0.3) }
        return moment
    }

    private func run() {
        guard link == nil else { return }
        last = nil
        let link = CADisplayLink(target: Beat(self), selector: #selector(Beat.tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func halt() {
        link?.invalidate()
        link = nil
        cover.melt()
    }

    /// Doesn't keep the replay, which would then never go.
    private final class Beat: NSObject {
        weak var replay: RouteReplay?
        init(_ replay: RouteReplay) { self.replay = replay }

        @MainActor @objc func tick(_ link: CADisplayLink) {
            guard let replay else { link.invalidate(); return }
            // Kept waiting, it goes on from where it was rather than leap to where it would have been.
            let dt = min(link.targetTimestamp - (replay.last ?? link.targetTimestamp - 1 / 60), 1 / 20)
            replay.last = link.targetTimestamp
            replay.step(dt)
        }
    }

    private func step(_ dt: Double) {
        guard let plan else { halt(); return }
        if cover.isLaid {
            // Not before the map has all it is to show there, unless that takes too long. Pictures from space it
            // gets anew, flat ones, and begins on that a moment after it is told.
            let now = CACurrentMediaTime(), wait = style == .standard ? 0.1...0.5 : 0.35...1
            guard now - covered > wait.lowerBound, now - covered > wait.upperBound || cover.isMapWhole else { return }
            cover.melt()
            taking = now + 0.25
            // It stays put till that is done: moving on already, everything would show twice.
            approach?.passed = -MapCover.melting
        }
        if climb != nil { rise(dt); return }
        handed += 1
        if isPlaying {
            if lead > 0 { lead = max(0, lead - dt) } else { seconds = min(plan.duration, seconds + dt) }
        }
        approach?.passed += dt
        if let whole = approach?.whole, approach!.passed >= whole { approach = nil }
        let moves = isPlaying || CACurrentMediaTime() - sought < 0.12
        stir = moves ? min(1, stir + dt / 0.15) : max(0, stir - dt / 0.22)
        if isPlaying, seconds >= plan.duration { finish(); return }
        publish()
        if !isPlaying, approach == nil, stir == 0 { halt() }
    }

    /// A step of the climb. It is over a step after the map has been told the last of it, and has it all.
    private func rise(_ dt: Double) {
        guard let from = climb?.from, var way = climb?.way, way.passed > 0 || (cover.isFilling && way.passed > -1) else {
            climb = nil
            view = nil
            halt()
            backdrops = [:]
            return
        }
        way.passed = way.passed > 0 ? max(0, way.passed - dt) : way.passed - dt
        climb = (from, way)
        look(from: Self.camera(from, way))
    }

    /// Tells whoever draws it where everything is now.
    private func publish() {
        guard let plan, let moment else { return }
        let now = CACurrentMediaTime(), share = seconds / plan.duration
        if !isPlaying || now - told > 0.08 || lead > 0 {
            told = now
            if progress != share { progress = share }
        }
        let started = isPlaying || (seconds > 0 && seconds < plan.duration)
        if isUnderWay != started { isUnderWay = started }
        if isLit != started { isLit = started }
        if isShown != (started || share > 0) { isShown = started || share > 0 }
        guard started else { view = nil; place = nil; return }
        let over = lead > 0 ? 0 : plan.done(at: seconds)
        // What was traced was the leg before's: kept, as much of the next would show before anyone has gone along it.
        if done != over { (done, handed, traced) = (over, 0, 0) }
        let clock = Date(timeIntervalSinceReferenceDate: moment.clock), latest = arrivals.last { $0 <= clock } ?? .distantPast
        if arrived != latest { arrived = latest }
        if view != nil, !cover.isLaid { look(from: Self.camera(moment, approach)) }
        trace()
        place = CLLocationCoordinate2D(sheet: moment.place)
        draw()
    }

    /// Has the map look from there.
    private func look(from camera: MapCamera) {
        let last = view?.camera, now = CACurrentMediaTime()
        // Past the thirteenth scale, where a point on the screen is 128 of the map's, the map has another set of pieces.
        // Its ground is bare until those are there, at every place the first time and for all to see: what it showed
        // until then stays on for as long, and grows or shrinks as the map does.
        if let last, (last.scale(on: cover.size) < 1 / 128) != (camera.scale(on: cover.size) < 1 / 128) { cover.hold(seenFrom: shown ?? last) }
        cover.move(to: camera, middle: middle)
        if let last, abs(log(camera.distance / last.distance)) > 0.001 { unsettled = max(unsettled, now + 0.8) }
        if let shown {
            let isHigh = isHigh, isStraight = abs(camera.heading) < 0.1 && camera.pitch < 0.1
            cover.mend(with: isStraight ? Array(backdrops.values) : [], light: light(from: camera), shown: shown, camera: camera, middle: middle, far: isHigh, often: isHigh || now < unsettled)
        }
        shown = last
        view = Look(camera: camera, isTaking: now < taking)
    }

    /// Seen from far up, or on the way there or down.
    private var isHigh: Bool { climb != nil || plan?.highs.contains { $0.contains(seconds) } == true }

    private func light(from camera: MapCamera) -> ReplayLight {
        let scale = camera.scale(on: cover.size)
        if let light, light.done == done, light.scale * 4 > scale { return light.paths }
        let lines = (plan?.legs.prefix(done).map { ($0.line, $0.inferred) } ?? []) + (plan?.aside.filter { $0.after <= done }.map { ($0.line, $0.inferred) } ?? [])
        let paths = ReplayLight(lines.map { (line: $0.0, inferred: $0.1) }, within: 1 / scale)
        light = (done, scale, paths)
        return paths
    }

    private func draw() {
        guard let plan, let moment else { return }
        traveller.show(moment, of: plan, stir: stir, seen: seen, from: view?.camera, tracedTo: drawn, handed: done > moment.leg ? handed : 0)
    }

    /// The map steps back to the whole route, still drawn as light; then the lines have their colours again.
    private func finish() {
        guard let plan else { return }
        halt()
        seconds = plan.duration
        (isPlaying, isUnderWay, progress, done) = (false, false, 1, plan.legs.count)
        (view, place) = (nil, nil)
        fade(after: 2.2)
    }

    private func fade(after seconds: Double) {
        leaving?.cancel()
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.isLit = false }
        }
    }

    // MARK: The map

    private func close(from camera: MapCamera, in whole: Double, flight: Bool) {
        guard let moment else { return }
        let approach = Approach(from: camera, to: moment, in: whole, flight: flight, on: cover.size)
        self.approach = approach.isFar ? nil : approach
        view = Look(camera: Self.camera(moment, self.approach), isTaking: CACurrentMediaTime() < taking)
    }

    private static func camera(_ moment: ReplayPlan.Moment, _ approach: Approach?) -> MapCamera {
        guard let approach else { return MapCamera(centerCoordinate: CLLocationCoordinate2D(sheet: moment.centre), distance: exp(moment.height)) }
        let left = approach.left, distance = exp(moment.height + approach.height * left)
        // So far off on the screen, whatever a point of it is worth from this high.
        let centre = moment.centre + approach.off * left * distance / (approach.lens * ReplayPlan.metres(at: moment.centre.y))
        return MapCamera(centerCoordinate: CLLocationCoordinate2D(sheet: centre), distance: distance, heading: approach.heading * left, pitch: approach.pitch * left)
    }

    // MARK: Reading it

    /// The moment of the day the replay has reached that far through.
    func date(at progress: Double) -> Date {
        plan.map { Date(timeIntervalSinceReferenceDate: $0.moment(at: progress * $0.duration).clock) } ?? .now
    }

    /// How the person was travelling at that point.
    func mode(at progress: Double) -> MovementMode {
        plan.map { $0.legs[$0.moment(at: progress * $0.duration).leg].mode } ?? .unknown
    }
}
