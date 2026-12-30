import Foundation
import CoreLocation
import os

/// A city of China as the provinces count theirs: the 333 prefectures, the counties and cities a province
/// runs directly (all of Hainan's, Shennongjia, Shihezi), the four municipalities, Hong Kong, Macau, and
/// Taiwan's 22 cities and counties. Together they cover every place there is.
struct ChinaCity: Identifiable, Hashable, Sendable {
    /// Its administrative code: 330100 for Hangzhou.
    let id: Int
    let provinceID: String
    let chineseName: String
    let englishName: String
    let latitude: Double
    let longitude: Double

    var name: String { ContentText.pick(chineseName, englishName) }
    /// Where its government sits, in the map's own coordinates.
    var center: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    /// Beijing, Hong Kong and the like: the province and the city are one.
    var isWholeProvince: Bool { ChinaCities.whole.contains(provinceID) }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Every city there is to go to in China, and which of them a place is in. The outlines, from
/// DataV.GeoAtlas (AutoNavi data) and coarse, are only for telling that; none is drawn.
enum ChinaCities {
    static let municipalities: Set<String> = ["beijing", "tianjin", "shanghai", "chongqing"]
    /// The provinces that are one city each.
    static let whole: Set<String> = municipalities.union(["hongkong", "macau"])

    /// In the order the administrative codes have them, Beijing first.
    static var all: [ChinaCity] { table.cities }
    static func cities(of province: String) -> [ChinaCity] { table.byProvince[province] ?? [] }
    /// The provinces in the same order.
    static var provinces: [Province] { table.provinces }

    /// The city a place is in. `coordinate` is GPS; the province is what geocoding said, and the city stays within it.
    /// A name that is one of the province's cities settles it; anything else (a county-level city, a town, no name at all)
    /// is looked up on the outlines, and just off them (a pier, an islet) the nearest one has it.
    static func containing(_ coordinate: CLLocationCoordinate2D, province: Province, city: String?) -> ChinaCity? {
        let candidates = cities(of: province.id)
        guard candidates.count > 1 else { return candidates.first }
        if let city, !isOnlyProvince(city), let named = named(city, in: province.id) { return named }
        let point = coordinate.onMap
        let cell = "\(province.id)|\(Int((point.latitude * 200).rounded(.down)))|\(Int((point.longitude * 200).rounded(.down)))"
        if let known = places.withLock({ $0[cell] }) { return known }
        let found = nearest(to: point, among: candidates)
        places.withLock { $0[cell] = found }
        return found
    }

    /// Whether what a lookup gave as the city is no more than the province: "四川", or "吉林", which may be any of its cities.
    static func isOnlyProvince(_ name: String) -> Bool { provinceNames.contains(name) }

    private static let provinceNames = Set(Province.all.filter { !whole.contains($0.id) }.flatMap {
        [$0.chineseName, $0.chineseName.traditional, $0.chineseName + "省", $0.chineseName.traditional + "省", $0.englishName]
    })

    private static let places = OSAllocatedUnfairLock(initialState: [String: ChinaCity]())
    private static let names = OSAllocatedUnfairLock(initialState: [String: ChinaCity?]())

    // MARK: By name

    private static func named(_ name: String, in province: String) -> ChinaCity? {
        let key = "\(province)|\(name)"
        if let known = names.withLock({ $0[key] }) { return known }
        let plain = plain(name)
        let found = cities(of: province).first { city in
            let chinese = plain == city.chineseName || self.plain(city.chineseName) == plain
            // "恩施土家族苗族自治州", "大兴安岭地区", "神农架林区": the short name with what kind of place it is after it.
            let long = plain.hasPrefix(city.chineseName) && ["自治州", "地区", "盟", "林区", "自治县"].contains { plain.hasSuffix($0) }
            return chinese || long || Self.plain(city.englishName) == plain
        }
        names.withLock { $0[key] = .some(found) }
        return found
    }

    /// "杭州市", "廣州市" and "Xi’an" as the table has them: 杭州, 广州, xian.
    private static func plain(_ name: String) -> String {
        var text = name.trimmingCharacters(in: .whitespaces)
        guard CityNames.hasHan(text) else {
            text = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            for suffix in [" city", " shi"] where text.hasSuffix(suffix) { text.removeLast(suffix.count) }
            return text.filter(\.isLetter)
        }
        text = text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
        // Hsinchu and Chiayi are a city and a county each, told apart by just this.
        if text.count > 2, text.hasSuffix("市"), text != "新竹市", text != "嘉义市" { text.removeLast() }
        return text
    }

    // MARK: By place

    private static func nearest(to point: CLLocationCoordinate2D, among cities: [ChinaCity]) -> ChinaCity? {
        let x = Float(point.longitude), y = Float(point.latitude)
        let squeeze = Float(cos(point.latitude * .pi / 180))
        var best: (city: ChinaCity, distance: Float)?
        for city in cities {
            var distance = Float.infinity
            if let outline = table.outlines[city.id] {
                if outline.contains(x, y) { return city }
                distance = outline.distance(x, y, squeeze: squeeze, within: best?.distance ?? .infinity)
            } else {
                // Taiwan's have no outline here: the one whose seat is closest.
                let dx = (Float(city.longitude) - x) * squeeze, dy = Float(city.latitude) - y
                distance = (dx * dx + dy * dy).squareRoot()
            }
            if distance < best?.distance ?? .infinity { best = (city, distance) }
        }
        return best?.city
    }

    /// Longitude and latitude of each corner, ring after ring, in map coordinates.
    private struct Outline {
        let rings: [[SIMD2<Float>]]
        let low: SIMD2<Float>, high: SIMD2<Float>

        init(_ packed: [String]) {
            rings = packed.map(ChinaCities.unpacked)
            low = rings.joined().reduce(SIMD2(repeating: .infinity)) { pointwiseMin($0, $1) }
            high = rings.joined().reduce(SIMD2(repeating: -.infinity)) { pointwiseMax($0, $1) }
        }

        /// Holes are rings too, so what counts is an odd number of crossings over all of them.
        func contains(_ x: Float, _ y: Float) -> Bool {
            guard x >= low.x, x <= high.x, y >= low.y, y <= high.y else { return false }
            var inside = false
            for ring in rings {
                var last = ring[ring.count - 1]
                for corner in ring {
                    if (corner.y > y) != (last.y > y), x < (last.x - corner.x) * (y - corner.y) / (last.y - corner.y) + corner.x { inside.toggle() }
                    last = corner
                }
            }
            return inside
        }

        /// In degrees of latitude, to its nearest side.
        func distance(_ x: Float, _ y: Float, squeeze: Float, within limit: Float) -> Float {
            let outside = SIMD2(max(low.x - x, 0, x - high.x) * squeeze, max(low.y - y, 0, y - high.y))
            guard outside.x < limit, outside.y < limit else { return .infinity }
            var best = Float.infinity
            for ring in rings {
                var a = SIMD2((ring[ring.count - 1].x - x) * squeeze, ring[ring.count - 1].y - y)
                for corner in ring {
                    let b = SIMD2((corner.x - x) * squeeze, corner.y - y), side = b - a
                    let length = (side * side).sum()
                    let along = length > 0 ? min(1, max(0, -(a * side).sum() / length)) : 0
                    let closest = a + side * along
                    best = min(best, (closest * closest).sum())
                    a = b
                }
            }
            return best.squareRoot()
        }
    }

    // MARK: The table

    private struct Table {
        var cities: [ChinaCity] = []
        var byProvince: [String: [ChinaCity]] = [:]
        var provinces: [Province] = []
        var outlines: [Int: Outline] = [:]
    }

    private struct Entry: Decodable {
        let code: Int
        let province: String, name: String, english: String
        let latitude: Double, longitude: Double
        let outline: [String]
    }

    private static let table: Table = {
        guard let url = Bundle.main.url(forResource: "ChinaCities", withExtension: "json"), let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return Table() }
        var table = Table()
        for entry in entries {
            let city = ChinaCity(id: entry.code, provinceID: entry.province, chineseName: entry.name, englishName: entry.english,
                                 latitude: entry.latitude, longitude: entry.longitude)
            table.cities.append(city)
            if table.byProvince[entry.province] == nil, let province = Province.all.first(where: { $0.id == entry.province }) {
                table.provinces.append(province)
            }
            table.byProvince[entry.province, default: []].append(city)
            if !entry.outline.isEmpty { table.outlines[city.id] = Outline(entry.outline) }
        }
        return table
    }()

    /// A ring as an encoded polyline: steps of 0.002° from one corner to the next, latitude first.
    private static func unpacked(_ text: String) -> [SIMD2<Float>] {
        var ring: [SIMD2<Float>] = []
        var bytes = text.utf8.makeIterator()
        var x = 0, y = 0
        func step() -> Int? {
            var value = 0, shift = 0
            while let byte = bytes.next() {
                let part = Int(byte) - 63
                value |= (part & 0x1F) << shift
                shift += 5
                if part < 0x20 { return value & 1 == 1 ? ~(value >> 1) : value >> 1 }
            }
            return nil
        }
        while let down = step(), let across = step() {
            y += down
            x += across
            ring.append(SIMD2(Float(x) / 500, Float(y) / 500))
        }
        return ring
    }
}
