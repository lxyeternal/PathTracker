#if DEBUG
import Foundation
import SwiftData
import CoreLocation
import MapKit
import UIKit
import ImageIO

/// Realistic sample history for development and screenshots: two weeks of home ↔ school
/// commutes in Shanghai with a morning run, a day in Hangzhou with a hike, a trip to Tokyo and
/// Kyoto, and last New Year's Eve in Beijing. Replaces all existing data.
enum DemoData {
    private struct Place {
        let name: String
        let coordinate: CLLocationCoordinate2D
        let category: String?
        let city: String
        let country: String
        let code: String
        var landmark = false
        var region: String?
        var altitude: Double = 8
        var note: String?
        /// Found from a photo's location rather than recorded.
        var fromPhotos = false
    }

    private static let poi = MKPointOfInterestCategory.self

    private static let home = Place(name: "静安公寓", coordinate: .init(latitude: 31.2264, longitude: 121.4420),
                                    category: nil, city: "上海", country: "中国", code: "CN")
    private static let school = Place(name: "复旦大学邯郸校区", coordinate: .init(latitude: 31.3009, longitude: 121.4972),
                                      category: poi.university.rawValue, city: "上海", country: "中国", code: "CN")
    private static let cafe = Place(name: "Manner Coffee", coordinate: .init(latitude: 31.2988, longitude: 121.5078),
                                    category: poi.cafe.rawValue, city: "上海", country: "中国", code: "CN")
    private static let gym = Place(name: "江湾体育场", coordinate: .init(latitude: 31.3066, longitude: 121.5077),
                                   category: poi.stadium.rawValue, city: "上海", country: "中国", code: "CN", landmark: true)
    private static let bund = Place(name: "外滩", coordinate: .init(latitude: 31.2420, longitude: 121.4855),
                                    category: poi.landmark.rawValue, city: "上海", country: "中国", code: "CN", landmark: true)
    private static let park = Place(name: "世纪公园", coordinate: .init(latitude: 31.2176, longitude: 121.5422),
                                    category: poi.park.rawValue, city: "上海", country: "中国", code: "CN", landmark: true)
    private static let mall = Place(name: "静安嘉里中心", coordinate: .init(latitude: 31.2259, longitude: 121.4484),
                                    category: poi.store.rawValue, city: "上海", country: "中国", code: "CN")

    private static let cafeTalk = Place(name: "Manner Coffee", coordinate: .init(latitude: 31.2988, longitude: 121.5078),
                                        category: poi.cafe.rawValue, city: "上海", country: "中国", code: "CN",
                                        note: "和导师聊了论文的第二章，下周前把图重画一遍。")
    private static let bundPhoto = Place(name: "外滩", coordinate: .init(latitude: 31.2420, longitude: 121.4855),
                                         category: poi.landmark.rawValue, city: "上海", country: "中国", code: "CN", landmark: true,
                                         fromPhotos: true)

    private static let hotelTokyo = Place(name: "新宿华盛顿酒店", coordinate: .init(latitude: 35.6866, longitude: 139.6923),
                                          category: poi.hotel.rawValue, city: "东京", country: "日本", code: "JP")
    private static let sensoji = Place(name: "浅草寺", coordinate: .init(latitude: 35.7148, longitude: 139.7967),
                                       category: poi.landmark.rawValue, city: "东京", country: "日本", code: "JP", landmark: true)
    private static let tower = Place(name: "东京塔", coordinate: .init(latitude: 35.6586, longitude: 139.7454),
                                     category: poi.landmark.rawValue, city: "东京", country: "日本", code: "JP", landmark: true)
    private static let shibuya = Place(name: "涩谷十字路口", coordinate: .init(latitude: 35.6595, longitude: 139.7005),
                                       category: poi.landmark.rawValue, city: "东京", country: "日本", code: "JP", landmark: true)
    private static let ramen = Place(name: "一兰拉面 涩谷店", coordinate: .init(latitude: 35.6617, longitude: 139.6993),
                                     category: poi.restaurant.rawValue, city: "东京", country: "日本", code: "JP")
    private static let kyotoHotel = Place(name: "京都格兰比亚酒店", coordinate: .init(latitude: 34.9858, longitude: 135.7588),
                                          category: poi.hotel.rawValue, city: "京都", country: "日本", code: "JP")
    private static let fushimi = Place(name: "伏见稻荷大社", coordinate: .init(latitude: 34.9671, longitude: 135.7727),
                                       category: poi.landmark.rawValue, city: "京都", country: "日本", code: "JP", landmark: true)
    private static let kiyomizu = Place(name: "清水寺", coordinate: .init(latitude: 34.9949, longitude: 135.7850),
                                        category: poi.landmark.rawValue, city: "京都", country: "日本", code: "JP", landmark: true)
    private static let pudong = Place(name: "浦东国际机场", coordinate: .init(latitude: 31.1464, longitude: 121.8040),
                                      category: poi.airport.rawValue, city: "上海", country: "中国", code: "CN")
    private static let narita = Place(name: "成田国际机场", coordinate: .init(latitude: 35.7720, longitude: 140.3929),
                                      category: poi.airport.rawValue, city: "成田", country: "日本", code: "JP")

    private static let hangzhouStation = Place(name: "杭州东站", coordinate: .init(latitude: 30.2934, longitude: 120.2085),
                                               category: poi.publicTransport.rawValue, city: "杭州", country: "中国", code: "CN",
                                               region: "中国浙江杭州")
    private static let westLake = Place(name: "西湖", coordinate: .init(latitude: 30.2493, longitude: 120.1433),
                                        category: poi.landmark.rawValue, city: "杭州", country: "中国", code: "CN", landmark: true,
                                        region: "中国浙江杭州")
    private static let lingyin = Place(name: "灵隐寺", coordinate: .init(latitude: 30.2433, longitude: 120.0962),
                                       category: poi.landmark.rawValue, city: "杭州", country: "中国", code: "CN", landmark: true,
                                       region: "中国浙江杭州", altitude: 40)
    private static let beigao = Place(name: "北高峰", coordinate: .init(latitude: 30.2498, longitude: 120.0882),
                                      category: poi.nationalPark.rawValue, city: "杭州", country: "中国", code: "CN", landmark: true,
                                      region: "中国浙江杭州", altitude: 314)
    private static let forbiddenCity = Place(name: "故宫博物院", coordinate: .init(latitude: 39.9149, longitude: 116.3910),
                                             category: poi.museum.rawValue, city: "北京", country: "中国", code: "CN", landmark: true,
                                             region: "中国北京北京")
    private static let daxing = Place(name: "北京大兴国际机场", coordinate: .init(latitude: 39.5085, longitude: 116.4043),
                                      category: poi.airport.rawValue, city: "北京", country: "中国", code: "CN", region: "中国北京北京")

    /// Yesterday's places with one, two, three and six photos posted, to see how a place lays
    /// out its photos by how many there are.
    @MainActor
    static func photoSpread(in context: ModelContext) {
        let calendar = Calendar.current
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())) else { return }
        let start = yesterday, end = calendar.startOfDay(for: Date())
        let stays = ((try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival >= start && $0.arrival < end },
                                                               sortBy: [SortDescriptor(\.arrival)]))) ?? [])
        let skies = SamplePhoto.skies
        for (stay, count) in zip(stays.dropFirst(), [1, 2, 3, 6]) {
            for index in 0..<count {
                let colours = skies[(index + count) % skies.count]
                let size = index % 2 == 0 ? CGSize(width: 1200, height: 900) : CGSize(width: 900, height: 1200)
                guard let data = SamplePhoto.jpeg(size: size, from: colours.0, to: colours.1, diagonal: true,
                                                  sun: CGRect(x: size.width * 0.6, y: size.height * 0.15, width: size.width * 0.22, height: size.width * 0.22),
                                                  sunAlpha: 0.35, ground: 0.72, groundAlpha: 0.25) else { continue }
                let photo = TripPhoto(imageData: data, takenAt: stay.arrival.addingTimeInterval(Double(index) * 300), coordinate: stay.coordinate)
                photo.stay = stay
                context.insert(photo)
            }
        }
        try? context.save()
    }

    /// Photos posted on the sample trip's days, one, two, three and six, so its album shows
    /// each way a day's photos are laid out.
    @MainActor
    static func tripPhotoSpread(in context: ModelContext) {
        let marker = "🗻"
        guard let trip = (try? context.fetch(FetchDescriptor<Trip>(predicate: #Predicate { $0.coverEmoji == marker })))?.first,
              (trip.photos ?? []).isEmpty else { return }
        let stays = (try? context.fetch(FetchDescriptor<Stay>())) ?? []
        let days = TripAlbum.days(of: trip.interval, stays: stays)
        let skies = SamplePhoto.skies
        for (day, count) in zip(days, [1, 2, 3, 6]) {
            guard let place = day.places.last(where: { $0.arrival >= day.interval.start }) ?? day.places.first else { continue }
            for index in 0..<count {
                let colours = skies[(index + count + 2) % skies.count]
                let size = index % 2 == 0 ? CGSize(width: 1200, height: 900) : CGSize(width: 900, height: 1200)
                guard let data = SamplePhoto.jpeg(size: size, from: colours.0, to: colours.1, diagonal: true,
                                                  sun: CGRect(x: size.width * 0.2, y: size.height * 0.2, width: size.width * 0.2, height: size.width * 0.2),
                                                  sunAlpha: 0.35, ground: 0.7, groundAlpha: 0.25) else { continue }
                let taken = max(place.arrival, day.interval.start).addingTimeInterval(Double(index) * 300)
                let photo = TripPhoto(imageData: data, takenAt: taken, coordinate: place.coordinate)
                photo.trip = trip
                context.insert(photo)
            }
        }
        try? context.save()
    }

    /// A photo posted at the first place in each country abroad, so a passport stamp's page
    /// has a picture from its first day.
    @MainActor
    static func stampPhotos(in context: ModelContext) {
        let stays = (try? context.fetch(FetchDescriptor<Stay>(sortBy: [SortDescriptor(\.arrival)]))) ?? []
        var seen: Set<String> = ["CN"]
        for stay in stays {
            guard let code = stay.countryCode, seen.insert(code).inserted, (stay.photos ?? []).isEmpty else { continue }
            let size = CGSize(width: 1200, height: 900)
            let hue = CGFloat(StampSeed.of(code) % 360) / 360
            guard let data = SamplePhoto.jpeg(size: size,
                                              from: SamplePhoto.colour(hue: hue, saturation: 0.55, brightness: 0.85),
                                              to: SamplePhoto.colour(hue: hue + 0.12, saturation: 0.7, brightness: 0.45), diagonal: false,
                                              sun: CGRect(x: size.width * 0.62, y: size.height * 0.14, width: 220, height: 220),
                                              sunAlpha: 0.4, ground: 0.7, groundAlpha: 0.3) else { continue }
            let photo = TripPhoto(imageData: data, takenAt: stay.arrival.addingTimeInterval(600), coordinate: stay.coordinate)
            photo.stay = stay
            context.insert(photo)
        }
        try? context.save()
    }

    @MainActor
    static func generate(in context: ModelContext) {
        try? context.delete(model: TrackChunk.self)
        try? context.delete(model: Stay.self)
        try? context.delete(model: TripPhoto.self)
        try? context.delete(model: Trip.self)

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var generator = SystemRandomNumberGenerator()

        // Four weeks of everyday life, but for the day of the hike: with the trip before them
        // that is the month of days the portrait waits for.
        var carry: Stay?
        for offset in (0...27).reversed() where offset != 20 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            let weekday = calendar.component(.weekday, from: day)
            let isWeekend = weekday == 1 || weekday == 7
            var plan: [(Place, Double, Double, MovementMode)] // place, arrive hour, leave hour, mode to get there
            if offset == 1 {
                // Yesterday has one of everything the timeline can show, whatever day it fell on:
                // the subway, a note, a place found from a photo, a sight, and the ride home.
                plan = [(home, 0, 7.9, .walking),
                        (school, 8.6, 11.8, .subway),
                        (cafeTalk, 12.0, 12.9, .walking),
                        (bundPhoto, 13.9, 15.5, .subway),
                        (mall, 16.0, 17.0, .automotive),
                        (gym, 18.1, 19.0, .cycling),
                        (home, 19.9, 24, .cycling)]
            } else if isWeekend {
                plan = [(home, 0, 10.5, .walking),
                        (offset % 2 == 0 ? park : bund, 11.3, 14.6, .automotive),
                        (mall, 15.4, 17.8, .automotive),
                        (home, 18.1, 24, .walking)]
            } else if offset == 3 {
                // A morning run along the Bund before class, recorded on its own.
                plan = [(home, 0, 6.3, .walking),
                        (bund, 6.75, 6.85, .running),
                        (home, 7.3, 7.9, .running),
                        (school, 8.6, 12.1, .automotive),
                        (cafe, 12.3, 13.2, .walking),
                        (school, 13.4, 17.4, .walking),
                        (home, 18.3, 24, .cycling)]
            } else {
                plan = [(home, 0, 7.9, .walking),
                        (school, 8.6, 12.1, .automotive),
                        (cafe, 12.3, 13.2, .walking),
                        (school, 13.4, 17.4, .walking),
                        (gym, 17.6, 18.7, .walking),
                        (home, 19.6, 24, .cycling)]
            }
            carry = write(day: day, plan: plan, carry: carry, in: context, using: &generator)
            if offset == 3 {
                record(.running, title: "外滩晨跑", from: home, to: home, on: day, startHour: 6, endHour: 8, in: context)
            }
        }

        // A day in Hangzhou three weeks ago, with the hike up to Beigao Peak recorded on its own.
        if let day = calendar.date(byAdding: .day, value: -20, to: today) {
            let plan: [(Place, Double, Double, MovementMode)] = [
                (home, 0, 7.0, .walking), (hangzhouStation, 8.2, 8.5, .automotive), (westLake, 9.0, 11.5, .automotive),
                (lingyin, 12.0, 13.0, .automotive), (beigao, 14.6, 15.2, .walking), (hangzhouStation, 16.5, 17.0, .automotive),
                (home, 18.4, 24, .automotive)]
            _ = write(day: day, plan: plan, carry: nil, in: context, using: &generator)
            record(.hiking, title: "北高峰徒步", from: lingyin, to: beigao, on: day, startHour: 12, endHour: 15.3, in: context)
        }

        // Last New Year's Eve in Beijing, so this year's report has something to compare with.
        if let lastYear = calendar.date(from: DateComponents(year: calendar.component(.year, from: today) - 1, month: 12, day: 30)) {
            let plan: [(Place, Double, Double, MovementMode)] = [
                (home, 0, 7.0, .walking), (pudong, 8.0, 9.5, .automotive), (daxing, 11.8, 12.4, .flying),
                (forbiddenCity, 13.6, 17.0, .automotive), (daxing, 18.2, 19.0, .automotive), (pudong, 21.2, 21.6, .flying),
                (home, 22.8, 24, .automotive)]
            _ = write(day: lastYear, plan: plan, carry: nil, in: context, using: &generator)
        }

        // A trip to Japan a month ago.
        if let tripStart = calendar.date(byAdding: .day, value: -32, to: today) {
            let days: [[(Place, Double, Double, MovementMode)]] = [
                [(home, 0, 6.5, .walking), (pudong, 7.6, 9.5, .automotive), (narita, 13.0, 13.8, .flying),
                 (hotelTokyo, 15.3, 17.5, .automotive), (shibuya, 17.9, 19.0, .walking), (ramen, 19.1, 20.0, .walking),
                 (hotelTokyo, 20.6, 24, .automotive)],
                [(hotelTokyo, 0, 9.0, .walking), (sensoji, 9.8, 11.6, .automotive), (tower, 12.6, 14.3, .automotive),
                 (hotelTokyo, 15.2, 24, .automotive)],
                [(hotelTokyo, 0, 8.0, .walking), (kyotoHotel, 10.6, 12.5, .automotive), (kiyomizu, 13.0, 15.0, .automotive),
                 (kyotoHotel, 15.6, 24, .walking)],
                [(kyotoHotel, 0, 7.5, .walking), (fushimi, 8.0, 10.6, .automotive), (kyotoHotel, 11.1, 12.0, .automotive),
                 (pudong, 18.0, 19.0, .flying), (home, 20.3, 24, .automotive)],
            ]
            var tripCarry: Stay?
            for (index, plan) in days.enumerated() {
                if let day = calendar.date(byAdding: .day, value: index, to: tripStart) {
                    tripCarry = write(day: day, plan: plan, carry: tripCarry, in: context, using: &generator)
                }
            }
            let trip = Trip(title: "东京 · 京都", startDate: tripStart.addingTimeInterval(6.5 * 3600))
            trip.endDate = calendar.date(byAdding: .day, value: 3, to: tripStart)?.addingTimeInterval(20.3 * 3600)
            trip.coverEmoji = "🗻"
            trip.notes = "第一次去日本。浅草寺人很多，伏见稻荷的千本鸟居一路爬到山顶。"
            context.insert(trip)
        }
        try? context.save()
        UserDefaults.standard.set(true, forKey: "debug.demoSteps")
    }

    /// The sample places, recordings and trip in English, for screenshots of the English app.
    private static let english: [String: String] = [
        "静安公寓": "Jing'an Apartments", "复旦大学邯郸校区": "Fudan University", "江湾体育场": "Jiangwan Stadium",
        "外滩": "The Bund", "世纪公园": "Century Park", "静安嘉里中心": "Jing'an Kerry Centre",
        "新宿华盛顿酒店": "Shinjuku Washington Hotel", "浅草寺": "Sensō-ji", "东京塔": "Tokyo Tower",
        "涩谷十字路口": "Shibuya Crossing", "一兰拉面 涩谷店": "Ichiran Ramen Shibuya", "京都格兰比亚酒店": "Hotel Granvia Kyoto",
        "伏见稻荷大社": "Fushimi Inari Taisha", "清水寺": "Kiyomizu-dera", "浦东国际机场": "Pudong International Airport",
        "成田国际机场": "Narita International Airport", "杭州东站": "Hangzhou East Station", "西湖": "West Lake",
        "灵隐寺": "Lingyin Temple", "北高峰": "Beigao Peak", "故宫博物院": "The Palace Museum",
        "北京大兴国际机场": "Beijing Daxing International Airport",
        "上海": "Shanghai", "杭州": "Hangzhou", "北京": "Beijing", "北京市": "Beijing", "东京": "Tokyo", "京都": "Kyoto", "成田": "Narita",
        "外滩晨跑": "Morning run on the Bund", "北高峰徒步": "Beigao Peak hike", "东京 · 京都": "Tokyo · Kyoto",
        "第一次去日本。浅草寺人很多，伏见稻荷的千本鸟居一路爬到山顶。":
            "First time in Japan. Sensō-ji was packed; at Fushimi Inari the thousand torii go all the way up the hill.",
        "和导师聊了论文的第二章，下周前把图重画一遍。": "Talked through chapter two of the thesis with my supervisor. Redraw the figures before next week.",
        // The cities of -yearAbroad.
        "新加坡": "Singapore", "香港": "Hong Kong", "西安": "Xi'an", "成都": "Chengdu", "昆明": "Kunming", "苏州": "Suzhou", "南京": "Nanjing",
        "宁波": "Ningbo", "合肥": "Hefei", "深圳": "Shenzhen", "中山": "Zhongshan", "珠海": "Zhuhai", "广州": "Guangzhou",
        "新山": "Johor Bahru", "马六甲": "Malacca", "吉隆坡": "Kuala Lumpur", "怡保": "Ipoh", "普吉": "Phuket", "合艾": "Hat Yai",
        "法兰克福": "Frankfurt", "海德堡": "Heidelberg", "慕尼黑": "Munich", "科隆": "Cologne", "柏林": "Berlin",
        "萨尔茨堡": "Salzburg", "因斯布鲁克": "Innsbruck", "苏黎世": "Zurich", "卢塞恩": "Lucerne", "因特拉肯": "Interlaken", "日内瓦": "Geneva",
        "里昂": "Lyon", "巴黎": "Paris", "圣地亚哥": "Santiago", "圣保罗": "São Paulo", "里约热内卢": "Rio de Janeiro", "伊瓜苏": "Foz do Iguaçu",
        "悉尼": "Sydney", "堪培拉": "Canberra", "墨尔本": "Melbourne",
    ]

    /// The same in Japanese, for the Japanese store screenshots.
    private static let japanese: [String: String] = [
        "静安公寓": "静安アパート", "复旦大学邯郸校区": "復旦大学 邯鄲キャンパス", "江湾体育场": "江湾体育場",
        "外滩": "外灘", "世纪公园": "世紀公園", "静安嘉里中心": "静安ケリーセンター",
        "新宿华盛顿酒店": "新宿ワシントンホテル", "东京塔": "東京タワー",
        "涩谷十字路口": "渋谷スクランブル交差点", "一兰拉面 涩谷店": "一蘭 渋谷店", "京都格兰比亚酒店": "ホテルグランヴィア京都",
        "伏见稻荷大社": "伏見稲荷大社", "浦东国际机场": "上海浦東国際空港",
        "成田国际机场": "成田国際空港", "杭州东站": "杭州東駅",
        "灵隐寺": "霊隠寺", "故宫博物院": "故宮博物院",
        "北京大兴国际机场": "北京大興国際空港", "东京": "東京",
        "外滩晨跑": "外灘の朝ラン", "北高峰徒步": "北高峰ハイキング", "东京 · 京都": "東京・京都",
        "第一次去日本。浅草寺人很多，伏见稻荷的千本鸟居一路爬到山顶。":
            "はじめての日本。浅草寺は人でいっぱい、伏見稲荷の千本鳥居を山頂まで登った。",
        "和导师聊了论文的第二章，下周前把图重画一遍。": "指導教員と論文の第2章について話した。来週までに図を描き直す。",
    ]

    /// The same in Traditional Chinese.
    private static let traditional: [String: String] = [
        "静安公寓": "靜安公寓", "复旦大学邯郸校区": "復旦大學邯鄲校區", "江湾体育场": "江灣體育場",
        "外滩": "外灘", "世纪公园": "世紀公園", "静安嘉里中心": "靜安嘉里中心",
        "新宿华盛顿酒店": "新宿華盛頓酒店", "浅草寺": "淺草寺", "东京塔": "東京鐵塔",
        "涩谷十字路口": "澀谷十字路口", "一兰拉面 涩谷店": "一蘭拉麵 澀谷店", "京都格兰比亚酒店": "京都格蘭比亞酒店",
        "伏见稻荷大社": "伏見稻荷大社", "浦东国际机场": "浦東國際機場",
        "成田国际机场": "成田國際機場", "杭州东站": "杭州東站",
        "灵隐寺": "靈隱寺", "北京大兴国际机场": "北京大興國際機場", "东京": "東京",
        "北高峰徒步": "北高峰健行", "外滩晨跑": "外灘晨跑", "东京 · 京都": "東京 · 京都",
        "第一次去日本。浅草寺人很多，伏见稻荷的千本鸟居一路爬到山顶。":
            "第一次去日本。淺草寺人很多，伏見稻荷的千本鳥居一路爬到山頂。",
        "和导师聊了论文的第二章，下周前把图重画一遍。": "和導師聊了論文的第二章，下週前把圖重畫一遍。",
    ]

    /// Launched with -demoNames en, ja, zh-Hant (or zh): the sample data's names in that
    /// language. Names that aren't the sample's own are left alone.
    @MainActor
    static func rename(to language: String, in context: ModelContext) {
        let tables = ["en": english, "ja": japanese, "zh-Hant": traditional]
        // Back to the Simplified original first, whichever language the names are in now.
        var original: [String: String] = [:]
        for table in tables.values { for (zh, other) in table { original[other] = zh } }
        let target = tables[language] ?? [:]
        func renamed(_ name: String) -> String? {
            let zh = original[name] ?? name
            let out = target[zh] ?? zh
            return out == name ? nil : out
        }
        for stay in (try? context.fetch(FetchDescriptor<Stay>())) ?? [] {
            if let name = stay.placeName, let other = renamed(name) { stay.placeName = other }
            if let city = stay.city, let other = renamed(city) { stay.city = other }
            if let note = stay.note, let other = renamed(note) { stay.note = other }
        }
        for trip in (try? context.fetch(FetchDescriptor<Trip>())) ?? [] {
            if let other = renamed(trip.title) { trip.title = other }
            if let other = renamed(trip.notes) { trip.notes = other }
        }
        try? context.save()
    }

    /// Files the stretch between leaving `from` and reaching `to` as a recording, like one
    /// started from Today: its tracks get the recording's ID.
    @MainActor
    private static func record(_ activity: ActivityType, title: String, from: Place, to: Place, on day: Date,
                               startHour: Double, endHour: Double, in context: ModelContext) {
        let window = DateInterval(start: day.addingTimeInterval(startHour * 3600), end: day.addingTimeInterval(endHour * 3600))
        let stays = ((try? context.fetch(FetchDescriptor<Stay>())) ?? []).filter { window.intersects(DateInterval(start: $0.arrival, end: max($0.departure ?? $0.arrival, $0.arrival))) }
        guard let start = stays.first(where: { $0.placeName == from.name })?.departure,
              let end = stays.last(where: { $0.placeName == to.name && $0.arrival > start })?.arrival else { return }
        let trip = Trip(title: title, startDate: start)
        trip.endDate = end
        trip.activityRaw = activity.rawValue
        trip.coverEmoji = activity.emoji
        context.insert(trip)
        for chunk in (try? context.fetch(FetchDescriptor<TrackChunk>())) ?? [] where chunk.startDate >= start && chunk.endDate <= end {
            chunk.tripID = trip.id
        }
    }

    /// Writes one day's stays and the tracks between them. `carry` is last night's stay,
    /// which a plan entry starting at 00:00 continues instead of starting a new visit.
    @MainActor
    @discardableResult
    private static func write(day: Date, plan: [(Place, Double, Double, MovementMode)], carry: Stay?, in context: ModelContext,
                              using generator: inout SystemRandomNumberGenerator) -> Stay? {
        let now = Date()
        var previous: (Place, Date)?
        var last: Stay?
        for (place, arriveHour, leaveHour, mode) in plan {
            let arrival = arriveHour == 0 ? day : day.addingTimeInterval(arriveHour * 3600 + Double.random(in: -400...400, using: &generator))
            let departure = leaveHour >= 24 ? day.addingTimeInterval(86_400 + 7.5 * 3600)
                : day.addingTimeInterval(leaveHour * 3600 + Double.random(in: -400...400, using: &generator))
            guard arrival < now else { break }

            if let (from, left) = previous, left < arrival {
                let streets = mode == .flying ? nil
                    : DemoRoutes.path(from: from.coordinate, to: place.coordinate, walking: [.walking, .running, .cycling].contains(mode))
                let points = streets.map { along($0, start: left, end: min(arrival, now), altitudes: (from.altitude, place.altitude),
                                                 using: &generator) }
                    ?? route(from: from.coordinate, to: place.coordinate, start: left, end: min(arrival, now),
                             altitudes: (from.altitude, place.altitude), jitter: mode == .flying ? 0 : 6, using: &generator)
                for start in stride(from: 0, to: points.count, by: 380) {
                    let slice = Array(points[max(0, start - 1)..<min(start + 380, points.count)])
                    if slice.count > 1 { context.insert(TrackChunk(points: slice, mode: mode, tripID: nil)) }
                }
            }

            if arriveHour == 0, let carry,
               carry.location.distance(from: CLLocation(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)) < 200 {
                carry.departure = departure > now ? nil : departure
                last = carry
            } else {
                let stay = Stay(arrival: arrival, coordinate: place.coordinate.jittered(by: 15, using: &generator))
                stay.departure = departure > now ? nil : departure
                stay.placeName = place.name
                stay.categoryRaw = place.category
                stay.city = place.city
                stay.country = place.country
                stay.countryCode = place.code
                stay.region = place.region
                stay.isLandmark = place.landmark
                stay.note = place.note
                if place.fromPhotos { stay.sourceRaw = PhotoFootprints.source }
                stay.tagState = .tagged
                context.insert(stay)
                last = stay
            }
            previous = (place, departure)
        }
        return last
    }

    /// The streets Apple Maps (or OpenStreetMap) takes between two places, walked at an even
    /// pace with a point every ~25 m and a few metres of GPS wobble, as a phone would record them.
    private static func along(_ path: [CLLocationCoordinate2D], start: Date, end: Date, altitudes: (Double, Double),
                              using generator: inout SystemRandomNumberGenerator) -> [TrackPoint] {
        let locations = path.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        var marks = [0.0]
        for i in 1..<locations.count { marks.append(marks[i - 1] + locations[i].distance(from: locations[i - 1])) }
        let total = marks.last ?? 0
        let duration = end.timeIntervalSince(start)
        let count = max(2, min(Int(total / 25), 3000))
        var points: [TrackPoint] = []
        var segment = 1
        for i in 0...count {
            let t = Double(i) / Double(count), at = total * t
            while segment < marks.count - 1, marks[segment] < at { segment += 1 }
            let a = path[segment - 1], b = path[min(segment, path.count - 1)]
            let span = marks[min(segment, marks.count - 1)] - marks[segment - 1]
            let f = span > 0 ? (at - marks[segment - 1]) / span : 0
            let coordinate = CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * f,
                                                    longitude: a.longitude + (b.longitude - a.longitude) * f)
                .jittered(by: i == 0 || i == count ? 0 : 3, using: &generator)
            let altitude = altitudes.0 + (altitudes.1 - altitudes.0) * t + Double.random(in: -1.5...1.5, using: &generator)
            points.append(TrackPoint(latitude: coordinate.latitude, longitude: coordinate.longitude, altitude: altitude,
                                     speed: total / max(duration, 1), accuracy: 6,
                                     timestamp: start.addingTimeInterval(duration * t)))
        }
        return points
    }

    /// A gently curving path between two places with a point every ~25 m: flights, and any leg
    /// with no streets on file.
    private static func route(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, start: Date, end: Date,
                              altitudes: (Double, Double), jitter: Double,
                              using generator: inout SystemRandomNumberGenerator) -> [TrackPoint] {
        let a = CLLocation(latitude: from.latitude, longitude: from.longitude)
        let b = CLLocation(latitude: to.latitude, longitude: to.longitude)
        let distance = a.distance(from: b)
        let count = max(2, min(Int(distance / 25), 3000))
        let duration = end.timeIntervalSince(start)
        let bend = Double.random(in: -0.18...0.18, using: &generator)
        var points: [TrackPoint] = []
        for i in 0...count {
            let t = Double(i) / Double(count)
            // Offset perpendicular to the straight line so routes look like streets, not rulers.
            let curve = sin(t * .pi) * bend
            let lat = from.latitude + (to.latitude - from.latitude) * t - (to.longitude - from.longitude) * curve
            let lon = from.longitude + (to.longitude - from.longitude) * t + (to.latitude - from.latitude) * curve
            let coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon).jittered(by: jitter, using: &generator)
            // Climbs follow the trail with a little GPS wobble.
            let altitude = altitudes.0 + (altitudes.1 - altitudes.0) * t + Double.random(in: -1.5...1.5, using: &generator)
            points.append(TrackPoint(latitude: coordinate.latitude, longitude: coordinate.longitude, altitude: altitude,
                                     speed: distance / max(duration, 1), accuracy: 6,
                                     timestamp: start.addingTimeInterval(duration * t)))
        }
        return points
    }
}

private extension CLLocationCoordinate2D {
    func jittered(by meters: Double, using generator: inout SystemRandomNumberGenerator) -> CLLocationCoordinate2D {
        guard meters > 0 else { return self }
        let dLat = Double.random(in: -meters...meters, using: &generator) / 111_320
        let dLon = Double.random(in: -meters...meters, using: &generator) / (111_320 * cos(latitude * .pi / 180))
        return CLLocationCoordinate2D(latitude: latitude + dLat, longitude: longitude + dLon)
    }
}
#endif

#if DEBUG
extension DemoData {
    /// A visit to 灵隐寺 two years before the sample trip to Hangzhou, so that day's visit is a
    /// return after years away, to try how one shows on the timeline.
    @MainActor
    static func reunion(in context: ModelContext) {
        guard let trip = try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.placeName == "灵隐寺" })).first else { return }
        let stay = Stay(arrival: trip.arrival.addingTimeInterval(-760 * 86_400), coordinate: lingyin.coordinate)
        stay.departure = stay.arrival.addingTimeInterval(5400)
        stay.placeName = trip.placeName
        stay.city = trip.city
        stay.country = trip.country
        stay.countryCode = trip.countryCode
        stay.categoryRaw = trip.categoryRaw
        stay.isLandmark = true
        stay.tagState = .tagged
        context.insert(stay)
        try? context.save()
    }

    /// Today away, for trying the trip card: "start" a morning in Kuala Lumpur and an evening
    /// landed in Phuket; "moveOn" the same with a trip already open; "end" back home in Shanghai
    /// from Bangkok with one open.
    @MainActor
    static func tripPrompt(_ kind: String, in context: ModelContext) {
        let today = Calendar.current.startOfDay(for: Date())
        try? context.delete(model: Stay.self, where: #Predicate { $0.arrival >= today })
        try? context.delete(model: Trip.self, where: #Predicate { $0.endDate == nil })
        let now = Date()
        func add(_ city: String, _ code: String, _ lat: Double, _ lon: Double, hoursAgo: Double, for hours: Double?) {
            let stay = Stay(arrival: now.addingTimeInterval(-hoursAgo * 3600), coordinate: .init(latitude: lat, longitude: lon))
            stay.departure = hours.map { stay.arrival.addingTimeInterval($0 * 3600) }
            stay.city = city
            stay.countryCode = code
            stay.country = Locale.current.regionName(code)
            stay.tagState = .tagged
            context.insert(stay)
        }
        if kind == "end" {
            add("曼谷", "TH", 13.75, 100.50, hoursAgo: 9, for: 3)
            add("上海", "CN", pudong.coordinate.latitude, pudong.coordinate.longitude, hoursAgo: 2, for: 0.5)
            add("上海", "CN", home.coordinate.latitude, home.coordinate.longitude, hoursAgo: 1, for: nil)
        } else {
            add("吉隆坡", "MY", 3.14, 101.69, hoursAgo: 9, for: 3)
            add("Sepang", "MY", 2.74, 101.70, hoursAgo: 4, for: 1.5)
            add("อ.ถลาง", "TH", 8.11, 98.31, hoursAgo: 1, for: nil)
        }
        if kind != "start" {
            let trip = Trip(title: kind == "end" ? "曼谷之旅" : "Sepang 雪兰莪州之旅", startDate: now.addingTimeInterval(-3 * 86_400))
            trip.coverEmoji = "🧳"
            context.insert(trip)
        }
        try? context.save()
    }

    /// A morning in Singapore yesterday: a stop at Raffles Place, then the MRT to Bishan, which
    /// underground left only a fix at each end.
    @MainActor
    /// Yesterday as the record breaks: the night at home ends only as the next place begins
    /// (GPS woke on the way), and the walk on from there loses ten minutes partway.
    static func recordingGaps(in context: ModelContext) {
        let day = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        let woke = day.addingTimeInterval(11 * 3600 + 22 * 60)
        func place(_ name: String, _ lat: Double, _ lon: Double, _ arrival: Date, _ departure: Date?) {
            let stay = Stay(arrival: arrival, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
            stay.departure = departure
            stay.placeName = name
            stay.city = "Singapore"
            stay.country = "Singapore"
            stay.countryCode = "SG"
            stay.tagState = .tagged
            context.insert(stay)
        }
        place("Home", 1.3400, 103.7060, day.addingTimeInterval(-70 * 60), woke)
        place("Corner Shop", 1.3437, 103.7060, woke, woke.addingTimeInterval(3 * 60))
        func walk(from lat: Double, to end: Double, at start: Date, minutes: Double) {
            let steps = Int(minutes * 6)
            let points = (0...steps).map { step in
                TrackPoint(latitude: lat + (end - lat) * Double(step) / Double(steps), longitude: 103.7062, altitude: 0, speed: 1.3,
                           accuracy: 8, timestamp: start.addingTimeInterval(Double(step) * 10))
            }
            context.insert(TrackChunk(points: points, mode: .walking, tripID: nil))
        }
        let out = woke.addingTimeInterval(3 * 60)
        walk(from: 1.3438, to: 1.3500, at: out, minutes: 12)
        walk(from: 1.3560, to: 1.3610, at: out.addingTimeInterval(22 * 60), minutes: 10)
        place("Jurong Point", 1.3611, 103.7062, out.addingTimeInterval(33 * 60), out.addingTimeInterval(2 * 3600))
    }

    /// Yesterday, one evening at home recorded as two visits with a weak fix between them, the
    /// second with words of its own, then a walk to a shop.
    static func splitStay(in context: ModelContext) {
        let day = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        func at(_ hour: Double) -> Date { day.addingTimeInterval(hour * 3600) }
        func place(_ name: String, _ latitude: Double, _ arrival: Date, _ departure: Date, note: String? = nil) {
            let stay = Stay(arrival: arrival, coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: 103.7060))
            stay.departure = departure
            stay.placeName = name
            stay.city = "Singapore"
            stay.country = "Singapore"
            stay.countryCode = "SG"
            stay.tagState = .tagged
            stay.note = note
            context.insert(stay)
        }
        func walk(_ from: Double, _ to: Double, _ start: Date, _ end: Date) {
            let points = (0...40).map { step in
                TrackPoint(latitude: from + (to - from) * Double(step) / 40, longitude: 103.7060, altitude: 0, speed: 1, accuracy: 10,
                           timestamp: start.addingTimeInterval(end.timeIntervalSince(start) * Double(step) / 40))
            }
            context.insert(TrackChunk(points: points, mode: .walking, tripID: nil))
        }
        place("Home", 1.3400, at(9), at(12))
        walk(1.3400, 1.3412, at(12), at(12.1))
        place("Home", 1.3402, at(12.25), at(15), note: "午后下了一场雨")
        walk(1.3402, 1.3490, at(15), at(15.4))
        place("Corner Shop", 1.3490, at(15.4), at(17))
        try? context.save()
    }

    static func singaporeMetro(in context: ModelContext) {
        let day = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        let raffles = CLLocationCoordinate2D(latitude: 1.28393, longitude: 103.85143)
        let bishan = CLLocationCoordinate2D(latitude: 1.35092, longitude: 103.84826)
        let board = day.addingTimeInterval(9 * 3600), leave = board.addingTimeInterval(19 * 60)
        for (name, coordinate, arrival, departure) in [("Raffles Place", raffles, board.addingTimeInterval(-3600), board),
                                                       ("Bishan", bishan, leave, leave.addingTimeInterval(2 * 3600))] {
            let stay = Stay(arrival: arrival, coordinate: coordinate)
            stay.departure = departure
            stay.placeName = name
            stay.city = "Singapore"
            stay.country = "Singapore"
            stay.countryCode = "SG"
            stay.tagState = .tagged
            context.insert(stay)
        }
        let ends = [(raffles, board), (CLLocationCoordinate2D(latitude: 1.3005, longitude: 103.8455), board.addingTimeInterval(240)), (bishan, leave)]
        let points = ends.map { TrackPoint(latitude: $0.0.latitude, longitude: $0.0.longitude, altitude: 0, speed: 0, accuracy: 30, timestamp: $0.1) }
        context.insert(TrackChunk(points: points, mode: .subway, tripID: nil))

        // Later, Bishan to Marina Bay recorded in three pieces, with two stops at stations
        // that weren't visits: lay the first on its line, left at Marina Bay, to take in the rest.
        let marinaBay = CLLocationCoordinate2D(latitude: 1.2763, longitude: 103.8546)
        let toaPayoh = CLLocationCoordinate2D(latitude: 1.3327, longitude: 103.8474)
        let newton = CLLocationCoordinate2D(latitude: 1.3127, longitude: 103.8381)
        let away = leave.addingTimeInterval(2 * 3600)
        let pieces: [(CLLocationCoordinate2D, CLLocationCoordinate2D, TimeInterval, MovementMode)] = [
            (bishan, toaPayoh, 0, .subway), (toaPayoh, newton, 8 * 60, .automotive), (newton, marinaBay, 16 * 60, .automotive)]
        for (from, to, offset, mode) in pieces {
            let start = away.addingTimeInterval(offset)
            let fixes = [TrackPoint(latitude: from.latitude, longitude: from.longitude, altitude: 0, speed: 0, accuracy: 30, timestamp: start),
                         TrackPoint(latitude: to.latitude, longitude: to.longitude, altitude: 0, speed: 0, accuracy: 30, timestamp: start.addingTimeInterval(4 * 60))]
            context.insert(TrackChunk(points: fixes, mode: mode, tripID: nil))
        }
        for (name, coordinate, arrival, minutes) in [("Toa Payoh", toaPayoh, away.addingTimeInterval(4 * 60), 4.0),
                                                     ("Newton", newton, away.addingTimeInterval(12 * 60), 4.0),
                                                     ("Marina Bay", marinaBay, away.addingTimeInterval(20 * 60), 90.0)] {
            let stay = Stay(arrival: arrival, coordinate: coordinate)
            stay.departure = arrival.addingTimeInterval(minutes * 60)
            stay.placeName = name
            stay.city = "Singapore"
            stay.country = "Singapore"
            stay.countryCode = "SG"
            stay.tagState = .tagged
            context.insert(stay)
        }
        try? context.save()
    }

    /// This year lived in Singapore with journeys to three continents: eleven countries and
    /// regions, a change of planes in a twelfth, roads on record in five of them, and one place
    /// with only its country for a city. The year before was spent at home.
    static func yearAbroad(in context: ModelContext) {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: Date())
        func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Double) -> Date {
            (calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? Date()).addingTimeInterval(hour * 3600)
        }
        func stay(_ code: String, _ city: String, _ region: String?, _ lat: Double, _ lon: Double, from start: Date, to end: Date) {
            guard start < Date() else { return }
            let stay = Stay(arrival: start, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
            stay.departure = min(end, Date())
            (stay.city, stay.placeName, stay.region, stay.countryCode) = (CityName.readable(city, at: stay.location, in: code), city, region, code)
            stay.country = appLocale.regionName(code)
            stay.tagState = .tagged
            context.insert(stay)
        }
        // A loop of streets, so each place's roads have a shape.
        func road(_ lat: Double, _ lon: Double, _ size: Double, _ seed: Int, at start: Date, mode: MovementMode) {
            var generator = SeededNumbers(seed: UInt64(seed))
            var (y, x) = (lat, lon)
            var points: [TrackPoint] = []
            for step in 0..<60 {
                let along = Double.random(in: -1...1, using: &generator) * size
                if step.isMultiple(of: 2) { y += along } else { x += along }
                points.append(TrackPoint(latitude: y, longitude: x, altitude: 0, speed: 8, accuracy: 8, timestamp: start.addingTimeInterval(Double(step) * 60)))
            }
            context.insert(TrackChunk(points: points, mode: mode, tripID: nil))
        }
        func flight(_ a: (Double, Double), _ b: (Double, Double), at start: Date, hours: Double) {
            let points = (0...40).map { step in
                let t = Double(step) / 40
                return TrackPoint(latitude: a.0 + (b.0 - a.0) * t, longitude: a.1 + (b.1 - a.1) * t, altitude: 10_000, speed: 240,
                                  accuracy: 30, timestamp: start.addingTimeInterval(hours * 3600 * t))
            }
            context.insert(TrackChunk(points: points, mode: .flying, tripID: nil))
        }
        // With `-yearOnly CN` or `-yearOnly MY,TH`, only the journeys there; a year in China alone is lived in Shanghai.
        let only = UserDefaults.standard.string(forKey: "yearOnly").map { Set($0.split(separator: ",").map(String.init)) }
        let inChina = only == ["CN"]
        let home = inChina ? (31.215, 121.440) : (1.340, 103.706)
        func atHome(from start: Date, to end: Date) {
            if inChina { stay("CN", "上海", "中国上海", home.0, home.1, from: start, to: end) } else { stay("SG", "新加坡", "新加坡", home.0, home.1, from: start, to: end) }
        }
        // Provinces from the years before, one of them gone back to.
        for (month, city, region, lat, lon) in [(3, "北京", "中国北京", 39.90, 116.40), (4, "西安", "中国陕西西安", 34.34, 108.94), (5, "成都", "中国四川成都", 30.57, 104.07),
                                                (6, "昆明", "中国云南昆明", 25.04, 102.71), (7, "杭州", "中国浙江杭州", 30.27, 120.15)] {
            stay("CN", city, region, lat, lon, from: at(year - 1, month, 3, 9), to: at(year - 1, month, 6, 9))
        }
        atHome(from: at(year - 1, 9, 1, 9), to: at(year - 1, 12, 30, 9))
        // Month, day, then the cities in order with a day and a half in each.
        let journeys: [(Int, Int, [(String, String, String?, Double, Double)])] = [
            (1, 20, [("CN", "上海", "中国上海", 31.23, 121.47), ("CN", "苏州", "中国江苏苏州", 31.30, 120.58), ("CN", "南京", "中国江苏南京", 32.06, 118.80),
                     ("CN", "杭州", "中国浙江杭州", 30.27, 120.15), ("CN", "宁波", "中国浙江宁波", 29.87, 121.54), ("CN", "合肥", "中国安徽合肥", 31.82, 117.23)]),
            (3, 2, [("MY", "新山", nil, 1.49, 103.74), ("MY", "马六甲", nil, 2.19, 102.25), ("MY", "吉隆坡", nil, 3.14, 101.69), ("MY", "怡保", nil, 4.60, 101.08)]),
            (4, 6, [("DE", "法兰克福", nil, 50.11, 8.68), ("DE", "海德堡", nil, 49.40, 8.67), ("DE", "慕尼黑", nil, 48.14, 11.58),
                    ("AT", "萨尔茨堡", nil, 47.80, 13.05), ("AT", "因斯布鲁克", nil, 47.27, 11.39), ("CH", "苏黎世", nil, 47.38, 8.54),
                    ("CH", "卢塞恩", nil, 47.05, 8.31), ("CH", "因特拉肯", nil, 46.69, 7.86), ("CH", "日内瓦", nil, 46.20, 6.14),
                    ("FR", "里昂", nil, 45.76, 4.84), ("FR", "巴黎", nil, 48.86, 2.35), ("DE", "科隆", nil, 50.94, 6.96), ("DE", "柏林", nil, 52.52, 13.40)]),
            (6, 10, [("BR", "圣保罗", nil, -23.55, -46.63), ("BR", "里约热内卢", nil, -22.91, -43.17), ("BR", "伊瓜苏", nil, -25.55, -54.58)]),
            (8, 3, [("AU", "悉尼", nil, -33.87, 151.21), ("AU", "堪培拉", nil, -35.28, 149.13), ("AU", "墨尔本", nil, -37.81, 144.96)]),
            (9, 20, [("TH", "普吉", nil, 7.89, 98.39), ("TH", "Thailand", nil, 8.45, 99.1), ("TH", "Pak Phayun District", nil, 7.35, 100.32), ("TH", "合艾", nil, 7.01, 100.47)]),
            (11, 25, [("HK", "香港", "香港", 22.30, 114.17), ("CN", "深圳", "中国广东深圳", 22.54, 114.06), ("CN", "中山", "中国广东中山", 22.52, 113.39),
                      ("CN", "珠海", "中国广东珠海", 22.27, 113.58), ("CN", "广州", "中国广东广州", 23.13, 113.26)]),
        ]
        var back = at(year, 1, 1, 9)
        for (index, whole) in journeys.enumerated() {
            let journey = (whole.0, whole.1, whole.2.filter { only?.contains($0.0) ?? true })
            guard !journey.2.isEmpty else { continue }
            var arrival = at(year, journey.0, journey.1, 15)
            atHome(from: back, to: arrival.addingTimeInterval(-14 * 3600))
            for day in 1...6 { road(home.0, home.1, 0.012, index * 10 + day, at: back.addingTimeInterval(Double(day) * 86_400), mode: .cycling) }
            var last = home
            for (place, stop) in journey.2.enumerated() {
                // Out to Brazil by way of a change of planes in Santiago.
                if stop.1 == "圣保罗" {
                    stay("CL", "圣地亚哥", nil, -33.39, -70.79, from: arrival.addingTimeInterval(-5 * 3600), to: arrival.addingTimeInterval(-4.6 * 3600))
                }
                stay(stop.0, stop.1, stop.2, stop.3, stop.4, from: arrival, to: arrival.addingTimeInterval(30 * 3600))
                if place == 0 { flight(last, (stop.3, stop.4), at: arrival.addingTimeInterval(-10 * 3600), hours: 9) }
                if ["慕尼黑", "苏黎世", "悉尼", "上海", "吉隆坡", "里约热内卢"].contains(stop.1) {
                    for hour in [3.0, 8] { road(stop.3, stop.4, 0.015, index * 100 + place * 7 + Int(hour), at: arrival.addingTimeInterval(hour * 3600), mode: .automotive) }
                }
                last = (stop.3, stop.4)
                arrival = arrival.addingTimeInterval(36 * 3600)
            }
            back = arrival.addingTimeInterval(12 * 3600)
            flight(last, home, at: arrival.addingTimeInterval(-3 * 3600), hours: 12)
        }
        atHome(from: back, to: Date())
        // At home: to work and back, the shops and the park, the same streets again and again.
        let habits: [([(Double, Double)], Int)] = [
            ([(0, 0), (0, 0.012), (-0.010, 0.020), (-0.022, 0.024), (-0.030, 0.046)], 150), ([(0, 0), (0.006, 0.002), (0.008, 0.010)], 90),
            ([(0, 0), (0, 0.012), (0.012, 0.018), (0.020, 0.034)], 24), ([(0, 0), (-0.006, -0.004), (-0.012, 0.004), (-0.004, 0.008), (0, 0)], 40),
            ([(-0.030, 0.046), (-0.040, 0.050), (-0.044, 0.062)], 12)]
        var generator = SeededNumbers(seed: 7)
        for (corners, count) in habits {
            for time in 0..<count {
                let start = at(year, 1, 2, 8).addingTimeInterval(Double(time) / Double(count) * 340 * 86_400)
                guard start < Date() else { continue }
                let way = time.isMultiple(of: 2) ? corners : corners.reversed()
                var points: [TrackPoint] = []
                for (a, b) in zip(way, way.dropFirst()) {
                    for step in 0..<12 {
                        let t = Double(step) / 12
                        points.append(TrackPoint(latitude: home.0 + a.0 + (b.0 - a.0) * t + .random(in: -0.00005...0.00005, using: &generator),
                                                 longitude: home.1 + a.1 + (b.1 - a.1) * t + .random(in: -0.00005...0.00005, using: &generator),
                                                 altitude: 0, speed: 4, accuracy: 8, timestamp: start.addingTimeInterval(Double(points.count) * 30)))
                    }
                }
                context.insert(TrackChunk(points: points, mode: .cycling, tripID: nil))
            }
        }
        try? context.save()
    }

    /// Yesterday by every way there is: an hour going round a few streets on foot, then a run, a
    /// ride, a car, the metro, a ferry and a train, and at the end a long flight and a short walk.
    /// In place of what the sample day had.
    static func everyWay(in context: ModelContext) {
        let day = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date())) ?? Date()
        let next = day.addingTimeInterval(24 * 3600)
        try? context.delete(model: TrackChunk.self, where: #Predicate { $0.startDate < next && $0.endDate > day })
        try? context.delete(model: Stay.self, where: #Predicate { $0.arrival < next && $0.arrival >= day })
        var clock = day.addingTimeInterval(8 * 3600)
        // Launched with "48.86,2.35" after -everyWay: from there instead.
        let arguments = ProcessInfo.processInfo.arguments
        let place = arguments.firstIndex(of: "-everyWay").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1].split(separator: ",").compactMap { Double($0) } : nil } ?? []
        var here = place.count == 2 ? (place[0], place[1]) : (1.3010, 103.8380)
        func go(_ corners: [(Double, Double)], minutes: Double, _ mode: MovementMode) {
            let stops = [here] + corners.map { (here.0 + $0.0, here.1 + $0.1) }
            let steps = 24
            var points: [TrackPoint] = []
            for (index, pair) in zip(stops, stops.dropFirst()).enumerated() {
                for step in 0..<steps {
                    let t = Double(step) / Double(steps)
                    points.append(TrackPoint(latitude: pair.0.0 + (pair.1.0 - pair.0.0) * t, longitude: pair.0.1 + (pair.1.1 - pair.0.1) * t, altitude: 0, speed: 1, accuracy: 8,
                                             timestamp: clock.addingTimeInterval(minutes * 60 * (Double(index) + t) / Double(corners.count))))
                }
            }
            clock.addTimeInterval(minutes * 60)
            here = stops.last!
            points.append(TrackPoint(latitude: here.0, longitude: here.1, altitude: 0, speed: 1, accuracy: 8, timestamp: clock))
            context.insert(TrackChunk(points: points, mode: mode, tripID: nil))
        }
        let block = [(0.0, 0.002), (0.002, 0.002), (0.002, 0.0), (0.004, 0.0), (0.004, 0.003), (0.001, 0.003), (0.001, -0.001), (0.0, 0.0)]
        go(block, minutes: 60, .walking)
        go([(0.004, 0.0), (0.004, 0.006)], minutes: 10, .running)
        go([(0.008, 0.004), (0.006, 0.016)], minutes: 20, .cycling)
        go([(0.02, -0.01), (0.05, 0.02)], minutes: 25, .automotive)
        go([(-0.03, 0.01), (-0.07, -0.02)], minutes: 25, .subway)
        go([(-0.02, 0.03), (-0.01, 0.08)], minutes: 40, .boat)
        go([(0.06, 0.0), (0.2, -0.1)], minutes: 60, .train)
        go([(6, -1), (48, -92)], minutes: 11 * 60, .flying)
        go([(0.002, 0.003), (0.004, 0.001)], minutes: 15, .walking)
        try? context.save()
    }

    private struct SeededNumbers: RandomNumberGenerator {
        private var state: UInt64
        init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
        mutating func next() -> UInt64 {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return state
        }
    }

    /// Made-up travels over the last few years, a few days in each of many cities around the
    /// world, as if found from photos: enough countries and cities to fill the rows on Places.
    /// Added once, on top of whatever is there.
    @MainActor
    static func worldTravels(in context: ModelContext) {
        let marker = "FR"
        let existing = (try? context.fetchCount(FetchDescriptor<Stay>(predicate: #Predicate { $0.countryCode == marker }))) ?? 0
        guard existing == 0 else { return }
        // Country, city, region, latitude, longitude, days.
        let cities: [(String, String, String, Double, Double, Int)] = [
            ("CN", "成都", "中国四川成都", 30.66, 104.06, 4), ("CN", "西安", "中国陕西西安", 34.34, 108.94, 3),
            ("CN", "厦门", "中国福建厦门", 24.48, 118.09, 3), ("CN", "昆明", "中国云南昆明", 25.04, 102.71, 2),
            ("CN", "大理", "中国云南大理", 25.61, 100.27, 3), ("CN", "广州", "中国广东广州", 23.13, 113.26, 2),
            ("CN", "重庆", "中国重庆", 29.56, 106.55, 3), ("CN", "青岛", "中国山东青岛", 36.07, 120.38, 2),
            ("HK", "香港", "香港", 22.30, 114.17, 3), ("TW", "台北", "台湾台北", 25.03, 121.56, 4),
            ("KR", "首尔", "首尔", 37.57, 126.98, 4), ("KR", "釜山", "釜山", 35.18, 129.08, 2),
            ("TH", "曼谷", "Bangkok", 13.75, 100.50, 4), ("TH", "清迈", "Chiang Mai", 18.79, 98.98, 3),
            ("SG", "新加坡", "Singapore", 1.29, 103.85, 3), ("MY", "吉隆坡", "Kuala Lumpur", 3.14, 101.69, 2),
            ("VN", "河内", "Hà Nội", 21.03, 105.85, 3), ("ID", "巴厘岛", "Bali", -8.65, 115.22, 5),
            ("FR", "巴黎", "Paris", 48.86, 2.35, 5), ("IT", "罗马", "Roma", 41.90, 12.50, 3),
            ("IT", "佛罗伦萨", "Firenze", 43.77, 11.26, 2), ("ES", "巴塞罗那", "Barcelona", 41.39, 2.17, 3),
            ("GB", "伦敦", "London", 51.51, -0.13, 4), ("CH", "因特拉肯", "Interlaken", 46.69, 7.86, 2),
            ("US", "旧金山", "San Francisco, CA", 37.77, -122.42, 4), ("US", "纽约", "New York, NY", 40.71, -74.01, 5),
            ("AU", "悉尼", "Sydney NSW", -33.87, 151.21, 4), ("NZ", "皇后镇", "Queenstown", -45.03, 168.66, 3),
        ]
        var generator = SystemRandomNumberGenerator()
        let calendar = Calendar.current
        // From about two months back, a trip every few weeks going back in time.
        var start = calendar.date(byAdding: .day, value: -60, to: calendar.startOfDay(for: Date())) ?? Date()
        for city in cities {
            for day in 0..<city.5 {
                guard let date = calendar.date(byAdding: .day, value: day, to: start) else { continue }
                for visit in 0..<3 {
                    let arrival = date.addingTimeInterval(Double(9 + visit * 4) * 3600 + Double.random(in: 0...1800, using: &generator))
                    let coordinate = CLLocationCoordinate2D(latitude: city.3 + Double.random(in: -0.04...0.04, using: &generator),
                                                            longitude: city.4 + Double.random(in: -0.04...0.04, using: &generator))
                    let stay = Stay(arrival: arrival, coordinate: coordinate)
                    stay.departure = arrival.addingTimeInterval(Double.random(in: 1800...7200, using: &generator))
                    stay.sourceRaw = PhotoFootprints.source
                    stay.countryCode = city.0
                    stay.country = city.0
                    stay.city = city.1
                    stay.region = city.2
                    stay.tagState = .tagged
                    context.insert(stay)
                }
            }
            start = calendar.date(byAdding: .day, value: -(city.5 + 18), to: start) ?? start
        }
        try? context.save()
    }
}

extension DemoData {
    /// Thousands of named photo visits over ten years and dozens of cities, like a big library
    /// after import, for checking the app stays smooth.
    @MainActor
    static func photoStress(in context: ModelContext, count: Int = 3500) {
        let cities: [(String, String, String, Double, Double)] = [
            ("CN", "上海", "中国上海", 31.23, 121.47), ("CN", "杭州", "中国浙江杭州", 30.27, 120.15),
            ("CN", "北京", "中国北京", 39.90, 116.40), ("CN", "成都", "中国四川成都", 30.66, 104.06),
            ("CN", "西安", "中国陕西西安", 34.34, 108.94), ("CN", "广州", "中国广东广州", 23.13, 113.26),
            ("CN", "厦门", "中国福建厦门", 24.48, 118.09), ("CN", "昆明", "中国云南昆明", 25.04, 102.71),
            ("JP", "東京", "東京都", 35.68, 139.76), ("JP", "京都", "京都府京都市", 35.01, 135.77),
            ("TH", "Bangkok", "Bangkok", 13.75, 100.50), ("FR", "Paris", "Paris", 48.86, 2.35),
            ("US", "San Francisco", "San Francisco, CA", 37.77, -122.42), ("SG", "Singapore", "Singapore", 1.29, 103.85),
        ]
        var generator = SystemRandomNumberGenerator()
        let now = Date()
        for i in 0..<count {
            let city = cities[Int.random(in: 0..<cities.count, using: &generator)]
            let lat = city.3 + Double.random(in: -0.15...0.15, using: &generator)
            let lon = city.4 + Double.random(in: -0.15...0.15, using: &generator)
            let arrival = now.addingTimeInterval(-Double(i) * 52_000 - Double.random(in: 0...20_000, using: &generator))
            let stay = Stay(arrival: arrival, coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon))
            stay.departure = arrival.addingTimeInterval(Double.random(in: 300...7200, using: &generator))
            stay.sourceRaw = PhotoFootprints.source
            stay.countryCode = city.0
            stay.country = city.0
            stay.city = city.1
            stay.region = city.2
            stay.tagState = .tagged
            context.insert(stay)
        }
        try? context.save()
    }

    /// Everyday recording for `days` days before the sample's own month: four places a day, and
    /// the ways between them in chunks of the size the recorder saves.
    static func trackStress(in context: ModelContext, days: Int = 180) {
        let today = Calendar.current.startOfDay(for: Date())
        let places = [(31.2230, 121.4450, "静安公寓"), (31.2990, 121.5030, "复旦大学邯郸校区"), (31.2400, 121.4900, "外滩"), (31.2100, 121.4000, "天山公园")]
        for back in 29..<(29 + days) {
            let day = today.addingTimeInterval(-Double(back) * 86_400)
            for (index, place) in places.enumerated() {
                let arrival = day.addingTimeInterval((7 + Double(index) * 4) * 3600)
                let stay = Stay(arrival: arrival, coordinate: CLLocationCoordinate2D(latitude: place.0, longitude: place.1))
                stay.departure = arrival.addingTimeInterval(3 * 3600)
                stay.placeName = place.2
                (stay.city, stay.region, stay.country, stay.countryCode) = ("上海", "中国上海", "中国", "CN")
                stay.tagState = .tagged
                context.insert(stay)
                let next = places[(index + 1) % places.count], left = arrival.addingTimeInterval(3 * 3600)
                for part in 0..<4 {
                    let points = (0...200).map { step -> TrackPoint in
                        let along = (Double(part) + Double(step) / 200) / 4
                        let wobble = sin(Double(step + part * 200 + back) * 0.7) * 0.0004
                        return TrackPoint(latitude: place.0 + (next.0 - place.0) * along + wobble, longitude: place.1 + (next.1 - place.1) * along - wobble,
                                          altitude: 5, speed: 5, accuracy: 8, timestamp: left.addingTimeInterval(along * 3000))
                    }
                    context.insert(TrackChunk(points: points, mode: index % 2 == 0 ? .automotive : .cycling, tripID: nil))
                }
            }
        }
        let start = today.addingTimeInterval(-40 * 86_400 + 5 * 3600)
        DrawnRoute.add(DrawnRoute.straight(from: CLLocationCoordinate2D(latitude: 31.21, longitude: 121.40), to: CLLocationCoordinate2D(latitude: 31.22, longitude: 121.44)),
                       start: start, end: start.addingTimeInterval(1800), mode: .walking, in: context)
        try? context.save()
    }

    /// Three made-up days along a shore, saved the way earlier versions imported a GPX file:
    /// as one line, with the fixes from a far tower and the joins between days left in, and
    /// no places. For trying "整理轨迹".
    static func driftedImport(in context: ModelContext) {
        let firstDay = Calendar.current.startOfDay(for: Date()).addingTimeInterval(-70 * 86_400 + 9 * 3_600)
        var line: [TrackPoint] = []
        for day in 0..<3 {
            // Each day starts from a different town, a few kilometres up the coast.
            let lat = 24.44 + Double(day) * 0.05, lon = 118.10 + Double(day) * 0.04
            var seconds = Double(day) * 86_400
            for step in 0..<240 {
                // An hour over lunch, when the recorder wrote nothing.
                if step == 120 { seconds += 3_600 }
                let along = Double(step) * 12
                line.append(TrackPoint(latitude: lat + along / 111_320, longitude: lon + sin(along / 500) * 0.002, altitude: 0,
                                       speed: 0, accuracy: 10, timestamp: firstDay.addingTimeInterval(seconds)))
                // Every so often the phone took a tower out at sea for where it was.
                if step % 17 == 9 {
                    line.append(TrackPoint(latitude: lat - 0.012, longitude: lon + 0.02 + Double(step % 5) * 0.002, altitude: 0,
                                           speed: 0, accuracy: 10, timestamp: firstDay.addingTimeInterval(seconds + 5)))
                }
                seconds += 10
            }
        }
        for start in stride(from: 0, to: line.count, by: 400) {
            let slice = Array(line[max(0, start - 1)..<min(start + 400, line.count)])
            context.insert(TrackChunk(points: slice, mode: .walking, tripID: nil))
        }
        try? context.save()
    }
}

/// The sample photos, drawn with Core Graphics alone. Drawing them through UIKit while the app
/// is still starting left the window on the system blue instead of the amber accent.
enum SamplePhoto {
    static let skies: [(CGColor, CGColor)] = [
        (rgb(0.19, 0.69, 0.78), rgb(0.35, 0.34, 0.84)), (rgb(1.0, 0.58, 0.0), rgb(1.0, 0.18, 0.33)),
        (rgb(0.0, 0.78, 0.75), rgb(0.0, 0.48, 1.0)), (rgb(1.0, 0.8, 0.0), rgb(1.0, 0.23, 0.19)),
        (rgb(0.69, 0.32, 0.87), rgb(0.0, 0.48, 1.0)), (rgb(0.2, 0.78, 0.35), rgb(0.19, 0.69, 0.78)),
    ]

    static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    static func colour(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) -> CGColor {
        let h = (hue.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1) * 6
        let c = brightness * saturation, x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)), m = brightness - c
        let (r, g, b): (CGFloat, CGFloat, CGFloat) = switch Int(h) {
        case 0: (c, x, 0)
        case 1: (x, c, 0)
        case 2: (0, c, x)
        case 3: (0, x, c)
        case 4: (x, 0, c)
        default: (c, 0, x)
        }
        return rgb(r + m, g + m, b + m)
    }

    /// A sky from one colour to the other, a pale sun and a darker strip of ground; `sun` and
    /// `ground` measured from the top.
    static func jpeg(size: CGSize, from: CGColor, to: CGColor, diagonal: Bool,
                     sun: CGRect, sunAlpha: CGFloat, ground: CGFloat, groundAlpha: CGFloat) -> Data? {
        let width = Int(size.width), height = Int(size.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let gradient = CGGradient(colorsSpace: space, colors: [from, to] as CFArray, locations: [0, 1]) else { return nil }
        // Draw with the origin at the top, as the measurements are.
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: diagonal ? size.width : 0, y: size.height), options: [])
        context.setFillColor(rgb(1, 1, 1, sunAlpha))
        context.fillEllipse(in: sun)
        context.setFillColor(rgb(0, 0, 0, groundAlpha))
        context.fill(CGRect(x: 0, y: size.height * ground, width: size.width, height: size.height * (1 - ground)))
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
#endif
