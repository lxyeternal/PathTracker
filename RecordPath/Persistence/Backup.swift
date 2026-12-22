import CoreLocation
import Foundation
import SwiftData

/// Everything the person has, in one file, and back out of it. Restoring only ever adds what is
/// missing: what is already on the phone stays as it is, so the same file can be restored twice,
/// or over records made since, without doubling or undoing anything.
enum Backup {
    // MARK: What is kept of each record

    struct TripFields: Codable, Equatable {
        var id: UUID, title: String, startDate: Date, endDate: Date?, notes: String, coverEmoji: String, activityRaw: String?

        init(_ trip: Trip) {
            (id, title, startDate, endDate) = (trip.id, trip.title, trip.startDate, trip.endDate)
            (notes, coverEmoji, activityRaw) = (trip.notes, trip.coverEmoji, trip.activityRaw)
        }

        func make() -> Trip {
            let trip = Trip(title: title, startDate: startDate)
            (trip.id, trip.endDate, trip.notes, trip.coverEmoji, trip.activityRaw) = (id, endDate, notes, coverEmoji, activityRaw)
            return trip
        }
    }

    struct StayFields: Codable, Equatable {
        var id: UUID, arrival: Date, departure: Date?, latitude: Double, longitude: Double, sampleCount: Int
        var placeName: String?, categoryRaw: String?, street: String?, city: String?, region: String?, country: String?, countryCode: String?
        var isLandmark: Bool, tagStateRaw: Int
        var customName: String?, note: String?, sourceRaw: String?, timeZoneID: String?

        init(_ stay: Stay) {
            (id, arrival, departure, latitude, longitude, sampleCount) = (stay.id, stay.arrival, stay.departure, stay.latitude, stay.longitude, stay.sampleCount)
            (placeName, categoryRaw, street, city) = (stay.placeName, stay.categoryRaw, stay.street, stay.city)
            (region, country, countryCode) = (stay.region, stay.country, stay.countryCode)
            (isLandmark, tagStateRaw) = (stay.isLandmark, stay.tagStateRaw)
            (customName, note, sourceRaw, timeZoneID) = (stay.customName, stay.note, stay.sourceRaw, stay.timeZoneID)
        }

        func make() -> Stay {
            let stay = Stay(arrival: arrival, coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
            (stay.id, stay.departure, stay.sampleCount) = (id, departure, sampleCount)
            (stay.placeName, stay.categoryRaw, stay.street, stay.city) = (placeName, categoryRaw, street, city)
            (stay.region, stay.country, stay.countryCode) = (region, country, countryCode)
            (stay.isLandmark, stay.tagStateRaw) = (isLandmark, tagStateRaw)
            (stay.customName, stay.note, stay.sourceRaw, stay.timeZoneID) = (customName, note, sourceRaw, timeZoneID)
            return stay
        }
    }

    struct PhotoFields: Codable, Equatable {
        var id: UUID, takenAt: Date, latitude: Double?, longitude: Double?, caption: String?, trip: UUID?, stay: UUID?

        init(_ photo: TripPhoto) {
            (id, takenAt, latitude, longitude, caption) = (photo.id, photo.takenAt, photo.latitude, photo.longitude, photo.caption)
            (trip, stay) = (photo.trip?.id, photo.stay?.id)
        }

        func make(image: Data) -> TripPhoto {
            let photo = TripPhoto(imageData: image, takenAt: takenAt, coordinate: nil)
            (photo.id, photo.latitude, photo.longitude, photo.caption) = (id, latitude, longitude, caption)
            return photo
        }
    }

    struct TrackFields: Codable, Equatable {
        var startDate: Date, endDate: Date, distance: Double, pointCount: Int
        var minLatitude: Double, maxLatitude: Double, minLongitude: Double, maxLongitude: Double
        var modeRaw: String, tripID: UUID?

        init(_ chunk: TrackChunk) {
            (startDate, endDate, distance, pointCount) = (chunk.startDate, chunk.endDate, chunk.distance, chunk.pointCount)
            (minLatitude, maxLatitude, minLongitude, maxLongitude) = (chunk.minLatitude, chunk.maxLatitude, chunk.minLongitude, chunk.maxLongitude)
            (modeRaw, tripID) = (chunk.modeRaw, chunk.tripID)
        }

        func make(points: Data?) -> TrackChunk {
            let chunk = TrackChunk(points: [], mode: .unknown, tripID: tripID)
            (chunk.startDate, chunk.endDate, chunk.distance, chunk.pointCount) = (startDate, endDate, distance, pointCount)
            (chunk.minLatitude, chunk.maxLatitude, chunk.minLongitude, chunk.maxLongitude) = (minLatitude, maxLatitude, minLongitude, maxLongitude)
            (chunk.modeRaw, chunk.pointsData) = (modeRaw, points)
            return chunk
        }
    }

    /// A photo added by hand to a must-see place: a file of its own, not in the database.
    struct MemoryFields: Codable, Equatable { var place: String, name: String }

    /// How far along, from 0 to 1.
    typealias Progress = @Sendable (Double) -> Void

    // MARK: Writing

    /// Writes the whole store to `url`. Off the main thread; save the main context first.
    static func write(_ container: ModelContainer, extras: Data, memories: [(fields: MemoryFields, file: URL)] = [],
                      to url: URL, app: String = "", now: Date = Date(), progress: Progress = { _ in }) throws -> BackupFile.Header {
        let context = ModelContext(container)
        let trips = try context.fetchIdentifiers(FetchDescriptor<Trip>()), stays = try context.fetchIdentifiers(FetchDescriptor<Stay>())
        let photos = try context.fetchIdentifiers(FetchDescriptor<TripPhoto>()), tracks = try context.fetchIdentifiers(FetchDescriptor<TrackChunk>())
        let header = BackupFile.Header(created: now, app: app, stays: stays.count, tracks: tracks.count, trips: trips.count, photos: photos.count)
        let total = Double(max(trips.count + stays.count + photos.count + tracks.count, 1))
        var done = 0

        let writer = try BackupFile.Writer(url: url)
        try writer.add(.header, header)
        /// A few at a time, each lot with a context of its own, so what has been written is let go.
        func each<T: PersistentModel>(_ ids: [PersistentIdentifier], _ type: T.Type, _ size: Int, _ write: (T) throws -> Void) throws {
            for from in stride(from: 0, to: ids.count, by: size) {
                try autoreleasepool {
                    let lot = Array(ids[from..<min(from + size, ids.count)])
                    let context = ModelContext(container)
                    for record in try context.fetch(FetchDescriptor<T>(predicate: #Predicate { lot.contains($0.persistentModelID) })) { try write(record) }
                    done += lot.count
                    progress(Double(done) / total)
                }
            }
        }
        // Trips and stays before the photos that belong to them.
        try each(trips, Trip.self, 200) { try writer.add(.trip, TripFields($0)) }
        try each(stays, Stay.self, 400) { try writer.add(.stay, StayFields($0)) }
        try each(photos, TripPhoto.self, 8) { photo in
            guard let image = photo.imageData else { return }
            try writer.add(.photo, PhotoFields(photo), blob: image)
        }
        try each(tracks, TrackChunk.self, 200) { try writer.add(.track, TrackFields($0), blob: $0.pointsData) }
        try writer.add(.extras, json: extras)
        for memory in memories {
            guard let image = try? Data(contentsOf: memory.file) else { continue }
            try writer.add(.memory, memory.fields, blob: image)
        }
        try writer.finish()
        return header
    }

    // MARK: Restoring

    struct Result: Equatable {
        var stays = 0, tracks = 0, trips = 0, photos = 0
        /// Trips in the file that are kept here under another id.
        var tripIDs: [UUID: UUID] = [:]

        var isEmpty: Bool { stays + tracks + trips + photos == 0 }
    }

    /// Puts what is missing back into the store. Off the main thread.
    /// `added` is told what was put in, lot by lot, to tell it from the same records should
    /// iCloud bring them as well.
    static func restore(_ file: BackupFile.Reader, into container: ModelContainer, added: ([PersistentIdentifier]) -> Void = { _ in },
                        progress: Progress = { _ in }) throws -> Result {
        var result = Result()
        let total = Double(max(file.pieces.count, 1))
        var done = 0

        /// Reads the pieces of one kind and puts in what `make` gives back, saving a lot at a time.
        func each<T: PersistentModel>(_ kind: BackupFile.Kind, _ size: Int, _ make: (BackupFile.Piece, ModelContext) throws -> [T]) throws -> Int {
            let pieces = file.pieces(kind)
            var count = 0
            for from in stride(from: 0, to: pieces.count, by: size) {
                try autoreleasepool {
                    let context = ModelContext(container)
                    context.autosaveEnabled = false
                    let lot = pieces[from..<min(from + size, pieces.count)]
                    var new: [T] = []
                    for piece in lot {
                        for record in try make(piece, context) {
                            context.insert(record)
                            new.append(record)
                        }
                    }
                    if !new.isEmpty {
                        try context.save()
                        added(new.map(\.persistentModelID))
                    }
                    count += new.count
                    done += lot.count
                    progress(Double(done) / total)
                }
            }
            return count
        }

        let context = ModelContext(container)

        // Trips. The same days collected into a trip on this phone are the same trip.
        let tripsHere = try context.fetch(FetchDescriptor<Trip>()).map(TripFields.init)
        let tripIDsHere = Set(tripsHere.map(\.id))
        result.trips = try each(.trip, 200) { piece, _ -> [Trip] in
            var trip = try file.fields(TripFields.self, of: piece)
            if tripIDsHere.contains(trip.id) { return [] }
            // One still open would have the app believe it is under way now.
            trip.endDate = trip.endDate ?? max(file.header.created, trip.startDate)
            if let same = tripsHere.first(where: { isSame($0, trip) }) {
                result.tripIDs[trip.id] = same.id
                return []
            }
            return [trip.make()]
        }

        // Places.
        let staysHere = try context.fetch(FetchDescriptor<Stay>()).map(StayFields.init)
        let known = KnownStays(staysHere)
        let arrivals = try (staysHere.map(\.arrival) + file.pieces(.stay).map { try file.fields(StayFields.self, of: $0).arrival }).sorted()
        var stayIDs: [UUID: UUID] = [:]
        result.stays = try each(.stay, 400) { piece, _ -> [Stay] in
            var stay = try file.fields(StayFields.self, of: piece)
            if known.ids.contains(stay.id) { return [] }
            if stay.departure == nil {
                // Still there when the backup was made; by now they have long left.
                let next = arrivals.first { $0 > stay.arrival } ?? .distantFuture
                stay.departure = max(min(next, file.header.created), stay.arrival)
            }
            if let same = known.same(as: stay) {
                stayIDs[stay.id] = same
                return []
            }
            return [stay.make()]
        }

        // Photos, with the trip or the visit they belong to.
        var idsOnly = FetchDescriptor<TripPhoto>()
        idsOnly.propertiesToFetch = [\.id]
        let photosHere = Set(try context.fetch(idsOnly).map(\.id))
        result.photos = try each(.photo, 8) { piece, context -> [TripPhoto] in
            let fields = try file.fields(PhotoFields.self, of: piece)
            guard !photosHere.contains(fields.id), let image = file.blob(of: piece) else { return [] }
            let trip = try fields.trip.flatMap { try trip(result.tripIDs[$0] ?? $0, in: context) }
            let stay = try fields.stay.flatMap { try stay(stayIDs[$0] ?? $0, in: context) }
            guard trip != nil || stay != nil else { return [] }
            let photo = fields.make(image: image)
            context.insert(photo)
            (photo.trip, photo.stay) = (trip, stay)
            return [photo]
        }

        // Tracks: only the time that isn't on record here yet.
        var dates = FetchDescriptor<TrackChunk>()
        dates.propertiesToFetch = [\.startDate, \.endDate]
        let recorded = Recorded(try context.fetch(dates).map { ($0.startDate, $0.endDate) })
        result.tracks = try each(.track, 200) { piece, _ -> [TrackChunk] in
            var fields = try file.fields(TrackFields.self, of: piece)
            if let trip = fields.tripID { fields.tripID = result.tripIDs[trip] ?? trip }
            guard recorded.touches(fields.startDate, fields.endDate) else { return [fields.make(points: file.blob(of: piece))] }
            guard !recorded.has(fields.startDate, fields.endDate), let blob = file.blob(of: piece) else { return [] }
            return recorded.missing(from: TrackCodec.decode(blob)).map {
                TrackChunk(points: $0, mode: MovementMode(rawValue: fields.modeRaw) ?? .unknown, tripID: fields.tripID)
            }
        }
        progress(1)
        return result
    }

    private static func isSame(_ a: TripFields, _ b: TripFields) -> Bool {
        guard a.activityRaw == b.activityRaw, let endA = a.endDate, let endB = b.endDate else { return false }
        return abs(a.startDate.timeIntervalSince(b.startDate)) < 60 && abs(endA.timeIntervalSince(endB)) < 60
    }

    private static func trip(_ id: UUID, in context: ModelContext) throws -> Trip? {
        var descriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private static func stay(_ id: UUID, in context: ModelContext) throws -> Stay? {
        var descriptor = FetchDescriptor<Stay>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// The visits already here, to find the one a visit in the file is the same as: at the same
    /// place at the same time, whatever its id. Two visits merged into one since the backup are
    /// both found in it, and don't come back beside it.
    struct KnownStays {
        let ids: Set<UUID>
        private let cells: [SIMD2<Int32>: [(id: UUID, from: Date, to: Date, latitude: Double, longitude: Double)]]
        private static let reach = 300.0

        init(_ stays: [StayFields]) {
            ids = Set(stays.map(\.id))
            cells = Dictionary(grouping: stays.map { ($0.id, $0.arrival, max($0.departure ?? .distantFuture, $0.arrival), $0.latitude, $0.longitude) }) {
                Self.cell($0.3, $0.4)
            }
        }

        private static func cell(_ latitude: Double, _ longitude: Double) -> SIMD2<Int32> {
            SIMD2(Int32((latitude * 100).rounded(.down)), Int32((longitude * 100).rounded(.down)))
        }

        func same(as stay: StayFields) -> UUID? {
            let from = stay.arrival, to = max(stay.departure ?? stay.arrival, stay.arrival)
            let here = CLLocation(latitude: stay.latitude, longitude: stay.longitude), cell = Self.cell(stay.latitude, stay.longitude)
            for x in Int32(-1)...1 {
                for y in Int32(-1)...1 {
                    let match = cells[cell &+ SIMD2(x, y)]?.first { other in
                        let overlaps = (other.from < to && from < other.to) || abs(other.from.timeIntervalSince(from)) < 1
                        return overlaps && CLLocation(latitude: other.latitude, longitude: other.longitude).distance(from: here) <= Self.reach
                    }
                    if let match { return match.id }
                }
            }
            return nil
        }
    }

    /// The time already on record as tracks, as spans that don't overlap, in order.
    struct Recorded {
        private var spans: [(from: Date, to: Date)] = []
        private let exact: Set<SIMD2<Int64>>

        init(_ tracks: [(Date, Date)]) {
            exact = Set(tracks.map { Self.key($0.0, $0.1) })
            for (from, to) in tracks.sorted(by: { $0.0 < $1.0 }) {
                if let last = spans.last, from <= last.to {
                    spans[spans.count - 1].to = max(last.to, to)
                } else {
                    spans.append((from, to))
                }
            }
        }

        private static func key(_ from: Date, _ to: Date) -> SIMD2<Int64> {
            SIMD2(Int64((from.timeIntervalSince1970 * 1000).rounded()), Int64((to.timeIntervalSince1970 * 1000).rounded()))
        }

        /// The very same stretch.
        func has(_ from: Date, _ to: Date) -> Bool { exact.contains(Self.key(from, to)) }

        /// The first span ending after `date`. Tracks of one journey share the instant they meet
        /// at, so only time strictly inside a span is on record.
        private func index(_ date: Date) -> Int {
            var low = 0, high = spans.count
            while low < high {
                let middle = (low + high) / 2
                if spans[middle].to <= date { low = middle + 1 } else { high = middle }
            }
            return low
        }

        func touches(_ from: Date, _ to: Date) -> Bool {
            let at = index(from)
            return at < spans.count && spans[at].from < to
        }

        /// The parts of a track over time that isn't on record. A scrap of under a minute, left
        /// where a track was cut or joined since, is not worth a journey of its own.
        func missing(from points: [TrackPoint]) -> [[TrackPoint]] {
            var parts: [[TrackPoint]] = [[]]
            for point in points {
                let at = index(point.timestamp)
                if at < spans.count, spans[at].from < point.timestamp {
                    if !(parts.last?.isEmpty ?? true) { parts.append([]) }
                } else {
                    parts[parts.count - 1].append(point)
                }
            }
            return parts.filter { part in
                guard part.count > 1, let first = part.first, let last = part.last else { return false }
                return last.timestamp.timeIntervalSince(first.timestamp) >= 60
            }
        }
    }
}
