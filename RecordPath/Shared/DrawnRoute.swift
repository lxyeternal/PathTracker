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
        chunk.pointCount > 1 && chunk.minLatitude != 0 && chunk.firstPoint?.accuracy == accuracy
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

/// The minutes a way put in by hand took from the places either side, so deleting the way
/// gives them back. Kept on this phone, where the way was put in and is taken out; a change
/// made to the place since is the person's own, and stays.
enum DrawnRouteLoan {
    struct Taken: Codable, Equatable {
        enum Edge: String, Codable { case departure, arrival }
        var stay: UUID
        var edge: Edge
        var was: Date
        var now: Date
    }

    /// One way's loans, tied to its first and last instants: a departure goes back with the way's
    /// start, an arrival with its end, so they still go back once the way has been split.
    struct Record: Codable, Equatable {
        var start: Date
        var end: Date
        var taken: [Taken]
    }

    static let key = "drawnRoute.loans.v1"

    static func records(in defaults: UserDefaults = .standard) -> [Record] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Record].self, from: $0) } ?? []
    }

    private static func save(_ records: [Record], in defaults: UserDefaults) {
        // A few hundred at most: an old way is rarely deleted, and a lost loan only leaves a place a little short.
        defaults.set(try? JSONEncoder().encode(Array(records.suffix(300))), forKey: key)
    }

    /// Loans out of a backup, before the ones made here since.
    static func restore(_ kept: [Record], in defaults: UserDefaults = .standard) {
        let here = records(in: defaults)
        let new = kept.filter { !here.contains($0) }
        if !new.isEmpty { save(new + here, in: defaults) }
    }

    static func record(start: Date, end: Date, taken: [Taken], in defaults: UserDefaults = .standard) {
        guard !taken.isEmpty else { return }
        save(records(in: defaults) + [Record(start: start, end: end, taken: taken)], in: defaults)
    }

    /// Gives the places back what the deleted ways had taken from them. Call before deleting.
    static func giveBack(for chunks: [TrackChunk], stays: (UUID) -> Stay?, in defaults: UserDefaults = .standard) {
        let drawn = chunks.filter(DrawnRoute.isDrawn)
        guard !drawn.isEmpty else { return }
        let starts = Set(drawn.map(\.startDate)), ends = Set(drawn.map(\.endDate))
        var records = records(in: defaults)
        for index in records.indices {
            let start = records[index].start, end = records[index].end
            records[index].taken.removeAll { taken in
                let matches = taken.edge == .departure ? starts.contains(start) : ends.contains(end)
                guard matches else { return false }
                if let stay = stays(taken.stay) {
                    switch taken.edge {
                    case .departure:
                        if let left = stay.departure, abs(left.timeIntervalSince(taken.now)) < 1 { stay.departure = taken.was }
                    case .arrival:
                        if abs(stay.arrival.timeIntervalSince(taken.now)) < 1 { stay.arrival = taken.was }
                    }
                }
                return true
            }
        }
        save(records.filter { !$0.taken.isEmpty }, in: defaults)
    }

    /// Looks the places up in the store.
    static func giveBack(for chunks: [TrackChunk], in context: ModelContext) {
        giveBack(for: chunks, stays: { id in
            var descriptor = FetchDescriptor<Stay>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            return (try? context.fetch(descriptor))?.first
        })
    }
}
