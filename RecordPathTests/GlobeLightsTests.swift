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
}
