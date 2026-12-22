import Foundation
import SwiftData
import CoreLocation

/// What looking through every place asks of each: a plain copy, made in the background with
/// the summaries, that costs nothing to read thousands of times.
struct PlaceDigest: Identifiable, Sendable {
    let id: PersistentIdentifier
    let uuid: UUID
    let arrival: Date
    let departure: Date?
    let latitude: Double
    let longitude: Double
    let countryCode: String?
    /// The city under the one name it goes by here, as the summaries count it.
    let city: String?
    let provinceID: String?
    let isRecalled: Bool
    let isTagged: Bool
    let isAirport: Bool

    init(_ stay: Stay, cityNames: [String: String]) {
        id = stay.persistentModelID
        uuid = stay.id
        arrival = stay.arrival
        departure = stay.departure
        latitude = stay.latitude
        longitude = stay.longitude
        countryCode = stay.countryCode
        city = CityNames.key(stay).flatMap { cityNames[$0] }
        provinceID = stay.countryCode.flatMap { Province.containing(countryCode: $0, region: stay.region, city: stay.city)?.id }
        isRecalled = stay.isRecalled
        isTagged = stay.tagState == .tagged
        isAirport = stay.category == .airport
    }

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}
