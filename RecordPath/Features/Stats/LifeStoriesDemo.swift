#if DEBUG
import Foundation
import SwiftData
import CoreLocation

extension DemoData {
    /// Launched with -demoYears: a year before this one lived in Hangzhou, and a library in
    /// Shanghai gone to every few weeks until late summer, so the stats page's stories of
    /// everyday life have two years and a place not been to lately. Coordinates are WGS-84.
    static func earlierYears(in context: ModelContext) {
        let marker = "西溪园区"
        let existing = (try? context.fetchCount(FetchDescriptor<Stay>(predicate: #Predicate { $0.placeName == marker }))) ?? 0
        guard existing == 0 else { return }
        let calendar = Calendar.current
        let year = calendar.component(.year, from: Date()) - 1
        typealias Spot = (name: String, latitude: Double, longitude: Double, city: String, region: String)
        let home: Spot = ("文二西路公寓", 30.2803, 120.1150, "杭州", "浙江")
        let office: Spot = ("西溪园区", 30.2786, 120.0254, "杭州", "浙江")
        let lake: Spot = ("西湖", 30.2425, 120.1435, "杭州", "浙江")
        let library: Spot = ("上海图书馆", 31.2055, 121.4340, "上海", "上海")

        func add(_ spot: Spot, from: Date, hours: Double) {
            let stay = Stay(arrival: from, coordinate: CLLocationCoordinate2D(latitude: spot.latitude, longitude: spot.longitude))
            stay.departure = from.addingTimeInterval(hours * 3600)
            stay.placeName = spot.name
            stay.city = spot.city
            stay.region = spot.region
            stay.country = "中国"
            stay.countryCode = "CN"
            stay.tagState = .tagged
            context.insert(stay)
        }

        // Eighteen weeks of Hangzhou, a working day each: home, the office, home again; and
        // every third one a Saturday at the lake.
        for week in 0..<18 {
            guard let day = calendar.date(from: DateComponents(year: year, month: 3, day: 2 + week * 14 % 280)) else { continue }
            add(home, from: day, hours: 8.5)
            add(office, from: day.addingTimeInterval(9.2 * 3600), hours: 9)
            add(home, from: day.addingTimeInterval(18.8 * 3600), hours: 13)
            if week % 3 == 0, let saturday = calendar.date(byAdding: .day, value: 4, to: day) {
                add(lake, from: saturday.addingTimeInterval(10 * 3600), hours: 3)
            }
        }

        // The library, every few weeks from early in the year until about four months ago.
        let today = calendar.startOfDay(for: Date())
        for visit in 0..<8 {
            guard let day = calendar.date(byAdding: .day, value: -(120 + visit * 20), to: today) else { continue }
            add(library, from: day.addingTimeInterval(14 * 3600), hours: 2.5)
        }
        try? context.save()
    }
}
#endif
