import Testing
import Foundation
import SwiftData
import CoreLocation
import CloudKit
@testable import RecordPath

/// Tracks from other apps: drift taken out, pauses not drawn as lines, and the places a track
/// stood still at kept as visits.
@MainActor
struct TrackCleanerTests {
    private let start = Date(timeIntervalSince1970: 1_750_000_000)

    /// A point `north` and `east` metres from the start, `seconds` in, as a GPX file gives one.
    private func point(_ north: Double, _ east: Double = 0, at seconds: TimeInterval) -> TrackPoint {
        TrackPoint(latitude: 25.5 + north / 111_320, longitude: 119.8 + east / 100_400, altitude: 0, speed: 0, accuracy: 10,
                   timestamp: start.addingTimeInterval(seconds))
    }

    /// A walk north, a point every 15 metres and 10 seconds.
    private func walk(_ count: Int, from north: Double = 0, at seconds: TimeInterval = 0) -> [TrackPoint] {
        (0..<count).map { point(north + Double($0) * 15, at: seconds + Double($0) * 10) }
    }

    @Test func aLeapOutToSeaAndBackIsTakenOut() {
        var points = walk(40)
        points.insert(point(300, 1_500, at: 205), at: 21)
        let cleaned = TrackCleaner.clean(points)
        #expect(cleaned.removed == 1)
        #expect(cleaned.segments.count == 1)
        #expect(cleaned.segments[0] == walk(40))
    }

    @Test func aFixThatKeepsFlippingToAFarTowerIsTakenOutEachTime() {
        var points: [TrackPoint] = []
        for index in 0..<30 {
            points.append(point(Double(index) * 15, at: Double(index) * 20))
            if index > 5, index.isMultiple(of: 2) { points.append(point(-1_400, 200, at: Double(index) * 20 + 10)) }
        }
        let cleaned = TrackCleaner.clean(points)
        #expect(cleaned.removed == 12)
        #expect(cleaned.kept.allSatisfy { $0.latitude >= 25.5 })
    }

    /// Standing still while the fix is thrown between far towers, as a recorder without
    /// accuracy shows it: home, a tower, home, then five in a row between two towers.
    private var thrownBetweenTowers: [TrackPoint] {
        walk(20) + [
            point(300, at: 800), point(2_300, 900, at: 1_300), point(302, at: 1_600),
            point(2_310, 905, at: 1_900), point(800, 60, at: 2_200), point(2_305, 895, at: 2_500),
            point(1_050, 20, at: 2_800), point(1_900, 150, at: 3_100), point(298, 4, at: 3_400),
        ] + walk(20, from: 300, at: 3_460)
    }

    @Test func aFixThrownBetweenFarTowersIsTakenOutWhole() {
        let cleaned = TrackCleaner.clean(thrownBetweenTowers)
        #expect(cleaned.removed == 6)
        #expect(cleaned.kept.allSatisfy { $0.longitude < 119.8 + 10 / 100_400 && $0.latitude < 25.5 + 700 / 111_320 })
    }

    @Test func aLeapToATowerAlreadyKnownIsTakenOutWithTheOneAfterIt() {
        // Out to the tower and home in two steps looks like a short trip out and back; the
        // same spot was a false fix a moment ago, so it is one again.
        let points = walk(20) + [
            point(300, at: 800), point(2_300, 900, at: 1_300), point(302, at: 1_600),
            point(2_320, 890, at: 1_900), point(1_200, 300, at: 2_200), point(298, 4, at: 2_500),
        ] + walk(20, from: 300, at: 2_560)
        #expect(TrackCleaner.clean(points).removed == 3)
    }

    @Test func aShortTripOutAndBackWithFewFixesIsKept() {
        // Nothing here was ever a false fix: two points out, one on the way home.
        let points = walk(20) + [
            point(300, at: 800), point(1_300, 400, at: 1_100), point(2_300, 900, at: 1_400),
            point(1_300, -500, at: 1_700), point(298, 4, at: 2_000),
        ] + walk(20, from: 300, at: 2_060)
        #expect(TrackCleaner.clean(points).removed == 0)
    }

    @Test func aLeapAtTheVeryStartIsTakenOutToo() {
        var points = walk(20)
        points.insert(point(0, 2_000, at: 5), at: 1)
        #expect(TrackCleaner.clean(points).removed == 1)
    }

    @Test func goingSomewhereAndComingBackIsKept() {
        // Out 600 m and back the same way, every step of it recorded.
        let out = walk(40)
        let back = (0..<40).map { point(585 - Double($0) * 15, 4, at: 400 + Double($0) * 10) }
        let cleaned = TrackCleaner.clean(out + back)
        #expect(cleaned.removed == 0)
        #expect(cleaned.kept.count == 80)
    }

    @Test func aRideUndergroundToAPlaceAndBackIsKept() {
        // Two fixes five kilometres off, each leg a quarter of an hour with no signal: slow
        // enough to be a train, so it's a visit rather than drift.
        let points = walk(20) + [point(5_000, at: 1_100), point(5_010, at: 1_400)] + walk(20, from: 290, at: 2_300)
        #expect(TrackCleaner.clean(points).removed == 0)
    }

    @Test func twoFixesFarOffInSecondsAreDrift() {
        let points = walk(20) + [point(5_000, at: 195), point(5_010, at: 198)] + walk(20, from: 290, at: 200)
        #expect(TrackCleaner.clean(points).removed == 2)
    }

    @Test func aSparseTrackKeepsItsLongSteps() {
        // A recorder that writes a point every half kilometre: nothing here is a leap.
        let points = (0..<30).map { point(Double($0) * 500, Double($0 % 3) * 400, at: Double($0) * 300) }
        let cleaned = TrackCleaner.clean(points)
        #expect(cleaned.removed == 0)
        #expect(cleaned.segments.count == 1)
    }

    @Test func oneDayIsNotJoinedToTheNext() {
        // Years of days written as one line: the evening's last point and the next morning's
        // first, a town apart, had a straight line drawn between them.
        let points = walk(30) + walk(30, from: 40_000, at: 86_400)
        let cleaned = TrackCleaner.clean(points)
        #expect(cleaned.removed == 0)
        #expect(cleaned.segments.map(\.count) == [30, 30])
    }

    @Test func aPointThatCannotBeOnEarthIsDropped() {
        var points = walk(10)
        points.append(TrackPoint(latitude: 0, longitude: 0, altitude: 0, speed: 0, accuracy: 10, timestamp: start.addingTimeInterval(95)))
        #expect(TrackCleaner.clean(points).kept.count == 10)
    }

    // MARK: Where it stood still

    @Test func aRecorderSilentWhileStillLeavesAVisit() {
        // Arrives, writes nothing for forty minutes, then walks on.
        var finder = DwellFinder()
        finder.add(walk(20))
        finder.add(walk(20, from: 300, at: 190 + 2_400))
        let dwells = finder.finish()
        #expect(dwells.count == 1)
        #expect(abs(dwells[0].end.timeIntervalSince(dwells[0].start) - 2_400) < 120)
    }

    @Test func walkingThroughIsNotAVisit() {
        var finder = DwellFinder()
        finder.add(walk(200))
        #expect(finder.finish().isEmpty)
    }

    @Test func aLongSilenceThenFarAwayIsNotAVisit() {
        // Switched off for the night and switched on in another city.
        var finder = DwellFinder()
        finder.add(walk(20))
        finder.add(walk(20, from: 80_000, at: 30_000))
        #expect(finder.finish().isEmpty)
    }

    @Test func whereADaysRecordingStoppedIsNotWhereTheNightWasSpent() {
        // Stops on the road in the evening, starts seven kilometres on the next morning.
        var finder = DwellFinder()
        finder.add(walk(20))
        finder.add(walk(20, from: 7_000, at: 80_000))
        #expect(finder.finish().isEmpty)
    }

    @Test func steppingOutBrieflyKeepsOneVisit() {
        var finder = DwellFinder()
        // An hour within a few metres, a five-minute walk round the block, an hour more.
        finder.add((0..<60).map { point(Double($0 % 3) * 5, at: Double($0) * 60) })
        finder.add((0..<5).map { point(200, Double($0) * 30, at: 3_600 + Double($0) * 60) })
        finder.add((0..<60).map { point(Double($0 % 3) * 5, at: 3_900 + Double($0) * 60) })
        #expect(finder.finish().count == 1)
    }

    // MARK: Importing a file

    private func gpx(_ points: [TrackPoint]) throws -> URL {
        let formatter = ISO8601DateFormatter()
        let body = points.map { "<trkpt lat=\"\($0.latitude)\" lon=\"\($0.longitude)\"><time>\(formatter.string(from: $0.timestamp))</time></trkpt>" }
        let xml = "<?xml version=\"1.0\"?><gpx version=\"1.1\"><trk><trkseg>\(body.joined())</trkseg></trk></gpx>"
        let url = URL.temporaryDirectory.appending(path: "clean-\(UUID().uuidString).gpx")
        try xml.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Two days in one line: a walk with a leap in it, an hour at a café, a walk on; and the
    /// next morning forty kilometres away.
    private var twoDays: [TrackPoint] {
        var first = walk(40)
        first.insert(point(300, 1_500, at: 205), at: 21)
        return first + walk(40, from: 700, at: 400 + 3_600) + walk(40, from: 40_000, at: 86_400)
    }

    @Test func anImportedFileComesInCleanWithItsPlaces() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let url = try gpx(twoDays)
        let result = try GPXImporter.importFile(at: url, into: context)
        #expect(result.removedPoints == 1)
        #expect(result.tracks == 3)
        #expect(result.places == 1)

        let chunks = try context.fetch(FetchDescriptor<TrackChunk>())
        // Nothing drawn runs out to sea or from one day to the next.
        #expect(chunks.allSatisfy { $0.maxLongitude < 119.801 })
        #expect(chunks.allSatisfy { $0.distance < 1_000 })
        let stays = try context.fetch(FetchDescriptor<Stay>())
        #expect(stays.count == 1)
        #expect(stays[0].sourceRaw == ImportedPlaces.source)
        #expect(stays[0].cameInBulk && !stays[0].isFromPhotos)
        #expect(stays[0].duration > 3_000)

        let again = try GPXImporter.importFile(at: url, into: context)
        #expect(again.tracks == 0 && again.places == 0)
        #expect(try context.fetchCount(FetchDescriptor<Stay>()) == 1)
    }

    @Test func aRecordedVisitIsNotAddedAgain() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let known = Stay(arrival: start.addingTimeInterval(600), coordinate: point(600, at: 0).coordinate)
        known.departure = start.addingTimeInterval(3_000)
        context.insert(known)
        try context.save()
        let result = try GPXImporter.importFile(at: try gpx(twoDays), into: context)
        #expect(result.places == 0)
        #expect(try context.fetchCount(FetchDescriptor<Stay>()) == 1)
    }

    @Test func aFlightBetweenTwoStretchesIsDrawnAsAnArc() throws {
        let a = point(0, at: 0), b = TrackPoint(latitude: 35.55, longitude: 139.78, altitude: 0, speed: 0, accuracy: 10,
                                                timestamp: start.addingTimeInterval(4 * 3_600))
        #expect((GPXImporter.flight(from: a, to: b)?.count ?? 0) > 2)
        // The same distance over two days is a train, a ferry, anything.
        var later = b
        later.timestamp = start.addingTimeInterval(48 * 3_600)
        #expect(GPXImporter.flight(from: a, to: later) == nil)
        #expect(GPXImporter.flight(from: a, to: point(5_000, at: 60)) == nil)
    }

    @Test func aFileThatSaysHowRoughEachFixIsLosesItsRoughOnes() throws {
        let formatter = ISO8601DateFormatter()
        let body = walk(20).enumerated().map { index, p in
            "<trkpt lat=\"\(p.latitude)\" lon=\"\(p.longitude)\"><time>\(formatter.string(from: p.timestamp))</time>"
                + "<extensions><accuracy>\(index == 7 ? 800 : 12)</accuracy></extensions></trkpt>"
        }
        let url = URL.temporaryDirectory.appending(path: "rough-\(UUID().uuidString).gpx")
        try "<gpx><trk><trkseg>\(body.joined())</trkseg></trk></gpx>".write(to: url, atomically: true, encoding: .utf8)
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        #expect(try GPXImporter.importFile(at: url, into: context).points == 19)
    }

    /// A footprint recorder's table: the time in milliseconds, the coordinates shifted for maps
    /// in China beside the plain ones, and how rough each fix was.
    private func table(_ points: [TrackPoint], rough: Set<Int> = []) throws -> URL {
        let rows = points.enumerated().map { index, p in
            "\(Int(p.timestamp.timeIntervalSince1970 * 1_000)),\(p.latitude - 0.003),\(p.longitude + 0.0045),\(p.latitude),\(p.longitude),"
                + "8.5,-1,\(rough.contains(index) ? 1_414 : 5),3,-1,0,0,,0"
        }
        let header = "geoTime,latitude,longitude,wgsLatitude,wgsLongitude,altitude,course,horizontalAccuracy,verticalAccuracy,speed,dayTimeMills,networkType,networkName,locationType"
        let url = URL.temporaryDirectory.appending(path: "table-\(UUID().uuidString).csv")
        try ([header] + rows).joined(separator: "\r\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @Test func aRecordersTableIsReadWithoutItsRoughFixes() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let points = thrownBetweenTowers
        let rough = Set(points.indices.filter { points[$0].longitude > 119.8 + 10 / 100_400 || (points[$0].latitude > 25.5 + 700 / 111_320 && $0 < 30) })
        let result = try GPXImporter.importFile(at: try table(points, rough: rough), into: context)
        #expect(result.removedPoints == 0)
        let chunks = try context.fetch(FetchDescriptor<TrackChunk>())
        let kept = chunks.flatMap(\.points)
        #expect(!kept.isEmpty)
        // The plain coordinates, not the shifted ones, and none of the towers.
        #expect(kept.allSatisfy { abs($0.longitude - 119.8) < 0.0002 && $0.accuracy == 5 })
        #expect(kept.allSatisfy { $0.altitude == 8.5 && $0.speed == 0 })
    }

    @Test func aTableWithoutCoordinatesIsTurnedDown() throws {
        let url = URL.temporaryDirectory.appending(path: "other-\(UUID().uuidString).csv")
        try "name,amount\ncoffee,4\n".write(to: url, atomically: true, encoding: .utf8)
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        #expect(throws: GPXImporter.ImportError.self) { try GPXImporter.importFile(at: url, into: context) }
    }

    // MARK: Tracks already kept

    /// Saves a line the way earlier versions imported one: as it came, 400 points to a chunk.
    private func keepAsBefore(_ points: [TrackPoint], in context: ModelContext, size: Int = 400) {
        for start in stride(from: 0, to: points.count, by: size) {
            let slice = Array(points[max(0, start - 1)..<min(start + size, points.count)])
            guard slice.count > 1 else { continue }
            context.insert(TrackChunk(points: slice, mode: .walking, tripID: nil))
        }
    }

    @Test func tidyingCleansWhatWasImportedBefore() async throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        // Chunks of 22, so the leap sits right on the seam between two of them.
        keepAsBefore(twoDays, in: context, size: 22)
        try context.save()

        let result = await TrackTidy.run(in: context)
        #expect(result.removedPoints == 1)
        #expect(result.cuts == 2)
        #expect(result.places == 1)
        let chunks = try context.fetch(FetchDescriptor<TrackChunk>())
        #expect(chunks.allSatisfy { $0.maxLongitude < 119.801 && $0.distance < 1_000 })
        #expect(chunks.reduce(0) { $0 + $1.pointCount } >= 120)
        #expect(try context.fetch(FetchDescriptor<Stay>()).first?.sourceRaw == ImportedPlaces.source)

        let again = await TrackTidy.run(in: context)
        #expect(again.isEmpty)
    }

    @Test func tidyingLeavesRecordedTracksAsTheyAre() async throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        // Recorded by the app itself: real speeds and accuracies, an hour's stop in the middle.
        let recorded = (walk(40) + walk(40, from: 700, at: 4_000)).map { p -> TrackPoint in
            var p = p
            p.speed = 1.4
            p.accuracy = 8
            return p
        }
        context.insert(TrackChunk(points: Array(recorded[0..<40]), mode: .walking, tripID: nil))
        context.insert(TrackChunk(points: Array(recorded[40...]), mode: .walking, tripID: nil))
        // A stretch bridged through a tunnel, and a battery-saver one: sparse on purpose.
        let rough = [point(0, at: 20_000), point(9_000, at: 20_900), point(200, at: 21_800)].map { p -> TrackPoint in
            var p = p
            p.accuracy = 1_000
            return p
        }
        context.insert(TrackChunk(points: rough, mode: .subway, tripID: nil))
        try context.save()

        let result = await TrackTidy.run(in: context)
        #expect(result.isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<TrackChunk>()) == 3)
        // The stop is the app's to record as it happens, not to guess at afterwards.
        #expect(try context.fetchCount(FetchDescriptor<Stay>()) == 0)
    }

    @Test func theTidyMessageSaysWhatChanged() {
        #expect(SettingsView.tidyMessage(TrackTidy.Result()).isEmpty == false)
        let message = SettingsView.tidyMessage(TrackTidy.Result(removedPoints: 12, cuts: 3, places: 5))
        #expect(message.contains("12") && message.contains("3") && message.contains("5"))
    }
}

@MainActor
struct RouteReplayTests {
    @Test func stretchesThatTouchAreJoinedAndStillTimeIsSkipped() {
        let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func span(_ from: TimeInterval, _ to: TimeInterval) -> DateInterval {
            DateInterval(start: base.addingTimeInterval(from), end: base.addingTimeInterval(to))
        }
        // Two chunks of a morning walk that share a seam, then an evening one hours later.
        let spans = RouteReplay.spans([span(36_000, 36_600), span(0, 600), span(600, 1_200)])
        #expect(spans.count == 2)
        #expect(spans[0].duration == 1_200)
        #expect(spans[1].start == base.addingTimeInterval(36_000))
    }

    @Test func aLineIsDrawnOnlyAsFarAsTheClockHasGot() {
        let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let line = TrackMap.Line(id: 0,
                                 coordinates: [.init(latitude: 0, longitude: 0), .init(latitude: 0, longitude: 1), .init(latitude: 0, longitude: 2)],
                                 color: .green, times: [base, base.addingTimeInterval(10), base.addingTimeInterval(20)])
        #expect(line.upTo(base.addingTimeInterval(-1)) == nil)
        let half = line.upTo(base.addingTimeInterval(15))
        #expect(half?.coordinates.count == 3)
        #expect(abs((half?.coordinates.last?.longitude ?? 0) - 1.5) < 0.000_1)
        #expect(line.upTo(base.addingTimeInterval(60))?.coordinates.count == 3)
    }
}

struct ParallelShareFallbackTests {
    @Test func aRefusalTheServerGivesNoCodeForIsWorthTryingWithoutALink() {
        #expect(ParallelSharing.mayBeRefusedLink(CKError(.serverRejectedRequest)))
        #expect(ParallelSharing.mayBeRefusedLink(CKError(.permissionFailure)))
        // These would fail again whatever kind of share is asked for.
        #expect(!ParallelSharing.mayBeRefusedLink(CKError(.notAuthenticated)))
        #expect(!ParallelSharing.mayBeRefusedLink(CKError(.networkUnavailable)))
        #expect(!ParallelSharing.mayBeRefusedLink(CKError(.quotaExceeded)))
    }
}
