import CoreLocation
import Foundation
import SwiftData
import Testing
@testable import RecordPath

/// A backup holds everything, comes back the same, and never doubles or undoes what is there.
@MainActor
struct BackupTests {
    private let start = Date(timeIntervalSince1970: 1_780_000_000.125)

    private func container(onDisk url: URL? = nil) throws -> ModelContainer {
        let configuration = url.map { ModelConfiguration(schema: PersistenceController.schema, url: $0, cloudKitDatabase: .none) }
            ?? ModelConfiguration("Backup-\(UUID().uuidString)", schema: PersistenceController.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: PersistenceController.schema, configurations: configuration)
    }

    private func file() -> URL { URL.temporaryDirectory.appending(path: "backup-\(UUID().uuidString).waytrace") }

    private func points(_ from: Double, _ count: Int = 21, step: Double = 60) -> [TrackPoint] {
        (0..<count).map { TrackPoint(latitude: 31.2 + Double($0) * 0.001, longitude: 121.4, altitude: 5, speed: 1.4, accuracy: 8,
                                     timestamp: start.addingTimeInterval(from + Double($0) * step)) }
    }

    private func stay(_ from: Double, _ to: Double?, latitude: Double = 31.2) -> Stay {
        let stay = Stay(arrival: start.addingTimeInterval(from), coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: 121.4))
        stay.departure = to.map { start.addingTimeInterval($0) }
        return stay
    }

    private func write(_ container: ModelContainer, extras: Data = Data("{}".utf8), now: Date? = nil) throws -> BackupFile.Reader {
        try container.mainContext.save()
        let url = file()
        _ = try Backup.write(container, extras: extras, to: url, now: now ?? start.addingTimeInterval(86_400))
        return try BackupFile.Reader(url: url)
    }

    private func all<T: PersistentModel>(_ type: T.Type, _ container: ModelContainer) throws -> [T] {
        try ModelContext(container).fetch(FetchDescriptor<T>())
    }

    // MARK: There and back

    @Test func everythingComesBackTheSame() throws {
        let from = try container(), context = from.mainContext
        let trip = Trip(title: "日本 7 日", startDate: start)
        (trip.endDate, trip.notes, trip.coverEmoji, trip.activityRaw) = (start.addingTimeInterval(9000), "第一次\n“京都”", "🍁", "hiking")
        let visit = stay(100, 4000)
        (visit.placeName, visit.categoryRaw, visit.street, visit.city, visit.region) = ("清水寺", "landmark", "清水1丁目", "京都", "京都府")
        (visit.country, visit.countryCode, visit.isLandmark, visit.tagState) = ("日本", "JP", true, .tagged)
        (visit.customName, visit.note, visit.sourceRaw, visit.timeZoneID, visit.sampleCount) = ("老地方", "下雨了", "manual", "Asia/Tokyo", 42)
        let ofTrip = TripPhoto(imageData: Data((0..<5000).map { UInt8($0 % 251) }), takenAt: start, coordinate: CLLocationCoordinate2D(latitude: 35, longitude: 135))
        ofTrip.caption = "红叶"
        let ofVisit = TripPhoto(imageData: Data([1, 2, 3]), takenAt: start, coordinate: nil)
        let track = TrackChunk(points: points(0), mode: .train, tripID: trip.id)
        track.distance = 1234.5
        context.insert(trip); context.insert(visit); context.insert(ofTrip); context.insert(ofVisit); context.insert(track)
        (ofTrip.trip, ofVisit.stay) = (trip, visit)

        let backup = try write(from)
        #expect(backup.header.stays == 1 && backup.header.tracks == 1 && backup.header.trips == 1 && backup.header.photos == 2)
        let to = try container()
        let result = try Backup.restore(backup, into: to)
        #expect(result == Backup.Result(stays: 1, tracks: 1, trips: 1, photos: 2))

        #expect(try all(Trip.self, to).map(Backup.TripFields.init) == [Backup.TripFields(trip)])
        #expect(try all(Stay.self, to).map(Backup.StayFields.init) == [Backup.StayFields(visit)])
        let tracks = try all(TrackChunk.self, to)
        #expect(tracks.map(Backup.TrackFields.init) == [Backup.TrackFields(track)])
        #expect(tracks.first?.pointsData == track.pointsData)
        let photos = try all(TripPhoto.self, to).sorted { $0.caption ?? "" > $1.caption ?? "" }
        #expect(photos.map(Backup.PhotoFields.init) == [Backup.PhotoFields(ofTrip), Backup.PhotoFields(ofVisit)])
        #expect(photos.map(\.imageData) == [ofTrip.imageData, ofVisit.imageData])
    }

    /// A field added to a record later has to be added to the backup too.
    @Test func everyStoredFieldIsKept() throws {
        let trip = Trip(title: "a"), visit = stay(0, 1), photo = TripPhoto(imageData: Data([1]), takenAt: start, coordinate: nil)
        let track = TrackChunk(points: points(0, 2), mode: .walking, tripID: nil)
        func names(_ value: Any) -> Set<String> { Set(Mirror(reflecting: value).children.compactMap(\.label)) }
        let kept = ["Trip": names(Backup.TripFields(trip)), "Stay": names(Backup.StayFields(visit)),
                    "TripPhoto": names(Backup.PhotoFields(photo)).union(["imageData"]), "TrackChunk": names(Backup.TrackFields(track)).union(["pointsData"])]
        #expect(PersistenceController.schema.entities.count == kept.count)
        for entity in PersistenceController.schema.entities {
            let stored = Set(entity.properties.map(\.name)).subtracting(["photos"])
            #expect(stored == kept[entity.name], "\(entity.name)")
        }
    }

    // MARK: On top of what is there

    @Test func restoringTwiceOrInPlaceAddsNothing() throws {
        let from = try container(), context = from.mainContext
        let trip = Trip(title: "a", startDate: start)
        trip.endDate = start.addingTimeInterval(5000)
        context.insert(trip); context.insert(stay(0, 500)); context.insert(stay(900, nil))
        // Tracks of one journey share the instant they meet at.
        context.insert(TrackChunk(points: points(0), mode: .walking, tripID: nil))
        context.insert(TrackChunk(points: points(1200), mode: .cycling, tripID: nil))
        let backup = try write(from)
        #expect(try Backup.restore(backup, into: from).isEmpty)
        let to = try container()
        #expect(try Backup.restore(backup, into: to) == Backup.Result(stays: 2, tracks: 2, trips: 1))
        #expect(try Backup.restore(backup, into: to).isEmpty)
        #expect(try all(TrackChunk.self, to).count == 2)
    }

    @Test func changesMadeSinceAreKept() throws {
        let from = try container(), context = from.mainContext
        let first = stay(0, 1000), second = stay(1000, 2000), deleted = stay(5000, 6000, latitude: 31.5)
        for visit in [first, second, deleted] { context.insert(visit) }
        let photo = TripPhoto(imageData: Data([7]), takenAt: start, coordinate: nil)
        context.insert(photo)
        photo.stay = second
        let backup = try write(from)
        // Merged into one, renamed; one deleted.
        first.departure = second.departure
        first.customName = "新名字"
        context.delete(second); context.delete(deleted)
        try context.save()
        let result = try Backup.restore(backup, into: from)
        // The merged one isn't back beside it, and its photo is with the visit it became.
        #expect(result.stays == 1 && result.photos == 1)
        let stays = try all(Stay.self, from).sorted { $0.arrival < $1.arrival }
        #expect(stays.map(\.id) == [first.id, deleted.id])
        #expect(stays.first?.customName == "新名字" && stays.first?.photos?.count == 1)
    }

    @Test func onlyTheMissingTimeOfATrackComesBack() throws {
        let from = try container()
        from.mainContext.insert(TrackChunk(points: points(0, 61), mode: .walking, tripID: nil))
        let backup = try write(from)
        // Here, twenty minutes in the middle are on record, cut differently.
        let to = try container()
        to.mainContext.insert(TrackChunk(points: points(1200, 21), mode: .running, tripID: nil))
        try to.mainContext.save()
        #expect(try Backup.restore(backup, into: to).tracks == 2)
        let spans = try all(TrackChunk.self, to).sorted { $0.startDate < $1.startDate }.map { [$0.startDate.timeIntervalSince(start), $0.endDate.timeIntervalSince(start)] }
        #expect(spans == [[0, 1200], [1200, 2400], [2400, 3600]])
        #expect(try Backup.restore(backup, into: to).isEmpty)
    }

    @Test func aDeletedTrackBetweenOthersComesBack() throws {
        let from = try container(), context = from.mainContext
        let tracks = [0.0, 1200, 2400].map { TrackChunk(points: points($0), mode: .walking, tripID: nil) }
        tracks.forEach(context.insert)
        let backup = try write(from)
        context.delete(tracks[1])
        try context.save()
        #expect(try Backup.restore(backup, into: from).tracks == 1)
        #expect(try all(TrackChunk.self, from).map(\.startDate).sorted() == tracks.map(\.startDate))
    }

    @Test func nothingIsStillUnderWayAfterwards() throws {
        let from = try container(), context = from.mainContext
        context.insert(stay(0, nil))
        context.insert(Trip(title: "a", startDate: start))
        let made = start.addingTimeInterval(7200)
        let backup = try write(from, now: made)
        let to = try container()
        // Recorded on the new phone before the backup was made: the old visit ends there.
        to.mainContext.insert(stay(3600, nil, latitude: 31.9))
        try to.mainContext.save()
        _ = try Backup.restore(backup, into: to)
        #expect(try all(Trip.self, to).first?.endDate == made)
        let stays = try all(Stay.self, to).sorted { $0.arrival < $1.arrival }
        #expect(stays.first?.departure == start.addingTimeInterval(3600))
        #expect(stays.last?.departure == nil)
    }

    @Test func aTripCollectedAgainIsTheSameTrip() throws {
        let from = try container(), to = try container()
        var trips: [Trip] = []
        for store in [from, to] {
            let trip = Trip(title: "a", startDate: start)
            trip.endDate = start.addingTimeInterval(5000)
            store.mainContext.insert(trip)
            trips.append(trip)
        }
        let photo = TripPhoto(imageData: Data([7]), takenAt: start, coordinate: nil)
        from.mainContext.insert(photo)
        photo.trip = trips[0]
        from.mainContext.insert(TrackChunk(points: points(0), mode: .walking, tripID: trips[0].id))
        try to.mainContext.save()
        let result = try Backup.restore(write(from), into: to)
        #expect(result.trips == 0 && result.photos == 1 && result.tripIDs == [trips[0].id: trips[1].id])
        #expect(try all(TripPhoto.self, to).first?.trip?.id == trips[1].id)
        #expect(try all(TrackChunk.self, to).first?.tripID == trips[1].id)
    }

    // MARK: Files that aren't right

    @Test func damagedFilesAreTurnedDown() throws {
        let from = try container()
        for hour in 0..<50 { from.mainContext.insert(stay(Double(hour) * 3600, Double(hour) * 3600 + 600)) }
        try from.mainContext.save()
        let url = file()
        _ = try Backup.write(from, extras: Data("{}".utf8), to: url)
        let whole = try Data(contentsOf: url)
        func failure(_ data: Data) throws -> BackupFile.Failure? {
            let url = file()
            try data.write(to: url)
            do { _ = try BackupFile.Reader(url: url); return nil } catch { return error as? BackupFile.Failure }
        }
        #expect(try failure(whole) == nil)
        for length in [11, 40, whole.count / 2, whole.count - 1] { #expect(try failure(whole.prefix(length)) == .damaged, "\(length)") }
        for at in [12, 200, whole.count / 2, whole.count - 5] {
            var bad = whole
            bad[at] ^= 0x10
            #expect(try failure(bad) == .damaged, "\(at)")
        }
        var newer = whole
        newer[8] = 9
        #expect(try failure(newer) == .tooNew)
        #expect(try failure(Data()) == .notABackup)
        #expect(try failure(Data("<?xml version=\"1.0\"?><gpx></gpx>".utf8)) == .notABackup)
    }

    @Test func photoNamesCannotLeadOutOfTheirFolder() {
        for fields in [Backup.MemoryFields(place: "..", name: "a.jpg"), .init(place: "a/b", name: "a.jpg"), .init(place: "a", name: "../a.jpg"),
                       .init(place: "", name: "a.jpg"), .init(place: "a", name: "a.sqlite")] {
            #expect(!MustSeeMemories.restore(fields, image: Data([1])))
        }
    }

    // MARK: What isn't in the database

    @Test func oneUnreadablePartDoesNotTakeTheRest() throws {
        var extras = BackupExtras()
        extras.documents = [TravelDocument(kind: .visa, country: "JP", number: "X1", issued: start, expires: start.addingTimeInterval(1e7))]
        extras.zones = [PrivacyZone(name: "家", latitude: 31, longitude: 121)]
        extras.homes = [Home(name: "老家", latitude: 30.8, longitude: 106.1, city: "南充", countryCode: "CN")]
        extras.mustSeeDates = ["west-lake": start]
        extras.visitMinutes = 15
        let data = try BackupFile.encoder.encode(extras)
        let back = try BackupFile.decoder.decode(BackupExtras.self, from: data)
        #expect(back.documents == extras.documents && back.zones == extras.zones && back.homes == extras.homes)
        #expect(back.mustSeeDates == extras.mustSeeDates && back.visitMinutes == 15 && back.wishes == nil)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["documents"] = [["kind": "somethingNew"]]
        let partly = try BackupFile.decoder.decode(BackupExtras.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(partly.documents == nil && partly.zones == extras.zones)
    }

    // MARK: iCloud bringing the same records

    @Test func whatICloudBringsAsWellIsKeptOnce() throws {
        let from = try container(), context = from.mainContext
        let visit = stay(0, 1000), trip = Trip(title: "a", startDate: start)
        trip.endDate = start.addingTimeInterval(5000)
        let photo = TripPhoto(imageData: Data([7]), takenAt: start, coordinate: nil)
        context.insert(visit); context.insert(trip); context.insert(photo)
        context.insert(stay(9000, 9900))
        context.insert(TrackChunk(points: points(0), mode: .walking, tripID: nil))
        photo.stay = visit
        let backup = try write(from)

        let to = try container(), list = file()
        defer { RestoredRecords.forget(in: list) }
        _ = try Backup.restore(backup, into: to, added: { RestoredRecords.remember($0, in: list) })
        #expect(RestoredRecords.doubles(in: to, file: list).isEmpty)
        // Written on after restoring; then iCloud brings all but the second visit.
        let main = to.mainContext, visitID = visit.id
        let restored = try #require(main.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.id == visitID })).first)
        restored.note = "补一句"
        let added = TripPhoto(imageData: Data([8]), takenAt: start, coordinate: nil)
        main.insert(added)
        added.stay = restored
        let cloudVisit = Backup.StayFields(visit).make(), cloudTrip = Backup.TripFields(trip).make()
        let cloudPhoto = Backup.PhotoFields(photo).make(image: Data([7]))
        main.insert(cloudVisit); main.insert(cloudTrip); main.insert(cloudPhoto)
        cloudPhoto.stay = cloudVisit
        main.insert(TrackChunk(points: points(0), mode: .walking, tripID: nil))
        try main.save()

        let doubles = RestoredRecords.doubles(in: to, file: list)
        #expect(doubles.stays.count == 1 && doubles.trips.count == 1 && doubles.photos.count == 1 && doubles.tracks.count == 1)
        RestoredRecords.remove(doubles, in: main)
        #expect(try all(Stay.self, to).count == 2)
        #expect(try all(Trip.self, to).count == 1 && all(TrackChunk.self, to).count == 1)
        let left = try #require(ModelContext(to).fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.id == visitID })).first)
        #expect(left.persistentModelID == cloudVisit.persistentModelID && left.note == "补一句")
        #expect(Set((left.photos ?? []).compactMap(\.imageData)) == [Data([7]), Data([8])])
        #expect(RestoredRecords.doubles(in: to, file: list).isEmpty)
    }

    // MARK: Years of records

    @Test func yearsOfRecordsTakeSeconds() async throws {
        let folder = URL.temporaryDirectory.appending(path: "years-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let from = try container(onDisk: folder.appending(path: "from.store")), to = try container(onDisk: folder.appending(path: "to.store"))
        let context = ModelContext(from), blob = TrackCodec.encode(points(0, 200, step: 5))
        for index in 0..<8000 {
            context.insert(stay(Double(index) * 7200, Double(index) * 7200 + 3000, latitude: 31 + Double(index % 40) * 0.01))
            let track = TrackChunk(points: points(Double(index) * 7200 + 3000, 2, step: 1000), mode: .walking, tripID: nil)
            track.pointsData = blob
            context.insert(track)
        }
        for index in 0..<40 {
            let photo = TripPhoto(imageData: Data(repeating: UInt8(index), count: 500_000), takenAt: start, coordinate: nil), visit = stay(-Double(index + 1) * 7200, -Double(index + 1) * 7200 + 60)
            context.insert(photo); context.insert(visit)
            photo.stay = visit
        }
        try context.save()
        let url = folder.appending(path: "years.waytrace"), clock = ContinuousClock()
        var file: BackupFile.Reader?, first: Backup.Result?, second: Backup.Result?
        let writing = try clock.measure { _ = try Backup.write(from, extras: Data("{}".utf8), to: url) }
        let checking = try clock.measure { file = try BackupFile.Reader(url: url) }
        let backup = try #require(file)
        let restoring = try clock.measure { first = try Backup.restore(backup, into: to) }
        let again = try clock.measure { second = try Backup.restore(backup, into: to) }
        print("BACKUP TIMES write=\(writing) check=\(checking) restore=\(restoring) again=\(again) bytes=\((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)")
        #expect(first == Backup.Result(stays: 8040, tracks: 8000, photos: 40))
        #expect(second?.isEmpty == true)
        #expect(writing < .seconds(30) && restoring < .seconds(40) && again < .seconds(20))
    }
}
