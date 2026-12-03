import Testing
import Foundation
import SwiftData
import CoreLocation
@testable import RecordPath

/// Narrowing the atlas to a place and a stretch of time, and how long counts as a visit.
@MainActor
struct RoutePlaceTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }()

    private func date(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func stay(_ city: String, _ code: String, _ latitude: Double, _ longitude: Double, from: Date, to: Date,
                      in context: ModelContext) -> Stay {
        let stay = Stay(arrival: from, coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
        stay.departure = to
        stay.city = city
        stay.countryCode = code
        context.insert(stay)
        return stay
    }

    private func line(_ latitude: Float, _ longitude: Float, at start: Date, mode: MovementMode = .walking) -> AtlasLine {
        AtlasLine(mode: mode, start: start, distance: 1_000,
                  levels: Array(repeating: [SIMD2(latitude, longitude), SIMD2(latitude + 0.01, longitude + 0.01)], count: 3))
    }

    @Test func daysInARowAreOneVisitAndADayAwayStartsAnother() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let stays = [
            stay("Tokyo", "JP", 35.68, 139.76, from: date(11, 1, 15), to: date(11, 2, 9), in: context),
            stay("Tokyo", "JP", 35.70, 139.70, from: date(11, 3, 10), to: date(11, 3, 11), in: context),
            stay("Kyoto", "JP", 35.01, 135.77, from: date(11, 4, 10), to: date(11, 4, 18), in: context),
            stay("Tokyo", "JP", 35.68, 139.76, from: date(11, 20, 10), to: date(11, 20, 12), in: context),
        ]
        let places = RoutePlace.all(from: stays, calendar: calendar)
        let japan = try #require(places.first { $0.level == .country })
        #expect(japan.visits.count == 2)
        #expect(japan.days == 5)
        // The most lived-in first; names are shown the way the app spells a city.
        let cities = places.filter { $0.level == .city }
        #expect(cities.map(\.days) == [4, 1])
        #expect(cities.first?.visits.map { Int($0.duration / 86_400) } == [3, 1])
    }

    @Test func aRoadBelongsToAPlaceOnItsDaysAndInItsArea() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let stays = [stay("Tokyo", "JP", 35.68, 139.76, from: date(11, 1, 15), to: date(11, 2, 9), in: context)]
        let tokyo = try #require(RoutePlace.all(from: stays, calendar: calendar).first { $0.level == .city })
        #expect(tokyo.contains(line(35.66, 139.74, at: date(11, 2, 8))))
        // Another day, somewhere else the same day, and the flight in.
        #expect(!tokyo.contains(line(35.66, 139.74, at: date(11, 5))))
        #expect(!tokyo.contains(line(31.2, 121.4, at: date(11, 1, 8))))
        #expect(!tokyo.contains(line(35.66, 139.74, at: date(11, 1, 13), mode: .flying)))
        #expect(tokyo.visit(at: date(11, 2, 23)) != nil)
        #expect(tokyo.visit(at: date(11, 3, 1)) == nil)
    }

    @Test func aChosenStretchOfTimeIsShownToTheMinute() {
        let span = RouteSpan.custom(DateInterval(start: date(5, 4, 8), end: date(5, 4, 21)))
        #expect(span.interval() == DateInterval(start: date(5, 4, 8), end: date(5, 4, 21)))
        #expect(span.fitsWhole)
    }

    @Test func aVisitIsAsLongAsItIsAskedToBe() {
        let start = Date(timeIntervalSince1970: 1_750_000_000)
        func point(_ seconds: TimeInterval, north: Double = 0) -> TrackPoint {
            TrackPoint(latitude: 25.5 + north / 111_320, longitude: 119.8, altitude: 0, speed: 0, accuracy: 10,
                       timestamp: start.addingTimeInterval(seconds))
        }
        // Twelve minutes in one spot, then a walk away.
        let points = (0...12).map { point(Double($0) * 60) } + (1...20).map { point(720 + Double($0) * 30, north: Double($0) * 40) }
        var usual = DwellFinder(), longer = DwellFinder(), shorter = DwellFinder()
        longer.minimum = 20 * 60
        shorter.minimum = 5 * 60
        usual.add(points); longer.add(points); shorter.add(points)
        #expect(usual.finish().count == 1)
        #expect(longer.finish().isEmpty)
        #expect(shorter.finish().count == 1)
    }

    @Test func raisingTheTimeTakesOutShortImportedVisitsOnly() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let short = stay("Tokyo", "JP", 35.68, 139.76, from: date(11, 1, 10), to: date(11, 1, 10).addingTimeInterval(12 * 60), in: context)
        short.sourceRaw = ImportedPlaces.source
        let written = stay("Tokyo", "JP", 35.69, 139.76, from: date(11, 2, 10), to: date(11, 2, 10).addingTimeInterval(12 * 60), in: context)
        written.sourceRaw = ImportedPlaces.source
        written.note = "ramen"
        let long = stay("Tokyo", "JP", 35.70, 139.76, from: date(11, 3, 10), to: date(11, 3, 12), in: context)
        long.sourceRaw = ImportedPlaces.source
        // Recorded, not imported.
        _ = stay("Tokyo", "JP", 35.71, 139.76, from: date(11, 4, 10), to: date(11, 4, 10).addingTimeInterval(6 * 60), in: context)
        try context.save()
        #expect(ImportedPlaces.removeShort(in: context, minimum: 20 * 60) == 1)
        #expect(try context.fetch(FetchDescriptor<Stay>()).count == 3)
        #expect(ImportedPlaces.removeShort(in: context, minimum: 20 * 60) == 0)
    }
}
