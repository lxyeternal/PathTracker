import Testing
import Foundation
import CoreLocation
@testable import RecordPath

/// Which of China's cities a place is in, and how many have been reached.
@MainActor
struct ChinaCitiesTests {
    private func province(_ id: String) -> Province { Province.all.first { $0.id == id }! }

    private func city(_ latitude: Double, _ longitude: Double, in id: String, named name: String? = nil) -> String? {
        ChinaCities.containing(CLLocationCoordinate2D(latitude: latitude, longitude: longitude), province: province(id), city: name)?.chineseName
    }

    private func stay(_ city: String?, region: String?, _ latitude: Double, _ longitude: Double, year: Int = 2026, code: String = "CN") -> Stay {
        let start = Calendar.current.date(from: DateComponents(year: year, month: 5, day: 4, hour: 9))!
        let stay = Stay(arrival: start, coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
        stay.departure = start.addingTimeInterval(3 * 3_600)
        stay.city = city
        stay.region = region
        stay.countryCode = code
        return stay
    }

    @Test func everyProvinceIsThereWithAllItsCities() {
        #expect(ChinaCities.all.count == ExploreProgress.chinaCities)
        #expect(ChinaCities.provinces.count == ExploreProgress.chinaProvinces)
        #expect(ChinaCities.provinces.first?.id == "beijing")
        #expect(ChinaCities.cities(of: "zhejiang").count == 11)
        #expect(ChinaCities.cities(of: "guangdong").count == 21)
        #expect(ChinaCities.cities(of: "taiwan").count == 22)
        for whole in ChinaCities.whole { #expect(ChinaCities.cities(of: whole).count == 1) }
        #expect(Set(ChinaCities.all.map(\.id)).count == ChinaCities.all.count)
        for province in ChinaCities.provinces {
            let names = ChinaCities.cities(of: province.id).map(\.chineseName)
            #expect(Set(names).count == names.count)
        }
    }

    @Test func everyCityHasAJapaneseName() {
        for city in ChinaCities.all { #expect(ContentText.japanese(for: city.chineseName) != nil, "\(city.chineseName)") }
    }

    @Test func aSeatIsInItsOwnCity() {
        for city in ChinaCities.all where !["sansha"].contains(city.englishName.lowercased()) {
            let gps = ChinaCoordinates.gps(fromMap: city.center)
            #expect(ChinaCities.containing(gps, province: province(city.provinceID), city: nil) == city, "\(city.chineseName)")
        }
    }

    @Test func aNameTheProvinceHasSettlesIt() {
        #expect(city(0, 0, in: "zhejiang", named: "杭州市") == "杭州")
        #expect(city(0, 0, in: "guangdong", named: "廣州市") == "广州")
        #expect(city(0, 0, in: "shaanxi", named: "Xi’an") == "西安")
        #expect(city(0, 0, in: "hubei", named: "恩施土家族苗族自治州") == "恩施")
        #expect(city(0, 0, in: "taiwan", named: "臺北市") == "台北")
        #expect(city(0, 0, in: "taiwan", named: "Taipei City") == "台北")
        // One spelling, two provinces.
        #expect(city(0, 0, in: "jiangsu", named: "Suzhou") == "苏州")
        #expect(city(0, 0, in: "anhui", named: "Suzhou") == "宿州")
    }

    @Test func aCountyLevelCityIsInTheOneAroundIt() {
        #expect(city(31.385, 120.981, in: "jiangsu", named: "昆山市") == "苏州")
        #expect(city(29.306, 120.075, in: "zhejiang", named: "Yiwu") == "金华")
        #expect(city(30.763, 103.982, in: "sichuan", named: nil) == "成都")
        // Run by the province itself: cities of their own.
        #expect(city(18.795, 110.391, in: "hainan", named: "万宁市") == "万宁")
        #expect(city(44.306, 86.041, in: "xinjiang", named: "Shihezi") == "石河子")
        // Out on the water, the nearest shore's.
        #expect(city(37.62, 122.35, in: "shandong", named: nil) == "威海")
    }

    @Test func citiesReachedAreCountedOnceAndByYear() {
        let stays = [stay("苏州市", region: "江苏省", 31.30, 120.58, year: 2024), stay("昆山市", region: "江苏省", 31.385, 120.981),
                     stay("杭州市", region: "浙江省", 30.25, 120.16), stay("上海市", region: "上海市", 31.23, 121.47), stay("香港", region: nil, 22.28, 114.16, code: "HK"),
                     stay("東京", region: "東京都", 35.68, 139.76, code: "JP")]
        let light = LightUpInsights(stays: stays)
        #expect(light.chinaCities.count == 4)
        #expect(light.provinces.count == 4)
        let suzhou = light.chinaCities[320_500]
        #expect(suzhou?.days.count == 2)
        #expect(Set(suzhou?.topCities ?? []) == ["苏州", "昆山"])
        #expect(light.chinaCities(by: Calendar.current.date(from: DateComponents(year: 2025, month: 1, day: 1))) == 1)
        #expect(light.chinaCities(by: nil) == 4)
    }

    @Test func aPlaceKnownOnlyByItsProvinceGetsItsCity() {
        let stays = [stay("成都市", region: "四川省", 30.66, 104.06), stay("四川", region: "四川", 31.13, 104.40),
                     stay(nil, region: "浙江省", 30.75, 120.76), stay("吉林", region: "吉林", 43.88, 125.32)]
        #expect(stays.map(CityNames.city) == ["成都市"] + ["德阳", "嘉兴", "长春"].map { name in ChinaCities.all.first { $0.chineseName == name }!.name })
        // Counted alike everywhere: by name, by province and in the list of cities.
        #expect(WorldInsights(stays: stays).cityCount == 4)
        let light = LightUpInsights(stays: stays)
        #expect(light.chinaCities.count == 4)
        #expect(light.provinces["sichuan"]?.cities.count == 2)
        // Named already, abroad, or with nothing to go by: left alone.
        #expect(CityNames.city(of: stay("吉林市", region: "吉林省", 43.84, 126.55)) == "吉林市")
        #expect(CityNames.city(of: stay(nil, region: nil, 30.75, 120.76)) == nil)
        #expect(CityNames.city(of: stay(nil, region: nil, 35.68, 139.76, code: "JP")) == nil)
    }

    @Test func citiesSideBySideAreTwo() {
        let stays = [stay("广州市", region: "广东省", 23.13, 113.26), stay("佛山市", region: "广东省", 23.02, 113.12),
                     stay("Nanhai", region: "广东省", 23.03, 113.14), stay("四川", region: nil, 30.67, 104.07), stay("成都市", region: "四川省", 30.66, 104.06),
                     stay("浙江", region: nil, 30.42, 119.95), stay("浙江", region: nil, 30.53, 119.97), stay("杭州市", region: "浙江省", 30.40, 119.98)]
        let names = CityNames.canonical(for: stays)
        #expect(names["CN|广州市"] != names["CN|佛山市"])
        #expect(names["CN|Nanhai"] == names["CN|佛山市"])
        #expect(ChinaCities.containing(stays[6].coordinate, province: province("zhejiang"), city: nil)?.chineseName == "湖州")
        #expect(WorldInsights(stays: stays).cityCount == 5)
        #expect(LightUpInsights(stays: stays).chinaCities.count == 5)
    }

    @Test func aTownOfBeijingIsBeijing() {
        let stays = [stay("北京市", region: "北京市", 39.90, 116.40), stay("Qingyundian", region: "Beijing", 39.68, 116.50),
                     stay("廊坊市", region: "河北省", 39.54, 116.70)]
        let names = CityNames.canonical(for: stays)
        #expect(names["CN|Qingyundian"] == names["CN|北京市"])
        #expect(names["CN|廊坊市"] != names["CN|北京市"])
        #expect(Set(names.values).count == 2)
        // A town alone is the city too.
        #expect(CityNames.canonical(for: [stays[1]])["CN|Qingyundian"] == province("beijing").name)
    }

    @Test func theRoadsOfAPlaceAreFoundFromItsOwnVisits() throws {
        let stays = [stay("杭州市", region: "浙江省", 30.25, 120.16), stay("苏州市", region: "江苏省", 31.30, 120.58, year: 2024)]
        let names = CityNames.canonical(for: stays)
        let marks = stays.map { PlaceDigest($0, cityNames: names) }
        let all = RoutePlace.all(from: stays)
        let zhejiang = try #require(all.first { $0.id == "province|zhejiang" })
        let alone = RoutePlace.one(.province, id: "province|zhejiang", name: zhejiang.name, marks: marks.filter { $0.provinceID == "zhejiang" })
        #expect(alone == zhejiang)
        #expect(alone?.box.minLat == zhejiang.box.minLat)
        #expect(RoutePlace.one(.province, id: "province|hunan", name: "湖南", marks: []) == nil)

        func line(_ latitude: Float, _ longitude: Float) -> AtlasLine {
            AtlasLine(mode: .walking, start: stays[0].arrival.addingTimeInterval(600), distance: 1_000,
                      levels: Array(repeating: [SIMD2(latitude, longitude), SIMD2(latitude + 0.01, longitude + 0.01)], count: 3))
        }
        let lines = [line(30.24, 120.15), line(30.25, 120.16), line(31.30, 120.58)]
        let roads = try #require(RoadsHere(place: zhejiang, lines: lines.filter(zhejiang.contains)))
        #expect(roads.distance == 2_000)
        #expect(roads.strokes.count == 2)
        #expect(RoadsHere(place: zhejiang, lines: []) == nil)
        // Everywhere: only the part with the most roads is drawn, within the square.
        let sketch = RoadsHere.sketch(lines)
        #expect(sketch.count == 2)
        #expect(sketch.joined().allSatisfy { (-0.6...1.6).contains($0.x) && (-0.6...1.6).contains($0.y) })
    }
}
