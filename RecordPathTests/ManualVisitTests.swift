import Testing
import Foundation
import CoreLocation
@testable import RecordPath

struct ManualVisitTests {
    @Test func mapCoordinateInChinaComesBackToGPS() {
        let gps = CLLocationCoordinate2D(latitude: 31.2304, longitude: 121.4737)
        let back = ChinaCoordinates.gps(fromMap: ChinaCoordinates.mapCoordinate(for: gps))
        #expect(CLLocation(latitude: back.latitude, longitude: back.longitude)
            .distance(from: CLLocation(latitude: gps.latitude, longitude: gps.longitude)) < 1)
    }

    @Test func coordinateAbroadIsLeftAlone() {
        let tokyo = CLLocationCoordinate2D(latitude: 35.6586, longitude: 139.7454)
        let back = ChinaCoordinates.gps(fromMap: tokyo)
        #expect(back.latitude == tokyo.latitude && back.longitude == tokyo.longitude)
    }

    @Test func theDayIsTheDayThere() throws {
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let day = try #require(Calendar.current.date(from: DateComponents(year: 2024, month: 3, day: 9, hour: 23)))
        var there = Calendar(identifier: .gregorian)
        there.timeZone = tokyo
        let parts = there.dateComponents([.year, .month, .day, .hour], from: ManualVisit.midday(of: day, in: tokyo))
        #expect(parts.year == 2024 && parts.month == 3 && parts.day == 9 && parts.hour == 12)
    }
}
