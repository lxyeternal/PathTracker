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

    /// Puts the ride on the track: one part with the way's fixes in place of what was recorded.
    @MainActor
    static func snap(_ move: Move, along legs: [Leg], in context: ModelContext) {
        let points = RailNetwork.points(along: legs, from: move.start, to: move.end)
        guard points.count > 1 else { return }
        // A ride laid again keeps what was first recorded, not the earlier laying.
        if !isSnapped(move) {
            let originals = move.chunks.map { Original(points: $0.points, mode: $0.modeRaw, tripID: $0.tripID) }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? JSONEncoder().encode(originals).write(to: file(for: move.start))
        }
        let chunk = TrackChunk(points: points, mode: .subway, tripID: move.chunks.first?.tripID)
        for old in move.chunks { context.delete(old) }
        context.insert(chunk)
        ManualModes.mark(chunk)
        try? context.save()
    }

    /// What was recorded, back in place of the laid ride.
    @MainActor
    static func restore(_ move: Move, in context: ModelContext) {
        let url = file(for: move.start)
        guard let data = try? Data(contentsOf: url),
              let originals = try? JSONDecoder().decode([Original].self, from: data), !originals.isEmpty else { return }
        for old in move.chunks { context.delete(old) }
        for original in originals where !original.points.isEmpty {
            let chunk = TrackChunk(points: original.points, mode: MovementMode(rawValue: original.mode) ?? .subway, tripID: original.tripID)
            context.insert(chunk)
            ManualModes.mark(chunk)
        }
        try? context.save()
        try? FileManager.default.removeItem(at: url)
    }

    typealias Leg = RailNetwork.Leg
}
