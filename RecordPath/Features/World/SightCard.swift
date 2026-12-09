import SwiftUI
import MapKit
import Photos

/// A place's picture: a photo you posted there, else one you took there, else a small map.
struct PlacePicture: View {
    let stay: Stay
    /// A place worth a lifetime with no photo of yours shows its own photograph, not a map.
    var coverID: String? = nil
    /// Moves the place's mark off the middle of the map, clear of words laid over it.
    var markOffset: CGFloat = 0
    @State private var asset: PHAsset?
    @State private var snapshot: UIImage?
    @State private var cover: UIImage?
    @Environment(\.colorScheme) private var colorScheme

    private static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                // While the picture loads, or if no map comes: the night with the place's mark
                // on it, so a card is never an empty block.
                LinearGradient(colors: [Color(red: 0.08, green: 0.12, blue: 0.21), Color(red: 0.03, green: 0.05, blue: 0.10)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay {
                        // The same mark the map will carry, in the same place, so the map
                        // arrives under it rather than replacing an empty card.
                        PlaceMark(category: stay.category, isLandmark: stay.isLandmark)
                            .offset(y: markOffset)
                    }
                if let photo = (stay.photos ?? []).min(by: { $0.takenAt < $1.takenAt }) {
                    PhotoThumbnail(photo: photo, square: false)
                } else if let asset {
                    AssetThumbnail(asset: asset, side: max(proxy.size.width, proxy.size.height))
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                } else if let cover {
                    Image(uiImage: cover).resizable().scaledToFill().transition(.opacity)
                } else if let snapshot {
                    Image(uiImage: snapshot).resizable().scaledToFill()
                        // Quietened, so the roads are a ground for the mark and not a map to read.
                        .overlay(Color.black.opacity(0.28))
                        .overlay { PlaceMark(category: stay.category, isLandmark: stay.isLandmark).offset(y: markOffset) }
                        .transition(.opacity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .task(id: "\(stay.id)-\(colorScheme)-\(Int(proxy.size.width))") {
                // The library search runs off the main thread so scrolling stays smooth.
                let interval = DayPhotos.interval(of: stay), place = stay.location
                if let first = await Task.detached(priority: .userInitiated, operation: { DayPhotos.assets(in: interval, near: place).first }).value {
                    asset = first
                } else if (stay.photos ?? []).isEmpty, stay.isLandmark,
                          MustSee.place(for: stay)?.localizedName != stay.displayName,
                          case let .web(image, _)? = await SightPictures.webPicture(for: stay) {
                    // A sight inside a place worth a lifetime shows itself, not the city around it.
                    withAnimation(.easeOut(duration: 0.25)) { cover = image }
                } else if (stay.photos ?? []).isEmpty, let coverID, let image = await MustSeePhotos.cover(coverID) {
                    withAnimation(.easeOut(duration: 0.25)) { cover = image }
                } else if (stay.photos ?? []).isEmpty {
                    let image = await Self.snapshot(of: stay, size: proxy.size, dark: colorScheme == .dark)
                    withAnimation(.easeOut(duration: 0.25)) { snapshot = image }
                }
            }
        }
        .clipped()
    }

    private static func snapshot(of stay: Stay, size: CGSize, dark: Bool) async -> UIImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        let key = "\(stay.latitude),\(stay.longitude),\(Int(size.width))x\(Int(size.height)),\(dark)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: stay.coordinate.onMap, latitudinalMeters: 700, longitudinalMeters: 700)
        options.size = size
        options.traitCollection = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        // Other places' names would read as this one's.
        configuration.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = configuration
        guard let image = try? await MKMapSnapshotter(options: options).start().image else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

/// A sight as a picture card: where, which city, when you were there.
struct SightCard: View {
    let stay: Stay
    var width: CGFloat? = 170

    var body: some View {
        let must = MustSee.place(for: stay)
        VStack(alignment: .leading, spacing: 0) {
            PlacePicture(stay: stay, coverID: must?.id)
                .frame(height: 120)
                .overlay(alignment: .topLeading) {
                    if must != nil { MustSeeTag(compact: true).padding(8) }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(stay.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text([stay.city, stay.arrival.formatted(.dateTime.month().day().locale(appLocale))].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
        .background(.background.secondary)
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        // A thin gold edge for the places worth a lifetime.
        .overlay {
            if must != nil {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [Color(red: 1, green: 0.85, blue: 0.45), Color(red: 0.85, green: 0.6, blue: 0.2)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.5)
            }
        }
        .contentShape(.rect(cornerRadius: 12, style: .continuous))
    }
}
