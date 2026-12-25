import Testing
import Foundation
import UIKit
import SwiftData
import CoreLocation
import MapKit
@testable import RecordPath

private func point(_ lat: Double, _ lon: Double, _ seconds: TimeInterval, speed: Double = 1.4) -> TrackPoint {
    TrackPoint(latitude: lat, longitude: lon, altitude: 10, speed: speed, accuracy: 5,
               timestamp: Date(timeIntervalSince1970: 1_800_000_000 + seconds))
}

struct TrackCodecTests {
    @Test func roundTripKeepsEveryValue() {
        let points = (0..<500).map { point(31.2 + Double($0) * 0.0001, 121.4 + Double($0) * 0.0002, Double($0) * 5) }
        let decoded = TrackCodec.decode(TrackCodec.encode(points))
        #expect(decoded.count == points.count)
        for (a, b) in zip(points, decoded) {
            #expect(a.latitude == b.latitude)
            #expect(a.longitude == b.longitude)
            #expect(abs(a.timestamp.timeIntervalSince(b.timestamp)) < 0.01)
        }
    }

    @Test func encodingIsCompact() {
        let points = (0..<1000).map { point(31.2 + Double($0) * 0.00005, 121.4, Double($0) * 3) }
        // 32 bytes of raw data per point before compression.
        #expect(TrackCodec.encode(points).count < 32 * 1000)
    }

    @Test func emptyAndGarbageInputAreSafe() {
        #expect(TrackCodec.decode(TrackCodec.encode([])).isEmpty)
        #expect(TrackCodec.decode(Data([9, 9, 9])).isEmpty)
    }
}

struct SimplificationTests {
    @Test func straightLineCollapsesToEndpoints() {
        let points = (0...100).map { point(31.2 + Double($0) * 0.0001, 121.4, Double($0)) }
        let simplified = points.simplified(tolerance: 3)
        #expect(simplified.count == 2)
        #expect(simplified.first == points.first)
        #expect(simplified.last == points.last)
    }

    @Test func cornersAreKept() {
        let leg1 = (0...50).map { point(31.2 + Double($0) * 0.0001, 121.4, Double($0)) }
        let leg2 = (1...50).map { point(31.205, 121.4 + Double($0) * 0.0001, 50 + Double($0)) }
        // Round a block and back to the door, and out past the end and back: all of it stays.
        func at(_ latitude: Double, _ longitude: Double) -> TrackPoint {
            TrackPoint(latitude: latitude, longitude: longitude, altitude: 0, speed: 1, accuracy: 5, timestamp: Date(timeIntervalSinceReferenceDate: 0))
        }
        #expect([at(1, 103), at(1, 103.002), at(1.002, 103.002), at(1.002, 103), at(1, 103)].simplified(tolerance: 3).count == 5)
        #expect([at(1, 103), at(1, 103.005), at(1, 103.001)].simplified(tolerance: 3).count == 3)
        let simplified = (leg1 + leg2).simplified(tolerance: 3)
        #expect(simplified.count == 3)
    }
}

struct DistanceTests {
    @Test func distanceMatchesCoreLocation() {
        let a = point(31.2245, 121.4466, 0)
        let b = point(31.2989, 121.5016, 600)
        let expected = a.location.distance(from: b.location)
        #expect(abs(TrackPoint.distance(of: [a, b]) - expected) < 0.001)
    }

    @Test func speedClassification() {
        #expect(MotionClassifier.mode(forSpeeds: [1.2, 1.4, 1.3]) == .walking)
        #expect(MotionClassifier.mode(forSpeeds: [4, 5, 5.5]) == .cycling)
        #expect(MotionClassifier.mode(forSpeeds: [12, 15, 20]) == .automotive)
        #expect(MotionClassifier.mode(forSpeeds: [220, 240]) == .flying)
        #expect(MotionClassifier.mode(forSpeeds: [80, 85]) == .train)
        #expect(MotionClassifier.mode(forSpeeds: []) == .walking)
    }
}

@MainActor
struct InsightsTests {
    private func makeContext() throws -> ModelContext {
        ModelContext(PersistenceController.makeContainer(inMemory: true))
    }

    private func stay(_ code: String, _ city: String, arrival: Date, hours: Double, landmark: String? = nil,
                      lat: Double = 31.2, lon: Double = 121.4) -> Stay {
        let stay = Stay(arrival: arrival, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
        stay.departure = arrival.addingTimeInterval(hours * 3600)
        stay.countryCode = code
        stay.country = code
        stay.city = city
        if let landmark {
            stay.placeName = landmark
            stay.isLandmark = true
        }
        return stay
    }

    @Test func countsCountriesCitiesDaysAndLandmarks() throws {
        let context = try makeContext()
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        let stays = [
            stay("CN", "上海", arrival: day.addingTimeInterval(8 * 3600), hours: 2),
            stay("CN", "上海", arrival: day.addingTimeInterval(20 * 3600), hours: 10), // runs past midnight
            stay("JP", "东京", arrival: day.addingTimeInterval(3 * 86_400), hours: 3, landmark: "东京塔", lat: 35.66, lon: 139.75),
            stay("JP", "京都", arrival: day.addingTimeInterval(4 * 86_400), hours: 3, landmark: "清水寺", lat: 34.99, lon: 135.78),
            stay("JP", "京都", arrival: day.addingTimeInterval(5 * 86_400), hours: 1, landmark: "清水寺", lat: 34.99, lon: 135.78),
        ]
        stays.forEach(context.insert)

        let insights = WorldInsights(stays: stays)
        #expect(insights.countries.count == 2)
        #expect(insights.cityCount == 3)
        #expect(insights.landmarks.count == 2) // the second 清水寺 visit is not a new landmark
        let china = try #require(insights.countries.first { $0.code == "CN" })
        #expect(china.days.count == 2) // the overnight stay touches the next day
        let japan = try #require(insights.countries.first { $0.code == "JP" })
        #expect(japan.days.count == 3)
        #expect(insights.trackedDays == 5)
    }

    @Test func frequentPlacesNeedThreeVisits() throws {
        let context = try makeContext()
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        var stays: [Stay] = (0..<4).map { stay("CN", "上海", arrival: base.addingTimeInterval(Double($0) * 86_400), hours: 8) }
        stays.append(stay("CN", "上海", arrival: base.addingTimeInterval(3600), hours: 1, lat: 31.25, lon: 121.45))
        stays.forEach(context.insert)
        let insights = WorldInsights(stays: stays)
        #expect(insights.frequentPlaces.count == 1)
        #expect(insights.frequentPlaces.first?.visits == 4)
    }

    @Test func renamingAppliesToNearbyVisitsOnly() throws {
        let context = try makeContext()
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let home1 = stay("CN", "上海", arrival: base, hours: 8)
        let home2 = stay("CN", "上海", arrival: base.addingTimeInterval(86_400), hours: 8, lat: 31.2005, lon: 121.4005)
        let school = stay("CN", "上海", arrival: base.addingTimeInterval(3600 * 9), hours: 8, lat: 31.3, lon: 121.5)
        [home1, home2, school].forEach(context.insert)

        KnownPlaces.rename(home1, to: "家", category: .set("home"), in: context)
        #expect(home2.customName == "家")
        #expect(home2.category == .home)
        #expect(school.customName == nil)

        let newVisit = Stay(arrival: base.addingTimeInterval(2 * 86_400), coordinate: CLLocationCoordinate2D(latitude: 31.2002, longitude: 121.4001))
        KnownPlaces.applyName(to: newVisit, in: context)
        #expect(newVisit.customName == "家")
    }

    @Test func markingASightAppliesToNearbyVisits() throws {
        let context = try makeContext()
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let first = stay("CN", "苏州", arrival: base, hours: 2, lat: 31.32, lon: 120.63)
        let again = stay("CN", "苏州", arrival: base.addingTimeInterval(86_400), hours: 1, lat: 31.3205, lon: 120.6302)
        let elsewhere = stay("CN", "苏州", arrival: base.addingTimeInterval(3 * 3600), hours: 1, lat: 31.35, lon: 120.66)
        [first, again, elsewhere].forEach(context.insert)

        KnownPlaces.rename(first, to: "平江路", category: .sight, in: context)
        #expect(again.isLandmark && again.category == .landmark)
        #expect(!elsewhere.isLandmark)

        KnownPlaces.rename(first, to: nil, category: .clear, in: context)
        #expect(!again.isLandmark && again.tagState == .pending)
    }
}

@MainActor
struct TimelineTests {
    @Test func interleavesStaysAndMoves() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let home = Stay(arrival: base, coordinate: CLLocationCoordinate2D(latitude: 31.2, longitude: 121.4))
        home.departure = base.addingTimeInterval(3600)
        let school = Stay(arrival: base.addingTimeInterval(5400), coordinate: CLLocationCoordinate2D(latitude: 31.3, longitude: 121.5))
        school.departure = base.addingTimeInterval(9000)
        let route = (0...60).map { point(31.2 + Double($0) * 0.001, 121.4 + Double($0) * 0.001, 3600 + Double($0) * 30, speed: 10) }
        let chunk = TrackChunk(points: route, mode: .automotive, tripID: nil)
        [home, school].forEach(context.insert)
        context.insert(chunk)

        let entries = Timeline.entries(stays: [school, home], chunks: [chunk])
        #expect(entries.count == 3)
        guard case .stay(let first, _) = entries[0], case .move(let move) = entries[1], case .stay(let last, _) = entries[2] else {
            Issue.record("Unexpected order: \(entries.map(\.id))")
            return
        }
        #expect(first === home)
        #expect(last === school)
        #expect(move.mode == .automotive)
    }

    /// Two buildings of one campus, 330 m apart, with a walk between them.
    private func campus(gap: TimeInterval, secondName: String? = "学校") -> (stays: [Stay], walk: TrackChunk) {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let library = Stay(arrival: base, coordinate: CLLocationCoordinate2D(latitude: 1.2966, longitude: 103.7764))
        library.departure = base.addingTimeInterval(2600)
        let lab = Stay(arrival: base.addingTimeInterval(2600 + gap), coordinate: CLLocationCoordinate2D(latitude: 1.2996, longitude: 103.7764))
        lab.departure = lab.arrival.addingTimeInterval(1700)
        library.customName = "学校"; library.categoryRaw = "school"
        lab.customName = secondName; lab.categoryRaw = secondName == nil ? nil : "school"
        let steps = (0...20).map { point(1.2966 + Double($0) * 0.00015, 103.7764, 2610 + Double($0) * (gap - 20) / 20, speed: 1.2) }
        return ([library, lab], TrackChunk(points: steps, mode: .walking, tripID: nil))
    }

    @Test func twoPartsOfOneNamedPlaceAreOneVisit() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let (stays, walk) = campus(gap: 300)
        stays.forEach(context.insert)
        context.insert(walk)

        let entries = Timeline.entries(stays: stays, chunks: [walk])
        guard entries.count == 1, case .stay(let first, let rest) = entries[0] else {
            Issue.record("Unexpected entries: \(entries.map(\.id))")
            return
        }
        #expect(first === stays[0])
        #expect(rest.count == 1 && rest[0] === stays[1])
    }

    @Test func aPlaceOfAnotherNameOrALongAbsenceStartsANewVisit() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let (unnamed, walk) = campus(gap: 300, secondName: nil)
        unnamed.forEach(context.insert)
        context.insert(walk)
        #expect(Timeline.entries(stays: unnamed, chunks: [walk]).count == 3)

        let (later, stroll) = campus(gap: 40 * 60)
        later.forEach(context.insert)
        context.insert(stroll)
        #expect(Timeline.entries(stays: later, chunks: [stroll]).count == 3)
    }

    /// A walk north that breaks off for ten minutes and picks up 800 m on.
    private func brokenWalk() -> (before: TrackChunk, after: TrackChunk) {
        let before = (0...40).map { point(31.2 + Double($0) * 0.0001, 121.4, Double($0) * 10) }
        let after = (0...40).map { point(31.2112 + Double($0) * 0.0001, 121.4, 1_000 + Double($0) * 10) }
        return (TrackChunk(points: before, mode: .walking, tripID: nil), TrackChunk(points: after, mode: .walking, tripID: nil))
    }

    @Test func aBreakOnTheWayShowsAsTwoPartsWithTheGapBetween() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let (before, after) = brokenWalk()
        [before, after].forEach(context.insert)

        let entries = Timeline.entries(stays: [], chunks: [before, after])
        #expect(entries.count == 2)
        let gaps = Timeline.gaps(in: entries)
        #expect(gaps.count == 1)
        let gap = try #require(gaps.first)
        #expect(gap.from?.at == before.endDate)
        #expect(gap.to?.at == after.startDate)
        #expect(gap.from?.stay == nil && gap.from?.name == nil)
        // Walking either side: the way between was most likely walked too.
        #expect(gap.suggestedMode == .walking)
    }

    @Test func aFilledBreakJoinsTheWalkEitherSideButNotAnotherWay() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let (before, after) = brokenWalk()
        let gap = try #require(Timeline.gaps(in: Timeline.entries(stays: [], chunks: [before, after])).first)
        let path = DrawnRoute.straight(from: try #require(gap.from).coordinate, to: try #require(gap.to).coordinate)
        let walked = TrackChunk(points: DrawnRoute.points(along: path, start: before.endDate, end: after.startDate), mode: .walking, tripID: nil)
        [before, after, walked].forEach(context.insert)

        let joined = Timeline.entries(stays: [], chunks: [before, after, walked])
        try #require(joined.count == 1)
        guard case .move(let move) = joined.first else { Issue.record("Expected one move"); return }
        #expect(move.chunks.count == 3)
        #expect(!move.isDrawn)
        #expect(Timeline.gaps(in: joined).isEmpty)

        // Put in as a ride, it stays a line of its own between the two walks.
        let rode = TrackChunk(points: DrawnRoute.points(along: path, start: before.endDate, end: after.startDate), mode: .cycling, tripID: nil)
        context.insert(rode)
        let apart = Timeline.entries(stays: [], chunks: [before, after, rode])
        try #require(apart.count == 3)
        guard case .move(let middle) = apart[1] else { Issue.record("Expected the ride in the middle"); return }
        #expect(middle.isDrawn && middle.mode == .cycling)
    }

    @Test func aJourneyThatStopsShortOfAPlaceLeavesAGap() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let (before, _) = brokenWalk()
        // Home is 1 km on from where the walk broke off, reached 20 minutes later.
        let home = Stay(arrival: before.endDate.addingTimeInterval(1_200), coordinate: CLLocationCoordinate2D(latitude: 31.213, longitude: 121.4))
        context.insert(before)
        context.insert(home)
        let gaps = Timeline.gaps(in: Timeline.entries(stays: [home], chunks: [before]))
        let gap = try #require(gaps.first)
        #expect(gap.to?.stay === home)
        #expect(gap.to?.at == home.arrival)
        #expect(gap.suggestedMode == .walking)

        // A place that the walk ends at is no break.
        let near = Stay(arrival: before.endDate.addingTimeInterval(60), coordinate: CLLocationCoordinate2D(latitude: 31.2041, longitude: 121.4))
        context.insert(near)
        #expect(Timeline.gaps(in: Timeline.entries(stays: [near], chunks: [before])).isEmpty)
    }

    @Test func aBreakAcrossMidnightIsFoundFromTheDayBefore() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let today = Calendar.current.dayInterval(for: Date(timeIntervalSince1970: 1_800_000_000 + 86_400))
        // A walk the evening before that broke off; the night's place, 1 km on, reached after midnight.
        let set = today.start.addingTimeInterval(-2 * 3_600)
        let walk = TrackChunk(points: (0...40).map {
            TrackPoint(latitude: 31.2 + Double($0) * 0.0001, longitude: 121.4, altitude: 10, speed: 1.4, accuracy: 5,
                       timestamp: set.addingTimeInterval(Double($0) * 10))
        }, mode: .walking, tripID: nil)
        let hotel = Stay(arrival: today.start.addingTimeInterval(1_800), coordinate: CLLocationCoordinate2D(latitude: 31.213, longitude: 121.4))
        hotel.departure = today.start.addingTimeInterval(9 * 3_600)
        context.insert(walk)
        context.insert(hotel)

        let page = Timeline.day(today, stays: [hotel], chunks: [walk], now: today.end)
        try #require(page.entries.count == 1)
        let before = try #require(page.before)
        guard case .move = before else { Issue.record("Expected the walk before the day"); return }
        #expect(Timeline.gaps(in: page.entries).isEmpty)
        let gap = try #require(Timeline.gaps(in: page.entries, after: page.before).first)
        #expect(gap.to?.stay === hotel)
        #expect(gap.id == Timeline.gapID(after: before, before: page.entries[0]))
    }

    @Test func aBreakKeepsItsKeyWhenTheWalkBeforeIsSplitAgain() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let (before, after) = brokenWalk()
        [before, after].forEach(context.insert)
        let gap = try #require(Timeline.gaps(in: Timeline.entries(stays: [], chunks: [before, after])).first)

        // The walk before cut in two, its second half marked a run: the rows change, the break doesn't.
        let points = before.points
        let first = TrackChunk(points: Array(points[...20]), mode: .walking, tripID: nil)
        let second = TrackChunk(points: Array(points[20...]), mode: .running, tripID: nil)
        [first, second].forEach(context.insert)
        let again = try #require(Timeline.gaps(in: Timeline.entries(stays: [], chunks: [first, second, after])).first)
        #expect(again.key == gap.key)
        #expect(again.id != gap.id)
    }

    @Test func aChunksEndsAreUnpackedOnce() throws {
        let chunk = TrackChunk(points: (0...40).map { point(31.2 + Double($0) * 0.0001, 121.4, Double($0) * 10) }, mode: .walking, tripID: nil)
        let cache = ChunkEnds()
        let ends = try #require(cache.ends(of: chunk))
        for _ in 0..<50 { _ = cache.ends(of: chunk) }
        #expect(cache.decodes == 1)
        #expect(ends.first.latitude == 31.2 && abs(ends.last.latitude - 31.204) < 1e-9)
        // What the timeline reads goes through the same cache.
        #expect(chunk.firstPoint?.timestamp == ends.first.timestamp && chunk.lastPoint?.timestamp == ends.last.timestamp)
        #expect(!DrawnRoute.isDrawn(chunk))
    }

    @Test func theDaysTimelineIsBuiltAgainOnlyWhenWhatItShowsChanges() {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let (before, after) = brokenWalk()
        let home = Stay(arrival: before.startDate.addingTimeInterval(-3_600), coordinate: CLLocationCoordinate2D(latitude: 31.2, longitude: 121.4))
        home.departure = before.startDate
        [before, after].forEach(context.insert)
        context.insert(home)
        let day = Calendar.current.dayInterval(for: before.startDate)
        let key = TimelineMemo.key(day, stays: [home], chunks: [before, after])
        #expect(TimelineMemo.key(day, stays: [home], chunks: [before, after]) == key)
        after.modeRaw = MovementMode.cycling.rawValue
        #expect(TimelineMemo.key(day, stays: [home], chunks: [before, after]) != key)
        after.modeRaw = MovementMode.walking.rawValue
        home.departure = before.startDate.addingTimeInterval(60)
        #expect(TimelineMemo.key(day, stays: [home], chunks: [before, after]) != key)
    }

    @Test func aBreakLetBeIsRememberedByItsID() {
        var stored = ""
        stored = DismissedGaps.adding("a>b", to: stored)
        stored = DismissedGaps.adding("c>d", to: stored)
        stored = DismissedGaps.adding("a>b", to: stored)
        #expect(DismissedGaps.ids(in: stored) == ["a>b", "c>d"])
        #expect(stored.split(separator: "\n").count == 2)
        for index in 0..<400 { stored = DismissedGaps.adding("gap\(index)", to: stored) }
        #expect(DismissedGaps.ids(in: stored).count == 300)
        #expect(DismissedGaps.ids(in: stored).contains("gap399"))
        // Asked to offer it again, it is gone from the list and nothing else is.
        stored = DismissedGaps.removing("gap399", from: stored)
        #expect(!DismissedGaps.ids(in: stored).contains("gap399"))
        #expect(DismissedGaps.ids(in: stored).count == 299)
    }
}

@MainActor
struct GPXTests {
    @Test func exportsTracksAndWaypoints() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let points = (0..<3).map { point(31.2 + Double($0) * 0.001, 121.4, Double($0) * 10) }
        let chunk = TrackChunk(points: points, mode: .walking, tripID: nil)
        let stay = Stay(arrival: points[0].timestamp, coordinate: points[0].coordinate)
        stay.customName = "家 & <学校>"
        context.insert(chunk)
        context.insert(stay)

        let xml = GPXDocument(name: "测试", chunks: [chunk], stays: [stay]).xml()
        #expect(xml.contains("<gpx version=\"1.1\""))
        #expect(xml.components(separatedBy: "<trkpt").count - 1 == 3)
        #expect(xml.contains("<wpt"))
        #expect(xml.contains("家 &amp; &lt;学校&gt;"))
        // Must be well-formed XML.
        let parser = XMLParser(data: Data(xml.utf8))
        #expect(parser.parse())
    }
}

struct FormattingTests {
    @Test func flags() {
        #expect(String.flag(for: "JP") == "🇯🇵")
        #expect(String.flag(for: "cn") == "🇨🇳")
        #expect(String.flag(for: nil) == "🏳️")
    }

    @Test func daysInIntervalIncludesBothEnds() {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000)).addingTimeInterval(22 * 3600)
        let days = calendar.days(in: DateInterval(start: start, duration: 4 * 3600))
        #expect(days.count == 2)
    }

    @Test func photoMetadataReadsNothingFromPlainData() {
        let metadata = PhotoMetadata(data: Data([0, 1, 2]))
        #expect(metadata.date == nil)
        #expect(metadata.coordinate == nil)
    }
}

@MainActor
struct RoundTwoTests {
    private func stay(_ name: String, _ lat: Double, _ lon: Double, arrival: Date, hours: Double,
                      in context: ModelContext) -> Stay {
        let stay = Stay(arrival: arrival, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
        stay.departure = arrival.addingTimeInterval(hours * 3600)
        stay.placeName = name
        stay.city = "上海"
        context.insert(stay)
        return stay
    }

    @Test func routeHistoryFindsEveryCommute() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let base = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        var homes: [Stay] = [], schools: [Stay] = []
        for day in 0..<5 {
            let morning = base.addingTimeInterval(Double(day) * 86_400)
            homes.append(stay("家", 31.2245, 121.4466, arrival: morning, hours: 8, in: context))
            // 30, 35, 40, 45, 50 minutes to school.
            let arrival = morning.addingTimeInterval(8 * 3600 + Double(30 + day * 5) * 60)
            schools.append(stay("学校", 31.2989, 121.5016, arrival: arrival, hours: 8, in: context))
        }
        try context.save()

        let trips = RouteHistory.trips(from: homes[0], to: schools[0], in: context)
        #expect(trips.count == 5)
        #expect(trips.map(\.duration).min() == TimeInterval(30 * 60))
        #expect(trips.first!.departure > trips.last!.departure) // newest first
        // School → home here spans the night (over 4 h), which isn't one trip.
        #expect(RouteHistory.trips(from: schools[0], to: homes[0], in: context).isEmpty)
    }

    @Test func placeVisitsGroupByNameAndDistance() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let a = stay("Manner Coffee", 31.2968, 121.5122, arrival: base, hours: 1, in: context)
        let b = stay("Manner Coffee", 31.2969, 121.5121, arrival: base.addingTimeInterval(86_400), hours: 1, in: context)
        // Same chain, different shop across town: a different place.
        let c = stay("Manner Coffee", 31.2245, 121.4466, arrival: base.addingTimeInterval(2 * 86_400), hours: 1, in: context)
        let groups = PlaceVisits.group([a, b, c])
        #expect(groups.count == 2)
        #expect(groups.contains { $0.visits.count == 2 })
        #expect(PlaceVisits.around(a, in: [a, b, c]).visits.count == 2)
        // Two places of one name are still two rows in a list.
        #expect(Set(groups.map(\.id)).count == 2)
        // A spot named only after its city isn't listed on the city's page.
        let photo = Stay(arrival: base, coordinate: .init(latitude: 30.66, longitude: 104.06))
        photo.city = "成都市"
        let street = stay("核桃堰路", 30.67, 104.07, arrival: base, hours: 1, in: context)
        street.city = "成都市"
        #expect(CityDetailView.isOnlyTheCity(PlaceVisits.group([photo])[0], city: "成都市"))
        #expect(CityDetailView.isOnlyTheCity(PlaceVisits(name: "成都", visits: [street]), city: "成都市"))
        #expect(!CityDetailView.isOnlyTheCity(PlaceVisits.group([street])[0], city: "成都市"))
    }

    @MainActor @Test func aDayOpenedFromATripLeadsBackToIt() {
        let navigator = AppNavigator()
        let today = navigator.day
        navigator.section = .trips
        navigator.show(day: Date(timeIntervalSince1970: 1_790_000_000))
        #expect(navigator.section == .today && navigator.origin == .trips)
        navigator.goBack()
        #expect(navigator.section == .trips && navigator.origin == nil && navigator.day == today)
        // Leaving by another tab forgets the way back.
        navigator.show(day: Date(timeIntervalSince1970: 1_790_000_000))
        navigator.section = .stats
        #expect(navigator.origin == nil)
    }

    @Test func speedFormatting() {
        #expect(Format.speed(10).contains("36"))
        // The same short unit in every language, so it fits beside the other figures.
        #expect(Format.speed(10).hasSuffix(" km/h"))
    }
}

@MainActor
struct RoundFourTests {
    @Test func gpxRoundTripAndNoDuplicates() throws {
        let source = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let points = (0..<50).map { point(31.2 + Double($0) * 0.0005, 121.4, Double($0) * 10) }
        let chunk = TrackChunk(points: points, mode: .walking, tripID: nil)
        source.insert(chunk)
        let xml = GPXDocument(name: "测试", chunks: [chunk], stays: []).xml()
        let url = URL.temporaryDirectory.appending(path: "roundtrip-\(UUID().uuidString).gpx")
        try xml.write(to: url, atomically: true, encoding: .utf8)

        let target = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let first = try GPXImporter.importFile(at: url, into: target)
        #expect(first.tracks == 1)
        #expect(first.points == 50)
        let imported = try target.fetch(FetchDescriptor<TrackChunk>())
        #expect(imported.count == 1)
        #expect(abs(imported[0].distance - chunk.distance) < 1)

        let second = try GPXImporter.importFile(at: url, into: target)
        #expect(second.tracks == 0)
        #expect(second.skippedDuplicates == 1)
        #expect(try target.fetchCount(FetchDescriptor<TrackChunk>()) == 1)
    }

    /// Our own export can split a track (privacy zones) so times no longer match exactly;
    /// re-importing it must still add nothing, places included.
    @Test func reimportingSplitExportAddsNothing() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let points = (0..<100).map { point(31.2 + Double($0) * 0.0005, 121.4, Double($0) * 10) }
        let chunk = TrackChunk(points: points, mode: .walking, tripID: nil)
        let stay = Stay(arrival: points[0].timestamp, coordinate: points[0].coordinate)
        stay.placeName = "起点"
        context.insert(chunk)
        context.insert(stay)
        try context.save()

        // Simulate an export that cut the track in two around a hidden area.
        let first = TrackChunk(points: Array(points[0..<40]), mode: .walking, tripID: nil)
        let second = TrackChunk(points: Array(points[55..<100]), mode: .walking, tripID: nil)
        let xml = GPXDocument(name: "split", chunks: [first, second], stays: [stay]).xml()
        let url = URL.temporaryDirectory.appending(path: "split-\(UUID().uuidString).gpx")
        try xml.write(to: url, atomically: true, encoding: .utf8)

        let result = try GPXImporter.importFile(at: url, into: context)
        #expect(result.tracks == 0)
        #expect(result.places == 0)
        #expect(try context.fetchCount(FetchDescriptor<TrackChunk>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<Stay>()) == 1)
    }

    @Test func importRejectsGarbage() throws {
        let url = URL.temporaryDirectory.appending(path: "bad-\(UUID().uuidString).gpx")
        try "not a gpx file".write(to: url, atomically: true, encoding: .utf8)
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        #expect(throws: (any Error).self) { try GPXImporter.importFile(at: url, into: context) }
    }

    @Test func privacyZoneCutsTrack() {
        let zones = PrivacyZones.shared
        let home = CLLocationCoordinate2D(latitude: 31.2, longitude: 121.4)
        zones.add(name: "测试家", at: home)
        defer { if let zone = zones.zone(near: home) { zones.remove(zone) } }
        // Walk from 1 km south of home, through it, to 1 km north.
        let walk = (0...40).map { point(31.191 + Double($0) * 0.00045, 121.4, Double($0) * 10) }
        let segments = zones.visibleSegments(of: walk)
        #expect(segments.count == 2)
        #expect(segments.allSatisfy { $0.allSatisfy { !zones.isHidden($0.coordinate) } })
    }
}

@MainActor
struct ScaleTests {
    /// Three years of everyday life: ~6 stays a day.
    @Test func insightsStayFastWithYearsOfData() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let places: [(Double, Double, String, String)] = [
            (31.2245, 121.4466, "CN", "上海"), (31.2989, 121.5016, "CN", "上海"), (31.2968, 121.5122, "CN", "上海"),
            (35.6586, 139.7454, "JP", "东京"), (48.8584, 2.2945, "FR", "巴黎"), (40.7580, -73.9855, "US", "纽约"),
        ]
        var stays: [Stay] = []
        for day in 0..<(365 * 3) {
            for slot in 0..<6 {
                let place = places[(day / 90 % 2 == 1 && slot > 2) ? 3 + (day % 3) : slot % 3]
                let stay = Stay(arrival: base.addingTimeInterval(Double(day) * 86_400 + Double(slot) * 4 * 3600),
                                coordinate: CLLocationCoordinate2D(latitude: place.0 + Double(day % 7) * 0.0002, longitude: place.1))
                stay.departure = stay.arrival.addingTimeInterval(3 * 3600)
                stay.countryCode = place.2
                stay.city = place.3
                stays.append(stay)
            }
        }
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            let insights = WorldInsights(stays: stays)
            #expect(insights.countries.count == 4)
            #expect(insights.trackedDays >= 365 * 3)
        }
        #expect(elapsed < .seconds(3), "WorldInsights took \(elapsed) for \(stays.count) stays")
        _ = context
    }
}

struct TripDateTests {
    @Test func singleDayTripShowsOneDate() {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_800_000_000))
        let trip = Trip(title: "t", startDate: day)
        trip.endDate = calendar.date(byAdding: .day, value: 1, to: day)
        #expect(trip.dateRangeText == day.formatted(.dateTime.year().month().day().locale(appLocale)))

        trip.endDate = calendar.date(byAdding: .day, value: 3, to: day)
        #expect(trip.dateRangeText != day.formatted(.dateTime.year().month().day().locale(appLocale)))
    }
}

struct CityNameTests {
    @Test(arguments: [
        ("Minato", "Minato, Tokyo", "JP", "Tokyo"),
        ("港区", "港区, 东京都", "JP", "东京"),
        ("千代田区", "日本东京千代田区", "JP", "东京"),
        ("Shanghai", "Huangpu River, Shanghai", "CN", "Shanghai"),
        ("Hangzhou", "West Lake, Hangzhou, Zhejiang", "CN", "Hangzhou"),
        ("杭州", "西湖 中国浙江杭州", "CN", "杭州"),
        ("Kyoto", "Kyoto, Kyoto", "JP", "Kyoto"),
        ("City of Westminster, London", "London, England", "GB", "London"),
        ("New York", "New York, NY", "US", "New York"),
        ("Hangzhou", "Hangzhou, Zhejiang", "CN", "Hangzhou"),
        ("Shanghai", "Shanghai", "CN", "Shanghai"),
        ("上海", "中国上海市上海", "CN", "上海"),
        ("杭州", "中国浙江杭州", "CN", "杭州"),
    ])
    func normalizesCities(city: String, context: String, code: String, expected: String) {
        #expect(CityName.normalized(cityName: city, shortContext: context, countryCode: code) == expected)
    }

    @Test func hongKongAndMacauAreOneCityEach() {
        #expect(CityName.normalized(cityName: "中环", shortContext: "中国香港特别行政区中环", countryCode: "HK", regionName: "中国香港特别行政区") == "香港")
        #expect(CityName.normalized(cityName: "Central", shortContext: "Central, Central", countryCode: "HK", regionName: "Hong Kong SAR, China") == "Hong Kong")
    }

    @Test func aPlaceNamedAfterItsCityIsNotDoubled() {
        #expect(CityName.street("北京北京首都国际机场", name: "北京首都国际机场", city: "北京") == "北京首都国际机场")
        #expect(CityName.street("上海延安东路", name: "延安东路", city: "上海") == "上海延安东路")
        #expect(CityName.street("Beijing Capital International Airport, Beijing", name: "Beijing Capital International Airport", city: "Beijing")
                == "Beijing Capital International Airport, Beijing")
        #expect(CityName.street(nil, name: "Eiffel Tower", city: "Paris") == "Eiffel Tower")
    }

    @Test func fallsBackToCityNameWithoutContext() {
        #expect(CityName.normalized(cityName: "Brooklyn", shortContext: "", countryCode: "US") == "Brooklyn")
        #expect(CityName.normalized(cityName: nil, shortContext: nil, countryCode: nil) == nil)
    }
}

struct ImportDuplicateTests {
    @Test func coverageThreshold() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let recorded = [DateInterval(start: base, duration: 3600)]
        // Fully inside an existing track: duplicate.
        #expect(GPXImporter.isAlreadyRecorded(DateInterval(start: base.addingTimeInterval(600), duration: 600), in: recorded))
        // Only half covered: new data.
        #expect(!GPXImporter.isAlreadyRecorded(DateInterval(start: base.addingTimeInterval(1800), duration: 3600), in: recorded))
        // A different day entirely.
        #expect(!GPXImporter.isAlreadyRecorded(DateInterval(start: base.addingTimeInterval(86_400), duration: 600), in: recorded))
    }
}

@MainActor
struct HomeBaseTests {
    @Test func homeIsFoundByDistanceNotName() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let today = Calendar.current.startOfDay(for: Date())
        for day in 1...10 {
            let stay = Stay(arrival: today.addingTimeInterval(-Double(day) * 86_400 + 8 * 3600),
                            coordinate: CLLocationCoordinate2D(latitude: 31.2245, longitude: 121.4466))
            stay.departure = stay.arrival.addingTimeInterval(3600)
            stay.city = day.isMultiple(of: 2) ? "上海" : "Shanghai" // same city, two languages
            context.insert(stay)
        }
        let home = try #require(TripSuggestionCard.homeBase(in: context))
        let pudong = Stay(arrival: today, coordinate: CLLocationCoordinate2D(latitude: 31.24, longitude: 121.50))
        let hangzhou = Stay(arrival: today, coordinate: CLLocationCoordinate2D(latitude: 30.25, longitude: 120.15))
        #expect(!TripSuggestionCard.isAway(pudong, from: home))
        #expect(TripSuggestionCard.isAway(hangzhou, from: home))
    }
}

struct AvatarTests {
    @Test @MainActor func cropsToACentredSquareAndCapsTheSize() throws {
        let wide = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 800)).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        }
        let square = try #require(AccountManager.squareAvatar(from: wide))
        #expect(square.size.width == square.size.height)
        #expect(square.size.width <= AccountManager.avatarSide)

        let small = UIGraphicsImageRenderer(size: CGSize(width: 90, height: 120),
                                            format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { _ in }
        #expect(AccountManager.squareAvatar(from: small)?.size == CGSize(width: 90, height: 90))
    }
}

struct AppLanguageTests {
    @Test func explicitChoicesResolveToThemselves() {
        #expect(AppLanguage.chinese.resolved == "zh-Hans")
        #expect(AppLanguage.english.resolved == "en")
        #expect(AppLanguage.english.locale.language.languageCode == .english)
        #expect(AppLanguage.traditionalChinese.resolved == "zh-Hant")
        #expect(AppLanguage.japanese.resolved == "ja")
        #expect(AppLanguage.japanese.locale.language.languageCode == .japanese)
        #expect(["zh-Hans", "zh-Hant", "en", "ja"].contains(AppLanguage.system.resolved))
    }

    @Test func everyLanguageHasItsStrings() {
        for language in ["zh-Hant", "en", "ja"] {
            #expect(Bundle.main.path(forResource: language, ofType: "lproj") != nil, "\(language)")
        }
    }

    /// The app's own Chinese is converted by phrase: a kilometre keeps its 里, "inside" doesn't.
    @Test func traditionalChineseIsConvertedByPhrase() {
        #expect("广州".traditional == "廣州")
        #expect("公里".traditional == "公里")
        #expect("头发".traditional == "頭髮")
    }

    @Test func japaneseHasEveryNameTheAppCarries() {
        var missing: [String] = []
        func need(_ chinese: String) { if ContentText.japanese(for: chinese) == nil { missing.append(chinese) } }
        for place in MustSee.china + MustSee.world {
            need(place.name); need(place.region)
            if let story = MustSee.story(place.id) { need(story.text); need(story.season) }
        }
        Province.all.forEach { need($0.chineseName) }
        WorldCities.all.forEach { need($0.chinese) }
        #expect(missing.isEmpty, "\(missing.prefix(10))")
    }

    @Test func everyLanguageIsNamedInItself() {
        #expect(AppLanguage.chinese.nativeName == "简体中文")
        #expect(AppLanguage.english.nativeName == "English")
        #expect(AppLanguage.traditionalChinese.nativeName == "繁體中文")
        #expect(AppLanguage.japanese.nativeName == "日本語")
    }
}

struct WatchLinkTests {
    @Test func snapshotFromAnOlderAppVersionStillDecodes() throws {
        // An iPhone on an older version doesn't send fields added later.
        let old = #"{"generatedAt": 0, "language": "en", "distance": 1200}"#
        let snapshot = try #require(WatchSnapshot.decode(Data(old.utf8)))
        #expect(snapshot.language == "en")
        #expect(snapshot.distance == 1200)
        #expect(snapshot.isEnabled)
        #expect(snapshot.receivedRecordings.isEmpty)
    }

    @Test func recordingInfoSurvivesTheTrip() throws {
        let info = WatchRecordingInfo(id: UUID(), activity: .hiking, start: Date(timeIntervalSince1970: 1_800_000_000),
                                      end: Date(timeIntervalSince1970: 1_800_003_600), distance: 5400)
        #expect(WatchRecordingInfo(metadata: info.metadata) == info)
        #expect(WatchRecordingInfo(metadata: ["other": 1]) == nil)
    }

    @Test func routeIsSplitAtGapsAndKeptWithinBudget() {
        let morning = (0..<3000).map { point(31.2 + Double($0) * 0.00001, 121.4 + sin(Double($0) / 40) * 0.001, Double($0) * 2) }
        let evening = (0..<500).map { point(31.3, 121.5 + Double($0) * 0.0001, 20_000 + Double($0) * 2) }
        let segments = WatchBridge.segments(from: [
            (morning[0].timestamp, morning[2999].timestamp, morning),
            (evening[0].timestamp, evening[499].timestamp, evening),
        ])
        #expect(segments.count == 2)
        #expect(segments.reduce(0) { $0 + $1.count } <= 600)
        #expect(segments[0].first?.lat == morning[0].latitude)
        #expect(segments[1].last?.lon == evening[499].longitude)
    }

    @Test func nearbyChunksJoinIntoOneLine() {
        let a = (0..<20).map { point(31.2, 121.4 + Double($0) * 0.0002, Double($0) * 10) }
        let b = (0..<20).map { point(31.2, 121.404 + Double($0) * 0.0002, 300 + Double($0) * 10) }
        let segments = WatchBridge.segments(from: [(a[0].timestamp, a[19].timestamp, a), (b[0].timestamp, b[19].timestamp, b)])
        #expect(segments.count == 1)
    }
}

@MainActor
struct WatchRecordingImportTests {
    private func recording(start: TimeInterval = 0, minutes: Int = 30) -> ([TrackPoint], WatchRecordingInfo) {
        let points = (0...(minutes * 6)).map { point(31.2 + Double($0) * 0.0001, 121.4, start + Double($0) * 10) }
        let info = WatchRecordingInfo(id: UUID(), activity: .hiking, start: points[0].timestamp,
                                      end: points[points.count - 1].timestamp, distance: TrackPoint.distance(of: points))
        return (points, info)
    }

    @Test func becomesATripWithItsRoute() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let (points, info) = recording()
        let trip = try #require(WatchRecordingImporter.importRecording(points: points, info: info, into: context))
        #expect(trip.id == info.id)
        #expect(trip.endDate == info.end)
        #expect(trip.coverEmoji == "🥾")
        let chunks = try context.fetch(FetchDescriptor<TrackChunk>())
        #expect(chunks.reduce(0) { $0 + $1.pointCount } >= points.count)
        #expect(chunks.allSatisfy { $0.tripID == info.id && $0.mode == .walking })
        #expect(WatchRecordingImporter.receivedIDs.first == info.id)
    }

    @Test func arrivingTwiceDoesNothingNew() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let (points, info) = recording()
        WatchRecordingImporter.importRecording(points: points, info: info, into: context)
        WatchRecordingImporter.importRecording(points: points, info: info, into: context)
        #expect(try context.fetchCount(FetchDescriptor<Trip>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<TrackChunk>()) == 1)
    }

    @Test func routeTheIPhoneAlreadyRecordedIsntDoubled() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let (points, info) = recording()
        // The iPhone was along and recorded the same half hour.
        context.insert(TrackChunk(points: points, mode: .walking, tripID: nil))
        let trip = try #require(WatchRecordingImporter.importRecording(points: points, info: info, into: context))
        #expect(try context.fetchCount(FetchDescriptor<TrackChunk>()) == 1)
        #expect(trip.interval.duration > 0)
    }
}

struct LinkedRecordingTests {
    @Test func elevationGainIgnoresGPSJitter() {
        // Wobbling ±3 m around 100 m, then a 40 m climb in steps and a small wobble at the top.
        let altitudes = [100.0, 103, 98, 101, 97, 100, 110, 120, 130, 140, 138, 141]
        let points = altitudes.enumerated().map { i, altitude in
            TrackPoint(latitude: 31.2, longitude: 121.4, altitude: altitude, speed: 1, accuracy: 5,
                       timestamp: Date(timeIntervalSince1970: Double(i) * 10))
        }
        #expect(TrackPoint.elevationGain(of: points) == 40)
    }

    @Test func paceReadsLikeAFitnessApp() {
        #expect(Format.pace(secondsPerKilometre: 365) == "6'05\" /km")
    }

    @Test func workoutTypeRoundTrips() {
        for activity in ActivityType.allCases {
            #expect(ActivityType(workoutType: activity.workoutType) == activity)
        }
    }

    @Test @MainActor func watchRecordingJoinsTheIPhoneTripItWasStartedFrom() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let trip = Trip(title: "外滩", startDate: Date(timeIntervalSince1970: 1_800_000_000))
        context.insert(trip)
        let points = (0...60).map { point(31.24 - Double($0) * 0.0002, 121.49, Double($0) * 10) }
        let info = WatchRecordingInfo(id: UUID(), activity: .walking, start: points[0].timestamp,
                                      end: points[60].timestamp, distance: TrackPoint.distance(of: points), tripID: trip.id)
        let result = WatchRecordingImporter.importRecording(points: points, info: info, into: context)
        #expect(result?.id == trip.id)
        #expect(try context.fetchCount(FetchDescriptor<Trip>()) == 1)
        let chunks = try context.fetch(FetchDescriptor<TrackChunk>())
        #expect(!chunks.isEmpty && chunks.allSatisfy { $0.tripID == trip.id })
    }

    @Test func activeRecordingTravelsInTheSnapshot() throws {
        var snapshot = WatchSnapshot()
        snapshot.activeRecording = ActiveRecording(tripID: UUID(), title: "徒步", emoji: "🥾", start: Date(), watchActivity: .hiking)
        let decoded = try #require(WatchSnapshot.decode(snapshot.encoded()))
        #expect(decoded.activeRecording == snapshot.activeRecording)
    }
}

struct ChinaCoordinatesTests {
    @Test(arguments: [
        // WGS-84 → GCJ-02 reference values from the published transform.
        (31.1774276, 121.5272106, 31.17530398364597, 121.531541859215),
        (39.911954, 116.377817, 39.91334545536069, 116.38404722455657),
        (22.543847, 113.912316, 22.540796131694766, 113.9171764808363),
    ])
    func matchesTheReferenceTransform(lat: Double, lon: Double, gcjLat: Double, gcjLon: Double) {
        let shifted = CLLocationCoordinate2D(latitude: lat, longitude: lon).onMap
        #expect(abs(shifted.latitude - gcjLat) < 1e-6)
        #expect(abs(shifted.longitude - gcjLon) < 1e-6)
    }

    @Test(arguments: [
        ("北京", 39.9042, 116.4074), ("上海", 31.2304, 121.4737), ("深圳蛇口", 22.4855, 113.9150),
        ("深圳福田口岸", 22.5200, 114.0700), ("珠海拱北", 22.2220, 113.5520), ("横琴", 22.1200, 113.5300),
        ("厦门", 24.4798, 118.0894), ("平潭", 25.5000, 119.7800), ("三亚", 18.2528, 109.5119), ("海口", 20.0440, 110.1999),
        ("北海", 21.4810, 109.1200), ("拉萨", 29.6520, 91.1720), ("日喀则", 29.2670, 88.8800), ("乌鲁木齐", 43.8256, 87.6168),
        ("喀什", 39.4704, 75.9898), ("塔城", 46.7460, 82.9800), ("阿勒泰", 47.8440, 88.1400), ("哈尔滨", 45.8038, 126.5349),
        ("黑河", 50.2450, 127.4900), ("丹东", 40.1240, 124.3900), ("延吉", 42.9000, 129.5000), ("满洲里", 49.5970, 117.4300),
        ("海拉尔", 49.2120, 119.7400), ("二连浩特", 43.6500, 111.9800), ("瑞丽", 24.0100, 97.8500), ("腾冲", 25.0200, 98.5000),
        ("景洪", 22.0100, 100.8000), ("河口", 22.5200, 103.9500), ("东兴", 21.5480, 107.9700), ("凭祥", 22.1100, 106.7500),
    ])
    func mainlandCitiesShift(name: String, lat: Double, lon: Double) {
        #expect(ChinaCoordinates.isInMainland(CLLocationCoordinate2D(latitude: lat, longitude: lon)), "\(name)")
    }

    @Test(arguments: [
        ("香港中环", 22.2819, 114.1580), ("香港罗湖", 22.5280, 114.1130), ("大屿山", 22.2600, 113.9500), ("澳门", 22.1987, 113.5439),
        ("氹仔", 22.1560, 113.5560), ("台北", 25.0330, 121.5654), ("高雄", 22.6273, 120.3014), ("金门", 24.4500, 118.3500),
        ("马祖", 26.1600, 119.9400), ("首尔", 37.5665, 126.9780), ("平壤", 39.0392, 125.7625), ("东京", 35.6762, 139.6503),
        ("乌兰巴托", 47.8864, 106.9057), ("乔巴山", 48.0700, 114.5000), ("符拉迪沃斯托克", 43.1155, 131.8855),
        ("哈巴罗夫斯克", 48.4800, 135.0700), ("河内", 21.0278, 105.8342), ("万象", 17.9757, 102.6331), ("曼谷", 13.7563, 100.5018),
        ("仰光", 16.8409, 96.1735), ("密支那", 25.3800, 97.4000), ("腊戍", 22.9400, 97.7500), ("加德满都", 27.7172, 85.3240),
        ("新德里", 28.6139, 77.2090), ("阿拉木图", 43.2220, 76.8512), ("比什凯克", 42.8746, 74.5698), ("新加坡", 1.3521, 103.8198),
    ])
    func placesOutsideTheMainlandStayPut(name: String, lat: Double, lon: Double) {
        let c = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        #expect(!ChinaCoordinates.isInMainland(c), "\(name)")
        #expect(c.onMap.latitude == lat && c.onMap.longitude == lon)
    }
}

struct ProvinceTests {
    // What Apple's geocoder actually returns (checked against the live service), as
    // (country code, cityWithContext, city) → expected province.
    @Test(arguments: [
        ("CN", "中国浙江杭州", "杭州", "zhejiang"), ("CN", "中国山西太原", "太原", "shanxi"), ("CN", "中国陕西西安", "西安", "shaanxi"),
        ("CN", "中国西藏自治区拉萨", "拉萨", "xizang"), ("CN", "", "内蒙古自治区", "neimenggu"), ("CN", "", "广西壮族自治区", "guangxi"),
        ("CN", "中国重庆市重庆", "重庆", "chongqing"), ("CN", "", "上海", "shanghai"),
        ("CN", "Hangzhou, Zhejiang, China", "Hangzhou", "zhejiang"), ("CN", "Taiyuan, Shanxi, China", "Taiyuan", "shanxi"),
        ("CN", "Xi'an, Shaanxi, China", "Xi'an", "shaanxi"), ("CN", "Lhasa, Tibet, China", "Lhasa", "xizang"),
        ("CN", "", "Inner Mongolia", "neimenggu"), ("CN", "", "Xinjiang", "xinjiang"), ("CN", "Shanghai, China", "Shanghai", "shanghai"),
        ("HK", "Central, Central, Hong Kong SAR, China", "Central", "hongkong"), ("MO", "", "Macao", "macau"), ("TW", "", "Xinyi District", "taiwan"),
    ])
    func findsTheProvince(code: String, region: String, city: String, expected: String) {
        #expect(Province.containing(countryCode: code, region: region.isEmpty ? nil : region, city: city)?.id == expected)
    }

    @Test func placesAbroadHaveNoProvince() {
        #expect(Province.containing(countryCode: "JP", region: "Kyoto, Japan", city: "京都") == nil)
    }

    @Test func tileMapHas34DivisionsWithoutOverlap() {
        #expect(Province.all.count == 34)
        #expect(Set(Province.all.map { "\($0.row),\($0.column)" }).count == 34)
        #expect(Province.all.allSatisfy { $0.row < Province.rows && $0.column < Province.columns })
    }

    @Test func everyCountryBelongsToAContinent() {
        let codes = Continent.all.flatMap(\.regions)
        #expect(codes.count > 200)
        #expect(Set(codes).isSuperset(of: ["CN", "JP", "SG", "US", "FR", "BR", "AU", "ZA"]))
    }
}

@MainActor
struct YearReportTests {
    private func stay(_ name: String?, city: String, code: String, lat: Double, lon: Double,
                      _ y: Int, _ m: Int, _ d: Int, hours: Double = 2) -> Stay {
        let start = Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 9))!
        let stay = Stay(arrival: start, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
        stay.departure = start.addingTimeInterval(hours * 3600)
        stay.city = city
        stay.countryCode = code
        stay.customName = name
        return stay
    }

    @Test func sameCityUnderTwoNamesCountsOnce() {
        let stays = [stay(nil, city: "上海", code: "CN", lat: 31.23, lon: 121.47, 2026, 3, 1),
                     stay(nil, city: "Shanghai", code: "CN", lat: 31.20, lon: 121.44, 2026, 3, 2),
                     stay(nil, city: "苏州", code: "CN", lat: 31.30, lon: 120.58, 2026, 3, 3)]
        let names = CityNames.canonical(for: stays)
        #expect(Set(names.values).count == 2)
        #expect(names["CN|Shanghai"] == names["CN|上海"])
        #expect(WorldInsights(stays: stays).cityCount == 2)
    }

    @Test func reportFindsTheStandoutsAndWhatWasNew() {
        let home = (31.23, 121.47)
        var stays = [stay("家", city: "上海", code: "CN", lat: home.0, lon: home.1, 2025, 12, 20, hours: 200)]
        for day in 1...10 { stays.append(stay("家", city: "上海", code: "CN", lat: home.0, lon: home.1, 2026, 1, day, hours: 14)) }
        for day in 1...4 { stays.append(stay("健身房", city: "上海", code: "CN", lat: 31.20, lon: 121.50, 2026, 2, day)) }
        stays.append(stay(nil, city: "京都", code: "JP", lat: 35.01, lon: 135.77, 2026, 5, 1, hours: 30))
        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 5, day: 1, hour: 8))!
        let movements = [YearReport.Movement(start: day, distance: 12_000, mode: .walking),
                         YearReport.Movement(start: day, distance: 1_500_000, mode: .flying),
                         YearReport.Movement(start: day.addingTimeInterval(-86_400 * 30), distance: 30_000, mode: .automotive)]

        let report = YearReport.make(year: 2026, stays: stays, movements: movements, steps: [], trips: [])
        #expect(report.distance == 1_542_000)
        #expect(report.flightDistance == 1_500_000)
        #expect(report.groundDistance == 42_000)
        #expect(report.longestDay?.distance == 30_000)
        #expect(report.favoritePlace?.name == "健身房")
        #expect(report.favoritePlace?.visits == 4)
        #expect(report.farthestPlace?.name == "京都")
        #expect(report.newCountries == ["JP"])
        #expect(report.countries.first == "CN")
    }

    @Test func reportOpensOnTheLatestYearWithSomethingInIt() {
        let calendar = Calendar.current
        func date(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
        #expect(YearReportView.defaultYear(among: [2026, 2025], now: date(2026, 10, 31)) == 2026)
        #expect(YearReportView.defaultYear(among: [2025, 2024], now: date(2026, 10, 31)) == 2025)
        #expect(YearReportView.defaultYear(among: [2026, 2025], now: date(2026, 1, 5)) == 2025)
        #expect(YearReportView.defaultYear(among: [2026], now: date(2026, 1, 5)) == 2026)
        #expect(YearReportView.defaultYear(among: [2026, 2025], now: date(2026, 1, 20)) == 2026)
    }

    @Test func homeCityUnderAnotherNameIsNotAFirst() {
        let stays = [stay(nil, city: "上海", code: "CN", lat: 31.23, lon: 121.47, 2026, 3, 1, hours: 20),
                     stay(nil, city: "上海", code: "CN", lat: 31.23, lon: 121.47, 2026, 3, 2, hours: 20),
                     stay(nil, city: "Shanghai", code: "CN", lat: 31.20, lon: 121.44, 2026, 3, 3),
                     stay(nil, city: "苏州", code: "CN", lat: 31.30, lon: 120.58, 2026, 3, 4)]
        let home = HomeBase(latitude: 31.20, longitude: 121.44, countryCode: "CN", city: "Shanghai")
        let firsts = LifeFirsts.find(stays: stays, home: home, country: "CN").firsts.filter { $0.kind == .city }
        #expect(firsts.count == 1)
        #expect(firsts.first?.title.contains("苏州") == true)
    }

    @Test func firstsAreOnlyAboutPlacesAndKnowWhereTheyWere() {
        let stays = [stay(nil, city: "上海", code: "CN", lat: 31.23, lon: 121.47, 2026, 3, 1, hours: 20),
                     stay(nil, city: "上海", code: "CN", lat: 31.23, lon: 121.47, 2026, 3, 2, hours: 20),
                     stay(nil, city: "吉隆坡", code: "MY", lat: 3.139, lon: 101.687, 2026, 3, 5, hours: 30)]
        let home = HomeBase(latitude: 31.23, longitude: 121.47, countryCode: "CN", city: "上海")
        let firsts = LifeFirsts.find(stays: stays, home: home, country: "CN").firsts
        // Nothing about a first night away or a first flight: a history brought in from photos can't know.
        #expect(firsts.allSatisfy { [.beginning, .abroad, .country, .city, .mustSee].contains($0.kind) })
        let abroad = firsts.first { $0.kind == .abroad }
        #expect(abroad?.countryCode == "MY")
        // Enough to find a photo taken there.
        #expect(abroad?.latitude == 3.139)
        #expect(abroad?.until != nil)
    }

    @Test func aRouteSpanCoversItsOwnDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        calendar.firstWeekday = 2
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 15)))
        func day(_ m: Int, _ d: Int, year: Int = 2026) -> Date { calendar.date(from: DateComponents(year: year, month: m, day: d))! }
        #expect(RouteSpan.today.interval(now: now, calendar: calendar) == DateInterval(start: day(11, 10), end: day(11, 11)))
        #expect(RouteSpan.week.interval(now: now, calendar: calendar) == DateInterval(start: day(11, 9), end: day(11, 16)))
        #expect(RouteSpan.month.interval(now: now, calendar: calendar) == DateInterval(start: day(11, 1), end: day(12, 1)))
        #expect(RouteSpan.year.interval(now: now, calendar: calendar) == DateInterval(start: day(1, 1), end: day(1, 1, year: 2027)))
        #expect(RouteSpan.past(2024).interval(now: now, calendar: calendar) == DateInterval(start: day(1, 1, year: 2024), end: day(1, 1, year: 2025)))
        #expect(RouteSpan.all.interval(now: now, calendar: calendar) == nil)
    }

    @Test func aCrashStackIsReadDownToWhereItHappened() throws {
        let json = """
        {"callStackTree":{},"callStacks":[
          {"threadAttributed":false,"callStackRootFrames":[{"binaryName":"UIKitCore","offsetIntoBinaryTextSegment":1}]},
          {"threadAttributed":true,"callStackRootFrames":[{"binaryName":"libswiftCore.dylib","offsetIntoBinaryTextSegment":120,
             "subFrames":[{"binaryName":"RecordPath","offsetIntoBinaryTextSegment":4096,
               "subFrames":[{"binaryName":"RecordPath","offsetIntoBinaryTextSegment":8192}]}]}]}
        ]}
        """
        let frames = CrashReports.frames(in: Data(json.utf8))
        #expect(frames == ["libswiftCore.dylib+120", "RecordPath+4096", "RecordPath+8192"])
        #expect(CrashReports.frames(in: Data("not json".utf8)).isEmpty)
    }

    @Test func summariesWaitWhenNobodyIsLooking() {
        // In front: at once. In the background: at most one every five minutes.
        #expect(PlaceSummaries.delay(active: true, sinceLast: 0) == 1.5)
        #expect(PlaceSummaries.delay(active: false, sinceLast: 0) == 300)
        #expect(PlaceSummaries.delay(active: false, sinceLast: 200) == 100)
        #expect(PlaceSummaries.delay(active: false, sinceLast: 4000) == 1.5)
    }

    @Test func aShortHistoryDoesNotMakeEverythingNew() {
        let now = Date()
        let recent = (1...5).map { day -> Stay in
            let s = Stay(arrival: now.addingTimeInterval(-Double(day) * 86_400),
                         coordinate: CLLocationCoordinate2D(latitude: 31 + Double(day) * 0.01, longitude: 121))
            s.departure = s.arrival.addingTimeInterval(3600)
            return s
        }
        #expect(TravellerPortrait(stays: recent, chunks: [], home: nil, now: now).newPlaces == 0)
    }

    @Test func firstYearHasNothingToCallNew() {
        let stays = [stay(nil, city: "上海", code: "CN", lat: 31.23, lon: 121.47, 2026, 3, 1)]
        let report = YearReport.make(year: 2026, stays: stays, movements: [], steps: [], trips: [])
        #expect(report.countries == ["CN"])
        #expect(report.newCountries.isEmpty)
        #expect(report.newCities.isEmpty)
    }
}

@MainActor
struct ArrivalNotificationTests {
    private func stay(city: String, region: String? = nil, code: String, lat: Double, lon: Double) -> Stay {
        let stay = Stay(arrival: Date(), coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
        stay.city = city
        stay.region = region
        stay.countryCode = code
        stay.tagState = .tagged
        return stay
    }

    private var history: [Stay] {
        [stay(city: "上海", code: "CN", lat: 31.23, lon: 121.47), stay(city: "杭州", region: "中国浙江杭州", code: "CN", lat: 30.27, lon: 120.15)]
    }

    @Test func newCountryWins() {
        let arrival = Notifier.firstArrival(stay(city: "东京", code: "JP", lat: 35.68, lon: 139.69), after: history)
        #expect(arrival?.id == "arrival.JP")
        #expect(arrival?.kind == .country)
    }

    @Test func sightsCelebrateOnlyTheFirstVisit() {
        let garden = stay(city: "苏州", code: "CN", lat: 31.3253, lon: 120.6283)
        garden.isLandmark = true
        #expect(Notifier.firstSight(garden, after: history)?.kind == .sight)
        let earlier = stay(city: "苏州", code: "CN", lat: 31.3255, lon: 120.6285)
        earlier.isLandmark = true
        #expect(Notifier.firstSight(garden, after: history + [earlier]) == nil)
        #expect(Notifier.firstSight(stay(city: "苏州", code: "CN", lat: 31.3, lon: 120.6), after: history) == nil)
    }

    @Test func celebrationsFindTheirMedal() {
        let item = Celebrations.Item(id: "milestone.countries.10", kind: .milestone, title: "", subtitle: "")
        #expect(item.milestone == Milestone(kind: .countries, threshold: 10))
        #expect(Celebrations.Item(id: "arrival.JP", kind: .country, title: "", subtitle: "").milestone == nil)
    }

    @Test func newProvinceWhenTheCountryIsKnown() {
        let arrival = Notifier.firstArrival(stay(city: "苏州", region: "中国江苏苏州", code: "CN", lat: 31.30, lon: 120.58), after: history)
        #expect(arrival?.id == "arrival.jiangsu")
    }

    @Test func newCityInAKnownProvince() {
        let arrival = Notifier.firstArrival(stay(city: "宁波", region: "中国浙江宁波", code: "CN", lat: 29.87, lon: 121.55), after: history)
        #expect(arrival?.id == "arrival.city.CN|宁波")
    }

    @Test func familiarPlacesAndTheVeryFirstPlaceStayQuiet() {
        #expect(Notifier.firstArrival(stay(city: "Shanghai", code: "CN", lat: 31.22, lon: 121.45), after: history) == nil)
        #expect(Notifier.firstArrival(stay(city: "上海", code: "CN", lat: 31.23, lon: 121.47), after: []) == nil)
    }
}

struct MilestoneTests {
    @Test @MainActor func reachedOnTheDayItHappened() {
        let days = (0..<12).map { Date(timeIntervalSince1970: 1_800_000_000 + Double($0) * 86_400) }
        let codes = ["CN", "JP", "KR", "TH", "SG", "FR"]
        let stays = codes.enumerated().map { i, code -> Stay in
            let stay = Stay(arrival: days[i * 2], coordinate: CLLocationCoordinate2D(latitude: Double(i * 5), longitude: Double(i * 7)))
            stay.departure = days[i * 2].addingTimeInterval(3600)
            stay.countryCode = code
            stay.city = "City\(i)"
            return stay
        }
        let movements = days.map { ($0, 60_000.0) }
        let progress = MilestoneProgress(stays: stays, movements: movements)
        let reached = Dictionary(uniqueKeysWithValues: progress.reached.map { ($0.id, $0.date) })
        #expect(reached["countries.3"] == days[4])
        #expect(reached["countries.5"] == days[8])
        #expect(reached["distance.500"] == days[8])
        #expect(reached["countries.10"] == nil)
        #expect(progress.next.contains { $0.id == "countries.10" && $0.current == 6 })
        #expect(progress.next.contains { $0.id == "distance.1000" })
    }
}

struct BadgeTests {
    @Test func everyMilestoneHasItsOwnLook() {
        for kind in Milestone.Kind.allCases {
            let symbols = kind.thresholds.map { Milestone(kind: kind, threshold: $0).symbol }
            #expect(Set(symbols).count == symbols.count, "\(kind) repeats a symbol")
            #expect(kind.colors.count == 2)
        }
        #expect(Milestone(kind: .distance, threshold: 100).tier == 0)
        #expect(Milestone(kind: .distance, threshold: 1_000).tier == 2)
    }

    @Test @MainActor func everyMilestoneIsListedReachedOrNot() {
        let progress = MilestoneProgress(stays: [], movements: [(Date(), 150_000)])
        #expect(progress.all.count == Milestone.Kind.allCases.reduce(0) { $0 + $1.thresholds.count })
        #expect(progress.all.first { $0.id == "distance.100" }?.isReached == true)
        #expect(progress.all.first { $0.id == "distance.500" }?.isReached == false)
        #expect(progress.all.first { $0.id == "distance.500" }?.fraction == 0.3)
    }

    @Test func rosetteFitsItsFrame() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        let bounds = Rosette(points: 18, depth: 0.05).path(in: rect).boundingRect
        #expect(rect.insetBy(dx: -0.5, dy: -0.5).contains(bounds))
        #expect(bounds.width > 95)
    }

    @Test func medalNumbersStayShort() {
        #expect(Milestone(kind: .distance, threshold: 100).badgeNumber == "100")
        #expect(Milestone(kind: .distance, threshold: 1_000).badgeNumber == "1K")
        #expect(Milestone(kind: .distance, threshold: 40_075).badgeNumber == "40K")
        #expect(Milestone(kind: .countries, threshold: 5).badgeNumber == "5")
    }
}

@MainActor
struct PostTests {
    @Test func photosPostedToAPlaceBelongToIt() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let stay = Stay(arrival: Date(), coordinate: CLLocationCoordinate2D(latitude: 31.24, longitude: 121.49))
        context.insert(stay)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 2000)).image { $0.fill(CGRect(x: 0, y: 0, width: 3000, height: 2000)) }
        let png = try #require(image.pngData())
        let photo = try #require(PhotoImport.makePhoto(from: png, fallbackDate: stay.arrival, fallbackCoordinate: stay.coordinate))
        photo.stay = stay
        context.insert(photo)
        try context.save()
        #expect(stay.photos?.count == 1)
        #expect(photo.placeTitle == stay.displayName)
        // Stored at a sensible size, not the original's.
        let stored = try #require(photo.imageData.flatMap(UIImage.init(data:)))
        #expect(max(stored.size.width, stored.size.height) * stored.scale <= 2048)
        // Deleting the visit takes its photos with it.
        context.delete(stay)
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<TripPhoto>()) == 0)
    }
}

@MainActor
struct PhotoFootprintTests {
    private func shot(_ hour: Double, _ lat: Double, _ lon: Double, day: Int = 1) -> PhotoFootprints.Shot {
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 5, day: day))!.addingTimeInterval(hour * 3600)
        return PhotoFootprints.Shot(date: date, latitude: lat, longitude: lon)
    }

    @Test func shotsTogetherBecomeOneVisit() {
        let shots = [shot(10, 31.240, 121.490), shot(10.5, 31.241, 121.491), shot(11, 31.2405, 121.4905),
                     shot(15, 31.200, 121.440),
                     shot(10, 31.240, 121.490, day: 2)]
        let visits = PhotoFootprints.visits(from: shots)
        #expect(visits.count == 3)
        #expect(visits[0].shots == 3)
        #expect(visits[0].end.timeIntervalSince(visits[0].start) == 3600)
        #expect(visits[2].shots == 1)
    }

    @Test func recordedPlacesArentAddedAgain() {
        let visit = PhotoFootprints.visits(from: [shot(10, 31.240, 121.490), shot(11, 31.240, 121.490)])[0]
        // A long stay that began well before the photos still covers them.
        let recorded = PhotoFootprints.Known(arrival: visit.start.addingTimeInterval(-5 * 3600), departure: visit.end.addingTimeInterval(600),
                                             latitude: 31.2402, longitude: 121.4901)
        let elsewhere = PhotoFootprints.Known(arrival: visit.start, departure: visit.end, latitude: 31.30, longitude: 121.50)
        let other = PhotoFootprints.Known(arrival: visit.start.addingTimeInterval(-86_400), departure: visit.start.addingTimeInterval(-80_000),
                                          latitude: 31.24, longitude: 121.49)
        #expect(PhotoFootprints.newVisits([visit], recorded: [other, recorded, elsewhere], imported: []).skipped == 1)
        #expect(PhotoFootprints.newVisits([visit], recorded: [other, elsewhere], imported: []).new.count == 1)

        let earlier = PhotoFootprints.Known(arrival: visit.start, departure: visit.end, latitude: visit.latitude, longitude: visit.longitude)
        #expect(PhotoFootprints.newVisits([visit], recorded: [], imported: [earlier]).new.isEmpty)
    }
}

@MainActor
struct MapFocusTests {
    @Test func focusesOnTheRecentBusyRegionNotTheWholeWorld() {
        let now = Date()
        func stays(_ count: Int, _ lat: Double, _ lon: Double, daysAgo: Double) -> [Stay] {
            (0..<count).map { i in
                Stay(arrival: now.addingTimeInterval(-(daysAgo + Double(i)) * 86_400),
                     coordinate: CLLocationCoordinate2D(latitude: lat + Double(i) * 0.01, longitude: lon))
            }
        }
        let singapore = stays(40, 1.30, 103.80, daysAgo: 0)
        let chengdu = stays(8, 30.60, 104.00, daysAgo: 30)
        let paris = stays(3, 48.85, 2.35, daysAgo: 60)
        let newYork = stays(3, 40.70, -74.00, daysAgo: 90)
        let focus = MapDot.focus(MapDot.dots(for: singapore + chengdu + paris + newYork))
        let lons = focus.map(\.coordinate.longitude)
        #expect(focus.count == 48)
        #expect(lons.allSatisfy { $0 > 90 && $0 < 120 })
    }

    @Test func tripMapOpensOnTheTripNotOnHome() {
        let home = CLLocationCoordinate2D(latitude: 1.36, longitude: 103.99)
        let europe = (0..<20).map { CLLocationCoordinate2D(latitude: 46 + Double($0) * 0.2, longitude: 7 + Double($0) * 0.3) }
        let stays = [home] + europe + [home]
        let region = TrackMap.mainRegion(stays, stays: stays)
        #expect(region.count == 20)
        #expect(region.allSatisfy { $0.latitude > 40 })
        // A trip that stays in one region keeps everything.
        #expect(TrackMap.mainRegion(europe, stays: europe).count == 20)
    }
}

@MainActor
struct CityStintTests {
    private func stay(_ city: String, day: Int, hour: Double = 10, lat: Double = 30.27, lon: Double = 120.15, photos: Bool = false) -> Stay {
        let date = Calendar.current.date(from: DateComponents(year: 2020, month: 8, day: day))!.addingTimeInterval(hour * 3600)
        let stay = Stay(arrival: date, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
        stay.departure = date.addingTimeInterval(3600)
        stay.city = city
        stay.countryCode = "CN"
        stay.tagState = .tagged
        if photos { stay.sourceRaw = PhotoFootprints.source }
        return stay
    }

    @Test func consecutiveDaysInACityBecomeOneStint() {
        let stays = [stay("杭州", day: 21), stay("杭州", day: 21, hour: 15), stay("杭州", day: 22), stay("杭州", day: 23),
                     stay("嘉兴", day: 24, lat: 30.75, lon: 120.75), stay("杭州", day: 27)]
        let stints = CityStint.group(stays)
        #expect(stints.count == 3)
        let first = stints.last!
        #expect(first.city == "杭州" && first.stays.count == 4 && first.days == 3)
        #expect(stints.first?.city == "杭州" && stints.first?.days == 1)
    }

    @Test func sameDayPhotoVisitsInACityAreMerged() async throws {
        let container = try ModelContainer(for: Stay.self, TrackChunk.self, Trip.self, TripPhoto.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext
        let morning = stay("嘉兴", day: 7, hour: 9, photos: true)
        let noon = stay("嘉兴", day: 7, hour: 12, lat: 30.76, photos: true)
        let named = stay("嘉兴", day: 7, hour: 15, photos: true)
        named.customName = "南湖"
        let nextDay = stay("嘉兴", day: 8, photos: true)
        [morning, noon, named, nextDay].forEach(context.insert)
        try context.save()

        let merged = await PhotoFootprints.consolidate(in: context)
        #expect(merged == 1)
        let left = try context.fetch(FetchDescriptor<Stay>())
        #expect(left.count == 3)
        #expect(morning.departure == noon.departure)
    }
}

struct TripFinderTests {
    private func visit(day: Int, month: Int = 8, hour: Double = 10, lat: Double, lon: Double, city: String, code: String = "CN") -> TripFinder.Visit {
        let date = Calendar.current.date(from: DateComponents(year: 2020, month: month, day: day))!.addingTimeInterval(hour * 3600)
        return TripFinder.Visit(arrival: date, departure: date.addingTimeInterval(3600), latitude: lat, longitude: lon, city: city, countryCode: code)
    }

    private var home: [TripFinder.Visit] {
        (1...28).map { visit(day: $0, month: 7, lat: 31.23, lon: 121.47, city: "上海") }
            + [1, 2, 3, 10, 11, 12].map { visit(day: $0, lat: 31.23, lon: 121.47, city: "上海") }
    }

    @Test func daysAwayBecomeOneTrip() {
        let trip = [21, 22, 23].map { visit(day: $0, lat: 30.27, lon: 120.15, city: "杭州") }
        // Hangzhou is ~170 km from Shanghai.
        let found = TripFinder.find(home + trip)
        #expect(found.count == 1)
        #expect(found.first?.days == 3)
        #expect(found.first?.cities.first == "杭州")
    }

    @Test func aDayOutNearbyIsNotATrip() {
        let outing = [visit(day: 15, lat: 30.75, lon: 120.75, city: "嘉兴")]
        #expect(TripFinder.find(home + outing).isEmpty)
    }

    @Test func goingHomeSplitsTrips() {
        let first = [5, 6].map { visit(day: $0, lat: 30.27, lon: 120.15, city: "杭州") }
        let back = [visit(day: 7, lat: 31.23, lon: 121.47, city: "上海")]
        let second = [8, 9].map { visit(day: $0, lat: 30.27, lon: 120.15, city: "杭州") }
        #expect(TripFinder.find(home + first + back + second).count == 2)
    }

    @Test func quietDaysInTheSamePlaceStayOneTrip() {
        let before = [12, 13, 14, 15].map { visit(day: $0, month: 9, lat: 38.49, lon: 106.23, city: "银川") }
        let after = [visit(day: 18, month: 9, lat: 38.47, lon: 106.27, city: "银川")]
        let found = TripFinder.find(home + before + after)
        #expect(found.count == 1)
        #expect(found.first?.days == 7)
    }

    @Test func quietDaysBetweenDifferentPlacesSplit() {
        let first = [12, 13].map { visit(day: $0, month: 9, lat: 38.49, lon: 106.23, city: "银川") }
        let second = [17, 18].map { visit(day: $0, month: 9, lat: 36.06, lon: 103.83, city: "兰州") }
        #expect(TripFinder.find(home + first + second).count == 2)
    }

    @Test func aJumpAcrossTheWorldIsAnotherTrip() {
        let tokyo = [20, 21].map { visit(day: $0, lat: 35.68, lon: 139.76, city: "東京", code: "JP") }
        let paris = [22, 23].map { visit(day: $0, lat: 48.86, lon: 2.35, city: "Paris", code: "FR") }
        #expect(TripFinder.find(home + tokyo + paris).count == 2)
    }
}

struct StampTests {
    private let day: TimeInterval = 86_400
    private let start = Date(timeIntervalSince1970: 1_780_000_000)

    private func stay(_ code: String, _ city: String, day offset: Double, hours: Double, lat: Double, lon: Double,
                      airport: Bool = false, region: String? = nil) -> Stay {
        let stay = Stay(arrival: start.addingTimeInterval(offset * day), coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
        stay.departure = stay.arrival.addingTimeInterval(hours * 3600)
        stay.countryCode = code
        stay.city = city
        stay.region = region
        if airport {
            stay.categoryRaw = MKPointOfInterestCategory.airport.rawValue
            stay.placeName = "\(city) Airport"
        }
        return stay
    }

    @Test func homeIssuesThePassportAndTripsAbroadGetEntryAndExit() {
        let stays = [
            stay("CN", "上海", day: 0, hours: 200, lat: 31.23, lon: 121.47, region: "上海市"),
            stay("JP", "成田", day: 9, hours: 2, lat: 35.77, lon: 140.39, airport: true),
            stay("JP", "東京", day: 9.2, hours: 60, lat: 35.68, lon: 139.76),
            stay("CN", "上海", day: 13, hours: 300, lat: 31.23, lon: 121.47, region: "上海市"),
        ]
        let book = StampBook(stays: stays)
        #expect(book.home == "CN")
        #expect(book.passport.map(\.kind) == [.entry, .exit])
        let entry = book.passport[0]
        #expect(entry.countryCode == "JP" && entry.byAir && entry.port == "成田 Airport")
        #expect(book.passport[1].days >= 3)
        #expect(book.provinces.map(\.provinceID) == ["shanghai"])
        #expect(book.cities.compactMap(\.city).sorted() == ["上海", "成田", "東京"].sorted())
    }

    private func pairs(_ book: StampBook) -> Set<Set<String>> { Set(book.crossings.map { [$0.from.code, $0.to.code] }) }

    @Test func theAtlasFollowsTheWaysTravelledNotTheNationality() {
        // Holds a Chinese passport, studies in Singapore.
        let stays = [
            stay("SG", "Singapore", day: 0, hours: 24 * 60, lat: 1.35, lon: 103.99),
            stay("AU", "Sydney", day: 61, hours: 24 * 5, lat: -33.87, lon: 151.21),
            stay("SG", "Singapore", day: 67, hours: 24 * 40, lat: 1.35, lon: 103.99),
            stay("FR", "Paris", day: 108, hours: 24 * 3, lat: 48.86, lon: 2.35),
            stay("CH", "Zürich", day: 111.5, hours: 24 * 2, lat: 47.38, lon: 8.54),
            stay("SG", "Singapore", day: 114, hours: 24 * 30, lat: 1.35, lon: 103.99),
            stay("CN", "上海", day: 145, hours: 24 * 10, lat: 31.14, lon: 121.81),
            stay("SG", "Singapore", day: 156, hours: 24 * 20, lat: 1.35, lon: 103.99),
        ]
        let book = StampBook(stays: stays, nationality: "CN")
        #expect(book.home == "CN", "the passport is still the one held")
        #expect(book.residences == ["SG"])
        #expect(pairs(book) == [["SG", "AU"], ["SG", "FR"], ["FR", "CH"], ["CH", "SG"], ["SG", "CN"]])
        let shanghai = Crossing.gateways(book.crossings)["CN"]
        #expect(abs((shanghai?.latitude ?? 0) - 31.14) < 0.01, "China is where it was entered, not its middle")
    }

    @Test func everyJourneyOnTheAtlasHasALineOfItsOwn() {
        // Singapore and Shanghai three times there and back, Europe, Brazil and on to Australia,
        // Hong Kong.
        let places: [String: (Double, Double)] = ["SG": (1.35, 103.99), "CN": (31.14, 121.81), "BR": (-22.9, -43.2), "AU": (-33.87, 151.21), "HK": (22.3, 114.17),
                                                "FR": (48.86, 2.35), "DE": (50.11, 8.68)]
        let order = ["SG", "CN", "SG", "CN", "SG", "FR", "DE", "SG", "BR", "AU", "SG", "HK", "SG", "CN", "SG"]
        let ends = order.map { Crossing.End(code: $0, latitude: places[$0]!.0, longitude: places[$0]!.1) }
        let crossings = zip(ends, ends.dropFirst()).enumerated().map { Crossing(from: $1.0, to: $1.1, date: start.addingTimeInterval(Double($0) * day)) }
        let routes = AtlasRoute.lay(crossings, residences: ["SG"])
        #expect(routes.count == crossings.count)
        func middle(_ route: AtlasRoute) -> CGPoint { route.point(0.5) }
        for (index, route) in routes.enumerated() {
            for t in stride(from: 0.0, through: 1, by: 0.05) {
                let point = route.point(t)
                #expect(point.x >= 0 && point.x <= AtlasRoute.width && point.y >= 0 && point.y <= AtlasRoute.height, "inside the map")
            }
            for other in routes.dropFirst(index + 1) {
                #expect(hypot(middle(route).x - middle(other).x, middle(route).y - middle(other).y) > 1.5)
            }
        }
        // Out on the left, back on the right.
        let out = routes.filter { $0.from == "SG" && $0.to == "CN" }, back = routes.filter { $0.from == "CN" }
        #expect((out.map { middle($0).x }.max() ?? 0) < (back.map { middle($0).x }.min() ?? 0))
        // Between two places in the south, underneath.
        let south = routes.first { $0.from == "BR" }
        #expect((south?.control.y ?? 0) > max(south?.start.y ?? 0, south?.end.y ?? 0))
        // Out of one place no two set off together or meet again.
        for (index, route) in routes.enumerated() {
            for other in routes.dropFirst(index + 1) {
                for hub in Set([route.from, route.to]).intersection([other.from, other.to]) {
                    func away(_ line: AtlasRoute) -> [CGPoint] {
                        let points = stride(from: 0.0, through: 1, by: 0.01).map { line.point($0) }
                        return line.from == hub ? points : points.reversed()
                    }
                    let mine = away(route), theirs = away(other)
                    func at(_ radius: CGFloat, _ line: [CGPoint]) -> CGPoint? { line.first { hypot($0.x - line[0].x, $0.y - line[0].y) >= radius } }
                    guard let a = at(9, mine), let b = at(9, theirs) else { continue }
                    #expect(hypot(a.x - b.x, a.y - b.y) > 1, "\(route.from)-\(route.to) and \(other.from)-\(other.to) leave \(hub) as one")
                }
            }
        }
        // Years of the same trips are thinned, not a tangle.
        let years = (0..<200).flatMap { _ in crossings }
        #expect(AtlasRoute.lay(years, residences: ["SG"]).count <= 44)
    }

    @Test func theGlobeJoinsCitiesInTheOrderTheyWereVisited() {
        func visit(_ day0: Double, _ days: Double, _ lat: Double, _ lon: Double) -> TripFinder.Visit {
            let arrival = start.addingTimeInterval(day0 * day)
            return TripFinder.Visit(arrival: arrival, departure: arrival.addingTimeInterval(days * day), latitude: lat, longitude: lon, city: nil, countryCode: nil)
        }
        func ends(_ leg: LongLeg) -> Set<Int> { [Int(leg.from.x), Int(leg.to.x)] }
        // Singapore, its airport, Paris, Zürich, back, and to Paris once more.
        var visits = (0..<8).map { visit(Double($0), 0.8, 1.30, 103.85) }
        visits += [visit(8, 0.1, 1.36, 103.99), visit(9, 3, 48.86, 2.35), visit(12.5, 2, 47.38, 8.54), visit(15, 5, 1.30, 103.85),
                   visit(21, 2, 48.86, 2.35), visit(24, 2, 1.30, 103.85)]
        let legs = LongLeg.find(visits)
        #expect(Set(legs.map(ends)) == [[1, 48], [48, 47], [47, 1]])
        #expect(legs.first.map(ends) == [1, 48] && legs.first?.times == 3)
        // Two far places a season apart, neither of them home: not a way anyone took.
        let photos = visits + [visit(40, 0, 35.68, 139.76), visit(130, 0, -33.87, 151.21)]
        #expect(!LongLeg.find(photos).map(ends).contains([35, -33]))
    }

    @Test func aLongSilenceAbroadIsNotAJourney() {
        // From photos: France in one month, Japan three months later, home in China in between
        // without a picture.
        let stays = [
            stay("CN", "上海", day: 0, hours: 24 * 100, lat: 31.23, lon: 121.47),
            stay("FR", "Paris", day: 101, hours: 24 * 4, lat: 48.86, lon: 2.35),
            stay("JP", "東京", day: 195, hours: 24 * 4, lat: 35.68, lon: 139.76),
            stay("CN", "上海", day: 230, hours: 24 * 9, lat: 31.23, lon: 121.47),
        ]
        #expect(pairs(StampBook(stays: stays)) == [["CN", "FR"], ["JP", "CN"]])
    }

    @Test func aYearsPassportKeepsToTheYear() throws {
        let calendar = Calendar.current
        func on(_ year: Int, _ month: Int, _ code: String, days: Double, lat: Double, lon: Double) throws -> Stay {
            let date = try #require(calendar.date(from: DateComponents(year: year, month: month, day: 2)))
            let stay = Stay(arrival: date, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
            stay.departure = date.addingTimeInterval(days * 86_400)
            stay.countryCode = code
            return stay
        }
        // Lived in China, then moved to Singapore at the start of 2025.
        let book = StampBook(stays: [
            try on(2024, 1, "CN", days: 200, lat: 31.2, lon: 121.5), try on(2024, 9, "JP", days: 5, lat: 35.7, lon: 139.8),
            try on(2024, 10, "CN", days: 80, lat: 31.2, lon: 121.5), try on(2025, 1, "SG", days: 150, lat: 1.35, lon: 103.99),
            try on(2025, 6, "TH", days: 5, lat: 13.7, lon: 100.7), try on(2025, 7, "SG", days: 150, lat: 1.35, lon: 103.99),
        ])
        #expect(book.residences == ["CN", "SG"])
        let year = book.year(2025, countries: ["SG", "TH"])
        #expect(year.residences == ["SG"])
        #expect(pairs(year) == [["CN", "SG"], ["SG", "TH"]])
        #expect(year.passport.allSatisfy { calendar.component(.year, from: $0.date) == 2025 })
    }

    @Test func aBlipAcrossTheBorderStampsNothing() {
        let stays = [
            stay("SG", "Singapore", day: 0, hours: 300, lat: 1.29, lon: 103.85),
            // Geocoded across the strait for twenty minutes.
            stay("MY", "Johor Bahru", day: 13, hours: 0.3, lat: 1.46, lon: 103.76),
            stay("SG", "Singapore", day: 13.1, hours: 100, lat: 1.29, lon: 103.85),
        ]
        #expect(StampBook(stays: stays).passport.isEmpty)
    }

    @Test func aLayoverInAnAirportCountsTheSameEverywhere() {
        let stays = [
            stay("CN", "上海", day: 0, hours: 200, lat: 31.23, lon: 121.47),
            // Three hours between flights in Doha.
            stay("QA", "Doha", day: 9, hours: 3, lat: 25.27, lon: 51.61, airport: true),
            stay("GB", "London", day: 9.3, hours: 120, lat: 51.51, lon: -0.13),
        ]
        let book = StampBook(stays: stays)
        #expect(book.passport.compactMap(\.countryCode).removingDuplicates() == ["QA", "GB"])
        #expect(book.countries == ["CN", "QA", "GB"])
        #expect(LightUpInsights(stays: stays).countries == book.countries)
        #expect(Set(WorldInsights(stays: stays).countries.map(\.code)) == book.countries)
    }

    @Test func stillAbroadHasNoExitYet() {
        let stays = [
            stay("SG", "Singapore", day: 0, hours: 300, lat: 1.29, lon: 103.85),
            stay("TH", "Bangkok", day: 14, hours: 5, lat: 13.75, lon: 100.50),
        ]
        let book = StampBook(stays: stays)
        #expect(book.passport.map(\.kind) == [.entry])
        #expect(book.passport[0].byAir, "Singapore to Bangkok is a flight")
    }

    @Test func reunionNeedsAYearAway() {
        let old = stay("CN", "杭州", day: 0, hours: 2, lat: 30.25, lon: 120.14)
        let back = stay("CN", "杭州", day: 400, hours: 1, lat: 30.2501, lon: 120.1401)
        let soon = stay("CN", "杭州", day: 100, hours: 1, lat: 30.2501, lon: 120.1401)
        let reunion = Reunion.find(back, after: [old])
        #expect(reunion?.visits == 2)
        #expect(reunion?.lastVisit == old.arrival)
        #expect(Reunion.find(soon, after: [old]) == nil)
        let elsewhere = stay("CN", "杭州", day: 400, hours: 1, lat: 30.27, lon: 120.16)
        #expect(Reunion.find(elsewhere, after: [old]) == nil)
    }

    @Test func famousCitiesGetTheirOwnStampByNameOrPlace() {
        // The stamp's words follow the app's language, so this checks which stamp a city gets.
        let hangzhou = CityStampStyle.match(city: "杭州市", countryCode: "CN", coordinate: CLLocationCoordinate2D(latitude: 30.27, longitude: 120.15))
        #expect(hangzhou?.motto == "西子湖畔")
        let kuta = CityStampStyle.match(city: "Kuta", countryCode: "ID", coordinate: CLLocationCoordinate2D(latitude: -8.72, longitude: 115.17))
        #expect(kuta?.title == "BALI" && kuta?.zh == "巴厘岛" && kuta?.en == "Bali")
        let somewhere = CLLocationCoordinate2D(latitude: 44, longitude: -100)
        #expect(CityStampStyle.match(city: "Smalltown", countryCode: "US", coordinate: somewhere) == nil)
        #expect(CityStampStyle.of(city: "Smalltown", countryCode: "US", coordinate: somewhere).title == "SMALLTOWN")
    }

    @Test func everyProvinceHasItsOwnSealCharacter() {
        let characters = Province.all.map { ProvinceSeal.character(for: $0.id) }
        #expect(Set(characters).count == Province.all.count)
        #expect(!characters.contains("印"))
    }

    @Test func everyCountryHasAStampStyle() {
        for continent in Continent.all {
            for code in continent.regions {
                #expect(!CountryStampStyle.of(code).native.isEmpty)
            }
        }
        #expect(CountryStampStyle.of("JP").native == "日本国")
    }

    @Test func commutingAcrossABorderIsOneVisit() {
        var stays = [stay("CN", "深圳", day: 0, hours: 300, lat: 22.54, lon: 114.06)]
        // Shenzhen at night, Hong Kong by day, for a week.
        for day in 13..<20 {
            stays.append(stay("HK", "香港", day: Double(day) + 0.4, hours: 9, lat: 22.28, lon: 114.16))
            stays.append(stay("CN", "深圳", day: Double(day) + 0.8, hours: 10, lat: 22.54, lon: 114.06))
        }
        let book = StampBook(stays: stays)
        #expect(book.passport.filter { $0.kind == .entry }.count == 1)
        #expect(book.passport.filter { $0.kind == .exit }.count == 1)
    }

    @Test func crossingTheEquatorAndDateLineOnce() {
        let stays = [
            stay("SG", "Singapore", day: 0, hours: 300, lat: 1.29, lon: 103.85),
            stay("ID", "Jakarta", day: 14, hours: 30, lat: -6.2, lon: 106.8),
            stay("SG", "Singapore", day: 16, hours: 30, lat: 1.29, lon: 103.85),
            stay("ID", "Jakarta", day: 18, hours: 30, lat: -6.2, lon: 106.8),
            stay("US", "Honolulu", day: 20, hours: 30, lat: 21.3, lon: -157.9),
        ]
        let codes = StampBook(stays: stays).specials.compactMap(\.code)
        #expect(codes.filter { $0 == "equator" }.count == 1)
        #expect(codes.contains("dateline"))
        #expect(codes.contains("record.north") && codes.contains("record.south"))
    }

    @Test func newYearIsWhereYouWereAtMidnight() throws {
        let calendar = Calendar.current
        let midnight = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        let bund = Stay(arrival: midnight.addingTimeInterval(-3 * 3600), coordinate: CLLocationCoordinate2D(latitude: 31.24, longitude: 121.49))
        bund.departure = midnight.addingTimeInterval(-600)
        bund.countryCode = "CN"
        bund.city = "上海"
        bund.placeName = "外滩"
        let specials = StampBook(stays: [bund]).specials
        let newYear = specials.first { $0.code == "newyear.2026" }
        #expect(newYear?.value == "2026")
        #expect(newYear?.city == "外滩")
    }

    @Test func setsCompleteWhenEveryCityIsVisited() {
        let stays = [
            stay("JP", "京都", day: 0, hours: 30, lat: 35.01, lon: 135.77),
            stay("JP", "大阪市", day: 2, hours: 30, lat: 34.69, lon: 135.50),
            stay("JP", "奈良", day: 4, hours: 30, lat: 34.68, lon: 135.80),
        ]
        let book = StampBook(stays: stays)
        let kansai = book.sets.first { $0.group.id == "kansai" }
        #expect(kansai?.isComplete == true)
        #expect(book.earnedOnce.contains { $0.id == "set.kansai" })
    }

    @Test func everySetMemberHasAStamp() {
        let titles = Set(CityStampStyle.catalog.map(\.title))
        for group in StampSet.all {
            for member in group.members { #expect(titles.contains(member), "\(group.id): \(member)") }
        }
    }

    @MainActor
    @Test func onThisDayFindsEarlierYears() throws {
        let today = Date(timeIntervalSince1970: 1_793_000_000)
        let calendar = Calendar.current
        let lastYear = try #require(calendar.date(byAdding: .year, value: -1, to: today))
        let sight = Stay(arrival: calendar.startOfDay(for: lastYear).addingTimeInterval(10 * 3600),
                         coordinate: CLLocationCoordinate2D(latitude: 35.0, longitude: 135.77))
        sight.departure = sight.arrival.addingTimeInterval(2 * 3600)
        sight.city = "京都"
        sight.placeName = "清水寺"
        sight.isLandmark = true
        let memories = OnThisDayCard.find(stays: [sight], today: today, home: nil)
        #expect(memories.map(\.years) == [1])
        #expect(memories.first?.stay.placeName == "清水寺")
    }

    @Test func continentsAreFoundForCountries() {
        #expect(Continent.of("JP")?.id == Continent.of("CN")?.id)
        #expect(Continent.of("FR")?.id != Continent.of("JP")?.id)
        let countries = ["JP", "CN", "FR"].map { CountrySummary(code: $0, name: $0) }
        let options = Continent.options(for: countries)
        #expect(options.first?.value == "" && options.first?.count == 3)
        #expect(options.dropFirst().first?.count == 2, "the continent with most countries comes first")
    }

    @Test func catalogCitiesHaveChineseAndEnglishNames() {
        for entry in CityStampStyle.catalog {
            #expect(entry.zh.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }, "\(entry.title) zh: \(entry.zh)")
            #expect(!entry.en.isEmpty && entry.en.unicodeScalars.allSatisfy { $0.value < 0x0250 || $0 == "'" }, "\(entry.title) en: \(entry.en)")
        }
        let tokyo = CityStampStyle.catalog.first { $0.title == "東京" }
        #expect(tokyo?.zh == "东京" && tokyo?.en == "Tokyo")
        #expect(CityStampStyle.catalog.first { $0.title == "ROMA" }?.en == "Rome")
    }

    @Test func stampsTiltTheSameWayEveryTime() {
        let a = Stamp(id: "entry.JP.1", kind: .entry, date: start)
        let b = Stamp(id: "entry.JP.1", kind: .entry, date: start)
        #expect(a.tilt == b.tilt && abs(a.tilt) <= 6.5)
    }
}

struct TravelModeTests {
    /// A track heading east, one fix every 5 s, at the given speed for each stretch.
    private func track(_ stretches: [(seconds: Int, speed: Double)]) -> [TrackPoint] {
        var points: [TrackPoint] = []
        var lon = 103.68, time = 0.0
        for stretch in stretches {
            for _ in 0..<(stretch.seconds / 5) {
                points.append(point(1.34, lon, time, speed: stretch.speed))
                lon += stretch.speed * 5 / 111_320
                time += 5
            }
        }
        return points
    }

    @Test func walkBusWalkIsThreeLegs() {
        // 10 min on foot, a bus with a stop on the way, 10 min on foot.
        let points = track([(600, 1.3), (240, 9), (40, 0), (240, 10), (600, 1.4)])
        let legs = MotionClassifier.legs(of: points, readings: [])
        #expect(legs.map(\.mode) == [.walking, .automotive, .walking])
        // Legs meet at a shared point, so the line stays unbroken.
        for (a, b) in zip(legs, legs.dropFirst()) { #expect(a.points.last == b.points.first) }
    }

    @Test func aGPSJumpIsNotAFlight() {
        // Two fixes 428 m apart, a fraction of a second between them: 42,000 km/h on paper.
        let a = point(7.8961, 98.2960, 0, speed: 0)
        let b = TrackPoint(latitude: 7.8923, longitude: 98.2953, altitude: 10, speed: 0, accuracy: 5,
                           timestamp: a.timestamp.addingTimeInterval(0.037))
        #expect(MotionClassifier.legs(of: [a, b], readings: []).map(\.mode) == [.walking])
        #expect(!MotionClassifier.isFlight([a, b], betweenAirports: true))
    }

    @Test func aJumpInTheMiddleOfAWalkStaysAWalk() {
        var points = track([(300, 1.3)])
        let last = points[points.count - 1]
        // The GPS leaps 500 m between two fixes 0.1 s apart, then the walk goes on from there.
        points.append(TrackPoint(latitude: last.latitude, longitude: last.longitude + 0.0045, altitude: 10, speed: 0,
                                 accuracy: 5, timestamp: last.timestamp.addingTimeInterval(0.1)))
        let lon = points[points.count - 1].longitude, time = points[points.count - 1].timestamp
        for i in 1...60 {
            points.append(TrackPoint(latitude: 1.34, longitude: lon + Double(i) * 1.3 * 5 / 111_320, altitude: 10, speed: 1.3,
                                     accuracy: 5, timestamp: time.addingTimeInterval(Double(i) * 5)))
        }
        #expect(MotionClassifier.legs(of: points, readings: []).map(\.mode) == [.walking])
    }

    @Test func aLongFastFlightIsStillAFlight() {
        // 250 m/s for 10 minutes: 150 km.
        let points = track([(600, 250)])
        #expect(MotionClassifier.legs(of: points, readings: []).map(\.mode) == [.flying])
    }

    @Test func speedOverrulesAMotionChipThatSaysWalking() {
        let points = track([(600, 1.3), (480, 10), (600, 1.4)])
        let walking = [MotionClassifier.Reading(start: points[0].timestamp.addingTimeInterval(-60), mode: .walking)]
        #expect(MotionClassifier.legs(of: points, readings: walking).map(\.mode) == [.walking, .automotive, .walking])
    }

    @Test func aWalkTooFastToBeOneIsARide() {
        // The motion chip says walking throughout, but 18 km/h is a bicycle.
        let points = track([(600, 1.3), (600, 5), (600, 1.4)])
        let walking = [MotionClassifier.Reading(start: points[0].timestamp.addingTimeInterval(-60), mode: .walking)]
        #expect(MotionClassifier.legs(of: points, readings: walking).map(\.mode) == [.walking, .cycling, .walking])
    }

    @Test func aSubwayRideIsFoundInTheMotionHistory() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }
        typealias R = MotionClassifier.Reading
        // Dinner with a walk to the restroom, a short walk to the station, the ride with a still stop at a station on the
        // way, a walk home, then the evening at home until the app is opened next morning.
        let readings = [R(start: at(0), mode: nil, still: true), R(start: at(2), mode: .walking),
                        R(start: at(4), mode: nil, still: true), R(start: at(9), mode: .walking),
                        R(start: at(11), mode: .automotive), R(start: at(20), mode: nil, still: true),
                        R(start: at(21), mode: .automotive), R(start: at(40), mode: .walking),
                        R(start: at(46), mode: nil, still: true)]
        let journey = MotionClassifier.journey(in: readings, from: at(0), to: at(600))
        #expect(journey == MotionClassifier.Journey(start: at(9), end: at(46), mode: .automotive))
    }

    @Test func steadyPedallingStaysARide() {
        let points = track([(600, 1.3), (900, 4.5), (600, 1.3)])
        #expect(MotionClassifier.legs(of: points, readings: []).map(\.mode) == [.walking, .cycling, .walking])
    }

    @Test func slowTrafficBetweenFastStretchesIsStillTheDrive() {
        // Through town at 20 km/h, out on the open road at 45, back into town.
        let points = track([(600, 1.3), (300, 5.5), (300, 12.5), (300, 5.5), (300, 12), (600, 1.3)])
        #expect(MotionClassifier.legs(of: points, readings: []).map(\.mode) == [.walking, .automotive, .walking])
    }

    @Test func thereAndBackDrawSideBySide() {
        let east = (0..<60).map { CLLocationCoordinate2D(latitude: 1.30, longitude: 103.80 + Double($0) * 0.0001) }
        let west = Array(east.reversed())
        let apart = TrackMap.separated([east, west])
        let a = CLLocation(latitude: apart[0][30].latitude, longitude: apart[0][30].longitude)
        let b = CLLocation(latitude: apart[1][29].latitude, longitude: apart[1][29].longitude)
        #expect(a.distance(from: b) > 9 && a.distance(from: b) < 15)
        // A road taken once stays where it was recorded.
        let alone = TrackMap.separated([east])[0]
        #expect(zip(alone, east).allSatisfy { abs($0.latitude - $1.latitude) < 1e-9 && abs($0.longitude - $1.longitude) < 1e-9 })
    }

    @Test func aSubwayStoppingAtStationsIsOneRide() {
        // Walk in, three stretches between stations with the train standing still at each, walk out.
        let points = track([(300, 1.3), (120, 12), (45, 0), (120, 13), (45, 0), (120, 12), (300, 1.3)])
        let t0 = points[0].timestamp
        typealias R = MotionClassifier.Reading
        let readings = [R(start: t0.addingTimeInterval(-60), mode: .walking), R(start: t0.addingTimeInterval(300), mode: .automotive),
                        R(start: t0.addingTimeInterval(420), mode: nil, still: true), R(start: t0.addingTimeInterval(465), mode: .automotive),
                        R(start: t0.addingTimeInterval(585), mode: nil, still: true), R(start: t0.addingTimeInterval(630), mode: .automotive),
                        R(start: t0.addingTimeInterval(750), mode: .walking)]
        #expect(MotionClassifier.legs(of: points, readings: readings).map(\.mode) == [.walking, .automotive, .walking])
    }

    @Test func aWalkWithNoStepsBetweenRidesIsTheRide() {
        let points = track([(300, 1.3), (600, 12), (300, 1.2), (600, 12), (300, 1.3)])
        let legs = MotionClassifier.legs(of: points, readings: [])
        #expect(legs.map(\.mode) == [.walking, .automotive, .walking, .automotive, .walking])
        // Standing in the carriage: the phone counted no steps for the "walk" in the middle.
        let joined = MotionClassifier.ridesThroughStepless(legs, stepRates: [nil, nil, 0.05, nil, nil])
        #expect(joined.map(\.mode) == [.walking, .automotive, .walking])
        #expect(joined[1].points.first == legs[1].points.first && joined[1].points.last == legs[3].points.last)
        // A real change of trains keeps its walk.
        #expect(MotionClassifier.ridesThroughStepless(legs, stepRates: [nil, nil, 1.7, nil, nil]).count == 5)
    }

    typealias Part = MotionClassifier.Part

    @Test func subwayRidesWithNoWalkBetweenAreOne() {
        // Walk to the station; underground (a gap, called subway); a stop where the signal came
        // back with no steps; sparse fixes between stations, read as a car; underground again; walk out.
        let parts = [Part(mode: .walking, duration: 300, stepRate: 1.8), Part(mode: .subway, duration: 600),
                     Part(mode: .walking, duration: 240, stepRate: 0.1), Part(mode: .automotive, duration: 180),
                     Part(mode: .subway, duration: 900), Part(mode: .walking, duration: 400, stepRate: 1.9)]
        #expect(MotionClassifier.journeyModes(parts) == [.walking, .subway, .subway, .subway, .subway, .walking])
    }

    @Test func aBoatStaysABoatBetweenDrives() {
        // A drive to the pier, an hour on the boat, a drive from the other pier: the boat is the
        // longest ride, but the drives stay drives and the boat a boat.
        let parts = [Part(mode: .automotive, duration: 1200), Part(mode: .boat, duration: 3600), Part(mode: .automotive, duration: 600)]
        #expect(MotionClassifier.journeyModes(parts) == [.automotive, .boat, .automotive])
    }

    @Test func aRideOutToSeaIsFoundOffshore() {
        // Land west of 98.4°: 10 km along the coast road, 30 km out across the water, sampled
        // every minute, then 5 km on the island.
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var points: [TrackPoint] = []
        func add(_ lon: Double) {
            points.append(TrackPoint(latitude: 7.9, longitude: lon, altitude: 0, speed: 10, accuracy: 10,
                                     timestamp: start.addingTimeInterval(Double(points.count) * 60)))
        }
        for i in 0...10 { add(98.31 + Double(i) * 0.009) }     // to 98.40
        for i in 1...30 { add(98.40 + Double(i) * 0.009) }     // to 98.67
        let isLand = { (c: CLLocationCoordinate2D) in c.longitude < 98.405 || c.longitude > 98.66 }
        let spans = Waterways.offshore(points, isLand: isLand)
        #expect(spans.count == 1)
        if let span = spans.first {
            #expect(points[span.range.lowerBound].longitude <= 98.405)
            #expect(points[span.range.upperBound].longitude >= 98.66)
            #expect(!isLand(span.probe))
        }
        // A coast road that only grazes the sea for a moment is no boat.
        let road = Waterways.offshore(points, isLand: { $0.longitude < 98.405 || $0.longitude > 98.415 })
        #expect(road.isEmpty)
    }

    @Test func aLongWayOutAtABoatsSpeedIsOpenSea() {
        // 30 km out across the water in an hour, then the same over a bridge in 15 minutes.
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let isLand = { (c: CLLocationCoordinate2D) in c.longitude < 98.405 || c.longitude > 98.66 }
        func ride(minutes: Double) -> [TrackPoint] {
            (0...30).map { i in
                TrackPoint(latitude: 7.9, longitude: 98.40 + Double(i) * 0.009, altitude: 0, speed: 0, accuracy: 10,
                           timestamp: start.addingTimeInterval(Double(i) * minutes * 120))
            }
        }
        let boat = ride(minutes: 1), bridge = ride(minutes: 0.25)
        let span = try? #require(Waterways.offshore(boat, isLand: isLand).first)
        #expect(span.map { Waterways.isOpenSea($0, in: boat) } == true)
        #expect(Waterways.offshore(bridge, isLand: isLand).first.map { Waterways.isOpenSea($0, in: bridge) } == false)
        // A short way off a simplified shore is left to the map.
        let near = Waterways.offshore(boat, isLand: { $0.longitude < 98.405 || $0.longitude > 98.45 })
        #expect(near.first.map { Waterways.isOpenSea($0, in: boat) } == false)
    }

    @Test func twoFixesFarApartAcrossTheWaterAreLookedBetween() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let a = TrackPoint(latitude: 7.9, longitude: 98.40, altitude: 0, speed: 0, accuracy: 10, timestamp: start)
        let b = TrackPoint(latitude: 7.9, longitude: 98.70, altitude: 0, speed: 0, accuracy: 10, timestamp: start.addingTimeInterval(3600))
        let spans = Waterways.offshore([a, b], isLand: { $0.longitude < 98.42 || $0.longitude > 98.68 })
        #expect(spans.map(\.range) == [0...1])
    }

    @Test @MainActor func aRideCutTwiceBecomesThreeParts() throws {
        let container = try ModelContainer(for: Stay.self, TrackChunk.self, Trip.self, TripPhoto.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let points = (0..<60).map { i in
            TrackPoint(latitude: 7.9, longitude: 98.3 + Double(i) * 0.001, altitude: 0, speed: 10, accuracy: 10,
                       timestamp: start.addingTimeInterval(Double(i) * 60))
        }
        let chunk = TrackChunk(points: points, mode: .automotive, tripID: nil)
        context.insert(chunk)
        MoveSplit.split([chunk], at: [points[20].timestamp, points[40].timestamp], modes: [.automotive, .boat, .walking], in: context)
        let parts = try context.fetch(FetchDescriptor<TrackChunk>(sortBy: [SortDescriptor(\.startDate)]))
        #expect(parts.map(\.mode) == [.automotive, .boat, .walking])
        #expect(parts.map(\.pointCount) == [21, 21, 20])
        // The line stays unbroken: each part begins where the one before it ended.
        for (a, b) in zip(parts, parts.dropFirst()) { #expect(a.endDate == b.startDate) }
    }

    @Test func aChangeOfTrainsKeepsItsWalk() {
        let parts = [Part(mode: .walking, duration: 300, stepRate: 1.8), Part(mode: .subway, duration: 600),
                     Part(mode: .walking, duration: 200, stepRate: 1.6), Part(mode: .subway, duration: 900),
                     Part(mode: .walking, duration: 400, stepRate: 1.9)]
        #expect(MotionClassifier.journeyModes(parts) == parts.map(\.mode))
    }

    @Test func aBicycleAtRedLightsAndACarInAJamStayOneRide() {
        let ride = [Part(mode: .cycling, duration: 600), Part(mode: .walking, duration: 150, stepRate: 0),
                    Part(mode: .cycling, duration: 500), Part(mode: .automotive, duration: 40), Part(mode: .cycling, duration: 400)]
        #expect(MotionClassifier.journeyModes(ride) == Array(repeating: .cycling, count: 5))
        // Stuck in a jam: no steps in the "walk", and a crawl that looked like a bicycle.
        let drive = [Part(mode: .automotive, duration: 1200), Part(mode: .walking, duration: 60, stepRate: 0.1),
                     Part(mode: .cycling, duration: 180), Part(mode: .automotive, duration: 600)]
        #expect(MotionClassifier.journeyModes(drive) == Array(repeating: .automotive, count: 4))
        // With no step count to go on and no distance to show it was a blip, the walk stays a walk.
        let unsure = [Part(mode: .automotive, duration: 1200), Part(mode: .walking, duration: 60), Part(mode: .automotive, duration: 600)]
        #expect(MotionClassifier.journeyModes(unsure) == unsure.map(\.mode))
    }

    @Test func whatTheChipFeltOnAPlaneIsTheFlight() {
        // Kuala Lumpur to Singapore: the chip felt a bicycle through the climb and the descent.
        let flight = [Part(mode: .walking, duration: 600, stepRate: 1.7), Part(mode: .cycling, duration: 240),
                      Part(mode: .flying, duration: 1800), Part(mode: .cycling, duration: 240),
                      Part(mode: .flying, duration: 480), Part(mode: .cycling, duration: 240),
                      Part(mode: .walking, duration: 600, stepRate: 1.6)]
        #expect(MotionClassifier.journeyModes(flight) == [.walking] + Array(repeating: .flying, count: 5) + [.walking])
        // The drive to the airport has the walk through the terminal between it and the plane.
        let trip = [Part(mode: .automotive, duration: 2400), Part(mode: .walking, duration: 900, stepRate: 1.2),
                    Part(mode: .flying, duration: 3600)]
        #expect(MotionClassifier.journeyModes(trip) == trip.map(\.mode))
    }

    @Test func aCarAndABicycleHaveAWalkBetweenThem() {
        // Out of the car and straight onto a bicycle can't happen: the short "ride" was the car.
        let parts = [Part(mode: .cycling, duration: 120), Part(mode: .automotive, duration: 840)]
        #expect(MotionClassifier.journeyModes(parts) == [.automotive, .automotive])
        let walked = [Part(mode: .cycling, duration: 600), Part(mode: .walking, duration: 180, stepRate: 1.5),
                      Part(mode: .automotive, duration: 840)]
        #expect(MotionClassifier.journeyModes(walked) == walked.map(\.mode))
    }

    @Test func theChipIsBelievedOnlyAtSpeedsThatFit() {
        #expect(MotionClassifier.plausible(.cycling, speed: 5))
        #expect(!MotionClassifier.plausible(.cycling, speed: 65))
        #expect(!MotionClassifier.plausible(.walking, speed: 10))
        #expect(MotionClassifier.plausible(.automotive, speed: 30))
    }

    @Test func aSubwayStopWithNoStepCountIsStillTheRide() {
        // No Motion permission: the GPS wandered 60 m in 50 s at a station, between two
        // stretches of the same subway ride.
        let stop = [Part(mode: .subway, duration: 600), Part(mode: .walking, duration: 50, distance: 60),
                    Part(mode: .subway, duration: 700)]
        #expect(MotionClassifier.journeyModes(stop) == [.subway, .subway, .subway])
        // A real change of trains takes longer, and a walk at the end isn't between rides.
        let change = [Part(mode: .subway, duration: 600), Part(mode: .walking, duration: 240, distance: 260),
                      Part(mode: .subway, duration: 700), Part(mode: .walking, duration: 60, distance: 70)]
        #expect(MotionClassifier.journeyModes(change) == change.map(\.mode))
        // Between a subway and a car it's a change, however short.
        let other = [Part(mode: .subway, duration: 600), Part(mode: .walking, duration: 50, distance: 60),
                     Part(mode: .automotive, duration: 700)]
        #expect(MotionClassifier.journeyModes(other) == other.map(\.mode))
    }

    @Test func aStepCountlessBlipInsideOneChunkJoinsTheRide() {
        let ride = track([(300, 15)]), blip = track([(40, 1.2)]), more = track([(300, 15)])
        let legs = [MotionClassifier.Leg(points: ride, mode: .subway), MotionClassifier.Leg(points: blip, mode: .walking),
                    MotionClassifier.Leg(points: more, mode: .subway)]
        #expect(MotionClassifier.ridesThroughStepless(legs, stepRates: [nil, nil, nil]).map(\.mode) == [.subway])
        let walk = track([(300, 1.3)])
        let changed = [legs[0], MotionClassifier.Leg(points: walk, mode: .walking), legs[2]]
        #expect(MotionClassifier.ridesThroughStepless(changed, stepRates: [nil, nil, nil]).map(\.mode) == [.subway, .walking, .subway])
    }

    @Test func settingOffIsAMinuteOrTwoOfMoving() {
        typealias Reading = MotionClassifier.Reading
        let now = Date()
        func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }
        // Walking out of the door for the last 90 s.
        #expect(MotionClassifier.hasSetOff([Reading(start: ago(600), mode: nil, still: true),
                                            Reading(start: ago(90), mode: .walking)], now: now))
        // Driving off.
        #expect(MotionClassifier.hasSetOff([Reading(start: ago(300), mode: nil, still: true),
                                            Reading(start: ago(100), mode: .walking),
                                            Reading(start: ago(40), mode: .automotive)], now: now))
        // Across the room to the kitchen and sitting down again.
        #expect(!MotionClassifier.hasSetOff([Reading(start: ago(600), mode: nil, still: true),
                                             Reading(start: ago(80), mode: .walking),
                                             Reading(start: ago(50), mode: nil, still: true)], now: now))
        // Only just got up.
        #expect(!MotionClassifier.hasSetOff([Reading(start: ago(600), mode: nil, still: true),
                                             Reading(start: ago(20), mode: .walking)], now: now))
    }

    @Test func motorwayPaceIsATrainOnlyFromAStationAndForMinutes() {
        // Ten minutes at 130 km/h.
        let cruising = track([(seconds: 600, speed: 36)])
        #expect(MotionClassifier.isTrainRide(cruising, atRailway: true))
        // The same pace on a motorway, nowhere near a station, is a drive.
        #expect(!MotionClassifier.isTrainRide(cruising, atRailway: false))
        // Two minutes of overtaking between slower driving isn't a train, station or not.
        let overtaking = track([(seconds: 300, speed: 25), (seconds: 120, speed: 36), (seconds: 300, speed: 25)])
        #expect(!MotionClassifier.isTrainRide(overtaking, atRailway: true))
    }

    @Test func planeSpeedsAreAFlightOnlyBetweenAirportsOrAboveRails() {
        // 380 km/h is a plane climbing out or a maglev: an airport at both ends decides.
        let fast = track([(seconds: 600, speed: 105)])
        #expect(MotionClassifier.isFlight(fast, betweenAirports: true))
        #expect(!MotionClassifier.isFlight(fast, betweenAirports: false))
        // At cruising speed nothing on the ground keeps up.
        #expect(MotionClassifier.isFlight(track([(seconds: 600, speed: 230)]), betweenAirports: false))
    }

    @Test func aLongWayWithNoFixesIsJudgedByItsEnds() {
        #expect(MotionClassifier.longWay(speed: 60, betweenAirports: true) == .flying)
        #expect(MotionClassifier.longWay(speed: 60, betweenAirports: false) == .train)
        #expect(MotionClassifier.longWay(speed: 180, betweenAirports: false) == .flying)
        #expect(MotionClassifier.longWay(speed: 20, betweenAirports: false) == .automotive)
    }

    @MainActor @Test func railwayStationsAreToldFromMetroStops() {
        #expect(TransitStations.isRail("杭州东站"))
        #expect(TransitStations.isRail("上海虹桥火车站"))
        #expect(TransitStations.isRail("Woodlands Train Checkpoint Railway Station"))
        #expect(!TransitStations.isRail("江陵路站"))
        #expect(!TransitStations.isRail("Raffles Place MRT Station"))
    }

    @Test func aWaySetByHandIsKept() {
        // The person split a ride and said the first part was a drive and the second a bicycle.
        let parts = [Part(mode: .automotive, duration: 1200, fixed: true), Part(mode: .cycling, duration: 900, fixed: true)]
        #expect(MotionClassifier.journeyModes(parts) == [.automotive, .cycling])
    }

    @Test func aHighSpeedTrainIsNotAFlight() {
        // Walk to the platform, 300 km/h with a stop at a station, walk out.
        let points = track([(300, 1.3), (600, 83), (180, 0), (600, 80), (300, 1.3)])
        #expect(MotionClassifier.legs(of: points, readings: []).map(\.mode) == [.walking, .train, .walking])
        #expect(MotionClassifier.mode(forSpeeds: [230, 240]) == .flying)
    }

    @Test func ridingIsTheMotionChipFeelingWheels() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        typealias R = MotionClassifier.Reading
        let since = now.addingTimeInterval(-180)
        #expect(MotionClassifier.isRiding([R(start: now.addingTimeInterval(-600), mode: .automotive)], since: since, now: now))
        #expect(!MotionClassifier.isRiding([R(start: now.addingTimeInterval(-600), mode: .walking)], since: since, now: now))
        #expect(!MotionClassifier.isRiding([R(start: now.addingTimeInterval(-600), mode: .automotive),
                                           R(start: now.addingTimeInterval(-400), mode: nil, still: true)], since: since, now: now))
    }

    @Test func aRedLightDoesNotEndTheDrive() {
        let points = track([(600, 12), (60, 0), (600, 12)])
        #expect(MotionClassifier.legs(of: points, readings: []).map(\.mode) == [.automotive])
    }

    @Test func flightPathRunsFromAirportToAirport() {
        let changi = CLLocationCoordinate2D(latitude: 1.3644, longitude: 103.9915)
        let capital = CLLocationCoordinate2D(latitude: 40.0799, longitude: 116.6031)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let path = FlightPath.points(from: changi, to: capital, start: start, end: start.addingTimeInterval(6 * 3600))
        #expect(path.count > 50)
        #expect(abs(path.first!.latitude - changi.latitude) < 1e-6 && abs(path.last!.longitude - capital.longitude) < 1e-6)
        let distance = TrackPoint.distance(of: path)
        #expect(distance > 4_400_000 && distance < 4_600_000)
    }

    @Test func timelineShowsEachLegAndFoldsTinyOnes() {
        let walk1 = TrackChunk(points: track([(600, 1.3)]), mode: .walking, tripID: nil)
        let blip = TrackChunk(points: Array(track([(600, 1.3), (60, 9)]).suffix(13)), mode: .automotive, tripID: nil)
        let bus = TrackChunk(points: Array(track([(660, 1.3), (480, 9)]).suffix(97)), mode: .automotive, tripID: nil)
        let legs = Timeline.legs(of: [walk1, bus])
        #expect(legs.count == 2)
        // A sliver under 300 m is not a leg of its own.
        #expect(Timeline.legs(of: [walk1, blip]).count == 1)
    }

    @Test func aWalkThatPausedIsStillOneWalk() {
        // Out of the door, a quarter of an hour standing about, then on: one walk, not two.
        func walk(from start: Double, seconds: Int, standing: Double = 0) -> TrackChunk {
            let points = (0..<(seconds / 5)).map { point(1.34, 103.68 + (start - standing + Double($0) * 5) * 1.3 / 111_320, start + Double($0) * 5, speed: 1.3) }
            return TrackChunk(points: points, mode: .walking, tripID: nil)
        }
        let first = walk(from: 0, seconds: 300), second = walk(from: 300 + 15 * 60, seconds: 300, standing: 15 * 60)
        let entries = Timeline.entries(stays: [], chunks: [second, first])
        #expect(entries.count == 1)
        guard case .move(let move) = entries.first else { Issue.record("no move"); return }
        #expect(move.chunks.count == 2)
        // The time standing about isn't time walking.
        #expect(move.duration < 11 * 60)

        // Hours apart with nothing recorded between: two outings.
        let evening = walk(from: 4 * 3600, seconds: 300)
        #expect(Timeline.entries(stays: [], chunks: [first, evening]).count == 2)
    }

    @Test func aJourneyOverMidnightStaysWholeOnTheDayItSetOff() {
        func walk(from start: Double, seconds: Int) -> TrackChunk {
            let points = (0...(seconds / 5)).map { point(1.34, 103.68 + (start + Double($0) * 5) * 1.3 / 111_320, start + Double($0) * 5, speed: 1.3) }
            return TrackChunk(points: points, mode: .walking, tripID: nil)
        }
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let first = DateInterval(start: base, duration: 86_400), second = DateInterval(start: base.addingTimeInterval(86_400), duration: 86_400)
        // Out at 23:50, saved in two parts either side of midnight, home at 00:30.
        let late = walk(from: 86_400 - 600, seconds: 1200), afterMidnight = walk(from: 86_400 + 600, seconds: 1200)
        let home = Stay(arrival: base.addingTimeInterval(86_400 + 1800), coordinate: CLLocationCoordinate2D(latitude: 1.34, longitude: 103.7))
        home.departure = base.addingTimeInterval(86_400 + 8 * 3600)
        let morning = walk(from: 86_400 + 8 * 3600, seconds: 1200)
        let chunks = [late, afterMidnight, morning]

        let evening = Timeline.day(first, stays: [home], chunks: chunks, now: base.addingTimeInterval(3 * 86_400))
        let moves = evening.entries.compactMap { if case .move(let move) = $0 { move } else { nil } }
        #expect(moves.count == 1)
        #expect(moves.first?.chunks.count == 2)
        #expect(evening.chunks.count == 2)
        // The day ends at home, where the walk arrived.
        #expect(evening.entries.count == 2)
        guard case .stay(let arrived, _)? = evening.entries.last else { Issue.record("no stay last"); return }
        #expect(arrived === home)

        // The next day starts from the night at home and doesn't show the walk again.
        let next = Timeline.day(second, stays: [home], chunks: chunks, now: base.addingTimeInterval(3 * 86_400))
        #expect(next.entries.count == 2)
        guard case .stay = next.entries.first else { Issue.record("no stay first"); return }
        #expect(next.chunks.map(ObjectIdentifier.init) == [ObjectIdentifier(morning)])
    }

    @Test func twoMovesFromTheSameMomentAreTwoRows() {
        // A ride from home and a slow gap drawn from the same departure: each is its own row,
        // and the list must not take one for the other.
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let ride = TrackChunk(points: (0...60).map { point(31.2 + Double($0) * 0.001, 121.4, Double($0) * 30, speed: 10) },
                              mode: .automotive, tripID: nil)
        let gap = TrackChunk(points: [point(31.2, 121.4, 0, speed: 0.4), point(31.2, 121.43, 7200, speed: 0.4)],
                             mode: .walking, tripID: nil)
        [ride, gap].forEach(context.insert)
        let moves = Timeline.entries(stays: [], chunks: [ride, gap])
        #expect(moves.count == 2)
        #expect(Set(moves.map(\.id)).count == moves.count)
    }
}

struct RailNetworkTests {
    private var singapore: RailNetwork {
        get throws { try #require(RailNetwork.all.first { $0.id == "sg" }) }
    }

    private func station(_ name: String, in network: RailNetwork) throws -> Int {
        try #require(network.stations.firstIndex { $0.n == name })
    }

    @Test func aRideAlongOneLineStaysOnIt() throws {
        let sg = try singapore
        let legs = try #require(sg.way(from: try station("Raffles Place", in: sg), to: try station("Bishan", in: sg)))
        #expect(legs.count == 1)
        #expect(sg.lines[legs[0].line].ref == "NS")
        #expect(legs[0].stops == 9)
        // The track follows the tunnels: longer than a straight line, not wildly so.
        let straight = CLLocation(latitude: sg.stations[legs[0].from].c[0], longitude: sg.stations[legs[0].from].c[1])
            .distance(from: CLLocation(latitude: sg.stations[legs[0].to].c[0], longitude: sg.stations[legs[0].to].c[1]))
        let length = RailNetwork.length(of: legs[0].coordinates)
        #expect(length > straight && length < straight * 1.6)
    }

    @Test func aRideAcrossTownChangesLines() throws {
        let sg = try singapore
        let legs = try #require(sg.way(from: try station("Changi Airport", in: sg), to: try station("Orchard", in: sg)))
        #expect(legs.count >= 2)
        // The airport branch first, changing at Tanah Merah.
        #expect(sg.lines[legs[0].line].ref == "CG")
        #expect(legs[0].to == (try station("Tanah Merah", in: sg)))
        #expect(legs.last?.to == (try station("Orchard", in: sg)))
        // Each leg starts where the one before it ended.
        for (a, b) in zip(legs, legs.dropFirst()) { #expect(a.to == b.from) }
    }

    @Test func theLaidRideKeepsItsTimesAndSpreadsThemByDistance() throws {
        let sg = try singapore
        let legs = try #require(sg.way(from: try station("City Hall", in: sg), to: try station("Bugis", in: sg)))
        let start = Date(timeIntervalSince1970: 1_800_000_000), end = start.addingTimeInterval(300)
        let points = RailNetwork.points(along: legs, from: start, to: end)
        #expect(points.first?.timestamp == start)
        #expect(abs((points.last?.timestamp ?? start).timeIntervalSince(end)) < 0.001)
        let times = points.map { $0.timestamp.timeIntervalSince1970 }
        let ordered = times == times.sorted()
        #expect(ordered)
    }

    @Test func onlyRidesInsideTheCityAreCovered() {
        let marinaBay = CLLocationCoordinate2D(latitude: 1.2834, longitude: 103.8607)
        let jurong = CLLocationCoordinate2D(latitude: 1.3329, longitude: 103.7422)
        let shanghai = CLLocationCoordinate2D(latitude: 31.23, longitude: 121.47)
        #expect(RailNetwork.covering(marinaBay, jurong)?.id == "sg")
        #expect(RailNetwork.covering(marinaBay, shanghai) == nil)
        let peoplesSquare = CLLocationCoordinate2D(latitude: 31.2331, longitude: 121.4752)
        let pudongAirport = CLLocationCoordinate2D(latitude: 31.1500, longitude: 121.8000)
        #expect(RailNetwork.covering(peoplesSquare, pudongAirport)?.id == "sh")
    }

    private var shanghai: RailNetwork {
        get throws { try #require(RailNetwork.all.first { $0.id == "sh" }) }
    }

    private func zh(_ name: String, in network: RailNetwork) throws -> Int {
        try #require(network.stations.firstIndex { $0.zh == name })
    }

    @Test func shanghaiRidesFollowTheirLines() throws {
        let sh = try shanghai
        // Hongqiao Railway Station to Pudong Airport is line 2 end to end.
        let across = try #require(sh.way(from: try zh("虹桥火车站", in: sh), to: try zh("浦东1号2号航站楼", in: sh)))
        #expect(across.count == 1)
        #expect(sh.lines[across[0].line].ref == "2")
        // Xinzhuang to Lujiazui: line 1 into town, then one change to the line under the river.
        let change = try #require(sh.way(from: try zh("莘庄", in: sh), to: try zh("陆家嘴", in: sh)))
        #expect(change.count == 2)
        #expect(sh.lines[change[0].line].ref == "1")
        #expect(change.last?.to == (try zh("陆家嘴", in: sh)))
        // A big network still finds its way at once.
        let clock = ContinuousClock()
        let took = clock.measure { _ = sh.way(from: try! zh("嘉定北", in: sh), to: try! zh("滴水湖", in: sh)) }
        #expect(took < .milliseconds(300))
    }

    /// A ride from 莘庄 to 陆家嘴 the recording broke in three, with two stops that weren't.
    private func piecesToLujiazui(_ sh: RailNetwork) throws -> (Move, [TrackChunk], [Stay], CLLocationCoordinate2D) {
        let a = sh.stations[try zh("莘庄", in: sh)].coordinate
        let b = sh.stations[try zh("陆家嘴", in: sh)].coordinate
        func at(_ f: Double, _ t: TimeInterval) -> TrackPoint {
            point(a.latitude + (b.latitude - a.latitude) * f, a.longitude + (b.longitude - a.longitude) * f, t)
        }
        let first = TrackChunk(points: [at(0, 0), at(0.15, 300), at(0.3, 600)], mode: .subway, tripID: nil)
        let second = TrackChunk(points: [at(0.32, 900), at(0.5, 1200), at(0.65, 1500)], mode: .automotive, tripID: nil)
        let third = TrackChunk(points: [at(0.67, 1800), at(0.85, 2100), at(1, 2400)], mode: .walking, tripID: nil)
        func stop(_ f: Double, _ t: TimeInterval) -> Stay {
            let stay = Stay(arrival: Date(timeIntervalSince1970: 1_800_000_000 + t), coordinate: at(f, t).coordinate)
            stay.departure = stay.arrival.addingTimeInterval(240)
            return stay
        }
        // The last is where the ride was going, begun the moment the last part ends.
        return (Move(chunks: [first]), [first, second, third], [stop(0.31, 620), stop(0.66, 1520), stop(1, 2400)], b)
    }

    @Test func aRideLeftLaterTakesInTheRestOfIt() throws {
        let sh = try shanghai
        let (move, chunks, stays, b) = try piecesToLujiazui(sh)
        let tail = try #require(RailSnap.tail(after: move, to: b, chunks: chunks, stays: stays))
        #expect(tail.chunks.count == 2)
        #expect(tail.stays.count == 2)
        #expect(!tail.stays.contains { $0 === stays[2] })
        #expect(tail.moves == 2)
        // Left where this part ends: nothing to take in.
        let end = try #require(move.chunks.last?.points.last).coordinate
        #expect(RailSnap.tail(after: move, to: end, chunks: chunks, stays: stays) == nil)
        // A stop with words of its own was a visit: the ride isn't carried across it.
        stays[1].note = "买了杯咖啡"
        #expect(RailSnap.tail(after: move, to: b, chunks: chunks, stays: stays) == nil)
    }

    @MainActor @Test func aMergedRideComesBackWhole() throws {
        let sh = try shanghai
        let container = try ModelContainer(for: Stay.self, TrackChunk.self, Trip.self, TripPhoto.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext
        let (move, chunks, stays, b) = try piecesToLujiazui(sh)
        chunks.forEach(context.insert)
        stays.forEach(context.insert)
        let tail = try #require(RailSnap.tail(after: move, to: b, chunks: chunks, stays: stays))
        let legs = try #require(sh.way(from: try zh("莘庄", in: sh), to: try zh("陆家嘴", in: sh)))
        RailSnap.snap(move, along: legs, absorbing: tail, in: context)

        let laid = try context.fetch(FetchDescriptor<TrackChunk>())
        #expect(laid.count == 1)
        #expect(laid.first?.mode == .subway)
        // From boarding the first part to leaving the last, to the second.
        #expect(abs(try #require(laid.first).startDate.timeIntervalSince(chunks[0].startDate)) < 1)
        #expect(abs(try #require(laid.first).endDate.timeIntervalSince(chunks[2].endDate)) < 1)
        // Only where the ride was going is left.
        #expect(try context.fetch(FetchDescriptor<Stay>()).map(\.id) == [stays[2].id])

        let snapped = Move(chunks: laid)
        #expect(RailSnap.isSnapped(snapped))
        RailSnap.restore(snapped, in: context)
        let back = try context.fetch(FetchDescriptor<TrackChunk>(sortBy: [SortDescriptor(\.startDate)]))
        #expect(back.map(\.mode) == [.subway, .automotive, .walking])
        let stops = try context.fetch(FetchDescriptor<Stay>(sortBy: [SortDescriptor(\.arrival)]))
        #expect(stops.map(\.id) == stays.map(\.id))
        #expect(!RailSnap.isSnapped(Move(chunks: [back[0]])))
    }
}

struct StayMomentTests {
    private func stay(_ arrival: Date, lat: Double = 30.25, lon: Double = 120.15) -> Stay {
        let stay = Stay(arrival: arrival, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
        stay.placeName = "西湖"
        stay.departure = arrival.addingTimeInterval(3600)
        stay.tagState = .tagged
        return stay
    }

    @Test func aReturnAfterAYearAndAFirstStayOnTheirRows() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let long = stay(now.addingTimeInterval(-800 * 86_400))
        let recent = stay(now.addingTimeInterval(-30 * 86_400), lat: 31.2, lon: 121.4)
        let today = stay(now)
        let stays = [long, recent, today]

        guard case .reunion(let reunion) = StayMoment.of(today, stays: stays, firsts: []) else {
            Issue.record("A return after two years is a reunion"); return
        }
        #expect(reunion.visits == 2)
        #expect(StayMoment.of(today, stays: stays, firsts: [])?.ceremony(for: today)?.date == now)
        // Back within the year is just life.
        let soon = stay(long.arrival.addingTimeInterval(100 * 86_400))
        #expect(StayMoment.of(soon, stays: [long, soon], firsts: []) == nil)

        // A first at the very moment of arriving takes the row, the bigger news first.
        let firsts = [LifeFirst(kind: .city, date: recent.arrival, title: "第一次到上海", place: nil),
                      LifeFirst(kind: .country, date: recent.arrival, title: "第一次到中国", place: nil)]
        #expect(StayMoment.of(recent, stays: stays, firsts: firsts) == .first(.country, title: "第一次到中国"))
        #expect(StayMoment.of(recent, stays: stays, firsts: firsts)?.ceremony(for: recent) == nil)
    }
}

struct WeekRecapTests {
    private func line(_ date: Date, _ km: Double, _ mode: MovementMode = .walking) -> AtlasLine {
        AtlasLine(mode: mode, start: date, distance: km * 1000, levels: [[], [], []])
    }

    private func stay(_ name: String, _ arrival: Date, hours: Double) -> Stay {
        let stay = Stay(arrival: arrival, coordinate: CLLocationCoordinate2D(latitude: 31.2, longitude: 121.4))
        stay.placeName = name
        stay.departure = arrival.addingTimeInterval(hours * 3600)
        return stay
    }

    @Test func aWeekRunsMondayToSundayAndComparesWithTheOneBefore() {
        let calendar = WeekRecap.calendar
        // Wednesday 2026-12-02.
        let wednesday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10))!
        let week = WeekRecap.week(containing: wednesday)
        #expect(calendar.component(.weekday, from: week.start) == 2)
        #expect(week.duration == 7 * 86_400)

        let monday = week.start.addingTimeInterval(9 * 3600)
        let lines = [line(monday, 3), line(monday.addingTimeInterval(2 * 86_400), 5, .cycling),
                     line(monday.addingTimeInterval(3 * 86_400), 900, .flying),
                     line(monday.addingTimeInterval(-3 * 86_400), 4)]
        let stays = [stay("家", monday.addingTimeInterval(-5 * 86_400), hours: 10),
                     stay("家", monday, hours: 8), stay("家", monday.addingTimeInterval(86_400), hours: 8),
                     stay("新咖啡馆", monday.addingTimeInterval(2 * 86_400), hours: 2)]
        let recap = WeekRecap.make(week: week, stays: stays, lines: lines)
        #expect(recap.distance == 8000)
        #expect(recap.flown == 900_000)
        #expect(recap.daily[0] == 3000 && recap.daily[2] == 5000)
        #expect(recap.previousDistance == 4000)
        #expect(recap.places.map(\.name) == ["家", "新咖啡馆"])
        #expect(abs((recap.places.first?.time ?? 0) - 16 * 3600) < 1)
        #expect(recap.newPlaces == 1)

        let weeks = WeekRecap.weeks(stays: stays, lines: lines, now: monday.addingTimeInterval(14 * 86_400))
        #expect(weeks.map(\.start) == [week.start, week.start.addingTimeInterval(-7 * 86_400)])
        // The week under way isn't over yet.
        #expect(WeekRecap.weeks(stays: stays, lines: lines, now: monday).map(\.start) == [week.start.addingTimeInterval(-7 * 86_400)])
    }
}

struct SkyTests {
    @Test func midsummerInBeijing() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 12)))
        let sun = Sky.sun(on: day, at: CLLocationCoordinate2D(latitude: 39.90, longitude: 116.40))
        let rise = try #require(sun.rise), set = try #require(sun.set)
        // Beijing's longest day: about 04:46 to 19:46.
        #expect(abs(rise.timeIntervalSince(try #require(calendar.date(bySettingHour: 4, minute: 46, second: 0, of: day)))) < 5 * 60)
        #expect(abs(set.timeIntervalSince(try #require(calendar.date(bySettingHour: 19, minute: 46, second: 0, of: day)))) < 5 * 60)
    }

    @Test func theFirstFullMoonOf2026() {
        // Full moon on 3 January 2026, 10:03 UTC.
        let moment = Date(timeIntervalSince1970: 1_767_434_580)
        let moon = Sky.moon(at: moment)
        #expect(moon.phase == .full)
        #expect(moon.illumination > 0.97)
    }

    @Test func noSunsetAboveTheArcticCircleInJune() {
        let day = Date(timeIntervalSince1970: 1_782_043_200) // 21 June 2026
        #expect(Sky.sun(on: day, at: CLLocationCoordinate2D(latitude: 78.2, longitude: 15.6)).set == nil)
    }
}

struct ParallelFootprintTests {
    private let shanghai = TimeZone(identifier: "Asia/Shanghai")!
    private let start = Date(timeIntervalSince1970: 1_780_000_000)

    private func seen(_ lat: Double, _ lon: Double, at hours: Double, for length: Double = 0) -> FootprintDigest.Sighting {
        let from = start.addingTimeInterval(hours * 3600)
        return FootprintDigest.Sighting(latitude: lat, longitude: lon, start: from, end: from.addingTimeInterval(length * 3600), timeZone: shanghai)
    }

    @Test func homeIsNeverShared() {
        let home = CLLocation(latitude: 31.2000, longitude: 121.4000)
        let days = FootprintDigest.days(from: [seen(31.2050, 121.4050, at: 0, for: 5), seen(31.2400, 121.4900, at: 6)], excluding: [home])
        let slots = days.values.flatMap(\.slots)
        // Five hours at home show only as the area, never as a cell; the Bund an hour later does.
        #expect(slots.count == 1)
        #expect(slots.first?.lat == 3124)
        #expect(!days.values.flatMap(\.areas).isEmpty)
    }

    @Test func bytesRoundTrip() {
        let day = FootprintDigest.days(from: [seen(31.24, 121.49, at: 0, for: 3), seen(-33.86, 151.21, at: 30)], excluding: [])
        for original in day.values {
            let copy = FootprintDay(day: original.day, areasData: original.areasData, slotsData: original.slotsData)
            #expect(copy == original)
            #expect(copy.fingerprint == original.fingerprint)
        }
    }

    @Test func passingBySameCityAndSamePlaceAtAnotherTime() {
        // Both on the Bund at the same hour; both at West Lake, a month apart; both in Hangzhou
        // the day after, in different parts of town.
        let mine = FootprintDigest.days(from: [
            seen(31.2400, 121.4900, at: 0),
            seen(30.2500, 120.1500, at: 24 * 30),
            seen(30.2700, 120.1600, at: 24 * 31),
        ], excluding: [])
        let theirs = FootprintDigest.days(from: [
            seen(31.2450, 121.4950, at: 0.5),
            seen(30.2510, 120.1520, at: 24 * 60),
            seen(30.3000, 120.2000, at: 24 * 31 + 2),
        ], excluding: [])
        let result = ParallelMatch.compare(mine: Array(mine.values), theirs: Array(theirs.values))
        #expect(result.passedBy.count == 1)
        #expect(result.samePlaces.count == 1, "West Lake, a month apart")
        #expect(result.sameDays.contains { $0.day == FootprintDigest.dayString(start.addingTimeInterval(24 * 31 * 3600), in: shanghai) })
        #expect(!result.sameDays.contains { $0.day == FootprintDigest.dayString(start.addingTimeInterval(24 * 60 * 3600), in: shanghai) })
    }

    @Test func farApartAtTheSameHourIsNotPassingBy() {
        let mine = FootprintDigest.days(from: [seen(31.24, 121.49, at: 0)], excluding: [])
        let theirs = FootprintDigest.days(from: [seen(31.30, 121.49, at: 0)], excluding: [])
        #expect(ParallelMatch.compare(mine: Array(mine.values), theirs: Array(theirs.values)).passedBy.isEmpty)
    }
}

/// With every fix coming in, a stop is told from fixes that stay where they are.
struct StillnessTests {
    private func fix(_ metres: Double, accuracy: Double = 10) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: 30 + metres / 111_000, longitude: 120),
                   altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 5, timestamp: Date())
    }

    @Test func theFirstGoodFixCountsAndAPoorOneNeverDoes() {
        #expect(LocationEngine.hasMoved(to: fix(0), from: nil, maxAccuracy: 65, minStep: 8))
        #expect(!LocationEngine.hasMoved(to: fix(500, accuracy: 200), from: fix(0), maxAccuracy: 65, minStep: 8))
        #expect(!LocationEngine.hasMoved(to: fix(0, accuracy: -1), from: nil, maxAccuracy: 65, minStep: 8))
    }

    @Test func wanderingOnTheSpotIsNotMoving() {
        #expect(!LocationEngine.hasMoved(to: fix(5), from: fix(0), maxAccuracy: 65, minStep: 8))
        // A vague fix has to get further before it means anything.
        #expect(!LocationEngine.hasMoved(to: fix(15, accuracy: 40), from: fix(0), maxAccuracy: 65, minStep: 8))
        #expect(LocationEngine.hasMoved(to: fix(12), from: fix(0), maxAccuracy: 65, minStep: 8))
    }
}

struct SightVisitTests {
    @Test func aStopOnTheSubwayIsNoVisit() {
        // Sitting in the train at a station: no steps, a poor fix underground.
        #expect(!PlaceTagger.visitedOnFoot(steps: 0, accuracy: 120, large: false))
        #expect(!PlaceTagger.visitedOnFoot(steps: 4, accuracy: 20, large: false))
        // A good fix doesn't make a seat on the bus a visit either.
        #expect(!PlaceTagger.visitedOnFoot(steps: 0, accuracy: 10, large: true))
    }

    @Test func walkingInIsAVisit() {
        #expect(PlaceTagger.visitedOnFoot(steps: 400, accuracy: 15, large: false))
        #expect(PlaceTagger.visitedOnFoot(steps: 60, accuracy: nil, large: false))
        // A park needs a walk around it, not a few steps out of a car at its gate.
        #expect(!PlaceTagger.visitedOnFoot(steps: 120, accuracy: 15, large: true))
        #expect(PlaceTagger.visitedOnFoot(steps: 900, accuracy: 15, large: true))
        // A fix too poor to tell the sight from its neighbour isn't enough.
        #expect(!PlaceTagger.visitedOnFoot(steps: 900, accuracy: 45, large: true))
        // Without a step count (no Motion permission) the fix decides.
        #expect(PlaceTagger.visitedOnFoot(steps: nil, accuracy: 20, large: false))
    }

    @Test func areasReachFurtherThanBuildings() {
        #expect(PlaceCategory.reach(category: .museum, name: "上海博物馆") == 50)
        #expect(PlaceCategory.reach(category: .landmark, name: "东方明珠") == 50)
        #expect(PlaceCategory.reach(category: .park, name: "Gardens by the Bay") == 300)
        #expect(PlaceCategory.reach(category: .landmark, name: "西湖") == 300)
        #expect(PlaceCategory.reach(category: .landmark, name: "颐和园") == 300)
        #expect(PlaceCategory.reach(category: .landmark, name: "乌镇古镇") == 300)
        #expect(PlaceCategory.reach(category: .landmark, name: "Merlion") == 50)
    }
}

struct SightPictureTests {
    private func page(_ title: String, _ lat: Double, _ lon: Double) -> SightPictures.Page {
        SightPictures.Page(title: title, location: CLLocation(latitude: lat, longitude: lon),
                           thumbnail: URL(string: "https://upload.wikimedia.org/x.jpg")!, file: "x.jpg")
    }

    @Test func theArticleNamedForTheSightIsItsPicture() {
        let here = CLLocation(latitude: 1.2868, longitude: 103.8545)
        let pages = [page("Esplanade Drive", 1.2870, 103.8550), page("Merlion (statue)", 1.2868, 103.8545),
                     page("Fullerton Hotel Singapore", 1.2863, 103.8531)]
        #expect(SightPictures.best(pages, name: "Merlion Park", at: here)?.title == "Merlion (statue)")
        #expect(SightPictures.best(pages, name: "鱼尾狮公园", at: here) == nil)
        #expect(SightPictures.best([page("滕王阁", 28.6817, 115.8805)], name: "滕王阁",
                                   at: CLLocation(latitude: 28.6820, longitude: 115.8810)) != nil)
    }

    @Test func aWordInCommonIsNotEnough() {
        let here = CLLocation(latitude: 31.2304, longitude: 121.4737)
        // Two characters ("公园") or a far-off namesake never stand for the place.
        #expect(SightPictures.best([page("公园", 31.2305, 121.4738)], name: "复兴公园", at: here) == nil)
        #expect(SightPictures.best([page("Bund", 39.9, 116.4)], name: "The Bund", at: here) == nil)
    }

    @Test func namesAreComparedWithoutCaseAccentsOrBrackets() {
        #expect(SightPictures.normalized("Café de Flore (Paris)") == "cafedeflore")
        #expect(SightPictures.normalized("台北 101") == "台北101")
        #expect(SightPictures.plain("<a href=\"x\">Jane Doe</a>&amp; co") == "Jane Doe& co")
    }

    @Test func aLogoOrAMapIsNoPictureOfThePlace() {
        #expect(SightPictures.isPhotograph("Kiyomizu-dera,_Kyoto,_November_2016_-02.jpg"))
        #expect(!SightPictures.isPhotograph("Tokyo_Tower_logo.svg"))
        #expect(!SightPictures.isPhotograph("Location_map_Kyoto.png"))
    }
}

struct VisaFreeTests {
    @Test func everyPassportOfferedHasAList() {
        for code in ["CN", "TW", "HK", "MO", "US", "JP", "SG", "MY"] {
            let list = VisaFree.destinations(for: code)
            #expect(list.count > 40, "\(code)")
            #expect(!list.contains { $0.to == code }, "\(code) lists itself")
            #expect(Set(list.map(\.to)).count == list.count, "\(code) repeats a destination")
            // Everything sits on a continent the list shows, or it would never appear.
            #expect(list.allSatisfy { $0.continent.map(VisaFree.continentOrder.contains) ?? false }, "\(code)")
        }
    }

    @Test func chinaAndItsRegionsAreNotForeignToEachOther() {
        let mainland = Set(VisaFree.destinations(for: "CN").map(\.to))
        #expect(mainland.isDisjoint(with: ["HK", "MO", "TW"]))
        for code in ["HK", "MO", "TW"] {
            #expect(!VisaFree.destinations(for: code).contains { $0.to == "CN" })
        }
    }

    @Test func aTravelAuthorisationTakesThePlaceOfAnArrivalCard() {
        let list = VisaFree.destinations(for: "US")
        #expect(list.first { $0.to == "GB" }?.eta == "ETA")
        #expect(list.allSatisfy { $0.eta == nil || $0.form == nil })
        // Singapore citizens are spared Malaysia's arrival card; Americans are not.
        #expect(VisaFree.destinations(for: "SG").first { $0.to == "MY" }?.form == nil)
        #expect(list.first { $0.to == "MY" }?.form == "MDAC")
    }

    @Test func noOtherPassportHasAList() {
        #expect(VisaFree.destinations(for: "FR").isEmpty)
        #expect(VisaFree.updated != nil)
    }
}

struct TripPromptTests {
    private let home = CLLocation(latitude: 30.66, longitude: 104.06) // 成都
    private let base = Date(timeIntervalSince1970: 1_796_000_000)

    private func stay(_ code: String, _ city: String, _ lat: Double, _ lon: Double, hour: Double) -> Stay {
        let stay = Stay(arrival: base.addingTimeInterval(hour * 3600), coordinate: .init(latitude: lat, longitude: lon))
        stay.departure = stay.arrival.addingTimeInterval(1800)
        stay.countryCode = code
        stay.city = city
        return stay
    }

    @Test func aTripStartsOnLandingNotInTheCityBefore() {
        let kl = stay("MY", "吉隆坡", 3.14, 101.69, hour: 9)
        let airport = stay("MY", "Sepang", 2.74, 101.70, hour: 14)
        let phuket = stay("TH", "อ.ถลาง", 8.11, 98.31, hour: 18)
        let beach = stay("TH", "普吉", 7.89, 98.30, hour: 19)
        guard case .start(_, let first, _, _)? = TripSuggestionCard.prompt(stays: [kl, airport, phuket, beach], home: home, open: nil) else {
            Issue.record("no prompt"); return
        }
        #expect(first === phuket)
    }

    @Test func landingInAnotherCountryOffersTheNextTrip() {
        let trip = Trip(title: "Sepang之旅", startDate: base.addingTimeInterval(-86_400))
        let airport = stay("MY", "Sepang", 2.74, 101.70, hour: 14)
        let phuket = stay("TH", "อ.ถลาง", 8.11, 98.31, hour: 18)
        guard case .moveOn(_, let city, let landed)? = TripSuggestionCard.prompt(stays: [airport, phuket], home: home, open: trip) else {
            Issue.record("no prompt"); return
        }
        #expect(landed === phuket)
        #expect(city == ContentText.pick("普吉", "Phuket"))
        // A flight within one country is the same trip.
        let penang = stay("MY", "槟城", 5.41, 100.33, hour: 18)
        #expect(TripSuggestionCard.prompt(stays: [airport, penang], home: home, open: trip) == nil)
    }

    @Test func homeAgainOffersToEndTheTrip() {
        let trip = Trip(title: "曼谷之旅", startDate: base.addingTimeInterval(-3 * 86_400))
        let bangkok = stay("TH", "曼谷", 13.75, 100.50, hour: 8)
        let landed = stay("CN", "成都", 30.57, 103.95, hour: 14)
        let flat = stay("CN", "成都", 30.66, 104.06, hour: 16)
        guard case .end(_, let arrived)? = TripSuggestionCard.prompt(stays: [bangkok, landed, flat], home: home, open: trip) else {
            Issue.record("no prompt"); return
        }
        #expect(arrived === landed)
    }

    @Test func anEndedTripIsNotOfferedAgain() {
        let phuket = stay("TH", "普吉", 7.89, 98.30, hour: 8)
        let landed = stay("CN", "成都", 30.57, 103.95, hour: 14)
        let flat = stay("CN", "成都", 30.66, 104.06, hour: 16)
        // Back home with no trip: offered whole, ending on landing.
        guard case .start(_, let first, _, let back)? = TripSuggestionCard.prompt(stays: [phuket, landed, flat], home: home, open: nil) else {
            Issue.record("no prompt"); return
        }
        #expect(first === phuket)
        #expect(back === landed)
        // Once a trip holds it, nothing more is offered.
        let trip = Trip(title: "普吉之旅", startDate: base.addingTimeInterval(-3 * 86_400))
        trip.endDate = landed.arrival
        #expect(TripSuggestionCard.prompt(stays: [phuket, landed, flat], home: home, open: nil, trips: [trip]) == nil)
    }

    @Test func aCityInAScriptTheAppCantShowTakesTheKnownName() {
        let airport = CLLocation(latitude: 8.11, longitude: 98.31)
        #expect(CityName.readable("อ.ถลาง", at: airport) == ContentText.pick("普吉", "Phuket"))
        // Nowhere near a known city, the name stays.
        #expect(CityName.readable("อ.ถลาง", at: CLLocation(latitude: 16.0, longitude: 103.0)) == "อ.ถลาง")
    }
}

struct StayEditTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func stay(_ latitude: Double, _ from: Double, _ to: Double?) -> Stay {
        let stay = Stay(arrival: base.addingTimeInterval(from * 60), coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: 103.7))
        stay.departure = to.map { base.addingTimeInterval($0 * 60) }
        return stay
    }

    private func walk(_ from: Double, _ to: Double, _ start: Double, _ end: Double) -> TrackChunk {
        TrackChunk(points: (0...20).map { step in
            let part = Double(step) / 20
            return TrackPoint(latitude: from + (to - from) * part, longitude: 103.7, altitude: 0, speed: 1, accuracy: 10,
                              timestamp: base.addingTimeInterval((start + (end - start) * part) * 60))
        }, mode: .walking, tripID: nil)
    }

    private func minutes(_ date: Date?) -> Double? { date.map { ($0.timeIntervalSince(base) / 60).rounded() } }

    @Test func timesStopAtThePlacesAndJourneysEitherSide() {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let shop = stay(1.30, 0, 60), home = stay(1.34, 100, 200), park = stay(1.38, 300, 400)
        let out = walk(1.34, 1.38, 250, 290)
        [shop, home, park].forEach(context.insert)
        context.insert(out)
        let limits = StayNeighbours(of: home, stays: [shop, home, park], chunks: [out], now: base.addingTimeInterval(1_000 * 60))
        #expect(minutes(limits.earliest) == 60)
        #expect(minutes(limits.latest) == 289)
        #expect(limits.before == nil && limits.after == nil)

        StayEdit.setTimes(of: home, arrival: base, departure: base.addingTimeInterval(900 * 60), within: limits)
        #expect(minutes(home.arrival) == 60)
        #expect(minutes(home.departure) == 289)
        // Leaving before arriving can't be: a minute at least.
        StayEdit.setTimes(of: home, arrival: base.addingTimeInterval(150 * 60), departure: base.addingTimeInterval(90 * 60), within: limits)
        #expect(minutes(home.arrival) == 150)
        #expect(minutes(home.departure) == 151)
    }

    @Test func aVisitStillGoingOnStaysOpen() {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let here = stay(1.34, 100, nil)
        context.insert(here)
        let limits = StayNeighbours(of: here, stays: [here], chunks: [], now: base.addingTimeInterval(200 * 60))
        StayEdit.setTimes(of: here, arrival: base.addingTimeInterval(80 * 60), departure: nil, within: limits)
        #expect(minutes(here.arrival) == 80)
        #expect(here.departure == nil)
    }

    @Test func onlyOnePlaceWithNoJourneyAwayBetweenCanBeMerged() {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let first = stay(1.3400, 0, 60), second = stay(1.3402, 75, 200)
        let drift = walk(1.3400, 1.3412, 60, 66), away = walk(1.3400, 1.3460, 60, 74)
        [first, second].forEach(context.insert)
        [drift, away].forEach(context.insert)
        let now = base.addingTimeInterval(300 * 60)
        #expect(StayNeighbours(of: first, stays: [first, second], chunks: [drift], now: now).after === second)
        #expect(StayNeighbours(of: second, stays: [first, second], chunks: [drift], now: now).before === first)
        #expect(StayNeighbours(of: first, stays: [first, second], chunks: [away], now: now).after == nil)
        // Back at the same place a day later is another visit.
        let nextDay = stay(1.3400, 60 + 13 * 60, 60 + 14 * 60)
        context.insert(nextDay)
        #expect(StayNeighbours(of: first, stays: [first, nextDay], chunks: [], now: now.addingTimeInterval(86_400)).after == nil)
    }

    @Test @MainActor func aMergedVisitKeepsWordsAndPhotosOfBoth() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let first = stay(1.3400, 0, 60), second = stay(1.3402, 75, nil)
        first.note = "早"; second.note = "晚"; second.customName = "家"; second.categoryRaw = "home"
        [first, second].forEach(context.insert)
        let photo = TripPhoto(imageData: Data([1]), takenAt: base, coordinate: nil)
        context.insert(photo)
        photo.stay = second
        try context.save()

        StayEdit.absorb(second, into: first)
        try context.save()
        context.delete(second)
        try context.save()

        let left = try context.fetch(FetchDescriptor<Stay>())
        #expect(left.count == 1)
        #expect(first.departure == nil)
        #expect(first.note == "早\n晚")
        #expect(first.customName == "家")
        #expect(try context.fetchCount(FetchDescriptor<TripPhoto>()) == 1)
        #expect(photo.stay === first)
    }

    @Test func aDriftInsideAVisitIsNoJourneyButAWalkAwayIs() {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let home = stay(1.3400, 0, 200)
        let drift = walk(1.3400, 1.3412, 60, 66), away = walk(1.3400, 1.3460, 120, 134)
        context.insert(home)
        [drift, away].forEach(context.insert)
        let moves = Timeline.entries(stays: [home], chunks: [drift, away]).filter { if case .move = $0 { true } else { false } }
        #expect(moves.count == 1)
    }
}

struct DrawnRouteTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aStraightWayIsPointedTimedAndToldFromARecording() {
        let a = CLLocationCoordinate2D(latitude: 30.66, longitude: 104.06)
        let b = CLLocationCoordinate2D(latitude: 30.57, longitude: 103.95)
        let path = DrawnRoute.straight(from: a, to: b)
        let points = DrawnRoute.points(along: path, start: start, end: start.addingTimeInterval(1_800))
        #expect(points.count > 10)
        #expect(points.first?.timestamp == start)
        #expect(abs((points.last?.timestamp.timeIntervalSince(start) ?? 0) - 1_800) < 1)
        #expect(abs(TrackPoint.distance(of: points) - path.distance) < 1)
        // The marker survives being saved and read back.
        let chunk = TrackChunk(points: points, mode: .automotive, tripID: nil)
        #expect(DrawnRoute.isDrawn(chunk))
        #expect(ManualModes.isMarked(chunk))
        #expect(Move(chunks: [chunk]).isDrawn)
        // Not counted among the roads travelled.
        #expect(AtlasLine(chunk) == nil)
        let recorded = TrackChunk(points: (0..<20).map { point(30.6 + Double($0) * 0.001, 104.0, Double($0) * 10) }, mode: .walking, tripID: nil)
        #expect(!DrawnRoute.isDrawn(recorded))
        #expect(AtlasLine(recorded) != nil)
    }

    @Test func timesThatCantBeRightAreCalledOut() {
        #expect(DrawnRoute.isTooFast(distance: 10_000, seconds: 600, mode: .walking))
        #expect(!DrawnRoute.isTooFast(distance: 10_000, seconds: 600, mode: .automotive))
        #expect(!DrawnRoute.isTooFast(distance: 1_000_000, seconds: 7_200, mode: .flying))
    }

    @Test func anEndPutOnTheTrackTakesItsTime() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }
        func spot(_ east: Double, _ north: Double = 0) -> CLLocationCoordinate2D {
            CLLocationCoordinate2D(latitude: 1.30 + north / 111_320, longitude: 103.80 + east / (111_320 * cos(1.30 * .pi / 180)))
        }
        func fix(_ east: Double, _ minutes: Double) -> RecordedTrail.Fix { .init(coordinate: spot(east), at: at(minutes)) }
        func apart(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
            CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
        }
        // Out along a street, the record breaks off, picks up two kilometres on, and later the
        // same street is walked back.
        let trail = RecordedTrail(lines: [[fix(0, 0), fix(1_000, 10)], [fix(3_000, 30), fix(4_000, 40)], [fix(1_000, 100), fix(0, 110)]],
                                  stops: [.init(name: "Cafe", coordinate: spot(4_000, 30), arrival: at(41), departure: at(90))])
        // Halfway along, between two fixes.
        let middle = trail.spot(near: spot(500, 20), reach: 60, side: .start, other: at(30))
        #expect(middle.map { apart($0.coordinate, spot(500)) < 2 } == true)
        #expect(middle?.at.map { abs($0.timeIntervalSince(at(5))) < 5 } == true, "the way out, not the way back")
        let later = trail.spot(near: spot(500, 20), reach: 60, side: .end, other: at(90))
        #expect(later?.at.map { abs($0.timeIntervalSince(at(105))) < 5 } == true, "the way back, once it sets off after the cafe")
        // By where the record breaks off and picks up, the break itself is meant.
        #expect(trail.spot(near: spot(980, 15), reach: 60, side: .start, other: nil)?.at == at(10))
        #expect(trail.spot(near: spot(3_020, 15), reach: 60, side: .end, other: at(10))?.at == at(30))
        // A place is left at its departure and reached at its arrival.
        let cafe = trail.spot(near: spot(3_990), reach: 60, side: .start, other: nil)
        #expect(cafe?.name == "Cafe" && cafe?.at == at(90))
        #expect(trail.spot(near: spot(3_990), reach: 60, side: .end, other: at(10))?.at == at(41))
        // Nothing recorded near.
        #expect(trail.spot(near: spot(2_000), reach: 60, side: .start, other: nil) == nil)
        #expect(RecordedTrail.empty.spot(near: spot(0), reach: 60, side: .start, other: nil) == nil)
    }

    @Test func aFirstGuessAtTheWayFollowsDistanceAndPace() {
        #expect(AddRouteSheet.likelyMode(distance: 800, seconds: 900) == .walking)
        #expect(AddRouteSheet.likelyMode(distance: 25_000, seconds: 1_800) == .automotive)
        #expect(AddRouteSheet.likelyMode(distance: 1_200_000, seconds: 7_200) == .flying)
    }

    @Test func aBreakWalkedToAndFromAtARidesPaceMayBeTheSubway() {
        let walked = RouteGap(id: "x", modeBefore: .walking, modeAfter: .walking)
        #expect(AddRouteSheet.mayBeSubway(gap: walked, guess: .automotive))
        #expect(!AddRouteSheet.mayBeSubway(gap: walked, guess: .cycling))
        #expect(!AddRouteSheet.mayBeSubway(gap: RouteGap(id: "x", modeBefore: .cycling, modeAfter: .walking), guess: .automotive))
        #expect(!AddRouteSheet.mayBeSubway(gap: RouteGap.open, guess: .automotive))
        // 8 km in 15 minutes between two walks is no walk.
        #expect(DrawnRoute.isTooFast(distance: 8_000, seconds: 900, mode: .walking))
        #expect(AddRouteSheet.likelyMode(distance: 8_000, seconds: 900) == .automotive)
    }

    @MainActor
    @Test func aDeletedWayGivesThePlacesBackTheirTime() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let defaults = try #require(UserDefaults(suiteName: "DrawnRouteTests.\(UUID())"))
        let home = Stay(arrival: start.addingTimeInterval(-8 * 3_600), coordinate: CLLocationCoordinate2D(latitude: 30.66, longitude: 104.06))
        home.departure = start.addingTimeInterval(600)
        let shop = Stay(arrival: start.addingTimeInterval(600), coordinate: CLLocationCoordinate2D(latitude: 30.67, longitude: 104.06))
        shop.departure = start.addingTimeInterval(3_600)
        [home, shop].forEach(context.insert)
        let lookup: (UUID) -> Stay? = { id in [home, shop].first { $0.id == id } }

        // The way set off ten minutes before home was left, and reached the shop five minutes late.
        let path = DrawnRoute.straight(from: home.coordinate, to: shop.coordinate)
        let way = TrackChunk(points: DrawnRoute.points(along: path, start: start, end: start.addingTimeInterval(900)), mode: .walking, tripID: nil)
        context.insert(way)
        home.departure = way.startDate
        shop.arrival = way.endDate
        DrawnRouteLoan.record(start: way.startDate, end: way.endDate, taken: [
            .init(stay: home.id, edge: .departure, was: start.addingTimeInterval(600), now: way.startDate),
            .init(stay: shop.id, edge: .arrival, was: start.addingTimeInterval(600), now: way.endDate),
        ], in: defaults)

        // A recording deleted gives nothing back.
        let recorded = TrackChunk(points: (0..<20).map { point(30.6 + Double($0) * 0.001, 104.0, Double($0) * 10) }, mode: .walking, tripID: nil)
        DrawnRouteLoan.giveBack(for: [recorded], stays: lookup, in: defaults)
        #expect(home.departure == way.startDate)

        // The shop's arrival was changed by hand since: that change stays.
        shop.arrival = start.addingTimeInterval(1_200)
        DrawnRouteLoan.giveBack(for: [way], stays: lookup, in: defaults)
        #expect(home.departure == start.addingTimeInterval(600))
        #expect(shop.arrival == start.addingTimeInterval(1_200))
        #expect(DrawnRouteLoan.records(in: defaults).isEmpty)
    }

    @MainActor
    @Test func aSplitWayGivesBackEachEndWithItsOwnPart() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let defaults = try #require(UserDefaults(suiteName: "DrawnRouteTests.\(UUID())"))
        let home = Stay(arrival: start.addingTimeInterval(-8 * 3_600), coordinate: CLLocationCoordinate2D(latitude: 30.66, longitude: 104.06))
        let shop = Stay(arrival: start.addingTimeInterval(900), coordinate: CLLocationCoordinate2D(latitude: 30.67, longitude: 104.06))
        home.departure = start
        [home, shop].forEach(context.insert)
        let lookup: (UUID) -> Stay? = { id in [home, shop].first { $0.id == id } }
        let path = DrawnRoute.straight(from: home.coordinate, to: shop.coordinate)
        let points = DrawnRoute.points(along: path, start: start, end: start.addingTimeInterval(900))
        DrawnRouteLoan.record(start: start, end: start.addingTimeInterval(900), taken: [
            .init(stay: home.id, edge: .departure, was: start.addingTimeInterval(300), now: start),
            .init(stay: shop.id, edge: .arrival, was: start.addingTimeInterval(600), now: start.addingTimeInterval(900)),
        ], in: defaults)
        let half = points.count / 2
        let second = TrackChunk(points: Array(points[half...]), mode: .walking, tripID: nil)
        let first = TrackChunk(points: Array(points[...half]), mode: .walking, tripID: nil)
        [first, second].forEach(context.insert)

        // Only the second part deleted: the shop gets its arrival back, home keeps the early start.
        DrawnRouteLoan.giveBack(for: [second], stays: lookup, in: defaults)
        #expect(shop.arrival == start.addingTimeInterval(600))
        #expect(home.departure == start)
        DrawnRouteLoan.giveBack(for: [first], stays: lookup, in: defaults)
        #expect(home.departure == start.addingTimeInterval(300))
        #expect(DrawnRouteLoan.records(in: defaults).isEmpty)
    }

    @Test func aWayWithNoRoomSetsOffEarlierToArriveOnTime() {
        let reached = start.addingTimeInterval(-12 * 3_600)
        let arriving = start
        // Twelve minutes on the road: leave twelve minutes before arriving.
        #expect(AddRouteSheet.departure(arriving: arriving, travel: 720, earliest: reached) == arriving.addingTimeInterval(-720))
        // Never less than a minute.
        #expect(AddRouteSheet.departure(arriving: arriving, travel: 10, earliest: reached) == arriving.addingTimeInterval(-60))
        // Never before the place it leaves from was reached.
        let justReached = arriving.addingTimeInterval(-300)
        #expect(AddRouteSheet.departure(arriving: arriving, travel: 3_600, earliest: justReached) == justReached.addingTimeInterval(60))
    }
}

struct RegionNameTests {
    @Test func chinaIsChinaAndTaiwanIsPartOfIt() {
        let hans = Locale(identifier: "zh-Hans"), hant = Locale(identifier: "zh-Hant")
        let en = Locale(identifier: "en"), ja = Locale(identifier: "ja")
        #expect(hans.regionName("CN") == "中国")
        #expect(hans.regionName("TW") == "中国台湾")
        #expect(hans.regionName("HK") == "香港")
        #expect(hans.regionName("MO") == "澳门")
        #expect(hant.regionName("CN") == "中國")
        #expect(hant.regionName("TW") == "中國台灣")
        #expect(en.regionName("CN") == "China")
        #expect(en.regionName("TW") == "Taiwan, China")
        #expect(ja.regionName("CN") == "中国")
        #expect(hans.regionName("FR") == "法国")
    }
}
