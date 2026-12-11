// Fetches the real streets between the sample data's places from Apple Maps and writes them to
// RecordPath/Shared/DemoRoutes.swift, so the screenshots' routes turn corners like a real day.
//
//     swift AppStore/tools/demo_routes.swift
//
// Legs are listed by hand: the places and modes in DemoData's plans. Flights are left out;
// they stay a curve.
import Foundation
import MapKit

let places: [String: CLLocationCoordinate2D] = [
    "home": .init(latitude: 31.2264, longitude: 121.4420),
    "school": .init(latitude: 31.3009, longitude: 121.4972),
    "cafe": .init(latitude: 31.2988, longitude: 121.5078),
    "gym": .init(latitude: 31.3066, longitude: 121.5077),
    "bund": .init(latitude: 31.2420, longitude: 121.4855),
    "park": .init(latitude: 31.2176, longitude: 121.5422),
    "mall": .init(latitude: 31.2259, longitude: 121.4484),
    "hotelTokyo": .init(latitude: 35.6866, longitude: 139.6923),
    "sensoji": .init(latitude: 35.7148, longitude: 139.7967),
    "tower": .init(latitude: 35.6586, longitude: 139.7454),
    "shibuya": .init(latitude: 35.6595, longitude: 139.7005),
    "ramen": .init(latitude: 35.6617, longitude: 139.6993),
    "kyotoHotel": .init(latitude: 34.9858, longitude: 135.7588),
    "fushimi": .init(latitude: 34.9671, longitude: 135.7727),
    "kiyomizu": .init(latitude: 34.9949, longitude: 135.7850),
    "pudong": .init(latitude: 31.1464, longitude: 121.8040),
    "narita": .init(latitude: 35.7720, longitude: 140.3929),
    "hangzhouStation": .init(latitude: 30.2934, longitude: 120.2085),
    "westLake": .init(latitude: 30.2493, longitude: 120.1433),
    "lingyin": .init(latitude: 30.2433, longitude: 120.0962),
    "beigao": .init(latitude: 30.2498, longitude: 120.0882),
    "forbiddenCity": .init(latitude: 39.9149, longitude: 116.3910),
    "daxing": .init(latitude: 39.5085, longitude: 116.4043),
]

/// (from, to, walking?) — walking also stands for running and cycling; driving for the subway.
let legs: [(String, String, Bool)] = [
    ("home", "park", false), ("home", "bund", false), ("park", "mall", false), ("bund", "mall", false), ("mall", "home", true),
    ("home", "school", false), ("school", "cafe", true), ("cafe", "bund", false), ("mall", "gym", true), ("gym", "home", true),
    ("home", "bund", true), ("bund", "home", true), ("cafe", "school", true), ("school", "home", true), ("school", "gym", true),
    ("home", "hangzhouStation", false), ("hangzhouStation", "westLake", false), ("westLake", "lingyin", false),
    ("lingyin", "beigao", true), ("beigao", "hangzhouStation", false), ("hangzhouStation", "home", false),
    ("home", "pudong", false), ("daxing", "forbiddenCity", false), ("forbiddenCity", "daxing", false), ("pudong", "home", false),
    ("narita", "hotelTokyo", false), ("hotelTokyo", "shibuya", true), ("shibuya", "ramen", true), ("ramen", "hotelTokyo", false),
    ("hotelTokyo", "sensoji", false), ("sensoji", "tower", false), ("tower", "hotelTokyo", false),
    ("hotelTokyo", "kyotoHotel", false), ("kyotoHotel", "kiyomizu", false), ("kiyomizu", "kyotoHotel", true),
    ("kyotoHotel", "fushimi", false), ("fushimi", "kyotoHotel", false),
]

func key(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D, walking: Bool) -> String {
    String(format: "%.4f,%.4f>%.4f,%.4f|%@", a.latitude, a.longitude, b.latitude, b.longitude, walking ? "w" : "d")
}

/// Drops points that sit within `tolerance` metres of the line through their neighbours.
func simplify(_ points: [CLLocationCoordinate2D], tolerance: Double) -> [CLLocationCoordinate2D] {
    guard points.count > 2 else { return points }
    func offset(_ p: CLLocationCoordinate2D, _ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let k = 111_320.0, c = cos(a.latitude * .pi / 180)
        let (px, py) = ((p.longitude - a.longitude) * k * c, (p.latitude - a.latitude) * k)
        let (bx, by) = ((b.longitude - a.longitude) * k * c, (b.latitude - a.latitude) * k)
        let length = bx * bx + by * by
        guard length > 0 else { return (px * px + py * py).squareRoot() }
        let t = max(0, min(1, (px * bx + py * by) / length))
        let (dx, dy) = (px - t * bx, py - t * by)
        return (dx * dx + dy * dy).squareRoot()
    }
    var keep = [Bool](repeating: false, count: points.count)
    keep[0] = true; keep[points.count - 1] = true
    var stack = [(0, points.count - 1)]
    while let (start, end) = stack.popLast() {
        guard end > start + 1 else { continue }
        var worst = (index: start, distance: 0.0)
        for i in (start + 1)..<end {
            let d = offset(points[i], points[start], points[end])
            if d > worst.distance { worst = (i, d) }
        }
        if worst.distance > tolerance {
            keep[worst.index] = true
            stack.append((start, worst.index)); stack.append((worst.index, end))
        }
    }
    return points.indices.filter { keep[$0] }.map { points[$0] }
}

/// Google's encoded polyline, five decimals.
func encode(_ points: [CLLocationCoordinate2D]) -> String {
    var out = "", lastLat = 0, lastLon = 0
    func put(_ value: Int) {
        var v = value < 0 ? ~(value << 1) : value << 1
        while v >= 0x20 { out.unicodeScalars.append(UnicodeScalar(UInt8((0x20 | (v & 0x1f)) + 63))); v >>= 5 }
        out.unicodeScalars.append(UnicodeScalar(UInt8(v + 63)))
    }
    for p in points {
        let lat = Int((p.latitude * 1e5).rounded()), lon = Int((p.longitude * 1e5).rounded())
        put(lat - lastLat); put(lon - lastLon)
        lastLat = lat; lastLon = lon
    }
    return out
}

func fetch(_ from: CLLocationCoordinate2D, _ to: CLLocationCoordinate2D, walking: Bool) async throws -> [CLLocationCoordinate2D] {
    let request = MKDirections.Request()
    request.source = MKMapItem(location: CLLocation(latitude: from.latitude, longitude: from.longitude), address: nil)
    request.destination = MKMapItem(location: CLLocation(latitude: to.latitude, longitude: to.longitude), address: nil)
    request.transportType = walking ? .walking : .automobile
    let response = try await MKDirections(request: request).calculate()
    guard let line = response.routes.first?.polyline else { return [] }
    var points = [CLLocationCoordinate2D](repeating: .init(), count: line.pointCount)
    line.getCoordinates(&points, range: NSRange(location: 0, length: line.pointCount))
    return points
}

/// The same from the FOSSGIS OpenStreetMap router: only the two places' coordinates are sent.
func fetchOSM(_ from: CLLocationCoordinate2D, _ to: CLLocationCoordinate2D, walking: Bool) async throws -> [CLLocationCoordinate2D] {
    let profile = walking ? "routed-foot/route/v1/foot" : "routed-car/route/v1/driving"
    let url = URL(string: String(format: "https://routing.openstreetmap.de/%@/%.5f,%.5f;%.5f,%.5f?overview=full&geometries=polyline",
                                 profile, from.longitude, from.latitude, to.longitude, to.latitude))!
    let (data, _) = try await URLSession.shared.data(from: url)
    struct Response: Decodable { struct Route: Decodable { let geometry: String }; let routes: [Route] }
    guard let geometry = try JSONDecoder().decode(Response.self, from: data).routes.first?.geometry else { return [] }
    try await Task.sleep(for: .seconds(1))
    return decode(geometry)
}

func decode(_ text: String) -> [CLLocationCoordinate2D] {
    var points: [CLLocationCoordinate2D] = []
    var bytes = Array(text.utf8)[...]
    var lat = 0, lon = 0
    func next() -> Int {
        var result = 0, shift = 0
        while let byte = bytes.popFirst() {
            let value = Int(byte) - 63
            result |= (value & 0x1f) << shift
            shift += 5
            if value < 0x20 { break }
        }
        return result & 1 != 0 ? ~(result >> 1) : result >> 1
    }
    while !bytes.isEmpty {
        lat += next(); lon += next()
        points.append(CLLocationCoordinate2D(latitude: Double(lat) / 1e5, longitude: Double(lon) / 1e5))
    }
    return points
}

var lines: [String] = []
var seen = Set<String>()
for (a, b, walking) in legs {
    let from = places[a]!, to = places[b]!
    let k = key(from, to, walking: walking)
    guard seen.insert(k).inserted else { continue }
    var points: [CLLocationCoordinate2D] = []
    do { points = try await fetch(from, to, walking: walking) } catch {
        // Apple gives no directions inside mainland China from here; OpenStreetMap's do.
        FileHandle.standardError.write("\(a) → \(b): \(error.localizedDescription), trying OpenStreetMap\n".data(using: .utf8)!)
        points = (try? await fetchOSM(from, to, walking: walking)) ?? []
    }
    guard points.count > 1 else { FileHandle.standardError.write("\(a) → \(b): no route\n".data(using: .utf8)!); continue }
    let simple = simplify(points, tolerance: 3)
    print("\(a) → \(b) \(walking ? "walk" : "drive"): \(points.count) → \(simple.count) points")
    let encoded = encode(simple).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    lines.append("        \"\(k)\": \"\(encoded)\",")
    try await Task.sleep(for: .milliseconds(400))
}

let source = """
#if DEBUG
import CoreLocation

/// The streets between the sample data's places, as Apple Maps routes them, so a sample day
/// turns corners like a real one. Written by AppStore/tools/demo_routes.swift; don't edit by hand.
enum DemoRoutes {
    /// "from>to|w" for walking (also running and cycling), "|d" for driving (also the subway),
    /// each an encoded polyline.
    static let encoded: [String: String] = [
\(lines.joined(separator: "\n"))
    ]

    static func key(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D, walking: Bool) -> String {
        String(format: "%.4f,%.4f>%.4f,%.4f|%@", a.latitude, a.longitude, b.latitude, b.longitude, walking ? "w" : "d")
    }

    static func path(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D, walking: Bool) -> [CLLocationCoordinate2D]? {
        encoded[key(from: a, to: b, walking: walking)].map(decode)
    }

    static func decode(_ text: String) -> [CLLocationCoordinate2D] {
        var points: [CLLocationCoordinate2D] = []
        var bytes = Array(text.utf8)[...]
        var lat = 0, lon = 0
        func next() -> Int {
            var result = 0, shift = 0
            while let byte = bytes.popFirst() {
                let value = Int(byte) - 63
                result |= (value & 0x1f) << shift
                shift += 5
                if value < 0x20 { break }
            }
            return result & 1 != 0 ? ~(result >> 1) : result >> 1
        }
        while !bytes.isEmpty {
            lat += next(); lon += next()
            points.append(CLLocationCoordinate2D(latitude: Double(lat) / 1e5, longitude: Double(lon) / 1e5))
        }
        return points
    }
}
#endif

"""
let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "RecordPath/Shared/DemoRoutes.swift")
try source.write(to: out, atomically: true, encoding: .utf8)
print("wrote \(lines.count) routes to \(out.path)")
