import CoreLocation
import Foundation
import SwiftData
import Testing
import UIKit
@testable import RecordPath

/// The pages stay quick by not working things out again; these see that what they keep is
/// still told anew when something behind it changes, and comes out the same as before.
@MainActor
struct SmoothnessTests {
    private func container() throws -> ModelContainer {
        try ModelContainer(for: TrackChunk.self, Stay.self, Trip.self, TripPhoto.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    private let start = Date(timeIntervalSince1970: 1_780_000_000)

    private func chunk(_ hours: Double, length: Int = 20, mode: MovementMode = .walking) -> TrackChunk {
        TrackChunk(points: (0..<length).map { step in
            TrackPoint(latitude: 31.2 + Double(step) * 0.001, longitude: 121.4, altitude: 5, speed: 1.4, accuracy: 8,
                       timestamp: start.addingTimeInterval(hours * 3600 + Double(step) * 60))
        }, mode: mode, tripID: nil)
    }

    private func stay(_ days: Double, latitude: Double = 31.2, city: String = "上海", code: String = "CN") -> Stay {
        let stay = Stay(arrival: start.addingTimeInterval(days * 86_400), coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: 121.4))
        stay.departure = stay.arrival.addingTimeInterval(3600)
        (stay.city, stay.country, stay.countryCode) = (city, "中国", code)
        stay.tagState = .tagged
        return stay
    }

    // MARK: The roads

    @Test func roadsAreNotBuiltAgainForAHandDrawnRoute() throws {
        let container = try container(), context = container.mainContext
        let cache = URL.temporaryDirectory.appending(path: "atlas-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cache) }
        context.insert(chunk(0))
        context.insert(chunk(2))
        DrawnRoute.add(DrawnRoute.straight(from: CLLocationCoordinate2D(latitude: 31.2, longitude: 121.4), to: CLLocationCoordinate2D(latitude: 31.21, longitude: 121.42)),
                       start: start.addingTimeInterval(5 * 3600), end: start.addingTimeInterval(6 * 3600), mode: .walking, in: context)
        try context.save()
        let first = try #require(RouteAtlas.build(container: container, known: nil, cache: cache))
        #expect(!first.lines.isEmpty)
        #expect(RouteAtlas.build(container: container, known: first, cache: cache) == nil)
    }

    @Test func roadsNoticeWhatIsAddedChangedAndDeleted() throws {
        let container = try container(), context = container.mainContext
        let cache = URL.temporaryDirectory.appending(path: "atlas-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cache) }
        let old = chunk(0)
        context.insert(old)
        try context.save()
        var known = try #require(RouteAtlas.build(container: container, known: nil, cache: cache))
        #expect(known.lines.count == 1)

        let later = chunk(3)
        context.insert(later)
        try context.save()
        known = try #require(RouteAtlas.build(container: container, known: known, cache: cache))
        #expect(known.lines.count == 2)

        // One from before the newest, as an import or another device brings.
        context.insert(chunk(-30))
        try context.save()
        known = try #require(RouteAtlas.build(container: container, known: known, cache: cache))
        #expect(known.lines.count == 3)

        later.modeRaw = MovementMode.cycling.rawValue
        try context.save()
        known = try #require(RouteAtlas.build(container: container, known: known, cache: cache))
        #expect(known.lines.contains { $0.mode == .cycling })

        context.delete(old)
        try context.save()
        known = try #require(RouteAtlas.build(container: container, known: known, cache: cache))
        #expect(known.lines.count == 2)
    }

    // MARK: The places

    @Test func summariesTellAChangedPlaceFromTheSameOnes() {
        let places = [stay(2), stay(1), stay(0)]
        let now = start.addingTimeInterval(5 * 86_400)
        let before = PlaceSummaries.print(of: places, now: now)
        #expect(PlaceSummaries.print(of: places, now: now) == before)
        for change in [{ (s: Stay) in s.city = "苏州" }, { $0.customName = "家" }, { $0.departure = nil }, { $0.isLandmark.toggle() }, { $0.latitude += 0.01 }] {
            let changed = [stay(2), stay(1), stay(0)]
            let same = PlaceSummaries.print(of: changed, now: now)
            change(changed[1])
            #expect(PlaceSummaries.print(of: changed, now: now) != same)
        }
        #expect(PlaceSummaries.print(of: Array(places.dropLast()), now: now) != before)
    }

    @Test func reunionsReadFromDigestsAreTheSame() {
        let visits = [stay(500), stay(498, latitude: 31.5), stay(3), stay(0)]
        let digests = visits.map { PlaceDigest($0, cityNames: CityNames.canonical(for: visits)) }
        for visit in visits {
            let others = visits.filter { $0.id != visit.id && $0.tagState == .tagged }
            #expect(StayMoment.of(visit, marks: digests, firsts: []) == StayMoment.of(visit, stays: others, firsts: []))
        }
        #expect(StayMoment.of(visits[0], marks: digests, firsts: []) != nil)
    }

    // MARK: What is remembered

    @Test func globeWritesItsCitiesOnlyWhenTheyChange() throws {
        let name = "globe-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var writes = 0
        let watch = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: nil) { _ in writes += 1 }
        defer { NotificationCenter.default.removeObserver(watch) }
        GlobeMemory.save(["CN|上海"], to: defaults)
        let first = writes
        #expect(first > 0)
        // Each write has every page draw itself again, the globe too: the same cities, no write.
        GlobeMemory.save(["CN|上海"], to: defaults)
        #expect(writes == first)
        GlobeMemory.save(["CN|上海", "JP|东京"], to: defaults)
        #expect(writes > first)
    }

    @Test func mapPicturesComeBackFromDisk() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 50), format: format).image { $0.fill(CGRect(x: 0, y: 0, width: 60, height: 50)) }
        let key = "test-\(UUID().uuidString)"
        #expect(PictureStore.read(key) == nil)
        PictureStore.write(MapBackdrop(image: image, lines: [], pins: [CGPoint(x: 0.25, y: 0.5)]), for: key)
        let back = try #require(PictureStore.read(key))
        #expect(back.pins == [CGPoint(x: 0.25, y: 0.5)])
        #expect(back.image.size == image.size)
        #expect(back.image.scale == 3)
        PictureStore.remove(key)
        #expect(PictureStore.read(key) == nil)
    }

    @Test func tripCardCitiesMatchThePlaces() async throws {
        let container = try container(), context = container.mainContext
        let visits = [stay(0), stay(1), stay(2, latitude: 30.25, city: "杭州"), stay(40, latitude: 39.9, city: "北京")]
        visits.forEach(context.insert)
        try context.save()
        let end = start.addingTimeInterval(10 * 86_400)
        let cities = await TripCards.cities(from: start, to: end, in: container)
        #expect(cities.map(\.name) == CityGlow.glows(for: Array(visits.prefix(3))).map(\.name))
        #expect(Set(cities.map(\.name)) == ["上海", "杭州"])
        // Kept on disk and read back, a card names the same cities in the same spots.
        let told = try JSONDecoder().decode(TripCards.Told.self, from: JSONEncoder().encode(TripCards.Told(.init(cities: cities, photoCount: 12))))
        #expect(told.content.photoCount == 12)
        #expect(told.content.cities.map(\.name) == cities.map(\.name))
        #expect(told.content.cities.map(\.center.latitude) == cities.map(\.center.latitude))
        #expect(told.content.cities.map(\.days) == cities.map(\.days))
    }

    // MARK: What the pages open with

    private func folder() throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: "kept-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func whatAPageSaidLastTimeComesBack() async throws {
        let folder = try folder(), file = folder.appending(path: "said.json")
        defer { try? FileManager.default.removeItem(at: folder) }
        func kept() -> KeptFile<[String: Double]> { KeptFile("said.json", empty: [:], in: folder) }
        let first = kept()
        #expect(first.value.isEmpty)
        first.value["world"] = 1_203
        first.value["china"] = 1_150
        // Written once, a moment later.
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: file.path) { try await Task.sleep(for: .milliseconds(100)) }
        #expect(kept().value == ["world": 1_203, "china": 1_150])
        first.remove()
        #expect(first.value.isEmpty && !FileManager.default.fileExists(atPath: file.path))
        // A file cut short is no reason to stop: the page starts from nothing.
        try Data("{\"world\":".utf8).write(to: file)
        #expect(kept().value.isEmpty)
    }

    @Test func workoutFactsNoticeACorrectedTrack() throws {
        let container = try container(), context = container.mainContext
        let run = UUID(), ride = UUID()
        for (hours, id) in [(0.0, run), (1, run), (5, ride)] {
            let track = chunk(hours)
            track.tripID = id
            context.insert(track)
        }
        context.insert(chunk(9))
        try context.save()
        let facts = WorkoutCards.facts(in: ModelContext(container))
        #expect(Set(facts.keys) == [run, ride])
        let whole = TrackPoint.distance(of: chunk(0).points)
        #expect(abs((facts[run]?.distance ?? 0) - 2 * whole) < 0.01)
        #expect(facts[run]?.mark != facts[ride]?.mark && facts[ride]?.mark.isEmpty == false)

        let id: UUID? = ride
        let track = try #require(try context.fetch(FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.tripID == id })).first)
        track.take(chunk(5, length: 12).points)
        try context.save()
        let after = WorkoutCards.facts(in: ModelContext(container))
        #expect(after[ride]?.mark != facts[ride]?.mark && after[run] == facts[run])
    }

    @Test func oldPicturesMakeRoomForNewOnes() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for (index, name) in ["old", "newer", "newest"].enumerated() {
            for kind in ["jpg", "json"] {
                let file = folder.appending(path: "\(name).\(kind)")
                try Data(count: kind == "jpg" ? 1_000 : 10).write(to: file)
                try FileManager.default.setAttributes([.modificationDate: start.addingTimeInterval(Double(index) * 60)], ofItemAtPath: file.path)
            }
        }
        PictureStore.trim(to: 10_000, in: folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 6)
        PictureStore.trim(to: 2_100, in: folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["newer.jpg", "newer.json", "newest.jpg", "newest.json"])
    }

    @Test func photosAreReadNoLargerThanShown() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 1_200, height: 800), format: format).image { $0.fill(CGRect(x: 0, y: 0, width: 600, height: 800)) }
        let data = try #require(photo.jpegData(compressionQuality: 0.8))
        let fitted = try #require(ImageDecoder.thumbnail(data, pixels: 300, fillsSquare: false))
        #expect(fitted.size == CGSize(width: 300, height: 200))
        // To fill a square, the shorter side is the one that has to reach.
        let filled = try #require(ImageDecoder.thumbnail(data, pixels: 300, fillsSquare: true))
        #expect(filled.size == CGSize(width: 450, height: 300))
        #expect(ImageDecoder.thumbnail(Data("no picture".utf8), pixels: 300, fillsSquare: true) == nil)
    }

    @Test func hardWorkIsNotRepeatedAtOnce() {
        // Three seconds of work wait twelve since the last; an instant's work doesn't wait, and nothing waits for ever.
        #expect(PlaceSummaries.delay(active: true, sinceLast: 2, took: 3) == 10)
        #expect(PlaceSummaries.delay(active: true, sinceLast: 60, took: 3) == 1.5)
        #expect(PlaceSummaries.delay(active: true, sinceLast: 0, took: 0.1) == 1.5)
        #expect(PlaceSummaries.delay(active: true, sinceLast: 0, took: 90) == 20)
    }

    /// The city names and stopovers are worked out once and handed round: every count comes out as it did on its own.
    @Test func sharedBasicsChangeNoCount() {
        let blip = stay(3.5, latitude: 22.5, city: "香港", code: "HK")
        blip.departure = blip.arrival.addingTimeInterval(600)
        let stays = [stay(9, latitude: 35.7, city: "东京", code: "JP"), stay(8.9, latitude: 35.68, city: "东京都", code: "JP"),
                     stay(8.8, latitude: 35.6, city: "东京", code: "JP"), stay(4, latitude: 30.25, city: "杭州"), blip, stay(1, city: "上海市"), stay(0)]
        let basics = PlaceBasics(stays)
        #expect(basics.passingThrough == [blip.persistentModelID])
        let world = WorldInsights(stays: stays), shared = WorldInsights(stays: stays, basics: basics)
        #expect(world.countries.map(\.code) == shared.countries.map(\.code) && world.cityCount == shared.cityCount && world.trackedDays == shared.trackedDays)
        #expect(LightUpInsights(stays: stays).countries == LightUpInsights(stays: stays, basics: basics).countries)
        #expect(StampBook(stays: stays, nationality: "CN").cities.count == StampBook(stays: stays, nationality: "CN", basics: basics).cities.count)
        #expect(MilestoneProgress(stays: stays, movements: []).reached.map(\.id) == MilestoneProgress(stays: stays, movements: [], basics: basics).reached.map(\.id))
        #expect(LifeFirsts.find(stays: stays, home: nil, country: "CN").firsts.map(\.title)
            == LifeFirsts.find(stays: stays, home: nil, country: "CN", basics: basics).firsts.map(\.title))
    }
}

@MainActor
struct DetailPageTests {
    private func stay(_ latitude: Double, _ longitude: Double, day: Double, name: String = "", city: String? = nil) -> Stay {
        let arrival = Date(timeIntervalSince1970: 1_700_000_000 + day * 86_400)
        let stay = Stay(arrival: arrival, coordinate: .init(latitude: latitude, longitude: longitude))
        stay.departure = arrival.addingTimeInterval(3_600)
        stay.placeName = name
        stay.city = city
        stay.countryCode = "CN"
        return stay
    }

    /// The lookup reads a stay once now; it must still name the same place as going the long way.
    @Test func mustSeeLookupFindsTheNearest() {
        for place in MustSee.china + MustSee.world {
            for (offset, landmark) in [(0.0, true), (0.0, false), (0.008, true), (0.02, false), (0.3, true)] {
                let stay = stay(place.latitude + offset, place.longitude, day: 0)
                stay.isLandmark = landmark
                let expected = (MustSee.china + MustSee.world)
                    .filter { $0.countryCode == nil && ($0.radius <= 3 || landmark) }
                    .map { ($0, stay.location.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude))) }
                    .filter { $0.1 <= $0.0.radius * 1000 }
                    .min { $0.1 < $1.1 }?.0
                #expect(MustSee.place(for: stay)?.id == expected?.id)
            }
        }
    }

    /// Two homes with as many days: whichever is chosen, it is always the same one.
    @Test func foundTripsDoNotDependOnChance() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var visits: [TripFinder.Visit] = []
        for day in 0..<40 {
            let (lat, lon) = day % 2 == 0 ? (35.6, 139.8) : (30.2, 120.2)
            let arrival = start.addingTimeInterval(Double(day / 10 * 20 + day) * 86_400)
            visits.append(.init(arrival: arrival, departure: arrival.addingTimeInterval(7_200), latitude: lat, longitude: lon,
                                city: day % 2 == 0 ? "东京" : "杭州", countryCode: day % 2 == 0 ? "JP" : "CN"))
        }
        let first = TripFinder.homes(visits).mapValues { [$0.coordinate.latitude, $0.coordinate.longitude] }
        for _ in 0..<30 {
            #expect(TripFinder.homes(visits.shuffled()).mapValues { [$0.coordinate.latitude, $0.coordinate.longitude] } == first)
        }
    }

    /// Places of one name stay apart when they are far from each other, and join when near.
    @Test func visitsGroupByNameAndPlace() {
        let stays = [stay(31.2, 121.4, day: 3, name: "咖啡"), stay(31.2005, 121.4, day: 2, name: "咖啡"),
                     stay(31.3, 121.4, day: 1, name: "咖啡"), stay(31.2, 121.4, day: 0, name: "书店")]
        let groups = PlaceVisits.group(stays)
        #expect(groups.map(\.visits.count).sorted() == [1, 1, 2])
        let pair = groups.first { $0.visits.count == 2 }
        #expect(pair?.latest === stays[0])
        #expect(pair?.first === stays[1])
    }

    /// Hidden areas are cut out of the exported file, which is only unpacked when it is made.
    @Test func exportLeavesHiddenAreasOut() {
        let zones = PrivacyZones.shared
        let home = CLLocationCoordinate2D(latitude: 41.2, longitude: 111.4)
        zones.add(name: "测试导出", at: home)
        defer { if let zone = zones.zone(near: home) { zones.remove(zone) } }
        let points = (0...40).map { TrackPoint(latitude: 41.191 + Double($0) * 0.00045, longitude: 111.4, altitude: 0, speed: 1, accuracy: 5,
                                               timestamp: Date(timeIntervalSince1970: Double($0) * 10)) }
        let xml = GPXDocument(name: "x", chunks: [TrackChunk(points: points, mode: .walking, tripID: nil)], stays: []).xml()
        #expect(xml.components(separatedBy: "<trkseg>").count == 3)
        #expect(!xml.contains("lat=\"41.2\""))
    }

    /// The replay's bar shows from its first step until it is stopped, at the end too.
    @Test func replayBarShowsWhileThereIsProgress() {
        let replay = RouteReplay()
        #expect(!replay.isShown)
        replay.seek(to: 0.4)
        #expect(replay.isShown)
        replay.seek(to: 1)
        #expect(replay.isShown)
        replay.stop()
        #expect(!replay.isShown)
    }
}
