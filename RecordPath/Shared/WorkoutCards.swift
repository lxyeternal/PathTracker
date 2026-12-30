import SwiftUI
import SwiftData
import CoreLocation

/// What a workout's card says of its tracks.
struct WorkoutFacts: Codable, Equatable, Sendable {
    var distance = 0.0
    /// Tells these tracks from any others: a route that was corrected, or came in from the Watch later, is drawn
    /// again. Empty when there is no track.
    var mark = ""
}

/// The workout cards, kept from the last time so the list opens whole: how far each went, where it was, and its route.
@MainActor
enum WorkoutCards {
    private static let keptFacts = KeptFile<[String: WorkoutFacts]>("workout-facts.json", empty: [:])
    private static let keptCities = KeptFile<[String: String]>("workout-cities.json", empty: [:])

    static func forgetAll() {
        keptFacts.remove()
        keptCities.remove()
    }

    // MARK: How far

    /// What was known last time, for the first frame.
    static var known: [UUID: WorkoutFacts] {
        Dictionary(uniqueKeysWithValues: keptFacts.value.compactMap { id, facts in UUID(uuidString: id).map { ($0, facts) } })
    }

    /// Every workout's tracks added up, read without their points.
    static func read(in container: ModelContainer) async -> [UUID: WorkoutFacts] {
        let facts = await Task.detached(priority: .userInitiated) { Self.facts(in: ModelContext(container)) }.value
        keptFacts.value = Dictionary(uniqueKeysWithValues: facts.map { ($0.key.uuidString, $0.value) })
        return facts
    }

    nonisolated static func facts(in context: ModelContext) -> [UUID: WorkoutFacts] {
        var tracks = FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.tripID != nil }, sortBy: [SortDescriptor(\.startDate)])
        tracks.propertiesToFetch = [\.tripID, \.distance, \.startDate, \.endDate, \.pointCount, \.modeRaw]
        var sums: [UUID: (distance: Double, hash: StableHash)] = [:]
        for track in (try? context.fetch(tracks)) ?? [] {
            guard let id = track.tripID else { continue }
            var sum = sums[id] ?? (0, StableHash())
            sum.distance += track.distance
            sum.hash.mix(track.startDate)
            sum.hash.mix(track.endDate)
            sum.hash.mix(track.distance)
            sum.hash.mix(UInt64(track.pointCount))
            sum.hash.mix(track.modeRaw)
            sums[id] = sum
        }
        return sums.mapValues { WorkoutFacts(distance: $0.distance, mark: String($0.hash.value, radix: 36)) }
    }

    // MARK: Where

    private static func cityKey(_ trip: UUID) -> String { "\(trip)|\(appLocalization)" }

    static func knownCity(of trip: UUID) -> String? { keptCities.value[cityKey(trip)] }

    /// The city of the nearest named place to where the workout began, if one is close by.
    static func city(of trip: UUID, in container: ModelContainer) async -> String? {
        if let known = knownCity(of: trip) { return known }
        let city = await Task.detached(priority: .userInitiated) { () -> String? in
            let context = ModelContext(container)
            let id: UUID? = trip
            var first = FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.tripID == id }, sortBy: [SortDescriptor(\.startDate)])
            first.propertiesToFetch = [\.minLatitude, \.maxLatitude, \.minLongitude, \.maxLongitude]
            first.fetchLimit = 1
            guard let chunk = try? context.fetch(first).first else { return nil }
            let latitude = (chunk.minLatitude + chunk.maxLatitude) / 2, longitude = (chunk.minLongitude + chunk.maxLongitude) / 2
            let south = latitude - 0.3, north = latitude + 0.3, west = longitude - 0.3, east = longitude + 0.3
            let near = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate {
                $0.city != nil && $0.latitude > south && $0.latitude < north && $0.longitude > west && $0.longitude < east
            }))) ?? []
            let here = CLLocation(latitude: latitude, longitude: longitude)
            return near.min { $0.location.distance(from: here) < $1.location.distance(from: here) }?.city
        }.value
        if let city { keptCities.value[cityKey(trip)] = city }
        return city
    }

    // MARK: The route

    static let mapHeight: CGFloat = 132

    static func routeKey(_ trip: UUID, mark: String, dark: Bool, size: CGSize) -> String {
        "workout-\(trip)-\(mark)-\(dark)-\(Int(size.width))x\(Int(size.height))"
    }

    /// The route on its map: at hand, on disk, or read and drawn now.
    static func route(of trip: UUID, mark: String, dark: Bool, size: CGSize, in container: ModelContainer) async -> UIImage? {
        guard !mark.isEmpty, size.width > 0, size.height > 0 else { return nil }
        let key = routeKey(trip, mark: mark, dark: dark, size: size)
        return await PictureStore.image(key) {
            let lines = await Task.detached(priority: .userInitiated) {
                let id: UUID? = trip
                let tracks = (try? ModelContext(container).fetch(FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.tripID == id },
                                                                                             sortBy: [SortDescriptor(\.startDate)]))) ?? []
                return tracks.filter { $0.mode != .flying }
                    .map { RouteImage.Line(coordinates: $0.points.simplified(tolerance: 20).map(\.coordinate), color: $0.mode.color) }
            }.value
            return await RouteImage.render(lines, size: size, dark: dark)
        }
    }
}
