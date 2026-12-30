import SwiftUI
import Photos
import CoreLocation

/// Photos taken at a place, shown on the timeline. Read on the device only, never copied.
enum DayPhotos {
    static var status: PHAuthorizationStatus { PHPhotoLibrary.authorizationStatus(for: .readWrite) }
    static var canRead: Bool { status == .authorized || status == .limited }

    static func requestAccess() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// Whether pictures that carry no location are left out. The library can't tell a photo
    /// taken with the camera's location off from a picture saved out of a chat or a browser:
    /// neither says where it was made. So it is the person's choice, off unless they ask.
    static let locatedOnlyKey = "photos.locatedOnly"
    static var locatedOnly: Bool { UserDefaults.standard.bool(forKey: locatedOnlyKey) }

    /// A photo that says where it was taken belongs to a place only when that is nearby;
    /// this far allows for a large site and for a rough fix indoors.
    static let placeRadius: CLLocationDistance = 2_000

    /// Whether a picture taken while at `place` counts as taken there.
    static func belongs(photoAt location: CLLocation?, to place: CLLocation, locatedOnly: Bool) -> Bool {
        guard let location else { return !locatedOnly }
        return location.distance(from: place) <= placeRadius
    }

    /// Photos taken during the interval at a place: one that was taken somewhere else in that
    /// time (received from a friend, or taken on a trip the phone didn't record) is left out.
    static func assets(in interval: DateInterval, near place: CLLocation) -> [PHAsset] {
        let locatedOnly = locatedOnly
        return assets(in: interval).filter { belongs(photoAt: $0.location, to: place, locatedOnly: locatedOnly) }
    }

    /// The same, looked up away from the main thread: a large library takes long enough to be felt, and a day has
    /// a dozen places asking.
    static func taken(in interval: DateInterval, near place: CLLocation) async -> [PHAsset] {
        await Task.detached(priority: .userInitiated) { assets(in: interval, near: place) }.value
    }

    /// Photos (not screenshots) taken during the interval, oldest first.
    static func assets(in interval: DateInterval) -> [PHAsset] {
        guard canRead else { return [] }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d AND creationDate >= %@ AND creationDate <= %@ AND NOT ((mediaSubtype & %d) != 0)",
                                        PHAssetMediaType.image.rawValue, interval.start as NSDate, interval.end as NSDate,
                                        PHAssetMediaSubtype.photoScreenshot.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: options)
        let all = (0..<result.count).map { result.object(at: $0) }
        return locatedOnly ? all.filter { $0.location != nil } : all
    }

    /// What each place's row showed last, so a day gone back to doesn't open without its photos and then make room.
    @MainActor static var seen: [UUID: [PHAsset]] = [:]

    static func interval(of stay: Stay) -> DateInterval {
        DateInterval(start: stay.arrival, end: max(stay.departure ?? Date(), stay.arrival))
    }
}

struct AssetThumbnail: View {
    let asset: PHAsset
    let side: CGFloat
    @State private var loaded: (asset: String, image: UIImage)?
    @Environment(\.displayScale) private var scale

    /// An edited photo is another picture.
    private var key: String {
        "\(asset.localIdentifier)|\(asset.modificationDate?.timeIntervalSince1970 ?? 0)|\(Int(side * scale))"
    }

    var body: some View {
        let key = key, image = Thumbnails.ready(key) ?? (loaded?.asset == asset.localIdentifier ? loaded?.image : nil)
        Color.secondary.opacity(0.15)
            .frame(width: side, height: side)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipShape(.rect(cornerRadius: side * 0.12, style: .continuous))
            // Asks again if the size settles later, so a tile laid out small doesn't stay blurry.
            .task(id: key) {
                guard side > 0 else { return }
                if let ready = Thumbnails.ready(key) { loaded = (asset.localIdentifier, ready); return }
                for await next in AssetLoader.images(for: asset, size: CGSize(width: side * scale, height: side * scale)) {
                    if next.isWhole { Thumbnails.keep(next.image, for: key) }
                    loaded = (asset.localIdentifier, next.image)
                }
            }
            .accessibilityLabel("照片")
    }
}

struct AssetPagerStart: Identifiable {
    let id: String
}

/// Photos from the library full screen, swiping between them.
struct AssetPager: View {
    let assets: [PHAsset]
    @State var selection: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                TabView(selection: $selection) {
                    ForEach(assets, id: \.localIdentifier) { asset in
                        AssetPage(asset: asset).tag(asset.localIdentifier)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: assets.count > 1 ? .automatic : .never))
                .ignoresSafeArea()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                }
                if let date = assets.first(where: { $0.localIdentifier == selection })?.creationDate {
                    ToolbarItem(placement: .principal) {
                        Text(date.formatted(.dateTime.month().day().hour().minute().locale(appLocale)))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
    }
}

private struct AssetPage: View {
    let asset: PHAsset
    @State private var image: UIImage?
    @State private var zoom: CGFloat = 1

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(zoom)
                    .gesture(MagnifyGesture().onChanged { zoom = max(1, $0.magnification) }.onEnded { _ in
                        withAnimation(Theme.quick) { zoom = 1 }
                    })
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { image = await AssetLoader.image(for: asset, size: CGSize(width: 2400, height: 2400), exact: false) }
    }
}

enum AssetLoader {
    /// A blurry preview at once, then the whole picture (from iCloud if need be).
    static func images(for asset: PHAsset, size: CGSize) -> AsyncStream<(image: UIImage, isWhole: Bool)> {
        AsyncStream { continuation in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            let id = cache.requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if let image { continuation.yield((image, !degraded)) }
                if !degraded || image == nil { continuation.finish() }
            }
            continuation.onTermination = { _ in cache.cancelImageRequest(id) }
        }
    }

    nonisolated(unsafe) static let cache = PHCachingImageManager()

    static func image(for asset: PHAsset, size: CGSize, exact: Bool) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = exact ? .highQualityFormat : .opportunistic
        options.resizeMode = exact ? .none : .fast
        return await withCheckedContinuation { continuation in
            var resumed = false
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) { image, info in
                // Opportunistic delivery can call back twice; the degraded preview comes first.
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                guard !resumed, !degraded || image == nil else { return }
                resumed = true
                continuation.resume(returning: image)
            }
        }
    }
}
