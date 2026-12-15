import Foundation
import CoreLocation
import MapKit
import SwiftData

/// A stretch of travel added by hand where nothing was recorded: along the roads where Apple
/// Maps knows the way, otherwise a straight line. It is saved as an ordinary chunk, so the day,
/// the trip and the distances count it; its points carry an accuracy no fix ever reports, which
/// is how it is told from a recording without a field of its own in the synced model.
enum DrawnRoute {
    /// The accuracy every drawn point carries. Exact in a Float, and not a value a fix gives.
    static let accuracy: Double = 4_321.5

    static func isDrawn(_ points: [TrackPoint]) -> Bool {
        points.first?.accuracy == accuracy
    }

    static func isDrawn(_ chunk: TrackChunk) -> Bool {
        chunk.pointCount > 1 && chunk.minLatitude != 0 && isDrawn(chunk.points)
    }

    /// The way between two GPS coordinates, in GPS coordinates; `onRoads` when Apple Maps found it.
    struct Path: Equatable {
        var coordinates: [CLLocationCoordinate2D]
        var onRoads: Bool
        /// How long Apple Maps reckons it takes, when it found the way.
        var expected: TimeInterval?

        static func == (a: Path, b: Path) -> Bool {
            a.onRoads == b.onRoads && a.expected == b.expected && a.coordinates.count == b.coordinates.count
                && zip(a.coordinates, b.coordinates).allSatisfy { $0.latitude == $1.latitude && $0.longitude == $1.longitude }
        }

        var distance: Double {
            zip(coordinates, coordinates.dropFirst()).reduce(0) {
                $0 + CLLocation(latitude: $1.0.latitude, longitude: $1.0.longitude)
                    .distance(from: CLLocation(latitude: $1.1.latitude, longitude: $1.1.longitude))
            }
        }
    }

    /// Ways Apple Maps can lay along the roads; the rest are joined straight.
    static func transport(for mode: MovementMode) -> MKDirectionsTransportType? {
        switch mode {
        case .walking, .running: .walking
        case .cycling: .cycling
        case .automotive: .automobile
        default: nil
        }
    }

    static func straight(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) -> Path {
        Path(coordinates: [from, to], onRoads: false)
    }

    /// Asks Apple Maps for the way; a straight line when it can't say or the mode has no roads.
    /// Apple Maps works in map coordinates (shifted in mainland China), so the ends go in
    /// shifted and the way comes back shifted, to be undone.
    static func path(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, mode: MovementMode) async -> Path {
        guard let transport = transport(for: mode) else { return straight(from: from, to: to) }
        let a = from.onMap, b = to.onMap
        let request = MKDirections.Request()
        request.source = MKMapItem(location: CLLocation(latitude: a.latitude, longitude: a.longitude), address: nil)
        request.destination = MKMapItem(location: CLLocation(latitude: b.latitude, longitude: b.longitude), address: nil)
        request.transportType = transport
        guard let route = try? await MKDirections(request: request).calculate().routes.first else {
            return straight(from: from, to: to)
        }
        let line = route.polyline
        var coordinates = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: line.pointCount)
        line.getCoordinates(&coordinates, range: NSRange(location: 0, length: line.pointCount))
        let gps = coordinates.map { ChinaCoordinates.gps(fromMap: $0) }
        // The roads start and end where Apple Maps joins them; the places themselves close the line.
        return Path(coordinates: [from] + gps + [to], onRoads: true, expected: route.expectedTravelTime)
    }

    /// The points of a way travelled from `start` to `end`, timed by the ground covered.
    static func points(along path: Path, start: Date, end: Date) -> [TrackPoint] {
        var coordinates = path.coordinates
        // A straight line gets points along it, so it can be replayed and cut like any other.
        if !path.onRoads, coordinates.count == 2 {
            let steps = min(200, max(2, Int(path.distance / 250)))
            let a = coordinates[0], b = coordinates[1]
            coordinates = (0...steps).map { step in
                let share = Double(step) / Double(steps)
                return CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * share,
                                              longitude: a.longitude + (b.longitude - a.longitude) * share)
            }
        }
        let locations = coordinates.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        var along = [0.0]
        for (a, b) in zip(locations, locations.dropFirst()) { along.append(along[along.count - 1] + a.distance(from: b)) }
        let total = max(along.last ?? 0, 1)
        let seconds = max(end.timeIntervalSince(start), 60)
        let speed = (along.last ?? 0) / seconds
        let raw = zip(coordinates, along).map { coordinate, covered in
            TrackPoint(latitude: coordinate.latitude, longitude: coordinate.longitude, altitude: 0, speed: speed,
                       accuracy: accuracy, timestamp: start.addingTimeInterval(seconds * covered / total))
        }
        return raw.count > 400 ? raw.simplified(tolerance: 8) : raw
    }

    /// Saves the way as travelled. The mode is the user's, so nothing reads it again.
    @discardableResult
    static func add(_ path: Path, start: Date, end: Date, mode: MovementMode, in context: ModelContext) -> TrackChunk? {
        let points = points(along: path, start: start, end: end)
        guard points.count > 1 else { return nil }
        let chunk = TrackChunk(points: points, mode: mode, tripID: nil)
        context.insert(chunk)
        try? context.save()
        return chunk
    }

    /// Faster than anyone goes that way: the times are likely wrong.
    static func isTooFast(distance: Double, seconds: TimeInterval, mode: MovementMode) -> Bool {
        guard seconds > 0, distance > 300 else { return false }
        let kmh = distance / seconds * 3.6
        let limit: Double = switch mode {
        case .walking: 12
        case .running: 25
        case .cycling: 45
        case .automotive: 160
        case .subway: 120
        case .train: 380
        case .boat: 90
        case .flying: 1_100
        case .unknown: 1_100
        }
        return kmh > limit
    }
}
