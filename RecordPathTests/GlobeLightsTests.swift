import Testing
import Foundation
import CoreLocation
@testable import RecordPath

struct GlobeLightsTests {
    @Test func aPlaceSeenOnceIsTheFaintest() {
        #expect(GlobeLight.strength(visits: 1, busiest: 300) == 0)
        #expect(GlobeLight.strength(visits: 0, busiest: 300) == 0)
    }

    @Test func theBusiestPlaceIsTheBrightest() {
        #expect(GlobeLight.strength(visits: 300, busiest: 300) == 1)
    }

    @Test func brightnessGrowsOnALogScale() {
        let ten = GlobeLight.strength(visits: 10, busiest: 1000)
        let hundred = GlobeLight.strength(visits: 100, busiest: 1000)
        #expect(abs(ten - 1.0 / 3) < 1e-9)
        #expect(abs(hundred - 2.0 / 3) < 1e-9)
    }

    @Test func theScaleIsCappedAtBothEnds() {
        // A short history isn't all at full brightness…
        #expect(GlobeLight.strength(visits: 3, busiest: 3) < 0.5)
        // …and a very long one doesn't leave a city of dozens of visits dim.
        #expect(GlobeLight.strength(visits: 1000, busiest: 50_000) == 1)
        #expect(GlobeLight.strength(visits: 50_000, busiest: 50_000) == 1)
    }

    @Test func placesInOneAreaAddUpToOneLightOnTheBusiest() {
        let centre = CLLocationCoordinate2D(latitude: 31.23, longitude: 121.47)
        let suburb = CLLocationCoordinate2D(latitude: 31.30, longitude: 121.50)
        let faraway = CLLocationCoordinate2D(latitude: 35.68, longitude: 139.69)
        let lights = GlobeLight.lights([(suburb, 3), (centre, 40), (faraway, 1)], cell: 1.2, limit: 140)
        #expect(lights.count == 2)
        let shanghai = lights.first { $0.visits == 43 }
        #expect(shanghai?.coordinate.latitude == centre.latitude)
        #expect(shanghai?.strength == 1)
        #expect(lights.first { $0.visits == 1 }?.strength == 0)
    }

    @Test func nothingIsNewTheFirstTimeTheGlobeRemembers() {
        #expect(GlobeMemory.newCities(current: ["CN|上海", "JP|东京"], shown: nil).isEmpty)
        #expect(GlobeMemory.remembered(current: ["CN|上海", "JP|东京"], shown: nil) == ["CN|上海", "JP|东京"])
    }

    @Test func onlyCitiesNotShownBeforeAreNew() {
        let shown: Set = ["CN|上海"]
        #expect(GlobeMemory.newCities(current: ["CN|上海", "JP|东京"], shown: shown) == ["JP|东京"])
        #expect(GlobeMemory.newCities(current: ["CN|上海"], shown: shown).isEmpty)
    }

    @Test func goneCitiesStayRemembered() {
        let remembered = GlobeMemory.remembered(current: ["JP|东京"], shown: ["CN|上海"])
        #expect(remembered == ["CN|上海", "JP|东京"])
        #expect(GlobeMemory.newCities(current: ["CN|上海"], shown: remembered).isEmpty)
    }

    @Test func memoryRoundTripsThroughDefaults() throws {
        let defaults = try #require(UserDefaults(suiteName: "GlobeLightsTests"))
        defaults.removePersistentDomain(forName: "GlobeLightsTests")
        #expect(GlobeMemory.load(defaults) == nil)
        GlobeMemory.save(["CN|上海", "JP|东京"], to: defaults)
        #expect(GlobeMemory.load(defaults) == ["CN|上海", "JP|东京"])
        defaults.removePersistentDomain(forName: "GlobeLightsTests")
    }

    // MARK: Looking back by year

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private static func date(_ year: Int, _ month: Int = 6) -> Date {
        utc.date(from: DateComponents(year: year, month: month, day: 15))!
    }

    @Test func eachLightGathersItsVisitsYearByYear() throws {
        // Shanghai visited in 2021 and twice in 2023; Tokyo first in 2023. Nothing in 2022 or 2024.
        let shanghai = CLLocationCoordinate2D(latitude: 31.23, longitude: 121.47)
        let tokyo = CLLocationCoordinate2D(latitude: 35.68, longitude: 139.69)
        let places = [(shanghai, Self.date(2021)), (shanghai, Self.date(2023, 2)), (shanghai, Self.date(2023, 9)), (tokyo, Self.date(2023))]
        let layout = GlobeLight.layout([(shanghai, 3), (tokyo, 1)], cell: 1.2, limit: 140)
        let years = GlobeYears(places: places.map { (coordinate: $0.0, date: $0.1) }, lights: layout.lights, size: layout.size,
                               now: Self.date(2024), calendar: Self.utc)
        #expect(years.years == [2021, 2022, 2023, 2024])
        #expect(years.spansYears)
        let sh = try #require(layout.lights.first { $0.visits == 3 })
        let tk = try #require(layout.lights.first { $0.visits == 1 })
        #expect(years.visits(sh, by: 2021) == 1)
        #expect(years.visits(sh, by: 2022) == 1)
        #expect(years.visits(sh, by: 2023) == 3)
        #expect(years.visits(tk, by: 2022) == 0)
        #expect(years.visits(tk, by: 2023) == 1)
        // Before anything was recorded nothing is lit; now is everything.
        #expect(years.visits(sh, by: 2019) == 0)
        #expect(years.visits(tk, by: nil) == 1)
    }

    @Test func aSingleYearIsNoTimeline() {
        let shanghai = CLLocationCoordinate2D(latitude: 31.23, longitude: 121.47)
        let layout = GlobeLight.layout([(shanghai, 2)], cell: 1.2, limit: 140)
        let years = GlobeYears(places: [(coordinate: shanghai, date: Self.date(2024, 2)), (coordinate: shanghai, date: Self.date(2024, 8))],
                               lights: layout.lights, size: layout.size, now: Self.date(2024, 11), calendar: Self.utc)
        #expect(years.years == [2024])
        #expect(!years.spansYears)
        #expect(!GlobeYears.empty.spansYears)
    }

    @Test func theLayoutMatchesTheLightsAndPlacesFindTheirLight() {
        let places = [(CLLocationCoordinate2D(latitude: 31.23, longitude: 121.47), 4), (CLLocationCoordinate2D(latitude: 35.68, longitude: 139.69), 1)]
        let layout = GlobeLight.layout(places, cell: 1.2, limit: 140)
        #expect(layout.lights == GlobeLight.lights(places, cell: 1.2, limit: 140))
        #expect(layout.lights.contains { $0.id == GlobeLight.key(places[0].0, size: layout.size) })
    }

    // MARK: Tapping a light

    @Test func theNearestLightWithinReachIsPicked() {
        let lights: [(id: Int, point: CGPoint)] = [(1, CGPoint(x: 100, y: 100)), (2, CGPoint(x: 120, y: 100)), (3, CGPoint(x: 300, y: 300))]
        #expect(GlobeTap.nearest(to: CGPoint(x: 112, y: 104), among: lights, within: 30) == 2)
        #expect(GlobeTap.nearest(to: CGPoint(x: 80, y: 90), among: lights, within: 30) == 1)
        // A tap far from every light picks none.
        #expect(GlobeTap.nearest(to: CGPoint(x: 200, y: 200), among: lights, within: 30) == nil)
        #expect(GlobeTap.nearest(to: .zero, among: [(id: Int, point: CGPoint)](), within: 30) == nil)
    }

    @Test func onlyTheFacingSideOfTheEarthCanBeTapped() {
        let shanghai = CLLocationCoordinate2D(latitude: 31.23, longitude: 121.47)
        #expect(GlobeTap.faces(shanghai, from: CLLocationCoordinate2D(latitude: 20, longitude: 110)))
        // New York is on the far side from East Asia.
        #expect(!GlobeTap.faces(CLLocationCoordinate2D(latitude: 40.71, longitude: -74.0), from: shanghai))
    }

    @Test func aLightStandsForTheNearestCity() {
        let paris = CitySummary(key: "FR|巴黎", name: "巴黎", countryCode: "FR", days: 3,
                                center: CLLocationCoordinate2D(latitude: 48.86, longitude: 2.35), lastVisit: .now)
        let lyon = CitySummary(key: "FR|里昂", name: "里昂", countryCode: "FR", days: 1,
                               center: CLLocationCoordinate2D(latitude: 45.76, longitude: 4.84), lastVisit: .now)
        #expect(GlobeTap.city(at: CLLocationCoordinate2D(latitude: 48.9, longitude: 2.3), in: [lyon, paris])?.key == "FR|巴黎")
        #expect(GlobeTap.city(at: CLLocationCoordinate2D(latitude: 10, longitude: 10), in: [lyon, paris]) == nil)
    }
}
