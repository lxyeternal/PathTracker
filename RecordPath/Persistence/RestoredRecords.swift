import Foundation
import SwiftData

/// On a new phone a backup can be restored while iCloud is still on its way with the very same
/// records, and then each would be there twice. What a restore put in is remembered for a month;
/// after each sync, a restored record that iCloud has brought as well makes way for iCloud's.
enum RestoredRecords {
    struct Kept: Codable {
        var restored = Date()
        var ids: Set<String> = []
    }

    /// The record's address in the store. An identifier written out and read back is no longer
    /// equal to the one it was, so they are kept and compared by this.
    private static func address(_ id: PersistentIdentifier) -> String? {
        struct Coded: Decodable {
            struct Implementation: Decodable { let uriRepresentation: String }
            let implementation: Implementation
        }
        return (try? JSONEncoder().encode(id)).flatMap { try? JSONDecoder().decode(Coded.self, from: $0) }?.implementation.uriRepresentation
    }

    static let defaultFile = URL.applicationSupportDirectory.appending(path: "restored-records.json")
    private static let keep: TimeInterval = 30 * 86_400

    static func remember(_ ids: [PersistentIdentifier], in file: URL = defaultFile) {
        guard !ids.isEmpty else { return }
        let kept = Kept(ids: Set(ids.compactMap(address)).union(load(file)?.ids ?? []))
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(kept).write(to: file, options: .atomic)
    }

    static func forget(in file: URL = defaultFile) { try? FileManager.default.removeItem(at: file) }

    private static func load(_ file: URL) -> Kept? {
        guard let kept = (try? Data(contentsOf: file)).flatMap({ try? JSONDecoder().decode(Kept.self, from: $0) }) else { return nil }
        guard Date().timeIntervalSince(kept.restored) < keep else {
            forget(in: file)
            return nil
        }
        return kept
    }

    /// Restored records and the one from iCloud each of them is the same as.
    struct Doubles: Equatable {
        var stays: [PersistentIdentifier: PersistentIdentifier] = [:]
        var trips: [PersistentIdentifier: PersistentIdentifier] = [:]
        var photos: [PersistentIdentifier] = []
        var tracks: [PersistentIdentifier] = []
        var isEmpty: Bool { stays.isEmpty && trips.isEmpty && photos.isEmpty && tracks.isEmpty }
    }

    /// Looks for them in the background. Nothing to do, and next to no work, unless a backup was
    /// restored lately.
    static func doubles(in container: ModelContainer, file: URL = defaultFile) -> Doubles {
        guard let restored = load(file)?.ids else { return Doubles() }
        let context = ModelContext(container)
        /// Each restored record with a twin that wasn't restored, and that twin.
        func pairs<Key: Hashable>(_ records: [(key: Key, id: PersistentIdentifier)]) -> [PersistentIdentifier: PersistentIdentifier] {
            var pairs: [PersistentIdentifier: PersistentIdentifier] = [:]
            for same in Dictionary(grouping: records, by: \.key).values where same.count > 1 {
                let isRestored = same.map { address($0.id).map(restored.contains) ?? false }
                guard let other = isRestored.firstIndex(of: false) else { continue }
                for (record, was) in zip(same, isRestored) where was { pairs[record.id] = same[other].id }
            }
            return pairs
        }
        var stays = FetchDescriptor<Stay>(), trips = FetchDescriptor<Trip>(), photos = FetchDescriptor<TripPhoto>(), tracks = FetchDescriptor<TrackChunk>()
        stays.propertiesToFetch = [\.id]
        trips.propertiesToFetch = [\.id]
        photos.propertiesToFetch = [\.id]
        tracks.propertiesToFetch = [\.startDate, \.endDate, \.pointCount]
        var doubles = Doubles()
        doubles.stays = pairs(((try? context.fetch(stays)) ?? []).map { ($0.id, $0.persistentModelID) })
        doubles.trips = pairs(((try? context.fetch(trips)) ?? []).map { ($0.id, $0.persistentModelID) })
        doubles.photos = Array(pairs(((try? context.fetch(photos)) ?? []).map { ($0.id, $0.persistentModelID) }).keys)
        doubles.tracks = Array(pairs(((try? context.fetch(tracks)) ?? []).map {
            (SIMD3($0.startDate.timeIntervalSince1970, $0.endDate.timeIntervalSince1970, Double($0.pointCount)), $0.persistentModelID)
        }).keys)
        return doubles
    }

    /// Takes the restored ones out. Whatever was added to one since it was restored moves over.
    @MainActor
    static func remove(_ doubles: Doubles, in context: ModelContext) {
        guard !doubles.isEmpty else { return }
        PlaceSummaries.shared.forget(Set(doubles.stays.keys))
        let twins = Set(doubles.photos)
        for id in doubles.photos { (context.model(for: id) as? TripPhoto).map(context.delete) }
        for (id, other) in doubles.stays {
            guard let stay = context.model(for: id) as? Stay, let kept = context.model(for: other) as? Stay else { continue }
            for photo in stay.photos ?? [] where !twins.contains(photo.persistentModelID) { photo.stay = kept }
            kept.note = kept.note ?? stay.note
            kept.customName = kept.customName ?? stay.customName
            context.delete(stay)
        }
        for (id, other) in doubles.trips {
            guard let trip = context.model(for: id) as? Trip, let kept = context.model(for: other) as? Trip else { continue }
            for photo in trip.photos ?? [] where !twins.contains(photo.persistentModelID) { photo.trip = kept }
            if kept.notes.isEmpty { kept.notes = trip.notes }
            context.delete(trip)
        }
        for id in doubles.tracks { (context.model(for: id) as? TrackChunk).map(context.delete) }
        try? context.save()
        Diagnostics.record("restore doubles stays=\(doubles.stays.count) trips=\(doubles.trips.count) photos=\(doubles.photos.count) tracks=\(doubles.tracks.count)")
    }

    @MainActor private static var looking = false

    /// After iCloud has brought something in.
    @MainActor
    static func settle(in container: ModelContainer) {
        guard !looking, FileManager.default.fileExists(atPath: defaultFile.path) else { return }
        looking = true
        Task {
            defer { looking = false }
            // A first sync arrives in many parts: wait for a few of them.
            try? await Task.sleep(for: .seconds(5))
            let found = await Task.detached(priority: .utility) { doubles(in: container) }.value
            if !found.isEmpty {
                AppServices.shared.engine.persistNow()
                remove(found, in: container.mainContext)
                AppServices.shared.engine.reloadAfterDataChange(discardPending: false)
            }
        }
    }
}
