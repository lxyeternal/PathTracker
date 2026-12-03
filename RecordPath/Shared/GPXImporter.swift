import Foundation
import SwiftData
import CoreLocation

/// Reads GPX files from other apps (AllTrails, Strava, Garmin…) into tracks and places, and the
/// CSV tables that footprint recorders export. Drift is left out, a pause in the recording isn't
/// drawn as a line, and where the track stood still becomes a visit.
enum GPXImporter {
    struct Result {
        var tracks = 0
        var points = 0
        var places = 0
        var skippedDuplicates = 0
        var skippedPlaces = 0
        /// Points left out as drift.
        var removedPoints = 0
    }

    /// The arc of a flight between where one stretch ended and the next began: too far, too
    /// soon, for anything on the ground. The same test the recorder uses.
    static func flight(from: TrackPoint, to: TrackPoint) -> [TrackPoint]? {
        let distance = TrackCleaner.distance(from, to)
        let elapsed = to.timestamp.timeIntervalSince(from.timestamp)
        guard distance > 150_000, elapsed > 0, distance / elapsed > 50 else { return nil }
        return FlightPath.points(from: from.coordinate, to: to.coordinate, start: from.timestamp, end: to.timestamp)
    }

    /// True when at least 80% of the span is already covered by recorded tracks.
    static func isAlreadyRecorded(_ span: DateInterval, in recorded: [DateInterval]) -> Bool {
        guard span.duration > 0 else {
            return recorded.contains { $0.contains(span.start) }
        }
        let covered = recorded.reduce(0.0) { total, interval in
            total + (span.intersection(with: interval)?.duration ?? 0)
        }
        return covered >= span.duration * 0.8
    }

    enum ImportError: LocalizedError {
        case unreadable, empty
        var errorDescription: String? {
            switch self {
            case .unreadable: String(localized: "无法读取这个文件，它可能不是 GPX 或 CSV 格式。", bundle: .appLanguage)
            case .empty: String(localized: "文件里没有带时间的轨迹点。", bundle: .appLanguage)
            }
        }
    }

    @MainActor
    static func importFile(at url: URL, into context: ModelContext) throws -> Result {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { throw ImportError.unreadable }
        let parsed: (segments: [[TrackPoint]], waypoints: [Waypoint])
        if looksLikeXML(data) {
            let parser = Parser(data: data)
            guard parser.parse() else { throw ImportError.unreadable }
            parsed = (parser.segments, parser.waypoints)
        } else {
            guard let points = CSVTable.points(in: data) else { throw ImportError.unreadable }
            parsed = (points.isEmpty ? [] : [points], [])
        }
        guard !parsed.segments.isEmpty || !parsed.waypoints.isEmpty else { throw ImportError.empty }

        var result = Result()
        // You can't be in two places at once: time that is already recorded is a duplicate,
        // even if the file split or trimmed the tracks differently (e.g. our own export).
        var recorded = ((try? context.fetch(FetchDescriptor<TrackChunk>())) ?? [])
            .map { DateInterval(start: $0.startDate, end: max($0.endDate, $0.startDate)) }
        var finder = DwellFinder()
        /// Where the last stretch brought in ended, to see a flight between it and the next.
        var landed: TrackPoint?
        for segment in parsed.segments.filter({ $0.count > 1 }).sorted(by: { $0[0].timestamp < $1[0].timestamp }) {
            let cleaned = TrackCleaner.clean(segment)
            result.removedPoints += cleaned.removed
            var fresh = false
            for stretch in cleaned.segments {
                let span = DateInterval(start: stretch[0].timestamp, end: stretch[stretch.count - 1].timestamp)
                if isAlreadyRecorded(span, in: recorded) {
                    result.skippedDuplicates += 1
                    landed = nil
                    continue
                }
                if let from = landed, let flight = flight(from: from, to: stretch[0]) {
                    context.insert(TrackChunk(points: flight, mode: .flying, tripID: nil))
                }
                for start in stride(from: 0, to: stretch.count, by: 400) {
                    let slice = Array(stretch[max(0, start - 1)..<min(start + 400, stretch.count)])
                    guard slice.count > 1 else { continue }
                    let speeds = zip(slice, slice.dropFirst()).map { a, b in
                        TrackCleaner.distance(a, b) / max(b.timestamp.timeIntervalSince(a.timestamp), 1)
                    }
                    context.insert(TrackChunk(points: slice, mode: MotionClassifier.mode(forSpeeds: speeds), tripID: nil))
                }
                recorded.append(span)
                landed = stretch[stretch.count - 1]
                fresh = true
                result.tracks += 1
                result.points += stretch.count
            }
            // Where it stood still, between stretches too, becomes the places it visited.
            if fresh { finder.add(cleaned.kept) }
        }
        let existingStays = (try? context.fetch(FetchDescriptor<Stay>())) ?? []
        for waypoint in parsed.waypoints {
            let location = CLLocation(latitude: waypoint.latitude, longitude: waypoint.longitude)
            if existingStays.contains(where: { abs($0.arrival.timeIntervalSince(waypoint.time)) < 120
                                                && $0.location.distance(from: location) < KnownPlaces.radius }) {
                result.skippedPlaces += 1
                continue
            }
            let stay = Stay(arrival: waypoint.time, coordinate: location.coordinate)
            stay.departure = waypoint.time.addingTimeInterval(10 * 60)
            stay.customName = waypoint.name
            context.insert(stay)
            result.places += 1
        }
        // After the file's own places, so a stop it already names isn't added twice.
        try? context.save()
        result.places += ImportedPlaces.add(finder.finish(), to: context)
        guard result.tracks + result.places + result.skippedDuplicates + result.skippedPlaces > 0 else { throw ImportError.empty }
        try? context.save()
        return result
    }

    struct Waypoint { var latitude: Double; var longitude: Double; var time: Date; var name: String? }

    /// A fix its own recorder put farther off than this isn't part of the path.
    static let worstAccuracy: Double = 100

    /// GPX is XML; anything else is tried as a table.
    static func looksLikeXML(_ data: Data) -> Bool {
        let blank: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D, 0xEF, 0xBB, 0xBF]
        return data.first { !blank.contains($0) } == UInt8(ascii: "<")
    }

    /// A table with a row for every fix, as footprint recorders such as 灵敢足迹 export.
    /// Columns are found by name. Where a table carries both the shifted
    /// coordinates used on maps in China and the plain ones, the plain ones are read, and a
    /// fix the recorder itself rated hundreds of metres off is left out.
    enum CSVTable {
        private static let names: [(field: Field, names: [String])] = [
            (.time, ["geotime", "datatime", "timestamp", "datetime", "time", "date"]),
            (.latitude, ["wgslatitude", "latitude", "lat"]),
            (.longitude, ["wgslongitude", "longitude", "lon", "lng"]),
            (.altitude, ["altitude", "elevation", "ele", "alt"]),
            (.accuracy, ["horizontalaccuracy", "accuracy", "hacc"]),
            (.speed, ["speed"]),
        ]
        private enum Field { case time, latitude, longitude, altitude, accuracy, speed }

        /// The fixes in the table; nil when it isn't one that can be read.
        static func points(in data: Data) -> [TrackPoint]? {
            var columns: [Field: Int] = [:]
            var points: [TrackPoint] = []
            var header = true
            var readable = true
            eachLine(of: data) { line in
                let cells = line.split(separator: ",", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"\t")) }
                if header {
                    header = false
                    let titles = cells.map { $0.lowercased().filter { $0.isLetter } }
                    for (field, wanted) in names {
                        if let name = wanted.first(where: titles.contains) { columns[field] = titles.firstIndex(of: name) }
                    }
                    readable = columns[.time] != nil && columns[.latitude] != nil && columns[.longitude] != nil
                    return readable
                }
                func cell(_ field: Field) -> String? {
                    columns[field].flatMap { $0 < cells.count ? cells[$0] : nil }
                }
                guard let time = cell(.time).flatMap(date), let latitude = cell(.latitude).flatMap(Double.init),
                      let longitude = cell(.longitude).flatMap(Double.init) else { return true }
                // Core Location marks a fix it can't vouch for with a negative accuracy.
                let accuracy = cell(.accuracy).flatMap(Double.init)
                if let accuracy, accuracy < 0 || accuracy > worstAccuracy { return true }
                points.append(TrackPoint(latitude: latitude, longitude: longitude,
                                         altitude: cell(.altitude).flatMap(Double.init) ?? 0,
                                         speed: max(cell(.speed).flatMap(Double.init) ?? 0, 0),
                                         accuracy: accuracy.map { max($0, 1) } ?? 10, timestamp: time))
                return true
            }
            return readable && !header ? points : nil
        }

        /// A time as seconds or milliseconds since 1970, or written out.
        private static func date(_ text: String) -> Date? {
            if let number = Double(text) {
                guard number > 0 else { return nil }
                return Date(timeIntervalSince1970: number > 100_000_000_000 ? number / 1_000 : number)
            }
            return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
                ?? (try? Date.ISO8601FormatStyle().parse(text))
                ?? written.date(from: text)
        }

        private static let written: DateFormatter = {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            return formatter
        }()

        /// Years of fixes are read a line at a time, never as one string. Stops when told to.
        private static func eachLine(of data: Data, _ body: (String) -> Bool) {
            data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                var start = 0
                while start < bytes.count {
                    var end = start
                    while end < bytes.count, bytes[end] != 0x0A { end += 1 }
                    var line = String(decoding: UnsafeRawBufferPointer(rebasing: bytes[start..<end]), as: UTF8.self)
                    if line.hasPrefix("\u{FEFF}") { line.removeFirst() }
                    line = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !line.isEmpty, !body(line) { return }
                    start = end + 1
                }
            }
        }
    }

    private final class Parser: NSObject, XMLParserDelegate {
        private let parser: XMLParser
        private(set) var segments: [[TrackPoint]] = []
        private(set) var waypoints: [Waypoint] = []

        private var current: (lat: Double, lon: Double, ele: Double, time: Date?, name: String?, speed: Double, accuracy: Double?)?
        private var inWaypoint = false
        private var text = ""
        private let iso = ISO8601DateFormatter()
        private let isoFractional: ISO8601DateFormatter = {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return f
        }()

        init(data: Data) {
            parser = XMLParser(data: data)
            super.init()
            parser.delegate = self
        }

        func parse() -> Bool { parser.parse() }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            text = ""
            switch name {
            case "trkseg", "rte":
                segments.append([])
            case "trkpt", "rtept", "wpt":
                guard let lat = attributes["lat"].flatMap(Double.init), let lon = attributes["lon"].flatMap(Double.init) else { return }
                current = (lat, lon, 0, nil, nil, 0, nil)
                inWaypoint = name == "wpt"
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Extensions come with a prefix ("gpxtpx:speed"); what follows it is what counts.
            switch name.split(separator: ":").last.map({ $0.lowercased() }) ?? name {
            case "ele": current?.ele = Double(value) ?? 0
            case "speed": current?.speed = max(Double(value) ?? 0, 0)
            case "accuracy", "hacc", "horizontalaccuracy": current?.accuracy = Double(value)
            // Dilution of precision, where a file has it: about five metres each.
            case "hdop": if current?.accuracy == nil { current?.accuracy = Double(value).map { $0 * 5 } }
            case "time": current?.time = isoFractional.date(from: value) ?? iso.date(from: value)
            case "name": if current != nil { current?.name = value }
            case "trkpt", "rtept":
                if let point = current, let time = point.time, point.accuracy ?? 0 <= GPXImporter.worstAccuracy {
                    if segments.isEmpty { segments.append([]) }
                    segments[segments.count - 1].append(TrackPoint(latitude: point.lat, longitude: point.lon, altitude: point.ele,
                                                                   speed: point.speed, accuracy: point.accuracy.map { max($0, 1) } ?? 10,
                                                                   timestamp: time))
                }
                current = nil
            case "wpt":
                if let point = current, let time = point.time {
                    waypoints.append(Waypoint(latitude: point.lat, longitude: point.lon, time: time, name: point.name))
                }
                current = nil
                inWaypoint = false
            default:
                break
            }
            text = ""
        }
    }
}
