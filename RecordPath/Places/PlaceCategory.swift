import SwiftUI
import MapKit
import CoreLocation

/// A friendly grouping of MapKit's point-of-interest categories, used for icons and colors.
enum PlaceCategory: Equatable {
    case home, school, work
    case food, cafe, nightlife, shopping
    case landmark, museum, park, nature, entertainment, sports
    case transport, airport, hotel, health, other

    init(rawValue: String?) {
        guard let rawValue else { self = .other; return }
        switch rawValue {
        case "home": self = .home
        case "school": self = .school
        case "work": self = .work
        case "mall": self = .shopping
        case "restaurant": self = .food
        case "cafe": self = .cafe
        case "bar": self = .nightlife
        case "park": self = .park
        case "museum": self = .museum
        case "fun": self = .entertainment
        case "gym": self = .sports
        case "hotel": self = .hotel
        case "hospital": self = .health
        case "station": self = .transport
        default: self = PlaceCategory(MKPointOfInterestCategory(rawValue: rawValue))
        }
    }

    /// Types the person chose by hand. They are kept as they are, on every visit nearby,
    /// rather than looked up again.
    static let chosenRawValues: Set<String> = Set(["home", "school", "work"] + keptByTypeRawValues)

    /// Chosen types that say what a place is but not whose: the place keeps its own name, and
    /// a visit nearby is found by the type alone.
    static let keptByTypeRawValues = ["mall", "restaurant", "cafe", "bar", "park", "museum", "fun", "gym", "hotel", "hospital", "station"]

    init(_ category: MKPointOfInterestCategory) {
        switch category {
        case .restaurant, .bakery, .foodMarket, .brewery, .winery, .distillery: self = .food
        case .cafe: self = .cafe
        case .nightlife: self = .nightlife
        case .store: self = .shopping
        case .landmark, .castle, .fortress, .nationalMonument: self = .landmark
        case .museum, .library, .planetarium: self = .museum
        case .park, .amusementPark, .zoo, .aquarium: self = .park
        case .nationalPark, .beach, .campground, .hiking: self = .nature
        case .theater, .movieTheater, .musicVenue, .fairground, .stadium: self = .entertainment
        case .fitnessCenter, .golf, .skiing, .swimming, .tennis, .soccer, .basketball: self = .sports
        case .publicTransport, .parking, .gasStation, .evCharger, .marina: self = .transport
        case .airport: self = .airport
        case .hotel: self = .hotel
        case .hospital, .pharmacy: self = .health
        case .school, .university: self = .school
        default: self = .other
        }
    }

    /// Categories that count as "知名景点" when the user stays near them.
    static let landmarkCategories: [MKPointOfInterestCategory] = [
        .landmark, .castle, .fortress, .nationalMonument, .museum, .nationalPark, .park,
        .amusementPark, .zoo, .aquarium, .beach, .stadium, .theater, .planetarium,
    ]

    /// Whether a search result is a sight worth calling a landmark. Scenic viewpoints only
    /// have a category constant from iOS 27, so they are matched by raw value.
    static func isSight(_ category: MKPointOfInterestCategory?) -> Bool {
        guard let category else { return false }
        return landmarkCategories.contains(category) || category.rawValue == "MKPOICategoryScenicView"
    }

    /// A sight's map point is one spot: a statue or a museum is right there, but a park, a lake
    /// or an old town spreads far around its point, so those reach further.
    static let sightRadius: CLLocationDistance = 50
    static let largeSightRadius: CLLocationDistance = 300

    /// Kinds of sight that are a whole area rather than a building.
    static let largeSightCategories: Set<MKPointOfInterestCategory> = [
        .nationalPark, .park, .amusementPark, .zoo, .beach, .stadium,
    ]

    /// Words in a sight's name that say it is an area: "西湖", "颐和园", "故宫", "乌镇古镇".
    /// Many big sights in mainland China are filed only as a landmark, so the name decides.
    static let largeSightWords = [
        "景区", "景區", "风景", "風景", "公园", "公園", "园", "園", "湖", "山", "岛", "島",
        "古镇", "古鎮", "古城", "森林", "湿地", "濕地", "宫", "宮", "庭園",
        "park", "garden", "lake", "island", "mountain", "forest", "old town",
    ]

    static func isLargeSight(category: MKPointOfInterestCategory?, name: String?) -> Bool {
        if let category, largeSightCategories.contains(category) { return true }
        guard let name = name?.lowercased() else { return false }
        return largeSightWords.contains { name.contains($0) }
    }

    /// How far from a sight's map point a stay still counts as being there.
    static func reach(category: MKPointOfInterestCategory?, name: String?) -> CLLocationDistance {
        isLargeSight(category: category, name: name) ? largeSightRadius : sightRadius
    }

    /// Distance plus a handicap by how "famous" a kind of place is, for choosing among
    /// several points of interest around one spot.
    static func rankingScore(_ category: MKPointOfInterestCategory?, distance: CLLocationDistance) -> Double {
        let handicap: Double
        switch category {
        case .landmark, .nationalMonument, .castle, .fortress: handicap = 0
        case .museum, .nationalPark, .zoo, .aquarium, .planetarium, .stadium, .theater: handicap = 60
        case .park, .beach: handicap = 90
        case .amusementPark: handicap = 150
        default: handicap = 120
        }
        return distance + handicap
    }

    /// Small facilities that are never what someone means by "where I was".
    static let utilityCategories: Set<MKPointOfInterestCategory> = [
        .atm, .parking, .evCharger, .gasStation, .mailbox, .restroom,
    ]

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .school: "graduationcap.fill"
        case .work: "briefcase.fill"
        case .food: "fork.knife"
        case .cafe: "cup.and.saucer.fill"
        case .nightlife: "wineglass.fill"
        case .shopping: "bag.fill"
        case .landmark: "binoculars.fill"
        case .museum: "building.columns.fill"
        case .park: "tree.fill"
        case .nature: "mountain.2.fill"
        case .entertainment: "theatermasks.fill"
        case .sports: "dumbbell.fill"
        case .transport: "tram.fill"
        case .airport: "airplane"
        case .hotel: "bed.double.fill"
        case .health: "cross.fill"
        case .other: "mappin"
        }
    }

    /// The kind of place in a word, over its name on the timeline. Nil when it says nothing.
    var label: String? {
        switch self {
        case .home: String(localized: "家", bundle: .appLanguage)
        case .school: String(localized: "学校", bundle: .appLanguage)
        case .work: String(localized: "公司", bundle: .appLanguage)
        case .food: String(localized: "餐厅", bundle: .appLanguage)
        case .cafe: String(localized: "category.cafe", defaultValue: "咖啡", bundle: .appLanguage)
        case .nightlife: String(localized: "category.nightlife", defaultValue: "夜生活", bundle: .appLanguage)
        case .shopping: String(localized: "category.shopping", defaultValue: "购物", bundle: .appLanguage)
        case .landmark: String(localized: "place.kind.sight", defaultValue: "景点", bundle: .appLanguage)
        case .museum: String(localized: "category.museum", defaultValue: "博物馆", bundle: .appLanguage)
        case .park: String(localized: "category.park", defaultValue: "公园", bundle: .appLanguage)
        case .nature: String(localized: "category.nature", defaultValue: "户外", bundle: .appLanguage)
        case .entertainment: String(localized: "category.entertainment", defaultValue: "娱乐", bundle: .appLanguage)
        case .sports: String(localized: "category.sports", defaultValue: "运动", bundle: .appLanguage)
        case .transport: String(localized: "category.transport", defaultValue: "交通", bundle: .appLanguage)
        case .airport: String(localized: "category.airport", defaultValue: "机场", bundle: .appLanguage)
        case .hotel: String(localized: "category.hotel", defaultValue: "住宿", bundle: .appLanguage)
        case .health: String(localized: "category.health", defaultValue: "医疗", bundle: .appLanguage)
        case .other: nil
        }
    }

    var tint: Color {
        switch self {
        case .home: .blue
        case .school, .work: .indigo
        case .food: .orange
        case .cafe: .brown
        case .nightlife: .purple
        case .shopping: .pink
        case .landmark, .museum: .yellow
        case .park, .nature: .green
        case .entertainment: .purple
        case .sports: .mint
        case .transport, .airport: .teal
        case .hotel: .cyan
        case .health: .red
        case .other: .gray
        }
    }
}
