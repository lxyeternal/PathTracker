import SwiftUI
import Photos
import SwiftData
import MapKit

/// A trip's picture: its first photo, else its route drawn on a quiet map.
struct TripCover: View {
    let trip: Trip
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @State private var route: UIImage?
    @State private var noRoute = false
    @State private var tripStays: [Stay] = []

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: [Theme.brand.opacity(0.08), Theme.brand.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing)
                if let photo = (trip.photos ?? []).min(by: { $0.takenAt < $1.takenAt }) {
                    PhotoThumbnail(photo: photo, square: false)
                } else if let route {
                    Image(uiImage: route).resizable().scaledToFill().transition(.opacity)
                } else if noRoute {
                    // Nothing posted and no track (a trip from photos): its photos, else its cities.
                    TimeCover(interval: trip.interval, stays: tripStays, key: "trip-\(trip.id)")
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .task(id: "\(trip.id)-\(trip.endDate?.timeIntervalSince1970 ?? 0)-\(colorScheme)-\(Int(proxy.size.width))") {
                guard (trip.photos ?? []).isEmpty else { return }
                let image = await routeImage(size: proxy.size)
                guard !Task.isCancelled else { return }
                withAnimation(Theme.quick) { route = image }
                if image == nil {
                    let start = trip.startDate, end = trip.endDate ?? Date()
                    tripStays = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival >= start && $0.arrival < end }))) ?? []
                    noRoute = true
                }
            }
        }
        .clipped()
    }

    private func routeImage(size: CGSize) async -> UIImage? {
        let key = "trip-\(trip.id)-\(trip.endDate?.timeIntervalSince1970 ?? 0)", dark = colorScheme == .dark
        if let drawn = RouteImage.ready(key: key, size: size, dark: dark) { return drawn }
        let start = trip.startDate, end = trip.endDate ?? Date(), isRecording = trip.isRecording
        let id: UUID? = trip.id
        let container = context.container
        let lines = await Task.detached(priority: .userInitiated) {
            let context = ModelContext(container)
            let chunks = isRecording
                ? (try? context.fetch(FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.tripID == id }))) ?? []
                : (try? context.fetch(FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.endDate >= start && $0.startDate <= end }))) ?? []
            return chunks.filter { $0.mode != .flying }.sorted { $0.startDate < $1.startDate }
                .map { RouteImage.Line(coordinates: $0.points.simplified(tolerance: 20).map(\.coordinate), color: $0.mode.color) }
        }.value
        guard !Task.isCancelled else { return nil }
        return await RouteImage.render(lines, size: size, dark: dark, key: key)
    }
}

/// The picture for a stretch of time when nothing was posted: the photos taken then, side by
/// side, else a night map with each city it touched glowing.
struct TimeCover: View {
    let interval: DateInterval
    /// Asked for only when there is no photo and the map has to be drawn.
    let stays: () -> [Stay]
    let key: String
    @State private var assets: [PHAsset] = []
    @State private var map: UIImage?
    @State private var loaded = false

    init(interval: DateInterval, stays: @autoclosure @escaping () -> [Stay], key: String) {
        (self.interval, self.stays, self.key) = (interval, stays, key)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color(red: 0.07, green: 0.08, blue: 0.16)
                if assets.count >= 3 {
                    HStack(spacing: 2) {
                        AssetThumbnail(asset: assets[0], side: proxy.size.height)
                            .frame(width: proxy.size.width * 0.5, height: proxy.size.height).clipped()
                        VStack(spacing: 2) {
                            AssetThumbnail(asset: assets[1], side: proxy.size.width * 0.5)
                                .frame(height: (proxy.size.height - 2) / 2).clipped()
                            AssetThumbnail(asset: assets[2], side: proxy.size.width * 0.5)
                                .frame(height: (proxy.size.height - 2) / 2).clipped()
                        }
                    }
                } else if let first = assets.first {
                    AssetThumbnail(asset: first, side: max(proxy.size.width, proxy.size.height))
                        .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                } else if let map {
                    Image(uiImage: map).resizable().scaledToFill().transition(.opacity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .task(id: key) {
                guard !loaded else { return }
                loaded = true
                let interval = interval
                let found = await TripCards.photos(in: interval)
                if !found.picked.isEmpty {
                    assets = found.picked
                    return
                }
                let glows = CityGlow.glows(for: stays()), size = proxy.size
                let places = glows.map { "\($0.name),\($0.days),\($0.center.latitude),\($0.center.longitude)" }.joined(separator: ";")
                let picture = "night-\(key)-\(Int(size.width))x\(Int(size.height))-\(appLocale.identifier)-\(places)"
                let image = await PictureStore.picture(picture) {
                    await YearCover.render(cities: glows, routes: [], size: size).map { MapBackdrop(image: $0, lines: [], pins: []) }
                }?.image
                withAnimation(Theme.quick) { map = image }
            }
        }
        .clipped()
    }
}
