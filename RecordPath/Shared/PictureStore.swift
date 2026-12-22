import SwiftUI
import SwiftData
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
        let drawn = await draw()
        await Turns.shared.give()
        guard let drawn else { return nil }
        let image = await drawn.image.byPreparingForDisplay() ?? drawn.image
        let backdrop = MapBackdrop(image: image, lines: drawn.lines, pins: drawn.pins)
        keep(backdrop, for: key)
        Task.detached(priority: .utility) { write(backdrop, for: key) }
        return backdrop
    }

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

/// What the cards of the trip list say about each trip, worked out in the background and kept
/// for as long as the places stay as they are.
@MainActor
enum TripCards {
    struct Content {
        var cities: [CityGlow] = []
        var photos: [PHAsset] = []
        var photoCount = 0
    }

    private static var kept: [String: (revision: Int, content: Content)] = [:]

    static func key(_ trip: Trip) -> String {
        "\(trip.id)-\(trip.startDate.timeIntervalSince1970)-\(trip.endDate?.timeIntervalSince1970 ?? 0)"
    }

    static func ready(_ key: String) -> Content? { kept[key]?.content }

    /// Whether what is kept was told from the places as they are now.
    static func isCurrent(_ key: String) -> Bool { kept[key]?.revision == PlaceSummaries.shared.revision }

    static func keep(_ content: Content, for key: String) {
        if kept.count > 600 { kept.removeAll() }
        kept[key] = (PlaceSummaries.shared.revision, content)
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
}
