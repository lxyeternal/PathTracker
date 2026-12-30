import SwiftUI
import SwiftData
import MapKit
import Photos

/// Map pictures drawn once and kept, in memory for the page at hand and on disk for the next
/// launch. A list of trips asks for one a card, and drawing each again every time the app
/// opened was most of what the list waited for.
enum PictureStore {
    private final class Kept {
        let backdrop: MapBackdrop
        init(_ backdrop: MapBackdrop) { self.backdrop = backdrop }
    }

    private static let memory: NSCache<NSString, Kept> = {
        let cache = NSCache<NSString, Kept>()
        cache.totalCostLimit = 90 * 1024 * 1024
        return cache
    }()
    private static let folder = URL.cachesDirectory.appending(path: "MapPictures", directoryHint: .isDirectory)

    /// The picture if it is at hand, without waiting: a card scrolled back to draws it at once.
    static func ready(_ key: String) -> MapBackdrop? { memory.object(forKey: key as NSString)?.backdrop }

    /// The picture for the key, from memory, from disk, or drawn now. Few are drawn at a time,
    /// and none for a card that has already left the screen.
    @MainActor
    static func picture(_ key: String, draw: () async -> MapBackdrop?) async -> MapBackdrop? {
        if let ready = ready(key) { return ready }
        if let stored = await Task.detached(priority: .userInitiated, operation: { read(key) }).value {
            keep(stored, for: key)
            return stored
        }
        guard await Turns.shared.take() else { return nil }
        // Someone else may have had it drawn while this one waited.
        if let ready = ready(key) {
            await Turns.shared.give()
            return ready
        }
        let drawn = await draw()
        await Turns.shared.give()
        guard let drawn else { return nil }
        let image = await drawn.image.byPreparingForDisplay() ?? drawn.image
        let backdrop = MapBackdrop(image: image, lines: drawn.lines, pins: drawn.pins)
        keep(backdrop, for: key)
        Task.detached(priority: .utility) { write(backdrop, for: key) }
        return backdrop
    }

    /// The same for a picture with nothing to mark on it.
    @MainActor
    static func image(_ key: String, draw: () async -> UIImage?) async -> UIImage? {
        await picture(labelled(key)) { await draw().map { MapBackdrop(image: $0, lines: [], pins: []) } }?.image
    }

    static func readyImage(_ key: String) -> UIImage? { ready(labelled(key))?.image }

    /// The names on a map are in the language the app was opened in; opened in another, it's drawn again.
    private static func labelled(_ key: String) -> String { "\(key)-\(labels)" }
    private static let labels = Bundle.main.preferredLocalizations.first ?? ""

    private static func keep(_ backdrop: MapBackdrop, for key: String) {
        let size = backdrop.image.size, scale = backdrop.image.scale
        memory.setObject(Kept(backdrop), forKey: key as NSString, cost: Int(size.width * scale * size.height * scale) * 4)
    }

    // MARK: On disk

    private struct Pins: Codable {
        let scale: Double
        let pins: [CGPoint]
    }

    private static func file(_ key: String) -> URL {
        var hash = StableHash()
        hash.mix(key)
        return folder.appending(path: String(hash.value, radix: 36))
    }

    static func read(_ key: String) -> MapBackdrop? {
        let file = file(key)
        guard let about = try? Data(contentsOf: file.appendingPathExtension("json")),
              let pins = try? JSONDecoder().decode(Pins.self, from: about),
              let data = try? Data(contentsOf: file.appendingPathExtension("jpg")),
              let image = UIImage(data: data, scale: pins.scale) else { return nil }
        return MapBackdrop(image: image.preparingForDisplay() ?? image, lines: [], pins: pins.pins)
    }

    static func write(_ backdrop: MapBackdrop, for key: String) {
        guard let data = backdrop.image.jpegData(compressionQuality: 0.92),
              let about = try? JSONEncoder().encode(Pins(scale: backdrop.image.scale, pins: backdrop.pins)) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = file(key)
        try? data.write(to: file.appendingPathExtension("jpg"), options: .atomic)
        try? about.write(to: file.appendingPathExtension("json"), options: .atomic)
    }

    static func remove(_ key: String) {
        for kind in ["jpg", "json"] { try? FileManager.default.removeItem(at: file(key).appendingPathExtension(kind)) }
    }

    /// They show where someone has been: deleted with the records they were drawn from.
    static func removeAll() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Keeps the folder to a size. The pictures drawn longest ago go first: one still wanted is drawn again.
    static func trim(to limit: Int = 150 * 1024 * 1024, in folder: URL = folder) {
        let about: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(about))) ?? []).compactMap { url in
            (try? url.resourceValues(forKeys: about)).map { (url: url, drawn: $0.contentModificationDate ?? .distantPast, size: $0.fileSize ?? 0) }
        }
        var over = files.reduce(0) { $0 + $1.size } - limit
        for file in files.sorted(by: { $0.drawn < $1.drawn }) where over > 0 {
            guard file.url.pathExtension == "jpg" else { continue }
            over -= file.size
            try? FileManager.default.removeItem(at: file.url)
            try? FileManager.default.removeItem(at: file.url.deletingPathExtension().appendingPathExtension("json"))
        }
    }

    /// Two maps are drawn at once; the rest wait their turn, and give it up when cancelled.
    private actor Turns {
        static let shared = Turns()
        private var free = 2
        private var waiting: [CheckedContinuation<Void, Never>] = []

        /// False when the asker has gone meanwhile; the turn is then passed on.
        func take() async -> Bool {
            if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
            guard !Task.isCancelled else { give(); return false }
            return true
        }

        func give() {
            if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() }
        }
    }
}

/// What the cards of the trip list say about each trip, worked out in the background and kept: in memory for as long
/// as the places stay as they are, and on disk so the list opens with whole cards the next time.
@MainActor
enum TripCards {
    struct Content {
        var cities: [CityGlow] = []
        var photos: [PHAsset] = []
        var photoCount = 0
    }

    /// The part of a card that is worth keeping for the next launch.
    struct Told: Codable, Equatable, Sendable {
        struct City: Codable, Equatable, Sendable {
            let name: String, latitude: Double, longitude: Double, radius: Double, days: Int, since: Date
        }

        let cities: [City]
        let photoCount: Int

        init(_ content: Content) {
            cities = content.cities.map {
                City(name: $0.name, latitude: $0.center.latitude, longitude: $0.center.longitude, radius: $0.radius, days: $0.days, since: $0.since)
            }
            photoCount = content.photoCount
        }

        var content: Content {
            Content(cities: cities.map {
                CityGlow(name: $0.name, center: CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude), radius: $0.radius, days: $0.days, since: $0.since)
            }, photoCount: photoCount)
        }
    }

    private static var kept: [String: (revision: Int, content: Content)] = [:]
    private static let told = KeptFile<[String: Told]>("trip-cards.json", empty: [:])

    static func key(_ trip: Trip) -> String {
        "\(trip.id)-\(trip.startDate.timeIntervalSince1970)-\(trip.endDate?.timeIntervalSince1970 ?? 0)"
    }

    /// Cities are named in the app's language.
    private static func named(_ key: String) -> String { "\(key)|\(appLocale.identifier)" }

    static func ready(_ key: String) -> Content? { kept[named(key)]?.content ?? told.value[named(key)]?.content }

    /// Whether what is kept was told from the places as they are now.
    static func isCurrent(_ key: String) -> Bool { kept[named(key)]?.revision == PlaceSummaries.shared.revision }

    static func keep(_ content: Content, for key: String) {
        if kept.count > 600 { kept.removeAll() }
        kept[named(key)] = (PlaceSummaries.shared.revision, content)
        if told.value.count > 600 { told.value = [:] }
        told.value[named(key)] = Told(content)
    }

    static func forgetAll() {
        kept.removeAll()
        told.remove()
    }

    /// The cities of a stretch of time, busiest first.
    static func cities(from start: Date, to end: Date, in container: ModelContainer) async -> [CityGlow] {
        await Task.detached(priority: .userInitiated) {
            let stays = (try? ModelContext(container).fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival >= start && $0.arrival < end }))) ?? []
            return CityGlow.glows(for: stays)
        }.value
    }

    /// Three photos to stand for a stretch of time, favourites first, and how many there are.
    static func photos(in interval: DateInterval) async -> (picked: [PHAsset], count: Int) {
        guard DayPhotos.canRead else { return ([], 0) }
        return await Task.detached(priority: .utility) {
            let found = DayPhotos.assets(in: interval)
            let favourites = found.filter(\.isFavorite)
            let pool = favourites.count >= 3 ? favourites : found
            let step = max(1, pool.count / 3)
            return (stride(from: 0, to: pool.count, by: step).prefix(3).map { pool[$0] }, found.count)
        }.value
    }

    // MARK: The map

    static let mapHeight: CGFloat = 150
    /// Cards run the width of the page.
    static var width: CGFloat { UIScreen.main.bounds.width - 32 }

    static func pictureKey(_ key: String, cities: [CityGlow], dark: Bool) -> String {
        // The pins are drawn in the cities' order, which changes as places are added or renamed.
        let places = cities.prefix(4).map { "\($0.center.latitude),\($0.center.longitude)" }.joined(separator: ";")
        return "\(key)-\(dark)-\(Int(width))-\(appLocale.identifier)-\(places)"
    }

    /// The map behind a card, with the busiest cities on it.
    static func picture(_ key: String, cities: [CityGlow], dark: Bool) async -> MapBackdrop? {
        let pins = Array(cities.prefix(4).map(\.center))
        guard let region = region(around: pins) else { return nil }
        return await PictureStore.picture(pictureKey(key, cities: cities, dark: dark)) {
            await MapBackdrop.render(region: region, size: CGSize(width: width, height: mapHeight), pins: pins, dark: dark)
        }
    }

    /// The cities with room around them; the right side is kept clear for the photos.
    private static func region(around coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        let lats = coordinates.map(\.latitude)
        guard let minLat = lats.min(), let maxLat = lats.max() else { return nil }
        // Longitudes wrap: San Francisco and Shanghai are closest across the Pacific.
        let lons = coordinates.map(\.longitude).sorted()
        var widest = lons[0] + 360 - lons[lons.count - 1], west = lons[0]
        for (a, b) in zip(lons, lons.dropFirst()) where b - a > widest {
            widest = b - a
            west = b
        }
        let covered = 360 - widest
        let lonSpan = max(covered * (covered > 60 ? 1.6 : 2.0), 0.35)
        let latSpan = max((maxLat - minLat) * 2.4, lonSpan * 0.45)
        // Shifted right and down so the date badge in the top left covers nothing.
        var centerLon = west + covered / 2 - lonSpan * 0.1
        if centerLon > 180 { centerLon -= 360 }
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2 + latSpan * 0.06,
                                                                 longitude: centerLon),
                                  span: MKCoordinateSpan(latitudeDelta: min(latSpan, 120), longitudeDelta: min(lonSpan, 300)))
    }

    // MARK: Before the page is opened

    /// The cards at the top of the trip page, trips and workouts, read back shortly after the app has opened: the page
    /// is then whole in its first frame. The rest are read as they are scrolled to.
    static func warm(in context: ModelContext) async {
        var latest = FetchDescriptor<Trip>(predicate: #Predicate { $0.endDate != nil && $0.activityRaw == nil }, sortBy: [SortDescriptor(\.startDate, order: .reverse)])
        latest.fetchLimit = 4
        // Read out of each trip first: one may be deleted while the others are looked up.
        let trips = ((try? context.fetch(latest)) ?? []).map { (key: key($0), interval: $0.interval, end: $0.endDate ?? Date(), posted: ($0.photos ?? []).count) }
        for (key, interval, end, posted) in trips {
            guard !Task.isCancelled else { return }
            var content = ready(key) ?? Content()
            if !isCurrent(key) { content.cities = await cities(from: interval.start, to: end, in: context.container) }
            _ = await picture(key, cities: content.cities, dark: true)
            let photos = await photos(in: interval)
            (content.photos, content.photoCount) = (photos.picked, max(posted, photos.count))
            keep(content, for: key)
        }

        let facts = await WorkoutCards.read(in: context.container)
        var workouts = FetchDescriptor<Trip>(predicate: #Predicate { $0.endDate != nil && $0.activityRaw != nil }, sortBy: [SortDescriptor(\.startDate, order: .reverse)])
        workouts.fetchLimit = 4
        for (id, hasPhoto) in ((try? context.fetch(workouts)) ?? []).map({ ($0.id, $0.photos?.isEmpty == false) }) {
            guard !Task.isCancelled else { return }
            _ = await WorkoutCards.city(of: id, in: context.container)
            guard !hasPhoto, let mark = facts[id]?.mark else { continue }
            _ = await WorkoutCards.route(of: id, mark: mark, dark: true, size: CGSize(width: width, height: WorkoutCards.mapHeight), in: context.container)
        }
    }
}
