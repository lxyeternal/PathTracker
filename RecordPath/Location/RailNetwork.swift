import Foundation
import CoreLocation
import SwiftData

/// A city's metro: its stations, and each line as the track it runs on with the stations along
/// it. A ride underground has no fixes, so its line on the map is a guess straight across the
/// city; laid on the network it follows the tunnels it went through. Bundled from
/// OpenStreetMap, one file per city. Coordinates are WGS-84, as the recorded fixes are.
struct RailNetwork: Decodable {
    struct Station: Decodable {
        /// The English name: the station's own in Singapore, the official one in Shanghai.
        let n: String
        let zh: String?
        let ja: String?
        let c: [Double]
        var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: c[0], longitude: c[1]) }
    }

    /// One run of a line from end to end: its stops in order, its track, and where on the
    /// track each stop is.
    struct Route: Decodable {
        let stops: [Int]
        let path: [[Double]]
        let at: [Int]
    }

    struct Line: Decodable {
        let ref: String
        let color: String
        let routes: [Route]
    }

    let id: String
    /// South, west, north, east.
    let bounds: [Double]
    let stations: [Station]
    let lines: [Line]

    static let all: [RailNetwork] = ["RailSingapore", "RailShanghai"].compactMap { name in
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(RailNetwork.self, from: data)
    }

    func contains(_ coordinate: CLLocationCoordinate2D) -> Bool {
        bounds[0] <= coordinate.latitude && coordinate.latitude <= bounds[2]
            && bounds[1] <= coordinate.longitude && coordinate.longitude <= bounds[3]
    }

    /// The network a ride from here to there was on, when both ends are in one.
    static func covering(_ from: CLLocationCoordinate2D, _ to: CLLocationCoordinate2D) -> RailNetwork? {
        all.first { $0.contains(from) && $0.contains(to) }
    }

    func nearest(to coordinate: CLLocationCoordinate2D) -> Int {
        let here = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        return stations.indices.min {
            CLLocation(latitude: stations[$0].c[0], longitude: stations[$0].c[1]).distance(from: here)
                < CLLocation(latitude: stations[$1].c[0], longitude: stations[$1].c[1]).distance(from: here)
        } ?? 0
    }

    /// The station's name in the app's language. Chinese names are kept in simplified
    /// characters and turned to traditional for zh-Hant.
    func name(of station: Int) -> String {
        let s = stations[station]
        switch appLocalization {
        case "zh-Hans": return s.zh ?? s.n
        case "zh-Hant": return s.zh.map { $0.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? $0 } ?? s.n
        case "ja": return s.ja ?? s.n
        default: return s.n
        }
    }

    // MARK: Finding the way

    /// Part of a way on one line, from the station boarded at to the one left at.
    struct Leg: Equatable {
        let line: Int
        let from: Int
        let to: Int
        let stops: Int
        let coordinates: [CLLocationCoordinate2D]

        static func == (a: Leg, b: Leg) -> Bool { a.line == b.line && a.from == b.from && a.to == b.to && a.stops == b.stops }
    }

    /// Changing lines costs as much as riding this far, so a way with one change wins over
    /// one with two unless it's much longer.
    static let changePenalty = 2_000.0

    private struct Edge {
        let to: Int
        let line: Int
        let route: Int
        /// The stop positions on the route, from and to.
        let a: Int
        let b: Int
        let length: Double
    }

    /// The shortest way from one station to another, counting each change of line as a
    /// stretch of riding. Nil when they aren't joined.
    func way(from start: Int, to end: Int) -> [Leg]? {
        guard start != end else { return nil }
        let lineCount = lines.count
        // Edges by station.
        var edges = Array(repeating: [Edge](), count: stations.count)
        for (l, line) in lines.enumerated() {
            for (r, route) in line.routes.enumerated() where route.stops.count > 1 {
                for p in 0..<(route.stops.count - 1) {
                    let length = Self.length(of: Self.slice(route, from: p, to: p + 1))
                    edges[route.stops[p]].append(Edge(to: route.stops[p + 1], line: l, route: r, a: p, b: p + 1, length: length))
                    edges[route.stops[p + 1]].append(Edge(to: route.stops[p], line: l, route: r, a: p + 1, b: p, length: length))
                }
            }
        }
        // States are a station on a line; lineCount stands for not yet on any.
        let width = lineCount + 1
        func state(_ station: Int, _ line: Int) -> Int { station * width + line }
        var cost = Array(repeating: Double.infinity, count: stations.count * width)
        var previous = Array(repeating: (state: -1, edge: Edge?.none), count: stations.count * width)
        var done = Array(repeating: false, count: stations.count * width)
        cost[state(start, lineCount)] = 0
        var queue = Queue()
        queue.push(0, state(start, lineCount))
        var finish: Int?
        while let (_, best) = queue.pop() {
            guard !done[best] else { continue }
            done[best] = true
            let station = best / width, line = best % width
            if station == end { finish = best; break }
            for edge in edges[station] {
                let change = line != lineCount && line != edge.line ? Self.changePenalty : 0
                let next = state(edge.to, edge.line)
                let total = cost[best] + edge.length + change
                if total < cost[next] {
                    cost[next] = total
                    previous[next] = (best, edge)
                    queue.push(total, next)
                }
            }
        }
        guard let finish else { return nil }
        var steps: [Edge] = []
        var at = finish
        while let edge = previous[at].edge {
            steps.append(edge)
            at = previous[at].state
        }
        steps.reverse()

        // Runs of steps on one line make a leg.
        var legs: [Leg] = []
        var run: [Edge] = []
        var boarded = start
        func close() {
            guard let first = run.first, let last = run.last else { return }
            var coordinates: [CLLocationCoordinate2D] = []
            for step in run {
                let part = Self.slice(lines[step.line].routes[step.route], from: step.a, to: step.b)
                coordinates += coordinates.isEmpty ? part : Array(part.dropFirst())
            }
            legs.append(Leg(line: first.line, from: boarded, to: last.to, stops: run.count, coordinates: coordinates))
            boarded = last.to
        }
        for step in steps {
            if let last = run.last, last.line != step.line { close(); run = [] }
            run.append(step)
        }
        close()
        return legs
    }

    /// The cheapest state first: a binary heap, as a city like Shanghai has thousands of them.
    private struct Queue {
        private var items: [(cost: Double, state: Int)] = []

        mutating func push(_ cost: Double, _ state: Int) {
            items.append((cost, state))
            var i = items.count - 1
            while i > 0 {
                let parent = (i - 1) / 2
                guard items[i].cost < items[parent].cost else { break }
                items.swapAt(i, parent)
                i = parent
            }
        }

        mutating func pop() -> (Double, Int)? {
            guard let top = items.first else { return nil }
            let last = items.removeLast()
            if !items.isEmpty {
                items[0] = last
                var i = 0
                while true {
                    let l = 2 * i + 1, r = l + 1
                    var smallest = i
                    if l < items.count, items[l].cost < items[smallest].cost { smallest = l }
                    if r < items.count, items[r].cost < items[smallest].cost { smallest = r }
                    guard smallest != i else { break }
                    items.swapAt(i, smallest)
                    i = smallest
                }
            }
            return (top.cost, top.state)
        }
    }

    /// The track between two stops of a route, in the direction travelled.
    static func slice(_ route: Route, from a: Int, to b: Int) -> [CLLocationCoordinate2D] {
        let i = route.at[a], j = route.at[b]
        let indices = i <= j ? Array(i...j) : Array((j...i).reversed())
        return indices.map { CLLocationCoordinate2D(latitude: route.path[$0][0], longitude: route.path[$0][1]) }
    }

    static func length(of coordinates: [CLLocationCoordinate2D]) -> Double {
        zip(coordinates, coordinates.dropFirst()).reduce(0) {
            $0 + CLLocation(latitude: $1.0.latitude, longitude: $1.0.longitude)
                .distance(from: CLLocation(latitude: $1.1.latitude, longitude: $1.1.longitude))
        }
    }

    /// The way as fixes along the track, spread over the ride's time by distance.
    static func points(along legs: [Leg], from start: Date, to end: Date) -> [TrackPoint] {
        var coordinates: [CLLocationCoordinate2D] = []
        for leg in legs { coordinates += coordinates.isEmpty ? leg.coordinates : Array(leg.coordinates.dropFirst()) }
        guard coordinates.count > 1 else { return [] }
        let total = max(length(of: coordinates), 1)
        let duration = max(end.timeIntervalSince(start), 1)
        let speed = total / duration
        var travelled = 0.0
        var points: [TrackPoint] = []
        for (index, coordinate) in coordinates.enumerated() {
            if index > 0 {
                let a = coordinates[index - 1]
                travelled += CLLocation(latitude: a.latitude, longitude: a.longitude)
                    .distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
            }
            points.append(TrackPoint(latitude: coordinate.latitude, longitude: coordinate.longitude, altitude: 0,
                                     speed: speed, accuracy: 20, timestamp: start.addingTimeInterval(duration * travelled / total)))
        }
        return points
    }
}

/// Rides laid on a metro line, with what was recorded kept on this device so it can be put
/// back. Kept by the laid ride's start time, as the ways of travelling set by hand are.
enum RailSnap {
    struct Original: Codable {
        let points: [TrackPoint]
        let mode: String
        let tripID: UUID?
    }

    /// A stop that wasn't one: the train sat at a station, or the phone lost its fix
    /// underground and took the ride for a visit.
    struct StayCopy: Codable {
        let id: UUID
        let arrival: Date
        let departure: Date?
        let latitude: Double
        let longitude: Double
        let sampleCount: Int
        let placeName: String?
        let categoryRaw: String?
        let street: String?
        let city: String?
        let region: String?
        let country: String?
        let countryCode: String?
        let isLandmark: Bool
        let tagStateRaw: Int
        let sourceRaw: String?
        let timeZoneID: String?

        init(_ stay: Stay) {
            id = stay.id; arrival = stay.arrival; departure = stay.departure
            latitude = stay.latitude; longitude = stay.longitude; sampleCount = stay.sampleCount
            placeName = stay.placeName; categoryRaw = stay.categoryRaw; street = stay.street
            city = stay.city; region = stay.region; country = stay.country; countryCode = stay.countryCode
            isLandmark = stay.isLandmark; tagStateRaw = stay.tagStateRaw
            sourceRaw = stay.sourceRaw; timeZoneID = stay.timeZoneID
        }

        func make() -> Stay {
            let stay = Stay(arrival: arrival, coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
            stay.id = id; stay.departure = departure; stay.sampleCount = sampleCount
            stay.placeName = placeName; stay.categoryRaw = categoryRaw; stay.street = street
            stay.city = city; stay.region = region; stay.country = country; stay.countryCode = countryCode
            stay.isLandmark = isLandmark; stay.tagStateRaw = tagStateRaw
            stay.sourceRaw = sourceRaw; stay.timeZoneID = timeZoneID
            return stay
        }
    }

    /// Everything a laid ride took the place of.
    private struct Saved: Codable {
        var chunks: [Original]
        var stays: [StayCopy]
    }

    /// The rest of a ride the recording broke into pieces: the parts after it up to the
    /// station it was left at, and the stops in between that weren't visits.
    struct Tail {
        let chunks: [TrackChunk]
        let stays: [Stay]
        var end: Date { chunks.last?.endDate ?? .distantPast }

        /// How many rides these read as on the timeline: a stop or a long gap starts another.
        var moves: Int {
            guard !chunks.isEmpty else { return 0 }
            var count = 1
            for (a, b) in zip(chunks, chunks.dropFirst())
            where b.startDate.timeIntervalSince(a.endDate) > Timeline.journeyGap
                || stays.contains(where: { $0.arrival >= a.endDate.addingTimeInterval(-60) && $0.arrival <= b.startDate }) {
                count += 1
            }
            return count
        }
    }

    /// A ride ending this close to the station it was left at is the whole ride.
    static let arrivedWithin = 600.0
    /// A part ending this close to it is where the ride ended.
    static let tailEndsWithin = 800.0

    /// When the station the ride was left at is beyond where this part of it ends, the parts
    /// recorded after it that reach that station, with the stops between them. Nil when the
    /// part already ends there, or nothing after it does without a real visit in between.
    static func tail(after move: Move, to station: CLLocationCoordinate2D,
                     chunks: [TrackChunk], stays: [Stay]) -> Tail? {
        let target = CLLocation(latitude: station.latitude, longitude: station.longitude)
        func distance(_ point: TrackPoint?) -> Double {
            point.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: target) } ?? .infinity
        }
        guard distance(move.chunks.last?.points.last) > arrivedWithin else { return nil }
        let own = Set(move.chunks.map(ObjectIdentifier.init))
        let later = chunks
            .filter { !own.contains(ObjectIdentifier($0)) && $0.startDate >= move.end.addingTimeInterval(-1) }
            .sorted { $0.startDate < $1.startDate }
        var taken: [TrackChunk] = []
        var last = move.end
        for chunk in later {
            // A ride doesn't stop for most of an hour.
            guard chunk.startDate.timeIntervalSince(last) <= Timeline.journeyGap else { return nil }
            taken.append(chunk)
            last = chunk.endDate
            if distance(chunk.points.last) <= tailEndsWithin {
                // Only the stops the ride went on from: the one it ended at, begun as this
                // last part ends, is where it was going.
                let between = stays.filter { $0.arrival >= move.end.addingTimeInterval(-60) && $0.arrival < chunk.startDate }
                // A stop with photos, words or a name of its own was a visit, not the train.
                guard !between.contains(where: { !($0.photos ?? []).isEmpty || $0.note != nil || $0.customName != nil }) else { return nil }
                return Tail(chunks: taken, stays: between)
            }
        }
        return nil
    }

    private static var folder: URL {
        URL.applicationSupportDirectory.appending(path: "RailSnap", directoryHint: .isDirectory)
    }

    private static func file(for start: Date) -> URL {
        folder.appending(path: "\(Int(start.timeIntervalSince1970 * 10)).json")
    }

    static func isSnapped(_ move: Move) -> Bool {
        move.chunks.count == 1 && FileManager.default.fileExists(atPath: file(for: move.start).path)
    }

    /// A ride laid on its line: drawn as the track it is, not as a guess across the city.
    static func isLaid(_ chunk: TrackChunk) -> Bool {
        chunk.mode == .subway && FileManager.default.fileExists(atPath: file(for: chunk.startDate).path)
    }

    private static func saved(at url: URL) -> Saved? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let saved = try? JSONDecoder().decode(Saved.self, from: data) { return saved }
        // Laid before stops could be taken in.
        return (try? JSONDecoder().decode([Original].self, from: data)).map { Saved(chunks: $0, stays: []) }
    }

    /// Puts the ride on the track: one part with the way's fixes in place of what was
    /// recorded, taking in the rest of the ride when it was recorded in pieces.
    @MainActor
    static func snap(_ move: Move, along legs: [Leg], absorbing tail: Tail? = nil, in context: ModelContext) {
        let points = RailNetwork.points(along: legs, from: move.start, to: tail?.end ?? move.end)
        guard points.count > 1 else { return }
        let url = file(for: move.start)
        // A ride laid again keeps what was first recorded, not the earlier laying.
        var saved = isSnapped(move) ? saved(at: url) ?? Saved(chunks: [], stays: []) : Saved(chunks: move.chunks.map(original), stays: [])
        if let tail {
            saved.chunks += tail.chunks.map(original)
            saved.stays += tail.stays.map(StayCopy.init)
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: url)
        let chunk = TrackChunk(points: points, mode: .subway, tripID: move.chunks.first?.tripID)
        for old in move.chunks + (tail?.chunks ?? []) { context.delete(old) }
        for stay in tail?.stays ?? [] { context.delete(stay) }
        context.insert(chunk)
        ManualModes.mark(chunk)
        try? context.save()
    }

    private static func original(_ chunk: TrackChunk) -> Original {
        Original(points: chunk.points, mode: chunk.modeRaw, tripID: chunk.tripID)
    }

    /// What was recorded, back in place of the laid ride: every part, and the stops between.
    @MainActor
    static func restore(_ move: Move, in context: ModelContext) {
        let url = file(for: move.start)
        guard let saved = saved(at: url), !saved.chunks.isEmpty else { return }
        for old in move.chunks { context.delete(old) }
        for original in saved.chunks where !original.points.isEmpty {
            let chunk = TrackChunk(points: original.points, mode: MovementMode(rawValue: original.mode) ?? .subway, tripID: original.tripID)
            context.insert(chunk)
            ManualModes.mark(chunk)
        }
        for stay in saved.stays { context.insert(stay.make()) }
        try? context.save()
        try? FileManager.default.removeItem(at: url)
    }

    typealias Leg = RailNetwork.Leg
}
