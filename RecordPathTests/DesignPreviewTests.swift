import Testing
import SwiftUI
import CoreLocation
@testable import RecordPath

/// Renders design work to images for looking at; does nothing unless asked.
@MainActor
struct DesignPreviewTests {
    private var folder: String? { ProcessInfo.processInfo.environment["DESIGN_PREVIEW_DIR"] }

    @Test func portraits() throws {
        guard let folder else { return }
        var portrait = TravellerPortrait()
        portrait.night = 0.42; portrait.cities = 18; portrait.countries = 9; portrait.newPlaces = 0.6
        let all = TravellerPortrait.Archetype.allCases
        let grid = VStack(spacing: 12) {
            ForEach(0..<5) { row in
                HStack(spacing: 12) {
                    ForEach(0..<2) { col in
                        PreviewPortrait(archetype: all[row * 2 + col]).frame(width: 340)
                    }
                }
            }
        }
        .padding(12)
        .background(Color.white)
        let renderer = ImageRenderer(content: grid)
        renderer.scale = 1.5
        let data = try #require(renderer.uiImage?.pngData())
        try data.write(to: URL(fileURLWithPath: folder).appending(path: "portraits.png"))
    }
}

extension DesignPreviewTests {
    @Test func yearTiles() throws {
        guard let folder else { return }
        var portrait = TravellerPortrait()
        portrait.night = 0.42; portrait.early = 0.12; portrait.onFoot = 0.35; portrait.cycling = 0.2; portrait.riding = 0.45
        portrait.newPlaces = 0.62; portrait.atHome = 0.48; portrait.cities = 18; portrait.countries = 9
        let view = YearInTiles(portrait: portrait, appeared: true).frame(width: 360)
        .padding(16)
        .background(Color(white: 0.96))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1.5
        let data = try #require(renderer.uiImage?.pngData())
        try data.write(to: URL(fileURLWithPath: folder).appending(path: "tiles.png"))
    }
}

private struct PreviewPortrait: View {
    let archetype: TravellerPortrait.Archetype
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(red: 0.03, green: 0.05, blue: 0.1)
            HourDial(hours: (0..<24).map { 0.02 + 0.08 * abs(sin(Double($0 + archetype.title.count) / 3.6)) },
                     symbol: archetype.symbol, tint: .white)
                .padding(40)
            Text(archetype.title).font(.system(size: 30, weight: .bold, design: .serif)).foregroundStyle(.white).padding(18)
        }
        .frame(height: 300)
        .clipShape(.rect(cornerRadius: 26, style: .continuous))
    }
}

extension DesignPreviewTests {
    @Test func journeyPage() throws {
        guard let folder else { return }
        let progress = JourneyProgress(route: .canal, travelled: 420_000)
        let view = HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ForEach(ClassicRoute.all.prefix(2)) { RoutePosterCard(route: $0, travelled: 420_000, selected: $0.id == "canal") }
                }
                HStack(spacing: 12) {
                    ForEach(ClassicRoute.all.dropFirst(2)) { RoutePosterCard(route: $0, travelled: 420_000, selected: false) }
                }
            }
            JourneyStops(progress: progress).frame(width: 360)
        }
        .padding(20)
        .background(Color.white)
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1.5
        let data = try #require(renderer.uiImage?.pngData())
        try data.write(to: URL(fileURLWithPath: folder).appending(path: "journey.png"))
    }
}

extension DesignPreviewTests {
    /// The year's passport of someone who holds a Chinese one and lives in Singapore.
    @Test func yearPassport() throws {
        guard let folder else { return }
        let calendar = Calendar.current
        let trips: [(month: Int, day: Int, code: String, lat: Double, lon: Double)] = [
            (1, 3, "SG", 1.35, 103.99), (2, 10, "CN", 31.14, 121.81), (2, 26, "SG", 1.35, 103.99),
            (3, 20, "FR", 48.86, 2.35), (3, 23, "CH", 47.38, 8.54), (3, 26, "AT", 48.2, 16.37), (3, 29, "DE", 50.11, 8.68), (4, 2, "SG", 1.35, 103.99),
            (4, 12, "BR", -22.9, -43.2), (4, 21, "AU", -33.87, 151.21), (4, 30, "SG", 1.35, 103.99), (5, 10, "TH", 7.9, 98.3), (5, 14, "SG", 1.35, 103.99),
            (6, 6, "MY", 3.14, 101.69), (6, 9, "SG", 1.35, 103.99), (7, 3, "HK", 22.3, 114.17), (7, 6, "CN", 23.1, 113.3), (7, 15, "SG", 1.35, 103.99),
            (8, 15, "CN", 31.14, 121.81), (8, 25, "SG", 1.35, 103.99),
        ]
        let dates = trips.compactMap { calendar.date(from: DateComponents(year: 2026, month: $0.month, day: $0.day, hour: 12)) }
        let stays = trips.indices.map { index -> Stay in
            let trip = trips[index]
            let stay = Stay(arrival: dates[index], coordinate: CLLocationCoordinate2D(latitude: trip.lat, longitude: trip.lon))
            stay.departure = (index + 1 < dates.count ? dates[index + 1] : dates[index].addingTimeInterval(100 * 86_400)).addingTimeInterval(-15 * 3600)
            stay.countryCode = trip.code
            return stay
        }
        let book = StampBook(stays: stays, nationality: "CN").year(2026, countries: Set(trips.map(\.code)))
        let card = YearPassportCard(year: 2026, book: book, stamps: Array(book.passport.filter { $0.kind == .entry }.prefix(8)), theme: .midnight)
        let renderer = ImageRenderer(content: card.frame(width: 390, height: 640))
        renderer.scale = 3
        let data = try #require(renderer.uiImage?.pngData())
        try data.write(to: URL(fileURLWithPath: folder).appending(path: "year-passport.png"))
    }
}
