import Foundation

/// What the Home Screen widgets show, written by the app into the App Group: the counts,
/// today's figures, and pictures the app has drawn (a widget can't hold a live map).
struct WidgetSnapshot: Codable, Equatable {
    enum Picture: String, CaseIterable {
        /// The whole world, China, where the footprints are, the globe turned to them, and
        /// today's route. Each is drawn on nothing, to lie on the widget's own sky.
        case world, china, footprint, globe, today
    }

    var generatedAt = Date()
    /// AppLanguage raw value, so the widgets speak the language chosen in the app.
    var language = "system"
    var countries = 0
    var cities = 0
    var sights = 0
    var days = 0
    var countryTotal = 243
    var chinaProvinces = 0
    var chinaCities = 0
    var chinaCityTotal = 361
    /// Everything travelled, in metres.
    var distance = 0.0
    /// The part of it on the ground in China.
    var chinaDistance = 0.0
    var todayDistance = 0.0
    var todaySteps = 0.0
    var todayPlaces = 0
    /// Where the person is now, if at a place.
    var place: String?
    var isPaused = false
    /// The day `Picture.today` was drawn for; an older one isn't today's.
    var todayPictureDay: Date?

    var worldShare: Double { countryTotal > 0 ? min(1, Double(countries) / Double(countryTotal)) : 0 }
    var chinaShare: Double { chinaCityTotal > 0 ? min(1, Double(chinaCities) / Double(chinaCityTotal)) : 0 }

    var comparable: WidgetSnapshot {
        var copy = self
        copy.generatedAt = .distantPast
        return copy
    }

    private static let key = "widget.snapshot"
    private static var defaults: UserDefaults { UserDefaults(suiteName: SharedSnapshot.groupID) ?? .standard }

    func save() {
        Self.defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    static func load() -> WidgetSnapshot? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) }
    }

    static func url(for picture: Picture) -> URL? {
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedSnapshot.groupID)?
            .appending(path: "Widgets", directoryHint: .isDirectory) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "\(picture.rawValue).png")
    }
}
