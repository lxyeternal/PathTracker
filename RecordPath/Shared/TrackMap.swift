import SwiftUI
import MapKit
import SwiftData

/// Draws tracks (colored by how they were travelled) and stays on a map.
struct TrackMap: View {
    let chunks: [TrackChunk]
    let stays: [Stay]
    var livePoints: [TrackPoint] = []
    /// Roads travelled on other days, drawn faintly underneath.
    var pastLines: [AtlasLine] = []
    var interactive = true
    var showsUser = false
    /// Fills the map with the route itself, for one walk or ride looked at on its own.
    var tight = false
    var mapStyle: MapStyle = .standard(elevation: .realistic, pointsOfInterest: .excludingAll)
    var onSelectStay: ((Stay) -> Void)?
    /// Plays the route back: the lines are drawn as far as it has come, places appear as they are
    /// arrived at, somebody goes along, and the map goes with them.
    var replay: RouteReplay?
    /// Draws the route as one line of warm light, for a dark map looked at rather than read.
    var glow = false
    /// On a page that scrolls: two fingers pinch and move the map, one is left to the page.
    var twoFingers = false
    /// Set while the map shows somewhere the user took it, rather than the whole route.
    var moved: Binding<Bool>?
    /// Changes to put the whole route back in view.
    var recentre = 0
    /// One part of the day lit up, the rest dimmed: the place or the way the page is reading.
    var focus: Focus?

    struct Focus: Equatable {
        var stays: Set<PersistentIdentifier> = []
        var chunks: Set<PersistentIdentifier> = []
    }

    @State private var position: MapCameraPosition = .automatic
    @State private var lines: [Line] = []

    struct Line: Identifiable {
        let id: Int
        let coordinates: [CLLocationCoordinate2D]
        let color: Color
        /// Drawn dashed: the way between two places when there was no signal on it.
        var inferred = false
        /// When each coordinate was passed.
        var times: [Date] = []
        var mode: MovementMode = .unknown
    }

    /// The replay, while it is what the map shows.
    private var shown: RouteReplay? { replay?.isLit == true ? replay : nil }

    /// Lines (by their index among the chunks) that the focus lights; nil when nothing is focused.
    private var litLines: Set<Int>? {
        guard let focus else { return nil }
        return Set(chunks.indices.filter { focus.chunks.contains(chunks[$0].persistentModelID) })
    }

    var body: some View {
        let shown = shown
        MapReader { map in
            Map(position: $position, interactionModes: interactive ? .all : twoFingers ? [.pan, .zoom] : []) {
                ForEach(pastLines.indices, id: \.self) { index in
                    MapPolyline(coordinates: pastLines[index].coordinates(.city))
                        .stroke(Color.primary.opacity(0.22), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
                if let shown, let plan = shown.plan {
                    ReplayedLines(plan: plan, done: shown.done, traced: shown.traced)
                } else {
                    recorded
                }
                beads(shown.map { replay in stays.filter { $0.arrival <= replay.arrived || !replay.isUnderWay } } ?? stays, glow: glow || shown != nil)
                if let shown { ReplayRider(replay: shown, map: map) }
                if showsUser, shown == nil { UserAnnotation() }
            }
        }
        .mapStyle(mapStyle)
        .background { if twoFingers { OneFingerToThePage() } }
        .background { if let replay { ReplayCameraman(replay: replay, position: $position) } }
        .onMapCameraChange(frequency: .onEnd) { _ in
            if let moved, moved.wrappedValue != position.positionedByUser { moved.wrappedValue = position.positionedByUser }
        }
        .onMapCameraChange(frequency: .continuous) { replay?.mapMoved(to: $0.camera, byUser: position.positionedByUser) }
        .onChange(of: recentre) {
            moved?.wrappedValue = false
            withAnimation(.smooth(duration: 0.6)) { position = framing }
        }
        .mapControls {
            if interactive {
                // Only where the map shows where you are: on a past day it would lead nowhere.
                if showsUser { MapUserLocationButton() }
                MapCompass()
                MapScaleView()
            }
        }
        .task(id: chunks.map(\.persistentModelID) + stays.map(\.persistentModelID)) {
            if let kept = TrackLines.kept(for: chunks) {
                lines = kept
            } else {
                let made = await TrackLines.make(for: chunks)
                guard !Task.isCancelled else { return }
                lines = made
            }
            replay?.route = wholeRoute
            // A replay already under way has the map.
            if replay?.isUnderWay != true { position = framing }
            moved?.wrappedValue = false
        }
        .onChange(of: replay?.isUnderWay == true) { _, playing in
            // When it is over the map steps back to the whole day.
            if !playing, replay?.climbBack() != true { withAnimation(.smooth(duration: 1.8)) { position = framing } }
        }
        .onChange(of: livePoints.count / 15) {
            // Keep a live recording in view as it grows, unless the user is exploring the map.
            guard !interactive, !position.positionedByUser else { return }
            withAnimation(.smooth(duration: 0.8)) { position = framing }
        }
    }

    /// The lines as they were recorded, each in the colour of its way of travelling or all as light.
    @MapContentBuilder private var recorded: some MapContent {
        let lit = litLines
        ForEach(lines) { line in
            if glow, let lit, !lit.contains(line.id) {
                // Away from the part being read: a faint thread, no glow.
                MapPolyline(coordinates: line.coordinates)
                    .stroke(Self.light.opacity(0.28), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round,
                                                                         dash: line.inferred ? [0.5, 6] : []))
            } else if glow {
                // A stretch with no signal is a string of fine dots, not fat dashes.
                LightLine(line: MapPolyline(coordinates: line.coordinates),
                          strokes: line.inferred ? LightStroke.full.dropLast() + [LightStroke(width: 2.4, strength: 1)] : LightStroke.full, dash: line.inferred ? [0.5, 6] : [])
            } else {
                MapPolyline(coordinates: line.coordinates)
                    .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: line.coordinates)
                    .stroke(line.color.gradient, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round,
                                                                    dash: line.inferred ? [6, 8] : []))
            }
        }
        if livePoints.count > 1 {
            MapPolyline(coordinates: livePoints.map(\.coordinate.onMap))
                .stroke(glow ? Self.light.opacity(lit == nil ? 1 : 0.3) : .green,
                        style: StrokeStyle(lineWidth: glow ? 2.6 : 4.5, lineCap: .round, lineJoin: .round, dash: [1, 7]))
        }
    }

    private func beads(_ stays: [Stay], glow: Bool) -> some MapContent {
        ForEach(stays) { stay in
            Annotation(stay.displayName, coordinate: stay.coordinate.onMap, anchor: .center) {
                Button {
                    onSelectStay?(stay)
                } label: {
                    if glow {
                        // A place on the line of light: a bead of the same light, ringed.
                        // A place shown on its own, with no way to or from it, is larger.
                        let alone = chunks.isEmpty && self.stays.count == 1
                        let focused = focus?.stays.contains(stay.persistentModelID) == true
                        let dimmed = focus != nil && !focused
                        Circle().fill(Self.light)
                            .frame(width: alone ? 13 : 9, height: alone ? 13 : 9)
                            .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: alone ? 2 : 1.5))
                            .background(Circle().fill(Self.light.opacity(0.28)).frame(width: alone ? 40 : 24, height: alone ? 40 : 24))
                            .background(Circle().fill(Self.light.opacity(alone ? 0.12 : 0)).frame(width: 76, height: 76))
                            // The place being read wears a wider ring of light; the others step back.
                            .background(Circle().fill(Self.light.opacity(focused && !alone ? 0.18 : 0)).frame(width: 48, height: 48))
                            .scaleEffect(focused && !alone ? 1.25 : 1)
                            .opacity(dimmed ? 0.35 : 1)
                            .animation(Theme.quick, value: focused)
                            .animation(Theme.quick, value: dimmed)
                    } else {
                        PlaceIcon(category: stay.category, isLandmark: stay.isLandmark, size: interactive ? 30 : 22)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                            .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                    }
                }
                .buttonStyle(.plain)
                // Not `disabled`, which would draw the bead dimmed where it can't be tapped.
                .allowsHitTesting(onSelectStay != nil)
            }
            .annotationTitles(interactive ? .automatic : .hidden)
        }
    }

    /// The amber of the globe's lights and the widgets' routes.
    static let light = Color(red: 1.0, green: 0.76, blue: 0.36)

    /// Frames everything with some breathing room, never zooming in closer than a few
    /// streets; with nothing to show it follows the user.
    private var framing: MapCameraPosition {
        let rect = wholeRoute
        // With nothing to frame, a wide view, not the user's location: following it would keep
        // GPS on for as long as the map is showing.
        return rect.isNull ? .automatic : .rect(rect)
    }

    private var wholeRoute: MKMapRect {
        let all = lines.flatMap(\.coordinates) + stays.map(\.coordinate.onMap) + livePoints.map(\.coordinate.onMap)
        let coordinates = Self.mainRegion(all, stays: stays.map(\.coordinate.onMap))
        guard !coordinates.isEmpty else { return .null }
        var rect = MKMapRect.null
        for coordinate in coordinates {
            rect = rect.union(MKMapRect(origin: MKMapPoint(coordinate), size: MKMapSize(width: 0, height: 0)))
        }
        let minimumSide = (tight ? 250 : 1_600) * MKMapPointsPerMeterAtLatitude(coordinates[0].latitude)
        let side = max(rect.width, rect.height) * (tight ? 0.14 : 0.35)
        rect = rect.insetBy(dx: -side, dy: -side)
        if rect.width < minimumSide || rect.height < minimumSide {
            let width = max(rect.width, minimumSide), height = max(rect.height, minimumSide)
            rect = MKMapRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
        }
        return rect
    }

    /// A trip to Switzerland that starts and ends at home in Singapore should open on
    /// Switzerland, not on half the world. Keeps the coordinates near where most places are;
    /// the far-off ones stay on the map, one pinch away.
    static func mainRegion(_ coordinates: [CLLocationCoordinate2D], stays: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        let size = 20.0
        func cell(_ c: CLLocationCoordinate2D) -> Int64 {
            Int64(floor(c.latitude / size)) * 1_000 + Int64(floor((c.longitude + 180) / size))
        }
        // Places say where the time went; a long flight line would outweigh them point for point.
        let votes = stays.isEmpty ? coordinates : stays
        var weight: [Int64: Int] = [:]
        for c in votes { weight[cell(c), default: 0] += 1 }
        guard weight.count > 1, let busiest = weight.max(by: { $0.value < $1.value }) else { return coordinates }
        let members = votes.filter { cell($0) == busiest.key }
        let lat = members.map(\.latitude).reduce(0, +) / Double(members.count)
        let lon = members.map(\.longitude).reduce(0, +) / Double(members.count)
        let near = coordinates.filter {
            abs($0.latitude - lat) <= 25 && abs(($0.longitude - lon).remainder(dividingBy: 360)) <= 35
        }
        return near.isEmpty ? coordinates : near
    }

    /// Long days are simplified so thousands of points still pan smoothly.
    static func makeLines(_ chunks: [TrackChunk]) -> [Line] { makeLines(chunks.map(TrackLines.Packed.init)) }

    nonisolated static func makeLines(_ chunks: [TrackLines.Packed]) -> [Line] {
        let total = chunks.reduce(0) { $0 + $1.pointCount }
        let tolerance: Double = total > 20_000 ? 25 : total > 5_000 ? 10 : 3
        let simplified = chunks.map { $0.points.simplified(tolerance: tolerance) }
        let apart = separated(simplified.map { $0.map(\.coordinate.onMap) })
        return chunks.enumerated().compactMap { index, chunk in
            guard apart[index].count > 1 else { return nil }
            return Line(id: index, coordinates: apart[index], color: chunk.mode.color, inferred: (chunk.mode == .subway && !chunk.isLaid) || (chunk.pointCount == 2 && chunk.mode != .flying)
                            || DrawnRoute.isDrawn(simplified[index]),
                        times: simplified[index].map(\.timestamp), mode: chunk.mode)
        }
    }

    /// Where the way there and the way back run along the same street, each keeps a little to
    /// its own right, so zoomed in you see two lines side by side instead of one. Elsewhere a
    /// line stays exactly where it was recorded; the shift fades in and out over a few points.
    nonisolated static func separated(_ lines: [[CLLocationCoordinate2D]], by metres: Double = 6) -> [[CLLocationCoordinate2D]] {
        guard let origin = lines.first(where: { !$0.isEmpty })?.first else { return lines }
        let metresPerLat = 111_320.0, metresPerLon = 111_320.0 * cos(origin.latitude * .pi / 180)
        func local(_ c: CLLocationCoordinate2D) -> SIMD2<Double> {
            SIMD2((c.longitude - origin.longitude) * metresPerLon, (c.latitude - origin.latitude) * metresPerLat)
        }
        let points = lines.map { $0.map(local) }
        // Each point's direction of travel.
        let headings: [[SIMD2<Double>]] = points.map { line in
            line.indices.map { i in
                let d = line[min(i + 1, line.count - 1)] - line[max(i - 1, 0)]
                let length = (d * d).sum().squareRoot()
                return length > 0.5 ? d / length : .zero
            }
        }
        // Points in 25 m cells, to find a neighbour heading the other way without comparing all pairs.
        let cell = 25.0
        func key(_ p: SIMD2<Double>) -> SIMD2<Int> { SIMD2(Int((p.x / cell).rounded(.down)), Int((p.y / cell).rounded(.down))) }
        var grid: [SIMD2<Int>: [(Int, Int)]] = [:]
        for (l, line) in points.enumerated() { for (i, p) in line.enumerated() { grid[key(p), default: []].append((l, i)) } }

        return points.indices.map { l in
            let line = points[l]
            guard line.count > 1 else { return lines[l] }
            let shared: [Double] = line.indices.map { i in
                let p = line[i], h = headings[l][i], k = key(p)
                for dx in -1...1 { for dy in -1...1 {
                    for (ol, oi) in grid[k &+ SIMD2(dx, dy)] ?? [] where ol != l || abs(oi - i) > 3 {
                        let q = points[ol][oi], d = q - p
                        if (d * d).sum() < cell * cell, (headings[ol][oi] * h).sum() < -0.7 { return 1 }
                    }
                } }
                return 0
            }
            // Ease the shift in and out so the line bends over rather than steps.
            let eased: [Double] = line.indices.map { i in
                let window = shared[max(0, i - 3)...min(line.count - 1, i + 3)]
                return window.reduce(0, +) / Double(window.count)
            }
            return line.indices.map { i in
                let h = headings[l][i], right = SIMD2(h.y, -h.x)
                let p = line[i] + right * metres * eased[i]
                return CLLocationCoordinate2D(latitude: origin.latitude + p.y / metresPerLat,
                                              longitude: origin.longitude + p.x / metresPerLon)
            }
        }
    }
}

/// The strokes a line of warm light is made of, one on another, widest first.
struct LightStroke {
    let width: CGFloat, strength: CGFloat

    static let full = [LightStroke(width: 14, strength: 0.16), .init(width: 7, strength: 0.32), .init(width: 3.2, strength: 1)]
    /// Where nothing was recorded on the way, as on the metro. In a replay a finer line says so, not a
    /// row of dots: the map draws those larger and smaller as it is seen from higher and lower.
    static let fine = [LightStroke(width: 11, strength: 0.1), .init(width: 5.5, strength: 0.24), .init(width: 2, strength: 0.9)]
}

/// A line of warm light, for a dark map looked at rather than read.
private struct LightLine: MapContent {
    let line: MapPolyline
    var strokes = LightStroke.full
    var dash: [CGFloat] = []

    var body: some MapContent {
        ForEach(strokes.indices, id: \.self) { index in
            line.stroke(TrackMap.light.opacity(strokes[index].strength),
                        style: StrokeStyle(lineWidth: strokes[index].width, lineCap: .round, lineJoin: .round, dash: index == strokes.count - 1 ? dash : []))
        }
    }
}

/// What a replay has been along: the legs that are over. The present one is drawn by its traveller,
/// and by the map only as far as `traced`.
private struct ReplayedLines: MapContent {
    let plan: ReplayPlan
    let done: Int, traced: Int

    var body: some MapContent {
        // The first line a map is given takes it far longer to show than those after it: this one, too faint to see, is that.
        if let start = plan.legs.first?.line.first {
            MapPolyline(points: [start, MKMapPoint(x: start.x + 1, y: start.y)]).stroke(TrackMap.light.opacity(0.01), lineWidth: 2)
        }
        ForEach(0..<done, id: \.self) { Leg(points: plan.legs[$0].line, isFine: plan.legs[$0].inferred) }
        ForEach(plan.aside.indices.filter { plan.aside[$0].after <= done }, id: \.self) { Leg(points: plan.aside[$0].line, isFine: plan.aside[$0].inferred) }
        if traced > 0, done < plan.legs.count {
            Leg(points: plan.legs[done].way[...min(traced, plan.legs[done].way.count - 1)].map { MKMapPoint(x: $0.x, y: $0.y) }, isFine: plan.legs[done].inferred)
        }
    }

    /// Told apart by its points alone, so that one already drawn is left as it is.
    private struct Leg: MapContent {
        let points: [MKMapPoint]
        let isFine: Bool
        var body: some MapContent { LightLine(line: MapPolyline(points: points), strokes: isFine ? LightStroke.fine : LightStroke.full) }
    }
}

/// The traveller of a replay. On its own, so that its sixty steps a second are its alone.
private struct ReplayRider: MapContent {
    let replay: RouteReplay
    let map: MapProxy

    var body: some MapContent {
        if let place = replay.place {
            Annotation("", coordinate: place, anchor: .center) {
                Traveller(replay: replay, map: map).accessibilityHidden(true)
            }
            .annotationTitles(.hidden)
        }
    }
}

/// Takes the map along with a replay, step by step.
private struct ReplayCameraman: View {
    private struct Cover: UIViewRepresentable {
        let view: MapCover
        func makeUIView(context: Context) -> MapCover { view }
        func updateUIView(_ view: MapCover, context: Context) { }
    }

    let replay: RouteReplay
    @Binding var position: MapCameraPosition

    var body: some View {
        Cover(view: replay.cover)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { replay.free = $0 }
            .onChange(of: replay.view) { _, view in
                guard let view else { return }
                // Pinched or dragged since, it is left where the user put it.
                if position.positionedByUser, !view.isTaking { replay.letGo() } else { position = .camera(view.camera) }
            }
    }
}

/// The lines of the days looked at lately. Unpacking and thinning a day's fixes is done away
/// from the main thread, and once: coming back to a tab or a day draws what was drawn before.
@MainActor
enum TrackLines {
    /// A chunk as it is stored, to be unpacked elsewhere.
    struct Packed: Sendable {
        let data: Data?
        let mode: MovementMode
        let pointCount: Int
        let isLaid: Bool

        init(_ chunk: TrackChunk) {
            data = chunk.pointsData
            mode = chunk.mode
            pointCount = chunk.pointCount
            isLaid = RailSnap.isLaid(chunk)
        }

        var points: [TrackPoint] { data.map(TrackCodec.decode) ?? [] }
    }

    /// The same chunks, spanning, measuring and travelled the same, make the same lines.
    private struct Key: Hashable {
        let id: PersistentIdentifier
        let start: Date, end: Date
        let distance: Double
        let count: Int
        let mode: String
        let isLaid: Bool

        init(_ chunk: TrackChunk) {
            (id, start, end) = (chunk.persistentModelID, chunk.startDate, chunk.endDate)
            (distance, count, mode) = (chunk.distance, chunk.pointCount, chunk.modeRaw)
            isLaid = RailSnap.isLaid(chunk)
        }
    }

    private static var kept: [(key: [Key], lines: [TrackMap.Line])] = []
    private static var making: [[Key]: Task<[TrackMap.Line], Never>] = [:]
    private static var shapes: [Key: [CLLocationCoordinate2D]] = [:]

    static func kept(for chunks: [TrackChunk]) -> [TrackMap.Line]? {
        guard !chunks.isEmpty else { return [] }
        let key = chunks.map(Key.init)
        return kept.first { $0.key == key }?.lines
    }

    /// Asked for twice at once, by a map and by its replay, they are made once.
    static func make(for chunks: [TrackChunk]) async -> [TrackMap.Line] {
        let key = chunks.map(Key.init)
        if let making = making[key] { return await making.value }
        let packed = chunks.map(Packed.init)
        let task = Task.detached(priority: .userInitiated) { TrackMap.makeLines(packed) }
        making[key] = task
        let lines = await task.value
        making[key] = nil
        kept.removeAll { $0.key == key }
        kept.append((key, lines))
        if kept.count > 12 { kept.removeFirst() }
        return lines
    }

    /// A chunk's outline, for the small sketch beside a journey in the timeline.
    static func shape(of chunk: TrackChunk) -> [CLLocationCoordinate2D] {
        let key = Key(chunk)
        if let known = shapes[key] { return known }
        let shape = chunk.points.simplified(tolerance: 8).map(\.coordinate)
        if shapes.count > 600 { shapes.removeAll() }
        shapes[key] = shape
        return shape
    }
}

extension MapStyleChoice {
    var style: MapStyle {
        switch self {
        case .standard: .standard(elevation: .realistic, pointsOfInterest: .excludingAll)
        case .hybrid: .hybrid(elevation: .realistic)
        case .imagery: .imagery(elevation: .realistic)
        }
    }

    /// For a replay: from far up, pictures from space would be on a globe, where its flat map doesn't fit them.
    var flat: MapStyle {
        switch self {
        case .standard: style
        case .hybrid: .hybrid(elevation: .flat, pointsOfInterest: .excludingAll)
        case .imagery: .imagery(elevation: .flat)
        }
    }

    /// The same for a picture of the map, without the signs of shops and stations.
    var configuration: MKMapConfiguration {
        switch self {
        case .standard:
            let plain = MKStandardMapConfiguration(elevationStyle: .realistic)
            plain.pointOfInterestFilter = .excludingAll
            return plain
        case .hybrid:
            let plain = MKHybridMapConfiguration(elevationStyle: .flat)
            plain.pointOfInterestFilter = .excludingAll
            return plain
        case .imagery:
            return MKImageryMapConfiguration(elevationStyle: .flat)
        }
    }
}

enum MapStyleChoice: String, CaseIterable, Identifiable {
    case standard, hybrid, imagery
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .standard: "标准"
        case .hybrid: "混合"
        case .imagery: "卫星"
        }
    }
}

extension UIView {
    /// The map view this sits behind.
    var nearbyMap: MKMapView? {
        func find(in view: UIView) -> MKMapView? {
            if let map = view as? MKMapView { return map }
            for child in view.subviews { if let map = find(in: child) { return map } }
            return nil
        }
        var ancestor = superview
        for _ in 0..<6 {
            guard let view = ancestor else { return nil }
            if let map = find(in: view) { return map }
            ancestor = view.superview
        }
        return nil
    }
}

/// Finds the map view this sits behind and gives its drag to two fingers, so a thumb passing
/// over the map scrolls the page it is on.
struct OneFingerToThePage: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) { view.apply() }

    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            isUserInteractionEnabled = false
            apply()
            // The map may be put in place a moment after this is.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.apply() }
        }

        func apply() {
            if window != nil, let map = nearbyMap { Self.twoFingers(map) }
        }

        private static func twoFingers(_ view: UIView) {
            for recognizer in view.gestureRecognizers ?? [] {
                if let pan = recognizer as? UIPanGestureRecognizer { pan.minimumNumberOfTouches = 2 }
            }
            view.subviews.forEach(twoFingers)
        }
    }
}
