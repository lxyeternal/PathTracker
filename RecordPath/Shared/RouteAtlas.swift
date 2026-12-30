import Foundation
import SwiftData
import CoreLocation
import Observation

/// Every road ever recorded, simplified at three levels of detail so all of it can be on one
/// map at once. Built on a background context the first time it's needed and kept in Caches;
/// later only chunks newer than the cached ones are read, since a recorded chunk never changes.
@MainActor
@Observable
final class RouteAtlas {
    static let shared = RouteAtlas()

    private(set) var lines: [AtlasLine] = []
    private(set) var isLoaded = false
    /// Whether a page has asked for the roads and they have been compared with the store since the app opened.
    private(set) var isCurrent = false
    /// Set while the first, full build runs, which can take a few seconds after years of tracking.
    private(set) var isBuilding = false

    @ObservationIgnored private var container: ModelContainer?
    /// The chunks `lines` were made from.
    @ObservationIgnored private var seen: Seen?
    @ObservationIgnored private var loading: Task<Void, Never>?

    private init() {}

    func attach(_ container: ModelContainer) {
        self.container = container
    }

    /// Brings the atlas up to date: cheap when nothing new was recorded.
    func load() async {
        if let loading { return await loading.value }
        guard let container else { return }
        let task = Task {
            // The roads as they were last time are on the page at once; whatever is new joins them a moment later.
            await warm(priority: .userInitiated)
            if seen == nil { isBuilding = true }
            let known = seen.map { (lines: lines, seen: $0) }
            let result = await Task.detached(priority: .userInitiated) { Self.build(container: container, known: known) }.value
            if let result { (lines, seen) = (result.lines, result.seen) }
            isLoaded = true
            isBuilding = false
            isCurrent = true
        }
        loading = task
        await task.value
        loading = nil
    }

    /// Reads last time's roads back, if there are any, before a page asks for them.
    func warm(priority: TaskPriority = .background) async {
        guard seen == nil, let kept = await Task.detached(priority: priority, operation: { Self.read(Self.url) }).value, seen == nil else { return }
        (lines, seen) = (kept.lines, kept.seen)
        isLoaded = true
    }

    /// Tracks were rewritten rather than added to: nothing cached matches them any more.
    func reset() {
        lines = []
        seen = nil
        isLoaded = false
        isCurrent = false
        try? FileManager.default.removeItem(at: Self.url)
    }

    /// The lines inside a stretch of map, for showing what came before under a day's own route.
    func lines(near box: AtlasBox, excluding interval: DateInterval?, limit: Int) -> [AtlasLine] {
        let found = lines.filter { line in
            box.intersects(line.box) && !(interval.map { line.start >= $0.start && line.start < $0.end } ?? false)
        }
        return Array(found.suffix(limit))
    }

    // MARK: Building

    /// Which chunks the lines cover. Not every chunk makes a line (a way put in by hand
    /// doesn't), so counting lines can't tell whether anything is missing: with one such way
    /// in the store every road was read and simplified again each time a map was opened.
    struct Seen: Sendable, Equatable {
        /// The start of the newest chunk read, line or not.
        var latest = Date.distantPast
        /// Every chunk's span, length and mode added up, so a chunk changed, added or
        /// deleted anywhere shows.
        var sum: UInt64 = 0

        mutating func add(_ chunk: TrackChunk) {
            latest = max(latest, chunk.startDate)
            var hash = StableHash()
            hash.mix(chunk.startDate)
            hash.mix(chunk.endDate)
            hash.mix(chunk.distance)
            hash.mix(UInt64(chunk.pointCount))
            hash.mix(chunk.modeRaw)
            sum &+= hash.value
        }
    }

    /// The lines brought up to date, or nil when `known` already is.
    nonisolated static func build(container: ModelContainer, known: (lines: [AtlasLine], seen: Seen)?,
                                  cache: URL = url) -> (lines: [AtlasLine], seen: Seen)? {
        let start = known ?? read(cache) ?? (lines: [], seen: Seen())
        // The chunks as they are now, without their points.
        var before = Seen(), now = Seen()
        do {
            var all = FetchDescriptor<TrackChunk>()
            all.propertiesToFetch = [\.startDate, \.endDate, \.distance, \.pointCount, \.modeRaw]
            guard let chunks = try? ModelContext(container).fetch(all) else { return nil }
            for chunk in chunks {
                if chunk.startDate <= start.seen.latest { before.add(chunk) }
                now.add(chunk)
            }
        }
        if now == start.seen { return known == nil ? start : nil }
        // Only new chunks after the ones known: those are read and the rest kept. Anything else
        // (another device's history, a day deleted, a way changed) and it's all read again.
        let keeps = before.sum == start.seen.sum
        var lines = keeps ? start.lines : []
        let latest = keeps ? start.seen.latest : .distantPast
        // In batches, so years of points aren't all decoded in memory at once.
        let batch = 400
        var offset = 0
        while true {
            // A context per batch lets the decoded points of the last one go.
            let fetched: Int? = autoreleasepool {
                var fresh = FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.startDate > latest },
                                                        sortBy: [SortDescriptor(\.startDate)])
                fresh.fetchOffset = offset
                fresh.fetchLimit = batch
                guard let chunks = try? ModelContext(container).fetch(fresh) else { return nil }
                lines += chunks.compactMap(AtlasLine.init)
                return chunks.count
            }
            guard let fetched else { return nil }
            offset += fetched
            if fetched < batch { break }
        }
        write(lines, seen: now, to: cache)
        return (lines, now)
    }

    // MARK: Cache

    nonisolated static var url: URL { URL.cachesDirectory.appending(path: "route-atlas.bin") }
    nonisolated private static let version: UInt32 = 2

    nonisolated private static func write(_ lines: [AtlasLine], seen: Seen, to url: URL) {
        var data = Data()
        data.appendRaw(version)
        data.appendRaw(seen.latest.timeIntervalSinceReferenceDate)
        data.appendRaw(seen.sum)
        data.appendRaw(UInt32(lines.count))
        for line in lines {
            data.appendRaw(UInt8(MovementMode.allCases.firstIndex(of: line.mode) ?? 0))
            data.appendRaw(line.start.timeIntervalSinceReferenceDate)
            data.appendRaw(Float32(line.distance))
            for level in line.levels {
                data.appendRaw(UInt32(level.count))
                for point in level { data.appendRaw(point.x); data.appendRaw(point.y) }
            }
        }
        try? data.write(to: url, options: .atomic)
    }

    nonisolated private static func read(_ url: URL) -> (lines: [AtlasLine], seen: Seen)? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        var reader = AtlasReader(data: data)
        guard reader.read(UInt32.self) == version, let latest = reader.read(Double.self),
              let sum = reader.read(UInt64.self), let count = reader.read(UInt32.self) else { return nil }
        var lines: [AtlasLine] = []
        lines.reserveCapacity(Int(count))
        for _ in 0..<count {
            guard let modeIndex = reader.read(UInt8.self), let start = reader.read(Double.self),
                  let distance = reader.read(Float32.self) else { return nil }
            var levels: [[SIMD2<Float>]] = []
            for _ in 0..<3 {
                guard let n = reader.read(UInt32.self) else { return nil }
                var level: [SIMD2<Float>] = []
                level.reserveCapacity(Int(n))
                for _ in 0..<n {
                    guard let x = reader.read(Float.self), let y = reader.read(Float.self) else { return nil }
                    level.append(SIMD2(x, y))
                }
                levels.append(level)
            }
            let mode = MovementMode.allCases[min(Int(modeIndex), MovementMode.allCases.count - 1)]
            lines.append(AtlasLine(mode: mode, start: Date(timeIntervalSinceReferenceDate: start),
                                   distance: Double(distance), levels: levels))
        }
        return (lines, Seen(latest: Date(timeIntervalSinceReferenceDate: latest), sum: sum))
    }
}

/// One recorded chunk, in map coordinates (latitude, longitude) at three levels of detail.
struct AtlasLine: Sendable {
    let mode: MovementMode
    let start: Date
    let distance: Double
    /// Street level, city level and country level.
    let levels: [[SIMD2<Float>]]
    let box: AtlasBox

    enum Detail: Int { case street, city, country }

    static let tolerances: [Double] = [8, 70, 900]

    init(mode: MovementMode, start: Date, distance: Double, levels: [[SIMD2<Float>]]) {
        self.mode = mode
        self.start = start
        self.distance = distance
        self.levels = levels
        box = AtlasBox(levels[0])
    }

    init?(_ chunk: TrackChunk) {
        let points = chunk.points
        // A way put in by hand is a guess at the roads, not roads travelled.
        guard points.count > 1, !DrawnRoute.isDrawn(points) else { return nil }
        let levels = Self.tolerances.map { tolerance in
            points.simplified(tolerance: tolerance).map { point -> SIMD2<Float> in
                let c = point.coordinate.onMap
                return SIMD2(Float(c.latitude), Float(c.longitude))
            }
        }
        self.init(mode: chunk.mode, start: chunk.startDate, distance: chunk.distance, levels: levels)
    }

    /// A stretch not saved as a chunk yet: what's being recorded right now.
    init?(points: [TrackPoint], mode: MovementMode) {
        guard points.count > 1, let first = points.first else { return nil }
        let levels = Self.tolerances.map { tolerance in
            points.simplified(tolerance: tolerance).map { point -> SIMD2<Float> in
                let c = point.coordinate.onMap
                return SIMD2(Float(c.latitude), Float(c.longitude))
            }
        }
        self.init(mode: mode, start: first.timestamp, distance: TrackPoint.distance(of: points), levels: levels)
    }

    func coordinates(_ detail: Detail) -> [CLLocationCoordinate2D] {
        levels[detail.rawValue].map { CLLocationCoordinate2D(latitude: CLLocationDegrees($0.x), longitude: CLLocationDegrees($0.y)) }
    }
}

struct AtlasBox: Sendable {
    var minLat: Float, maxLat: Float, minLon: Float, maxLon: Float

    init(minLat: Float, maxLat: Float, minLon: Float, maxLon: Float) {
        (self.minLat, self.maxLat, self.minLon, self.maxLon) = (minLat, maxLat, minLon, maxLon)
    }

    init(_ points: [SIMD2<Float>]) {
        let lats = points.map(\.x), lons = points.map(\.y)
        self.init(minLat: lats.min() ?? 0, maxLat: lats.max() ?? 0, minLon: lons.min() ?? 0, maxLon: lons.max() ?? 0)
    }

    init(_ coordinates: [CLLocationCoordinate2D], padding: Double) {
        let lats = coordinates.map(\.latitude), lons = coordinates.map(\.longitude)
        self.init(minLat: Float((lats.min() ?? 0) - padding), maxLat: Float((lats.max() ?? 0) + padding),
                  minLon: Float((lons.min() ?? 0) - padding), maxLon: Float((lons.max() ?? 0) + padding))
    }

    func intersects(_ other: AtlasBox) -> Bool {
        minLat <= other.maxLat && other.minLat <= maxLat && minLon <= other.maxLon && other.minLon <= maxLon
    }

    /// How far across it is, in degrees.
    var span: Float { max(maxLat - minLat, maxLon - minLon) }
}

private struct AtlasReader {
    let data: Data
    var offset = 0

    mutating func read<T>(_: T.Type) -> T? {
        let size = MemoryLayout<T>.size
        guard offset + size <= data.count else { return nil }
        let value = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: T.self) }
        offset += size
        return value
    }
}

private extension Data {
    mutating func appendRaw<T>(_ value: T) {
        Swift.withUnsafeBytes(of: value) { append(contentsOf: $0) }
    }
}
