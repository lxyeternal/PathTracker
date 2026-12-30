import CoreLocation
import Foundation
import SwiftUI
import Testing
@testable import RecordPath

/// The maps of the year in footprints: what's on them matches the numbers beside them.
@MainActor
struct YearWorldTests {
    private func stay(_ city: String?, _ code: String, _ latitude: Double, _ longitude: Double, month: Int, day: Int, hours: Double = 30, region: String? = nil) -> Stay {
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: 9))!
        let stay = Stay(arrival: start, coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
        stay.departure = start.addingTimeInterval(hours * 3600)
        (stay.city, stay.countryCode, stay.region) = (city, code, region)
        return stay
    }

    private func report(_ stays: [Stay]) -> YearReport { YearReport.make(year: 2026, stays: stays, movements: [], steps: [], trips: []) }

    private var singapore: Stay { stay("新加坡", "SG", 1.34, 103.70, month: 1, day: 2, hours: 600) }
    private var shanghai: Stay { stay("上海", "CN", 31.23, 121.47, month: 2, day: 2, region: "中国上海") }
    private var nanjing: Stay { stay("南京", "CN", 32.06, 118.80, month: 2, day: 5, region: "中国江苏南京") }
    private var berlin: Stay { stay("柏林", "DE", 52.52, 13.40, month: 4, day: 2) }
    private var sydney: Stay { stay("悉尼", "AU", -33.87, 151.21, month: 6, day: 2) }
    private var saoPaulo: Stay { stay("圣保罗", "BR", -23.55, -46.63, month: 8, day: 2) }
    private var melaka: Stay { stay("马六甲", "MY", 2.19, 102.25, month: 3, day: 2) }

    @Test func everythingCountedIsOnTheMap() {
        let report = report([singapore, shanghai, nanjing, berlin, sydney, saoPaulo])
        #expect(report.countrySpots.map(\.code) == report.countries)
        #expect(report.citySpots.map(\.name) == report.cities)
        let world = YearWorld(report: report)
        #expect(world.flags.count == 5)
        #expect(world.cities.count == 6)
        #expect(world.capitals.count == report.provinces.count)
        #expect(report.provinces.count == 2)
    }

    @Test func flagsStandApart() {
        let anchors = (0..<30).map { CGPoint(x: 180 + CGFloat($0 % 6) * 3, y: 80 + CGFloat($0 / 6) * 3) }
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 220)
        let places = YearWorld.spread(anchors, size: 18, around: anchors, in: bounds)
        #expect(places.allSatisfy(bounds.contains))
        for (index, a) in places.enumerated() {
            for b in places.dropFirst(index + 1) { #expect(hypot(a.x - b.x, a.y - b.y) >= 17) }
        }
    }

    @Test func theMapIsAsWideAsTheYear() async {
        let borders = await CountryBorders.load()
        func frame(_ stays: [Stay]) -> YearWorld.Frame {
            let report = report(stays)
            return .around(report.countrySpots + report.citySpots, codes: report.countries, borders: borders)
        }
        // China alone, and all of it.
        let china = frame([shanghai, nanjing])
        #expect(!china.isWorld)
        #expect(china.west < 73.5 && china.east > 135 && china.south < 3.4 && china.north > 53.6)
        // Neighbours: the region.
        let near = frame([singapore, melaka])
        #expect(!near.isWorld && near.east - near.west < 60)
        // With China among them, still the whole of it.
        #expect(frame([singapore, shanghai]).north > 53.6)
        // All over: the world.
        #expect(frame([singapore, berlin, sydney, saoPaulo]).isWorld)
        for frame in [china, near] { #expect(frame.height <= YearWorld.tallest + 1 && frame.height > 150) }
    }

    @Test func aWayStaysOnItsMap() {
        let way = YearWorld.Way(start: CGPoint(x: 60, y: 60), control: CGPoint(x: 150, y: 420), end: CGPoint(x: 350, y: 180)).kept(within: 210)
        let lowest = (0...40).map { step -> CGFloat in
            let t = CGFloat(step) / 40
            return (1 - t) * (1 - t) * 60 + 2 * t * (1 - t) * way.control.y + t * t * 180
        }.max()!
        #expect(lowest <= 202)
    }

    @Test func everyProvinceHasItsCapital() {
        for province in Province.all { #expect(province.capital != nil, "\(province.id)") }
    }

    @Test func aCountrysNameIsNotACity() {
        let coast = CLLocation(latitude: 8.45, longitude: 99.1), phuket = CLLocation(latitude: 7.9, longitude: 98.4)
        #expect(CityName.isCountry("Thailand", code: "TH"))
        #expect(CityName.isCountry("泰国", code: "TH"))
        #expect(!CityName.isCountry("Singapore", code: "SG"))
        #expect(CityName.readable("Thailand", at: coast, in: "TH") == nil)
        #expect(CityName.readable("Thailand", at: phuket, in: "TH") == ContentText.pick("普吉", "Phuket"))
        #expect(CityName.tidy("Pak Phayun District") == "Pak Phayun")
        #expect(CityName.tidy("Lake District") == "Lake District")
    }

    // MARK: One's own country

    @Test func onesOwnCountryIsShownWholeWithWhatWasLit() async throws {
        let borders = await CountryBorders.load()
        let stays = [singapore, shanghai, nanjing, berlin]
        let country = try #require(YearCountry(code: "CN", report: report(stays), borders: borders))
        #expect(Set(country.provinces) == ["shanghai", "jiangsu"])
        #expect(country.earlier.isEmpty)
        #expect(Set(country.cities.map(\.name)) == ["上海", "南京"])
        #expect(!country.isWholeYear)
        #expect(YearCountry(code: "CN", report: report([shanghai]), borders: borders)?.isWholeYear == true)
        // A year without going back has no page.
        #expect(YearCountry(code: "CN", report: report([singapore, berlin]), borders: borders) == nil)
    }

    @Test func provincesOfEarlierYearsAreKeptApartFromThisYears() async throws {
        let before = [stay("北京", "CN", 39.90, 116.40, month: -8, day: 3, region: "中国北京"), stay("上海", "CN", 31.23, 121.47, month: -7, day: 3, region: "中国上海")]
        let made = report(before + [shanghai, nanjing])
        #expect(Set(made.earlierProvinces) == ["beijing", "shanghai"])
        let country = try #require(YearCountry(code: "CN", report: made, borders: [:]))
        // Been to both then and now, a province is this year's; only the others are pale.
        #expect(Set(country.provinces) == ["shanghai", "jiangsu"])
        #expect(country.earlier == ["beijing"])
    }

    @Test func everyProvinceHasItsOutline() async throws {
        let borders = await ProvinceBorders.load()
        #expect(Set(borders.keys) == Set(Province.all.map(\.id)).union([ProvinceBorders.line]))
        for province in Province.all {
            let rings = try #require(borders[province.id])
            let capital = try #require(province.capital)
            #expect(rings.contains { CountryBorders.contains($0, capital.onMap) || CountryBorders.contains($0, capital) }, "\(province.id)")
            let middle = try #require(YearCountry.middle(of: province.id, borders))
            #expect(rings.contains { CountryBorders.contains($0, middle) || CountryBorders.contains($0, middle.onMap) }, "\(province.id)")
        }
    }

    @Test func aYearInsideChinaLightsItsProvincesOnly() async {
        let countries = await CountryBorders.load(), provinces = await ProvinceBorders.load()
        let inside = YearWorld(report: report([shanghai, nanjing]), routes: [], borders: countries, provinces: provinces)
        let all = YearWorld(report: report([shanghai, nanjing]), routes: [], borders: countries)
        #expect(inside.divisions != nil && all.divisions == nil)
        #expect((inside.lit?.boundingRect.width ?? 1) < (all.lit?.boundingRect.width ?? 0) / 4)
        // With another country in it, it's countries that are lit.
        #expect(YearWorld(report: report([shanghai, singapore]), routes: [], borders: countries, provinces: provinces).divisions == nil)
    }

    @Test func namesDoNotLieOnEachOther() {
        let names = Province.all.map(\.name)
        let frame = YearWorld.Frame.around([], codes: [], borders: [:])
        #expect(frame.isWorld)
        let points = Province.all.compactMap(\.capital).map { CGPoint(x: ($0.longitude - 70) * 5.5, y: (55 - $0.latitude) * 6.2) }
        let labels = YearCountry.labels(names, at: points, within: [], in: CGRect(x: 0, y: 0, width: 390, height: 330))
        #expect(labels.compactMap { $0 }.count >= 26)
        let shown = zip(names, labels).compactMap { name, label in label.map { (name, $0) } }
        for (index, a) in shown.enumerated() {
            for b in shown.dropFirst(index + 1) where abs(a.1.spot.y - b.1.spot.y) < 11 { #expect(abs(a.1.spot.x - b.1.spot.x) > 18, "\(a.0) \(b.0)") }
        }
    }

    // MARK: Where home is

    @Test func aStreetGoneManyTimesIsManyThreads() {
        let street = [CGPoint(x: 40, y: 100), CGPoint(x: 340, y: 110)]
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 640)
        for times in [2, 10, 20, 100] {
            // There and back in turn.
            let strands = Weave.strands((0..<times).map { $0.isMultiple(of: 2) ? street : street.reversed() }, in: bounds)
            #expect(strands.count == times)
            #expect(strands.allSatisfy { $0.crowd == times })
            let heights = strands.map { strand in strand.points.min { abs($0.x - 190) < abs($1.x - 190) }!.y }
            // Hardly any two run on the same line.
            #expect(Set(heights.map { ($0 * 8).rounded() }).count > times * 6 / 10, "\(times)")
            #expect(heights.max()! - heights.min()! < 60)
        }
        // Once is where it was gone.
        let once = Weave.strands([street], in: bounds)[0]
        #expect(once.points.allSatisfy { abs($0.y - (100 + ($0.x - 40) / 30)) < 0.6 })
    }

    @Test func aCrowdOfThreadsNeverBecomesASolidBand() {
        for crowd in [60, 100, 400] { #expect(Weave.opacity(crowd) < 0.6) }
        #expect(Weave.opacity(1) > 0.9)
        #expect(Weave.width(200) < Weave.width(2))
    }

    @Test func homeIsTheCityLivedIn() {
        func way(_ latitude: Double, _ longitude: Double, day: Int) -> TrackChunk {
            let start = Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: day, hour: 8))!
            let points = (0..<8).map { TrackPoint(latitude: latitude + Double($0) * 0.001, longitude: longitude + ($0.isMultiple(of: 2) ? 0 : 0.001), altitude: 0, speed: 1,
                                                  accuracy: 5, timestamp: start.addingTimeInterval(Double($0) * 60)) }
            return TrackChunk(points: points, mode: .walking, tripID: nil)
        }
        let ground = (3...12).map { way(1.34, 103.70, day: $0) } + [way(31.23, 121.47, day: 20)]
        let home = YearHome(stays: [singapore, shanghai], ground: ground)
        #expect(home?.name == CityNames.canonical(for: [singapore])[CityNames.key(singapore)!])
        #expect(home?.ways.count == 10)
        #expect(home?.days == 10)
        // A few days somewhere isn't living there.
        #expect(YearHome(stays: [shanghai], ground: ground) == nil)
    }

    // MARK: Lists

    @Test func namesInTheListStayWhole() {
        let cities = ["上海", "苏州", "南京", "杭州", "宁波", "合肥", "深圳", "中山", "珠海", "广州"]
        #expect(YearPlacesList.lines(["新加坡"], width: 300, size: 13, limit: 1) == ["新加坡"])
        let two = YearPlacesList.lines(cities, width: 200, size: 13, limit: 3)
        #expect(two.count > 1 && two.joined(separator: " · ") == cities.joined(separator: " · "))
        let one = YearPlacesList.lines(cities, width: 200, size: 13, limit: 1)
        #expect(one.count == 1 && one[0].hasPrefix("上海 · ") && one[0].contains("  +"))
    }

    @Test func sightsNarrowToACountryOrTheHundred() throws {
        let known = try #require(MustSee.world.first { $0.countryCode == nil && $0.radius <= 3 })
        let great = stay("X", "FR", known.latitude, known.longitude, month: 5, day: 1)
        let sights = [melaka, melaka, shanghai, great]
        let options = SightFilter.options(sights)
        #expect(options.map(\.filter).prefix(3) == [.all, .mustSee, .country("MY")])
        #expect(options.map(\.count) == [4, 1, 2, 1, 1])
        #expect(SightFilter.country("MY").narrowing(sights).count == 2)
        #expect(SightFilter.mustSee.narrowing(sights).count == 1)
        #expect(SightFilter.all.narrowing(sights).count == 4)
        // With one country and none of the hundred there's nothing to choose.
        #expect(SightFilter.options([melaka, melaka]).isEmpty)
    }

    @Test func aWeekOverNewYearGoesUnderTheYearMostOfItIsIn() {
        func week(_ year: Int, _ month: Int, _ day: Int) -> DateInterval {
            WeekRecap.week(containing: Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!)
        }
        #expect(WeekRecap.year(of: week(2025, 12, 31)) == 2026)
        #expect(WeekRecap.year(of: week(2027, 1, 1)) == 2026)
        #expect(WeekRecap.year(of: week(2026, 7, 1)) == 2026)
    }

    @Test func aNameLiesInsideAPlaceWithTheSpaceForIt() {
        let square = [CGPoint(x: 100, y: 100), CGPoint(x: 160, y: 100), CGPoint(x: 160, y: 140), CGPoint(x: 100, y: 140)]
        let middle = CGPoint(x: 130, y: 120)
        let bounds = CGRect(x: 0, y: 0, width: 300, height: 300)
        #expect(YearCountry.labels(["四川"], at: [middle], within: [square], in: bounds).first??.isInside == true)
        #expect(YearCountry.labels(["四川"], at: [middle], within: [square.map { CGPoint(x: 100 + ($0.x - 100) / 6, y: $0.y) }], in: bounds).first??.isInside == false)
        // A small place against a large one: its name isn't written on its neighbour.
        let small = [CGPoint(x: 160, y: 114), CGPoint(x: 166, y: 114), CGPoint(x: 166, y: 120), CGPoint(x: 160, y: 120)]
        let labels = YearCountry.labels(["浙江", "上海"], at: [middle, CGPoint(x: 163, y: 117)], within: [square, small], in: bounds)
        #expect(labels[1].map { $0.spot.x > 166 } == true)
    }

    @Test func aWeekAwayIsToldByItsCitiesAndOthersByTheirPlaces() throws {
        let monday = WeekRecap.week(containing: Calendar.current.date(from: DateComponents(year: 2026, month: 7, day: 1))!).start
        func week(_ index: Int) -> DateInterval { WeekRecap.week(containing: monday.addingTimeInterval(-Double(index) * 7 * 86_400 + 43_200)) }
        func at(_ name: String, _ city: String, _ lat: Double, _ lon: Double, _ index: Int, day: Int, hours: Double) -> Stay {
            let start = week(index).start.addingTimeInterval(Double(day) * 86_400 + 9 * 3600)
            let stay = Stay(arrival: start, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
            stay.departure = start.addingTimeInterval(hours * 3600)
            stay.placeName = name
            stay.city = city
            stay.countryCode = "CN"
            return stay
        }
        var stays: [Stay] = []
        for index in 0..<6 where index != 2 {
            stays += [at("家", "上海", 31.23, 121.47, index, day: 0, hours: 14), at("公司", "上海", 31.24, 121.50, index, day: 1, hours: 9)]
        }
        stays.append(at("美术馆", "上海", 31.22, 121.46, 1, day: 5, hours: 3))
        stays.append(at("西湖", "杭州", 30.25, 120.14, 2, day: 5, hours: 8))
        stays.append(at("车站", "南京", 31.97, 118.80, 3, day: 6, hours: 1))
        let recaps = (0..<6).map { WeekRecap.make(week: week($0), stays: stays, lines: []) }
        let stories = WeekStory.tell(recaps, lines: [])
        #expect(stories.map(\.cities) == [nil, nil, "杭州", nil, nil, nil])
        // Nothing was recorded there, so the city itself is what the map shows.
        #expect(stories[2].spots.count == 1 && stories[0].spots.isEmpty)
        // The museum sets its week apart; home is never named.
        #expect(stories[1].places == ["美术馆"])
        #expect(stories.allSatisfy { !$0.places.contains("家") })

        // Its map is kept as drawn only for as long as it shows the same: not with a city more in it, nor with a road.
        stays.append(at("寒山寺", "苏州", 31.31, 120.57, 2, day: 4, hours: 6))
        let later = WeekStory.tell((0..<6).map { WeekRecap.make(week: week($0), stays: stays, lines: []) }, lines: [])
        #expect(later[2].looks != stories[2].looks && later[0].looks == stories[0].looks)
        let road = AtlasLine(mode: .walking, start: week(0).start.addingTimeInterval(40_000), distance: 800,
                             levels: Array(repeating: [SIMD2(31.23, 121.47), SIMD2(31.24, 121.48)], count: 3))
        let walked = WeekStory.tell(recaps, lines: [road])
        #expect(walked[0].looks != stories[0].looks && walked[1].looks == stories[1].looks)
    }
}
