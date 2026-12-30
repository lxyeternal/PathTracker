import Testing
import Foundation
@testable import RecordPath

struct ExploreProgressTests {
    @Test func shareOfTheWorldIsCountriesOutOfAll() {
        var progress = ExploreProgress(scope: .world)
        progress.reached = 2
        progress.total = 243
        #expect(abs(progress.share - 2.0 / 243) < 1e-9)
    }

    @Test func shareNeverPassesTheWhole() {
        var progress = ExploreProgress(scope: .china)
        progress.reached = 400
        progress.total = ExploreProgress.chinaCities
        #expect(progress.share == 1)
    }

    @Test func lapsAreAroundTheEquatorOrAcrossChina() {
        var world = ExploreProgress(scope: .world)
        world.distance = ExploreProgress.equator * 2
        #expect(world.laps == 2)
        var china = ExploreProgress(scope: .china)
        china.distance = ExploreProgress.acrossChina / 2
        #expect(china.laps == 0.5)
    }

    @Test func chinaCountsItsOwnCitiesAndDays() {
        var insights = WorldInsights()
        let day = Date(timeIntervalSince1970: 1_700_000_000)
        var mainland = CountrySummary(code: "CN", name: "中国大陆")
        mainland.cities = ["上海": 3, "杭州": 1]
        mainland.days = [day, day.addingTimeInterval(86_400)]
        var hongKong = CountrySummary(code: "HK", name: "香港")
        hongKong.cities = ["香港": 1]
        hongKong.days = [day]
        var japan = CountrySummary(code: "JP", name: "日本")
        japan.cities = ["东京": 2]
        japan.days = [day.addingTimeInterval(5 * 86_400)]
        insights.countries = [mainland, hongKong, japan]
        insights.cityCount = 4

        // Its cities are told by the list of them, not by the names places go by.
        let china = ExploreProgress(scope: .china, world: insights, provinces: 3, chinaCities: 5, countryTotal: 243, distance: 0)
        #expect(china.regions == 3)
        #expect(china.cities == 5)
        #expect(china.reached == 5)
        #expect(china.days == 2)
        #expect(china.total == ExploreProgress.chinaCities)

        let world = ExploreProgress(scope: .world, world: insights, provinces: 3, chinaCities: 5, countryTotal: 243, distance: 0)
        #expect(world.regions == 3)
        #expect(world.cities == 4)
        #expect(world.total == 243)
    }
}
