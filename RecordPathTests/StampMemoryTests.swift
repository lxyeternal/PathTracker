import Foundation
import Testing
import CoreLocation
import SwiftData
@testable import RecordPath

/// What a stamp opens onto, and where the passport's ribbons turn to.
@MainActor
struct StampMemoryTests {
    private let calendar = Calendar.current

    private func date(_ day: Int, _ hour: Int, month: Int = 3, year: Int = 2025) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func stay(_ day: Int, _ hour: Int, hours: Double = 2, lat: Double = 30.27, lon: Double = 120.16, country: String = "CN") -> Stay {
        let stay = Stay(arrival: date(day, hour), coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
        stay.departure = stay.arrival.addingTimeInterval(hours * 3600)
        stay.countryCode = country
        return stay
    }

    private func photo(at time: Date) -> TripPhoto {
        TripPhoto(imageData: Data([1, 2, 3]), takenAt: time, coordinate: nil)
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(for: Stay.self, TrackChunk.self, Trip.self, TripPhoto.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    // MARK: The first day

    @Test func theDayHoldsOnlyItsOwnStaysInOrder() {
        let day = calendar.dayInterval(for: date(6, 12))
        let overnight = stay(5, 22, hours: 11)
        let lunch = stay(6, 12)
        let morning = stay(6, 9)
        let nextDay = stay(7, 9)
        let found = StampMemory.stays([lunch, nextDay, overnight, morning], in: day)
        #expect(found.map(\.arrival) == [overnight.arrival, morning.arrival, lunch.arrival])
    }

    @Test func aCityStampKeepsToThatCityUnlessTheDaySaysNothingElse() {
        let stamp = Stamp(id: "city.CN|杭州", kind: .city, date: date(6, 9), countryCode: "CN", city: "杭州", latitude: 30.27, longitude: 120.16)
        let inTown = stay(6, 9)
        let shanghai = stay(6, 15, lat: 31.23, lon: 121.47)
        #expect(StampMemory.places([inTown, shanghai], for: stamp) == [inTown])
        #expect(StampMemory.places([shanghai], for: stamp) == [shanghai])
    }

    @Test func anEntryStampKeepsToItsCountry() {
        let stamp = Stamp(id: "entry.JP.1", kind: .entry, date: date(6, 9), countryCode: "JP")
        let home = stay(6, 6)
        let tokyo = stay(6, 14, lat: 35.68, lon: 139.76, country: "JP")
        #expect(StampMemory.places([home, tokyo], for: stamp) == [tokyo])
    }

    @Test func thePostedPhotoIsTheFirstTakenThatDay() throws {
        let container = try container()
        let context = container.mainContext
        let day = calendar.dayInterval(for: date(6, 12))
        let morning = stay(6, 9), evening = stay(6, 18)
        [morning, evening].forEach(context.insert)
        let late = photo(at: date(6, 19)), early = photo(at: date(6, 10)), dayAfter = photo(at: date(7, 10))
        [late, early, dayAfter].forEach(context.insert)
        evening.photos = [late]
        morning.photos = [dayAfter, early]
        #expect(StampMemory.postedPhoto([morning, evening], in: day)?.takenAt == early.takenAt)
        #expect(StampMemory.postedPhoto([], in: day) == nil)
    }

    @Test func theLibraryIsSearchedOnlyWithinTheDay() {
        let day = calendar.dayInterval(for: date(6, 12))
        let windows = StampMemory.libraryWindows([stay(5, 22, hours: 11), stay(6, 23, hours: 5)], in: day)
        #expect(windows.count == 2)
        #expect(windows[0].interval.start == day.start)
        #expect(windows[1].interval.end == day.end)
    }

    @Test func theRouteIsTheDaysTracksCutToTheDay() {
        let day = calendar.dayInterval(for: date(6, 12))
        let points = [date(5, 23), date(6, 1), date(6, 2)].enumerated().map { index, time in
            TrackPoint(latitude: 30.2 + Double(index) * 0.01, longitude: 120.1, altitude: 0, speed: 1, accuracy: 5, timestamp: time)
        }
        let chunk = TrackChunk(points: points, mode: .walking, tripID: nil)
        let lines = StampMemory.route(chunks: [chunk], stays: [], in: day)
        #expect(lines.count == 1)
        #expect(lines[0].coordinates.count == 2)
    }

    @Test func withNoTracksTheRouteJoinsTheDaysPlaces() {
        let day = calendar.dayInterval(for: date(6, 12))
        let here = stay(6, 9), sameSpot = stay(6, 11, lat: 30.2701), there = stay(6, 15, lat: 30.30)
        #expect(StampMemory.route(chunks: [], stays: [here, sameSpot, there], in: day).first?.coordinates.count == 2)
        #expect(StampMemory.route(chunks: [], stays: [here, sameSpot], in: day).isEmpty)
    }

    @Test func anExitStampOpensTheDayItsVisitBegan() {
        let entry = Stamp(id: "entry.JP.100", kind: .entry, date: date(6, 9), countryCode: "JP")
        let exit = Stamp(id: "exit.JP.100", kind: .exit, date: date(12, 9), countryCode: "JP")
        let again = Stamp(id: "entry.JP.900", kind: .entry, date: date(6, 9, month: 9), countryCode: "JP")
        let passport = [entry, exit, again]
        #expect(StampMemory.opening(exit, passport: passport) == entry)
        #expect(StampMemory.isFirstEntry(entry, passport: passport))
        #expect(!StampMemory.isFirstEntry(again, passport: passport))
    }

    // MARK: Bookmarks

    @Test func ribbonsTurnToTheLatestYearAndCountryPages() {
        let codes = ["JP", "JP", "TH", "TH", "JP", "JP", "FR", "FR", "TH", "TH"]
        let passport = codes.enumerated().map { index, code in
            Stamp(id: "\(index % 2 == 0 ? "entry" : "exit").\(code).\(index)", kind: index % 2 == 0 ? .entry : .exit,
                  date: date(1 + index, 9, year: index < 6 ? 2024 : 2025), countryCode: code)
        }
        let marks = PassportBookmarks(passport: passport, perPage: 4)
        #expect(marks.recent == 3)
        #expect(marks.years == [.init(key: "2025", page: 2), .init(key: "2024", page: 1)])
        #expect(marks.countries == [.init(key: "JP", page: 1), .init(key: "TH", page: 1), .init(key: "FR", page: 2)])
    }

    @Test func anEmptyPassportHasNoRibbons() {
        let marks = PassportBookmarks(passport: [], perPage: 8)
        #expect(marks.recent == nil && marks.years.isEmpty && marks.countries.isEmpty)
    }

    @Test func theRememberedPageIsKeptInsideTheBook() {
        #expect(PassportBookmarks.restored(3, last: 5) == 3)
        #expect(PassportBookmarks.restored(9, last: 5) == 5)
        #expect(PassportBookmarks.restored(-2, last: 5) == 0)
        #expect(PassportBookmarks.restored(4, last: 0) == 0)
    }
}
