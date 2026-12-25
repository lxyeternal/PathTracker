import Foundation
import CoreLocation

/// The outlines of China's 34 provinces, and the dashed line of the South China Sea, from
/// DataV.GeoAtlas (AutoNavi data), as the national outline in `CountryBorders` is. Already in
/// the map's own coordinates.
enum ProvinceBorders {
    typealias Rings = [[CLLocationCoordinate2D]]

    /// The dashed line's key among the provinces.
    static let line = "line"

    @MainActor private static var loaded: [String: Rings]?

    /// By province id, each province's largest part first. Unpacked away from the main thread the first time.
    @MainActor
    static func load() async -> [String: Rings] {
        if loaded == nil {
            let read = await Task.detached(priority: .utility) { read() }.value
            if loaded == nil { loaded = read }
        }
        return loaded ?? [:]
    }

    private static func read() -> [String: Rings] {
        guard let url = Bundle.main.url(forResource: "ProvinceBorders", withExtension: "json"), let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: [[[Double]]]].self, from: data) else { return [:] }
        return raw.mapValues { $0.map { ring in ring.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) } } }
    }
}
