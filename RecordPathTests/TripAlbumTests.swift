import Testing
import Foundation
import SwiftData
import CoreLocation
@testable import RecordPath

/// A trip split into days: which places each day lists, and the cities it passes through.
@MainActor
struct TripAlbumTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Double) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day))!.addingTimeInterval(hour * 3600)
    }

    private let container: ModelContainer

    init() throws {
        container = try ModelContainer(for: Stay.self, TrackChunk.self, Trip.self, TripPhoto.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    private func makeContext() throws -> ModelContext { container.mainContext }

    @discardableResult
    private func stay(_ name: String, _ city: String?, _ code: String = "JP", from: Date, to: Date?,
                      in context: ModelContext) -> Stay {
        let places = ["上海": (31.23, 121.47), "東京": (35.68, 139.76), "京都": (35.01, 135.77)]
        let place = city.flatMap { places[$0] } ?? (33.0, 130.0)
        let stay = Stay(arrival: from, coordinate: CLLocationCoordinate2D(latitude: place.0, longitude: place.1))
        stay.departure = to
        stay.placeName = name
        stay.city = city
        stay.countryCode = code
        context.insert(stay)
        return stay
    }

    /// Home until 06:30 on the 10th, Tokyo for two nights, Kyoto, home on the 13th at 20:00.
    private func trip(in context: ModelContext) -> (DateInterval, [Stay]) {
        let stays = [
            stay("家", "上海", "CN", from: date(9, 20), to: date(10, 6.5), in: context),
            stay("浦东机场", "上海", "CN", from: date(10, 7.5), to: date(10, 9.5), in: context),
            stay("酒店", "東京", from: date(10, 15), to: date(11, 9), in: context),
            stay("浅草寺", "東京", from: date(11, 10), to: date(11, 12), in: context),
            stay("酒店", "東京", from: date(11, 15), to: date(12, 8), in: context),
            // The whole of the 12th spent travelling to Kyoto and resting there.
            stay("京都酒店", "京都", from: date(12, 11), to: date(13, 8), in: context),
            stay("伏见稻荷", "京都", from: date(13, 9), to: date(13, 11), in: context),
            stay("家", "上海", "CN", from: date(13, 20), to: nil, in: context),
        ]
        return (DateInterval(start: date(10, 6.5), end: date(13, 20)), stays)
    }

    @Test func splitsIntoCalendarDays() throws {
        let context = try makeContext()
        let (interval, stays) = trip(in: context)
        let days = TripAlbum.days(of: interval, stays: stays, now: date(14, 12), calendar: calendar)
        #expect(days.map(\.number) == [1, 2, 3, 4])
        #expect(days.first?.interval.start == interval.start)
        #expect(days.last?.interval.end == interval.end)
        #expect(days[1].interval == DateInterval(start: date(11, 0), end: date(12, 0)))
    }

    @Test func homeAtEitherEndIsLeftOut() throws {
        let context = try makeContext()
        let (interval, stays) = trip(in: context)
        let names = TripAlbum.stays(stays, in: interval, now: date(14, 12)).compactMap(\.placeName)
        #expect(names == ["浦东机场", "酒店", "浅草寺", "酒店", "京都酒店", "伏见稻荷"])
    }

    @Test func eachDayListsThePlacesReachedThatDay() throws {
        let context = try makeContext()
        let (interval, stays) = trip(in: context)
        let days = TripAlbum.days(of: interval, stays: stays, now: date(14, 12), calendar: calendar)
        #expect(days[0].places.compactMap(\.placeName) == ["浦东机场", "酒店"])
        // Last night's hotel isn't listed again: the day starts at the first place reached.
        #expect(days[1].places.compactMap(\.placeName) == ["浅草寺", "酒店"])
        #expect(days[3].places.compactMap(\.placeName) == ["伏见稻荷"])
    }

    @Test func aDayAtOnePlaceListsThatPlace() throws {
        let context = try makeContext()
        let interval = DateInterval(start: date(10, 8), end: date(12, 18))
        let stays = [
            stay("酒店", "東京", from: date(10, 9), to: date(12, 10), in: context),
            stay("东京站", "東京", from: date(12, 11), to: date(12, 12), in: context),
        ]
        let days = TripAlbum.days(of: interval, stays: stays, now: date(14, 12), calendar: calendar)
        #expect(days.count == 3)
        #expect(days[1].places.compactMap(\.placeName) == ["酒店"])
        #expect(days[1].cities == ["東京"])
    }

    @Test func citiesInTheOrderReached() throws {
        let context = try makeContext()
        let (interval, stays) = trip(in: context)
        let days = TripAlbum.days(of: interval, stays: stays, now: date(14, 12), calendar: calendar)
        #expect(days[0].cities == ["上海", "東京"])
        // Waking in Tokyo, sleeping in Kyoto.
        #expect(days[2].cities == ["東京", "京都"])
        let all = TripAlbum.cities(of: TripAlbum.stays(stays, in: interval, now: date(14, 12)))
        #expect(all == ["上海", "東京", "京都"])
    }

    @Test func countriesOnceEach() throws {
        let context = try makeContext()
        let (interval, stays) = trip(in: context)
        #expect(TripAlbum.countries(of: TripAlbum.stays(stays, in: interval, now: date(14, 12))) == ["CN", "JP"])
    }

    @Test func aPlaceWithNoCityNamesNoCity() throws {
        let context = try makeContext()
        let stays = [stay("海上", nil, from: date(10, 9), to: date(10, 10), in: context),
                     stay("酒店", "東京", from: date(10, 12), to: date(10, 20), in: context)]
        #expect(TripAlbum.cities(of: stays) == ["東京"])
    }

    @Test func photosGoOnTheirDayOrTheNearestEnd() throws {
        let context = try makeContext()
        let (interval, stays) = trip(in: context)
        let days = TripAlbum.days(of: interval, stays: stays, now: date(14, 12), calendar: calendar)
        #expect(TripAlbum.dayIndex(for: date(11, 13), in: days) == 1)
        #expect(TripAlbum.dayIndex(for: date(13, 0), in: days) == 3)
        #expect(TripAlbum.dayIndex(for: date(9, 12), in: days) == 0)
        #expect(TripAlbum.dayIndex(for: date(15, 12), in: days) == 3)
        #expect(TripAlbum.dayIndex(for: date(11, 13), in: []) == nil)
    }
}
