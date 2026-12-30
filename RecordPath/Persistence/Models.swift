import Foundation
import SwiftData
import CoreLocation

// CloudKit-backed SwiftData rules: every attribute has a default or is optional,
// no unique constraints, and every relationship is optional with an inverse.

/// An immutable slice of recorded movement. Points are packed into one blob so a day
/// of all-day tracking is a few dozen CloudKit records instead of thousands.
@Model
final class TrackChunk {
    // A day's page asks for the tracks around it. Their points sit in the same table, so
    // without an index every such question read years of routes off the disk.
    #Index<TrackChunk>([\.startDate, \.endDate], [\.endDate], [\.tripID])

    var startDate: Date = Date.distantPast
    var endDate: Date = Date.distantPast
    var distance: Double = 0
    /// The modifier is there for the indexes alone: a store made before them only gets them
    /// when the model says it has changed.
    @Attribute(hashModifier: "indexed") var pointCount: Int = 0
    var minLatitude: Double = 0
    var maxLatitude: Double = 0
    var minLongitude: Double = 0
    var maxLongitude: Double = 0
    var modeRaw: String = MovementMode.unknown.rawValue
    /// Set while a trip was recording, so trip tracks can be told apart from all-day ones.
    var tripID: UUID?
    @Attribute(.externalStorage) var pointsData: Data?

    init(points: [TrackPoint], mode: MovementMode, tripID: UUID?) {
        self.modeRaw = mode.rawValue
        self.tripID = tripID
        take(points)
    }

    /// Its way from now on, with everything told from it.
    func take(_ points: [TrackPoint]) {
        startDate = points.first?.timestamp ?? Date()
        endDate = points.last?.timestamp ?? Date()
        pointCount = points.count
        distance = TrackPoint.distance(of: points)
        minLatitude = points.map(\.latitude).min() ?? 0
        maxLatitude = points.map(\.latitude).max() ?? 0
        minLongitude = points.map(\.longitude).min() ?? 0
        maxLongitude = points.map(\.longitude).max() ?? 0
        pointsData = TrackCodec.encode(points)
    }

    var mode: MovementMode { MovementMode(rawValue: modeRaw) ?? .unknown }

    var points: [TrackPoint] {
        guard let pointsData else { return [] }
        return TrackCodec.decode(pointsData)
    }
}

/// A place the user stayed at for a while: home, school, a café, a landmark.
@Model
final class Stay {
    #Index<Stay>([\.arrival, \.departure])

    var id: UUID = UUID()
    var arrival: Date = Date.distantPast
    /// nil while the user is still there.
    var departure: Date?
    var latitude: Double = 0
    var longitude: Double = 0
    /// As on a track: so a store made before the index gets it.
    @Attribute(hashModifier: "indexed") var sampleCount: Int = 0

    var placeName: String?
    var categoryRaw: String?
    var street: String?
    var city: String?
    var region: String?
    var country: String?
    var countryCode: String?
    var isLandmark: Bool = false
    var tagStateRaw: Int = TagState.pending.rawValue

    /// What the user called this place ("家", "学校"); wins over everything else.
    var customName: String?
    /// The words of a post about this visit.
    var note: String?
    /// Where this visit came from: nil when recorded, "photos" when found in the photo library,
    /// "tracks" when read off an imported track, "manual" when put in by hand.
    var sourceRaw: String?
    /// The place's own time zone ("Asia/Tokyo"), so its times read as they were there.
    var timeZoneID: String?
    /// Photos posted for this visit.
    @Relationship(deleteRule: .cascade, inverse: \TripPhoto.stay) var photos: [TripPhoto]? = []

    init(arrival: Date, coordinate: CLLocationCoordinate2D) {
        self.arrival = arrival
        self.latitude = coordinate.latitude
        self.longitude = coordinate.longitude
        self.sampleCount = 1
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }

    var tagState: TagState {
        get { TagState(rawValue: tagStateRaw) ?? .pending }
        set { tagStateRaw = newValue.rawValue }
    }

    var displayName: String {
        // A place abroad that Apple had no name for (common from inside mainland China) is
        // still somewhere: its country, rather than "unknown".
        customName ?? placeName ?? street ?? city ?? country ?? String(localized: "未知地点", bundle: .appLanguage)
    }

    var subtitle: String? {
        let parts = [city, country].compactMap { $0 }.removingDuplicates()
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var duration: TimeInterval { (departure ?? Date()).timeIntervalSince(arrival) }

    /// The place's time zone when its clock differs from this device's at the time of the
    /// visit; nil when they read the same.
    var localTimeZone: TimeZone? {
        guard let zone = timeZoneID.flatMap(TimeZone.init(identifier:)),
              zone.secondsFromGMT(for: arrival) != TimeZone.current.secondsFromGMT(for: arrival) else { return nil }
        return zone
    }

    var category: PlaceCategory { PlaceCategory(rawValue: categoryRaw) }
    var isFromPhotos: Bool { sourceRaw == PhotoFootprints.source }
    /// Known from a photo or put in by hand rather than recorded: a place you've been, but
    /// no sign of where you are now or of how you got from one place to the next.
    var isRecalled: Bool { isFromPhotos || sourceRaw == ManualVisit.source }
    /// Came in with many others at once, from photos or an imported track, rather than being
    /// recorded: named by its city alone, taking it from a named place close by when there is one.
    var cameInBulk: Bool { sourceRaw != nil }
}

enum TagState: Int {
    case pending = 0, tagged = 1, failed = 2
}

/// Either a trip ("日本 7 日"), days of travel gathered from all-day recording, or a recording
/// ("徒步 · 10月25日"), one activity recorded on its own at higher precision. Its track is every
/// chunk inside its time range.
@Model
final class Trip {
    var id: UUID = UUID()
    var title: String = ""
    var startDate: Date = Date()
    var endDate: Date?
    var notes: String = ""
    var coverEmoji: String = "🧭"
    /// Set for a recording (hiking, running…); nil for a trip.
    var activityRaw: String?
    @Relationship(deleteRule: .cascade, inverse: \TripPhoto.trip) var photos: [TripPhoto]? = []

    init(title: String, startDate: Date = Date()) {
        self.title = title
        self.startDate = startDate
    }

    var isActive: Bool { endDate == nil }
    var activity: ActivityType? { activityRaw.flatMap(ActivityType.init(rawValue:)) }
    var isRecording: Bool { activityRaw != nil }
    var interval: DateInterval { DateInterval(start: startDate, end: max(endDate ?? Date(), startDate)) }

    /// "2026年10月5日" for one day, "2026年9月22日至25日" for several. A trip ending exactly at
    /// midnight doesn't count the next day.
    var dateRangeText: String { Self.rangeText(interval) }

    static func rangeText(_ interval: DateInterval) -> String {
        let calendar = Calendar.current
        let lastMoment = max(interval.start, interval.end.addingTimeInterval(-1))
        if calendar.isDate(interval.start, inSameDayAs: lastMoment) {
            return interval.start.formatted(.dateTime.year().month().day().locale(appLocale))
        }
        return (interval.start..<lastMoment).formatted(.interval.year().month().day().locale(appLocale))
    }
}

@Model
final class TripPhoto {
    var id: UUID = UUID()
    @Attribute(.externalStorage) var imageData: Data?
    var takenAt: Date = Date()
    var latitude: Double?
    var longitude: Double?
    var caption: String?
    var trip: Trip?
    /// The place visit it was posted for, if any.
    var stay: Stay?

    init(imageData: Data, takenAt: Date, coordinate: CLLocationCoordinate2D?) {
        self.imageData = imageData
        self.takenAt = takenAt
        self.latitude = coordinate?.latitude
        self.longitude = coordinate?.longitude
    }
}

/// New ways go at the end: the route atlas's cache stores a way by its place in this list.
enum MovementMode: String, CaseIterable {
    case walking, running, cycling, automotive, subway, train, flying, unknown, boat

    var title: String {
        switch self {
        case .walking: String(localized: "步行", bundle: .appLanguage)
        case .running: String(localized: "跑步", bundle: .appLanguage)
        case .cycling: String(localized: "骑行", bundle: .appLanguage)
        case .automotive: String(localized: "乘车", bundle: .appLanguage)
        case .subway: String(localized: "地铁", bundle: .appLanguage)
        case .train: String(localized: "火车", bundle: .appLanguage)
        case .boat: String(localized: "乘船", bundle: .appLanguage)
        case .flying: String(localized: "飞行", bundle: .appLanguage)
        case .unknown: String(localized: "移动", bundle: .appLanguage)
        }
    }

    /// The ways a person can pick, in the order they're offered.
    static let choosable: [MovementMode] = [.walking, .running, .cycling, .automotive, .subway, .train, .boat, .flying]

    var symbol: String {
        switch self {
        case .walking: "figure.walk"
        case .running: "figure.run"
        case .cycling: "bicycle"
        case .automotive: "car.fill"
        case .subway: "tram.fill.tunnel"
        case .train: "lightrail.fill"
        case .boat: "ferry.fill"
        case .flying: "airplane"
        case .unknown: "location.north.line.fill"
        }
    }
}

extension Array where Element: Hashable {
    func removingDuplicates() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
