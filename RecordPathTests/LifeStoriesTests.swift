import Testing
import Foundation
import SwiftUI
@testable import RecordPath

struct LifeStoriesTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()

    private var now: Date { date(2026, 12, 14, hour: 12) }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Double = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!.addingTimeInterval(hour * 3600)
    }

    /// Shanghai, and a point `km` east of it.
    private let home = (latitude: 31.2264, longitude: 121.4420)
    private func east(_ km: Double) -> (Double, Double) {
        (home.latitude, home.longitude + km / (111.32 * cos(home.latitude * .pi / 180)))
    }

    private func visit(_ at: (Double, Double), _ start: Date, hours: Double, place: String? = nil, city: String? = "上海",
                       recalled: Bool = false) -> LifeStories.Visit {
        LifeStories.Visit(arrival: start, departure: start.addingTimeInterval(hours * 3600), latitude: at.0, longitude: at.1,
                          place: place, city: city, recalled: recalled)
    }

    /// A day at home, out to a place `km` away for two hours, and home again.
    private func day(_ start: Date, out km: Double, place: String = "Work", city: String = "上海") -> [LifeStories.Visit] {
        [visit((home.latitude, home.longitude), start, hours: 8, place: "Home", city: city),
         visit(east(km), start.addingTimeInterval(8.5 * 3600), hours: 2, place: place, city: city),
         visit((home.latitude, home.longitude), start.addingTimeInterval(11 * 3600), hours: 12, place: "Home", city: city)]
    }

    // MARK: Life radius

    @Test func radiusHoldsFourDaysInFive() {
        // Twenty days: sixteen to 2 km, four far away.
        var visits: [LifeStories.Visit] = []
        for i in 0..<20 {
            visits += day(date(2026, 3, 1 + i * 2), out: i < 16 ? 2 : 50)
        }
        let radius = try! #require(LifeStories.radius(visits, now: now, calendar: calendar))
        #expect(radius.current.year == 2026)
        #expect(abs(radius.current.meters - 2000) < 50)
        #expect(radius.previous == nil)
    }

    @Test func radiusComparesWithTheYearBefore() {
        var visits: [LifeStories.Visit] = []
        for i in 0..<15 { visits += day(date(2025, 4, 1 + i), out: 3) }
        for i in 0..<15 { visits += day(date(2026, 4, 1 + i), out: 8) }
        let radius = try! #require(LifeStories.radius(visits, now: now, calendar: calendar))
        #expect(radius.current.year == 2026)
        #expect(abs(radius.current.meters - 8000) < 100)
        #expect(abs((radius.previous?.meters ?? 0) - 3000) < 100)
        #expect(radius.previous?.year == 2025)
    }

    @Test func radiusNeedsEnoughRecordedDays() {
        var visits: [LifeStories.Visit] = []
        for i in 0..<10 { visits += day(date(2026, 5, 1 + i), out: 3) }
        // Photo days don't make an everyday.
        for i in 0..<20 { visits.append(visit(east(5), date(2026, 6, 1 + i, hour: 10), hours: 1, recalled: true)) }
        #expect(LifeStories.radius(visits, now: now, calendar: calendar) == nil)
    }

    @Test func radiusFallsBackToLastYearEarlyInTheYear() {
        var visits: [LifeStories.Visit] = []
        for i in 0..<20 { visits += day(date(2025, 9, 1 + i), out: 4) }
        visits += day(date(2026, 1, 2), out: 1)
        let radius = try! #require(LifeStories.radius(visits, now: date(2026, 1, 3), calendar: calendar))
        #expect(radius.current.year == 2025)
    }

    // MARK: City time

    @Test func citiesRankByDaysCountingEveryDayOfALongStay() {
        let visits = [
            visit(east(1), date(2026, 1, 1, hour: 10), hours: 24 * 4, city: "上海"), // 1st to 5th: five days
            visit(east(1), date(2026, 2, 1, hour: 10), hours: 1, city: "杭州"),
            visit(east(1), date(2026, 2, 2, hour: 10), hours: 1, city: "杭州"),
            visit(east(1), date(2026, 2, 2, hour: 15), hours: 1, city: "杭州"), // same day again
            visit(east(1), date(2026, 3, 1, hour: 10), hours: 1, city: "东京"),
        ]
        let cities = LifeStories.cities(visits, now: now, calendar: calendar)
        #expect(cities == [.init(name: "上海", days: 5), .init(name: "杭州", days: 2), .init(name: "东京", days: 1)])
    }

    @Test func oneCityIsNoRanking() {
        let visits = (1...10).map { visit(east(1), date(2026, 1, $0, hour: 10), hours: 1, city: "上海") }
        #expect(LifeStories.cities(visits, now: now, calendar: calendar).isEmpty)
    }

    // MARK: Most travelled

    @Test func mostTravelledRouteCountsBothWays() {
        var visits: [LifeStories.Visit] = []
        for i in 0..<5 { visits += day(date(2026, 6, 1 + i), out: 4) }
        // A gym twice, from home.
        for i in 0..<2 {
            visits += [visit((home.latitude, home.longitude), date(2026, 7, 1 + i), hours: 9, place: "Home"),
                       visit(east(-2), date(2026, 7, 1 + i, hour: 9.5), hours: 1, place: "Gym")]
        }
        let route = try! #require(LifeStories.route(visits, lines: []))
        #expect(Set([route.from, route.to]) == ["Home", "Work"])
        #expect(route.times == 10)
        #expect(abs(route.span - 4000) < 100)
        #expect(route.path.isEmpty)
        #expect(route.ends.count == 2)
    }

    @Test func routeTakesTheLatestRecordedJourneyAsItsLine() {
        var visits: [LifeStories.Visit] = []
        for i in 0..<3 { visits += day(date(2026, 6, 1 + i), out: 4) }
        // The last journey left Work at 10:30 on the 3rd and was home at 11:00.
        let line = AtlasLine(mode: .walking, start: date(2026, 6, 3, hour: 10.5).addingTimeInterval(60), distance: 4000,
                             levels: [[SIMD2(31.2, 121.5), SIMD2(31.21, 121.46)], [], []])
        let old = AtlasLine(mode: .walking, start: date(2026, 6, 1, hour: 10.6), distance: 4000,
                            levels: [[SIMD2(0, 0), SIMD2(1, 1)], [], []])
        let route = try! #require(LifeStories.route(visits, lines: [old, line]))
        #expect(route.path == [SIMD2(31.2, 121.5), SIMD2(31.21, 121.46)])
    }

    @Test func routeLooksBackForAJourneyThatWasRecorded() {
        var visits: [LifeStories.Visit] = []
        for i in 0..<3 { visits += day(date(2026, 6, 1 + i), out: 4) }
        // Only the first day's way out was recorded.
        let line = AtlasLine(mode: .walking, start: date(2026, 6, 1, hour: 8.1), distance: 4000,
                             levels: [[SIMD2(31.2, 121.5), SIMD2(31.21, 121.46)], [], []])
        #expect(LifeStories.route(visits, lines: [line])?.path == [SIMD2(31.2, 121.5), SIMD2(31.21, 121.46)])
    }

    @MainActor
    @Test func theRingAndTheWayShareAMapOnlyWhenBothCanBeReadOnIt() {
        func radius(_ km: Double) -> LifeStories.Radius {
            .init(current: .init(year: 2026, meters: km * 1000, days: 90), previous: nil, points: [], home: SIMD2(home.latitude, home.longitude))
        }
        func route(_ from: Double, _ to: Double) -> LifeStories.Route {
            .init(from: "A", to: "B", times: 9, path: [], ends: [east(from), east(to)].map { SIMD2(Float($0.0), Float($0.1)) },
                  span: abs(to - from) * 1000)
        }
        #expect(EverydayMap.shareOneMap(radius(10), route(0, 8)))
        // A few streets in a ring across the city, and a way in another city.
        #expect(!EverydayMap.shareOneMap(radius(10), route(0, 0.5)))
        #expect(!EverydayMap.shareOneMap(radius(10), route(150, 158)))
        #expect(!EverydayMap.shareOneMap(nil, route(0, 8)))
        #expect(!EverydayMap.shareOneMap(radius(10), nil))
    }

    @Test func routeNeedsThreeJourneysAndIgnoresGapsAndRecalledVisits() {
        var visits = day(date(2026, 6, 1), out: 4)
        // A journey after a hole of a day in the record.
        visits.append(visit(east(4), date(2026, 6, 3, hour: 10), hours: 1, place: "Work"))
        // Photo visits say nothing about the way between.
        visits.append(visit((home.latitude, home.longitude), date(2026, 6, 3, hour: 12), hours: 1, place: "Home", recalled: true))
        #expect(LifeStories.route(visits, lines: []) == nil)
    }

    @Test func samePlaceNameFarApartIsTwoPlaces() {
        let visits = [visit(east(0), date(2026, 1, 1), hours: 1, place: "Starbucks"),
                      visit(east(0.1), date(2026, 1, 2), hours: 1, place: "Starbucks"),
                      visit(east(5), date(2026, 1, 3), hours: 1, place: "Starbucks")]
        #expect(LifeStories.places(visits).places.count == 2)
    }

    // MARK: Not been in a while

    @Test func lapsedFindsAPlaceGoneToOftenThenNotForMonths() {
        var visits: [LifeStories.Visit] = []
        // A library every two weeks, the last in early June.
        for i in 0..<8 { visits.append(visit(east(3), date(2026, 3, 1 + i * 14, hour: 14), hours: 2, place: "Library")) }
        // A café every week up to now: still going.
        for i in 0..<20 { visits.append(visit(east(1), date(2026, 8, 1 + i * 7, hour: 9), hours: 1, place: "Café")) }
        // Five days of one holiday, long ago.
        for i in 0..<5 { visits.append(visit(east(900), date(2025, 5, 1 + i, hour: 9), hours: 3, place: "Hotel")) }
        let lapsed = LifeStories.lapsed(visits, now: now, calendar: calendar)
        #expect(lapsed.map(\.name) == ["Library"])
        #expect(lapsed.first?.visits == 8)
        #expect(lapsed.first?.last == date(2026, 3, 1 + 7 * 14, hour: 14))
    }

    @Test func aPlaceVisitedRarelyIsNotLapsedForBeingAwayAWhile() {
        // Five times, once every three months: four months away is its usual rhythm.
        let visits = (0..<5).map { visit(east(3), date(2025, 1 + $0 * 3, 1, hour: 10), hours: 1, place: "Dentist") }
        #expect(LifeStories.lapsed(visits, now: date(2026, 5, 1), calendar: calendar).isEmpty)
    }

    // MARK: How life changed

    @Test func yearsTellTheMainCityAndRouteOfEach() {
        var visits: [LifeStories.Visit] = []
        for i in 0..<15 { visits += day(date(2025, 4, 1 + i), out: 8, place: "Office", city: "杭州") }
        for i in 0..<16 { visits += day(date(2026, 4, 1 + i), out: 3, place: "School", city: "上海") }
        let years = LifeStories.years(visits, now: now, calendar: calendar)
        #expect(years.map(\.year) == [2026, 2025])
        #expect(years.map(\.city) == ["上海", "杭州"])
        #expect(years.first?.cityDays == 16)
        #expect(years.first?.route.map { Set([$0.from, $0.to]) } == ["Home", "School"])
        #expect(years.last?.route?.times == 30)
    }

    @Test func oneYearIsNoChange() {
        var visits: [LifeStories.Visit] = []
        for i in 0..<20 { visits += day(date(2026, 4, 1 + i), out: 3) }
        // A year with a few days only doesn't count.
        for i in 0..<5 { visits += day(date(2025, 4, 1 + i), out: 3) }
        #expect(LifeStories.years(visits, now: now, calendar: calendar).isEmpty)
    }

    @Test func emptyRecordsTellNothing() {
        #expect(LifeStories(visits: [], now: now, calendar: calendar).isEmpty)
    }
}

/// The stories of everyday life rendered to images in each language; does nothing unless asked.
@MainActor
struct LifeStoriesPreviewTests {
    @Test func theWayOnAMapOfItsOwn() async throws {
        guard let folder = ProcessInfo.processInfo.environment["DESIGN_PREVIEW_DIR"] else { return }
        let route = LifeStories.Route(from: "复旦大学邯郸校区", to: "Manner Coffee", times: 37,
                                      path: [SIMD2(31.2980, 121.5015), SIMD2(31.3001, 121.5020), SIMD2(31.2998, 121.5060), SIMD2(31.2975, 121.5110)],
                                      ends: [SIMD2(31.3000, 121.4970), SIMD2(31.2995, 121.5065)], span: 900)
        let map = try #require(await EverydayMap.draw(nil, route, size: CGSize(width: 370, height: 200)))
        try #require(map.image.pngData()).write(to: URL(fileURLWithPath: folder).appending(path: "life-way.png"))
    }

    @Test func sectionInEveryLanguage() throws {
        guard let folder = ProcessInfo.processInfo.environment["DESIGN_PREVIEW_DIR"] else { return }
        var stories = LifeStories(visits: [])
        let points = (0..<120).map { i in
            LifeStories.Radius.Point(bearing: Double(i) * 2.4, meters: 600 + Double((i * 37) % 100) * 90)
        }
        stories.radius = .init(current: .init(year: 2026, meters: 8_240, days: 190), previous: .init(year: 2025, meters: 5_100, days: 160), points: points)
        stories.cities = [.init(name: "上海", days: 212), .init(name: "杭州", days: 64), .init(name: "东京", days: 9),
                          .init(name: "旧金山", days: 6), .init(name: "巴塞罗那", days: 4)]
        stories.route = .init(from: "复旦大学邯郸校区", to: "Manner Coffee", times: 37,
                              path: [SIMD2(31.300, 121.497), SIMD2(31.301, 121.500), SIMD2(31.299, 121.503), SIMD2(31.2988, 121.5078)],
                              ends: [], span: 1_020)
        stories.lapsed = [.init(name: "上海图书馆", city: "上海", visits: 8, last: Date().addingTimeInterval(-120 * 86_400)),
                          .init(name: "西溪园区", city: "杭州", visits: 18, last: Date().addingTimeInterval(-400 * 86_400))]
        stories.years = [.init(year: 2026, city: "上海", cityDays: 212, route: ("复旦大学邯郸校区", "Manner Coffee", 37)),
                         .init(year: 2025, city: "杭州", cityDays: 180, route: ("文二西路公寓", "西溪园区", 160)),
                         .init(year: 2024, city: "杭州", cityDays: 90, route: nil)]
        let saved = (Bundle.appLanguage, appLocale, appLocalization)
        defer { (Bundle.appLanguage, appLocale, appLocalization) = saved }
        for language in ["zh-Hans", "en", "ja", "zh-Hant"] {
            appLocalization = language
            appLocale = Locale(identifier: language)
            Bundle.appLanguage = language == "zh-Hans" ? saved.0
                : Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
            let view = LifeStoriesSection(stories: stories)
                .frame(width: 370)
                .padding(16)
                .background(Color.black)
                .environment(\.locale, appLocale)
                .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let data = try #require(renderer.uiImage?.pngData())
            try data.write(to: URL(fileURLWithPath: folder).appending(path: "life-stories-\(language).png"))
        }
    }
}
