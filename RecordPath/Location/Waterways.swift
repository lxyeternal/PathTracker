import Foundation
import CoreLocation
import MapKit

/// Stretches of a ride that crossed water: a ferry or a boat out to an island, which the
/// speed alone reads as a drive. The outlines the app carries say where the way left the
/// land; Apple's map, asked about the middle of each such stretch, says whether it was water.
enum Waterways {
    /// How far apart the way is looked at.
    nonisolated static let spacing: Double = 1_000
    /// Shorter than this off the outlines is a coast road the simplified shore cuts across.
    nonisolated static let shortest: Double = 2_000

    struct Span: Equatable {
        /// The points, from the last on land before it to the first on land after it.
        let range: ClosedRange<Int>
        /// Out in the middle of it, where to ask whether it is water.
        let probe: CLLocationCoordinate2D

        static func == (a: Span, b: Span) -> Bool { a.range == b.range }
    }

    /// Index ranges of the points over open water by the outlines, each running from the last
    /// look on land to the next one, with a spot in the middle, so a boat leg starts and ends at the shore. Between two
    /// fixes far apart (out at sea the phone often has few) the straight line is looked at too.
    nonisolated static func offshore(_ points: [TrackPoint], isLand: (CLLocationCoordinate2D) -> Bool) -> [Span] {
        guard points.count >= 2 else { return [] }
        // A look about every kilometre: the fix at or before it and the one at or after it.
        var looks: [(coordinate: CLLocationCoordinate2D, before: Int, after: Int)] = [(points[0].coordinate, 0, 0)]
        var travelled = 0.0
        for index in 1..<points.count {
            let a = points[index - 1], b = points[index]
            let length = a.location.distance(from: b.location)
            var along = spacing - travelled
            while along < length {
                let t = along / length
                looks.append((CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                                                     longitude: a.longitude + (b.longitude - a.longitude) * t), index - 1, index))
                along += spacing
            }
            travelled = length - (along - spacing)
        }
        looks.append((points[points.count - 1].coordinate, points.count - 1, points.count - 1))
        let land = looks.map { isLand($0.coordinate) }
        var spans: [Span] = []
        var look = 0
        while look < looks.count {
            guard !land[look] else { look += 1; continue }
            var last = look
            while last + 1 < looks.count, !land[last + 1] { last += 1 }
            let from = look > 0 ? looks[look - 1].before : 0
            let to = last + 1 < looks.count ? looks[last + 1].after : points.count - 1
            if to > from, Double(last - look + 1) * spacing >= shortest { spans.append(Span(range: from...to, probe: looks[(look + last) / 2].coordinate)) }
            look = last + 1
        }
        return spans
    }

    /// Whether Apple's map has water at `location`: true over a sea, a lake or a river, false
    /// on land, nil when it couldn't be asked.
    static func isWater(_ location: CLLocation) async -> Bool? {
        guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
        do {
            guard let item = try await request.mapItems.first else { return true }
            return item.placemark.ocean != nil || item.placemark.inlandWater != nil
        } catch {
            return nil
        }
    }
}

/// Rides already looked at for water, on this device by each one's start time, for the two
/// weeks they're looked back on.
enum WaterChecks {
    private static let key = "tracks.waterChecked"
    private static let keep: TimeInterval = 15 * 86_400

    static func check(_ chunk: TrackChunk) {
        var checked = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        let now = Date().timeIntervalSince1970
        checked = checked.filter { now - $0.value < keep }
        checked[id(chunk)] = now
        UserDefaults.standard.set(checked, forKey: key)
    }

    static func isChecked(_ chunk: TrackChunk) -> Bool {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: Double])?[id(chunk)] != nil
    }

    private static func id(_ chunk: TrackChunk) -> String {
        "\(Int(chunk.startDate.timeIntervalSince1970 * 10))-\(chunk.pointCount)"
    }
}
