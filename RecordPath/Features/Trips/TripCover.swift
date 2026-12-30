import SwiftUI
import Photos
import SwiftData
import MapKit

/// A workout's picture: its first photo, else its route drawn on a quiet map.
struct TripCover: View {
    let trip: Trip
    /// Which tracks the route is drawn from: nil until that is known, empty when there are none.
    let mark: String?
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @State private var route: UIImage?

    var body: some View {
        let posted = (trip.photos ?? []).min { $0.takenAt < $1.takenAt }
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: [Theme.brand.opacity(0.08), Theme.brand.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing)
                if let posted {
                    PhotoThumbnail(photo: posted, square: false, pixels: 1100)
                } else if let picture = route ?? ready(proxy.size) {
                    Image(uiImage: picture).resizable().scaledToFill().transition(.opacity)
                } else if mark == "" {
                    // Nothing posted and no track: the photos of that time, else its cities.
                    TimeCover(interval: trip.interval, stays: stays, key: "trip-\(trip.id)")
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .task(id: "\(trip.id)-\(mark ?? "?")-\(colorScheme)-\(Int(proxy.size.width))") {
                guard posted == nil, let mark, !mark.isEmpty else { return }
                let atHand = ready(proxy.size)
                let image = await WorkoutCards.route(of: trip.id, mark: mark, dark: colorScheme == .dark, size: proxy.size, in: context.container)
                guard !Task.isCancelled, let image else { return }
                withAnimation(atHand == nil ? Theme.quick : nil) { route = image }
            }
        }
        .clipped()
    }

    private func ready(_ size: CGSize) -> UIImage? {
        mark.flatMap { PictureStore.readyImage(WorkoutCards.routeKey(trip.id, mark: $0, dark: colorScheme == .dark, size: size)) }
    }

    private var stays: [Stay] {
        let start = trip.startDate, end = trip.endDate ?? Date()
        return (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival >= start && $0.arrival < end }))) ?? []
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
