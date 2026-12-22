import SwiftUI
import Photos
import CoreLocation

/// Photos taken during a span of time near a place, from the library on this device.
enum PlacePhotos {
    /// Remembers which photo stands for each place, so lists don't search the library twice.
    @MainActor private static var covers: [String: String?] = [:]

    static func assets(in interval: DateInterval, near location: CLLocation, within meters: CLLocationDistance) -> [PHAsset] {
        DayPhotos.assets(in: interval).filter { asset in
            // Photos without a location were probably taken there too (unless the person
            // chose to leave those out, which `DayPhotos.assets` has already done).
            guard let place = asset.location else { return true }
            return place.distance(from: location) <= meters
        }
    }

    /// Looked for in the background: asking the library takes long enough to be felt while scrolling.
    @MainActor
    static func cover(for key: String, interval: DateInterval, near location: CLLocation, within meters: CLLocationDistance) async -> PHAsset? {
        if let known = covers[key] {
            guard let known else { return nil }
            return await Task.detached(priority: .userInitiated) { PHAsset.fetchAssets(withLocalIdentifiers: [known], options: nil).firstObject }.value
        }
        let asset = await Task.detached(priority: .userInitiated) { () -> PHAsset? in
            let found = assets(in: interval, near: location, within: meters)
            // The middle of the visit tends to be the picture of it, not the arrival.
            return found.isEmpty ? nil : found[found.count / 2]
        }.value
        covers[key] = .some(asset?.localIdentifier)
        return asset
    }
}

/// A place's picture in a list: a photo taken there when there is one, so places are told
/// apart at a glance; otherwise its icon.
struct PlaceThumb: View {
    let stay: Stay
    var size: CGFloat = 36
    @State private var asset: PHAsset?

    var body: some View {
        Group {
            if let asset {
                AssetThumbnail(asset: asset, side: size)
                    .clipShape(.circle)
                    .overlay(alignment: .bottomTrailing) {
                        if stay.isLandmark {
                            Image(systemName: "star.fill")
                                .font(.system(size: size * 0.24, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(size * 0.06)
                                .background(Circle().fill(.yellow))
                                .offset(x: 2, y: 2)
                        }
                    }
            } else if stay.category == .other && !stay.isLandmark {
                Monogram(text: stay.displayName, colorKey: stay.city ?? stay.displayName, size: size, cornerRadius: size / 2)
            } else {
                PlaceIcon(category: stay.category, isLandmark: stay.isLandmark, size: size)
            }
        }
        .frame(width: size, height: size)
        .task(id: stay.id) {
            guard DayPhotos.canRead else { return }
            // Photo visits only cover first to last shot; widen a little.
            let interval = DateInterval(start: stay.arrival.addingTimeInterval(-600),
                                        end: max(stay.departure ?? Date(), stay.arrival).addingTimeInterval(600))
            asset = await PlacePhotos.cover(for: stay.id.uuidString, interval: interval, near: stay.location, within: 1_500)
        }
    }
}

/// One stint in a list: its picture, the city, the dates and how much happened.
struct CityStintRow: View {
    let stint: CityStint
    /// Off where every row is the same city: the dates are then what tells them apart.
    var showsCity = true
    @State private var cover: PHAsset?

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let cover {
                    AssetThumbnail(asset: cover, side: 56)
                } else if showsCity {
                    Monogram(text: stint.city, colorKey: stint.city, size: 56, cornerRadius: 56 * 0.18)
                } else {
                    // The same initial down the whole list says nothing: the day it began does.
                    VStack(spacing: 0) {
                        Text(stint.start.formatted(.dateTime.month(.abbreviated).locale(appLocale)))
                            .font(.caption2.weight(.semibold)).foregroundStyle(TrackMap.light)
                        Text(verbatim: "\(Calendar.current.component(.day, from: stint.start))")
                            .font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
                    }
                    .frame(width: 56, height: 56)
                    .background(Color.primary.opacity(0.07), in: .rect(cornerRadius: 56 * 0.18, style: .continuous))
                    .accessibilityHidden(true)
                }
            }
            .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                if showsCity {
                    Text(stint.city).font(.body.weight(.semibold)).lineLimit(1)
                    Text(Self.dates(stint)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Text(Self.counts(stint)).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                } else {
                    Text(Self.dates(stint)).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.85)
                    Text(Self.counts(stint)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .contentShape(.rect)
        .task(id: stint.id) {
            guard DayPhotos.canRead else { return }
            cover = await PlacePhotos.cover(for: stint.id, interval: stint.interval, near: stint.center, within: 30_000)
        }
    }

    static func dates(_ stint: CityStint) -> String {
        let calendar = Calendar.current
        if calendar.isDate(stint.start, inSameDayAs: stint.end) {
            return stint.start.formatted(.dateTime.year().month().day().weekday(.abbreviated).locale(appLocale))
        }
        return (stint.start..<stint.end).formatted(Date.IntervalFormatStyle(date: .abbreviated, time: .omitted, locale: appLocale))
    }

    static func counts(_ stint: CityStint) -> String {
        var parts = [String(localized: "\(stint.days) 天", bundle: .appLanguage),
                     String(localized: "\(stint.stays.count) 处", bundle: .appLanguage)]
        if stint.photoCount > 0 { parts.append(String(localized: "\(stint.photoCount) 张照片", bundle: .appLanguage)) }
        return parts.joined(separator: " · ")
    }
}

/// A stint opened: where it was, its photos, and the places day by day.
struct CityStintView: View {
    let stint: CityStint
    @State private var photos: [PHAsset] = []
    @State private var viewing: PHAsset?
    @State private var showingGallery = false
    @State private var selected: Stay?

    private var byDay: [(day: Date, stays: [Stay])] {
        let calendar = Calendar.current
        return Dictionary(grouping: stint.stays) { calendar.startOfDay(for: $0.arrival) }
            .map { ($0.key, $0.value.sorted { $0.arrival < $1.arrival }) }
            .sorted { $0.day < $1.day }
    }

    /// Lights on the map: one for each place, however often it was gone back to.
    private var lit: [Stay] { PlaceVisits.group(stint.stays).prefix(80).map(\.latest) }

    /// The country it is in, behind its flag.
    private var country: String? {
        guard let code = stint.countryCode else { return nil }
        return "\(String.flag(for: code)) \(WorldInsights.countryName(code: code, fallback: stint.stays.first?.country))"
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                NightMapHero(stays: lit, title: stint.city, subtitle: CityStintRow.dates(stint),
                             recentreLabel: "回到这次到访", onSelect: { selected = $0 }) {
                    if let country {
                        Text(verbatim: country).foregroundStyle(TrackMap.light)
                    }
                }
                Group {
                    HStack(alignment: .top, spacing: 10) {
                        DetailFigure(text: "\(stint.days)", label: String(localized: "天数", bundle: .appLanguage))
                        DetailFigure(text: "\(lit.count)", label: String(localized: "地点", bundle: .appLanguage))
                        DetailFigure(text: "\(stint.stays.count)", label: String(localized: "到访次数", bundle: .appLanguage))
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, -8)

                    if !photos.isEmpty {
                        // Folded to one row: the days below stay in reach.
                        PhotoStack(assets: photos, onFold: { proxy.scrollTo(PhotoStack.anchor, anchor: .top) }) { showingGallery = true }
                    } else if !DayPhotos.canRead {
                        Label("允许访问照片后，这里会显示你在这段时间拍的照片。", systemImage: "photo.on.rectangle.angled")
                            .font(.footnote).foregroundStyle(FootprintNight.secondary)
                            .padding(.horizontal, 4)
                    }

                    ForEach(byDay, id: \.day) { day in
                        VStack(alignment: .leading, spacing: 6) {
                            NavigationLink(value: DayRoute(day: day.day)) {
                                NightHeader(title: LocalizedStringKey(day.day.formatted(.dateTime.month().day().weekday(.wide).locale(appLocale)))) {
                                    HStack(spacing: 3) {
                                        Text("当天轨迹")
                                        Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                                    }
                                    .foregroundStyle(TrackMap.light)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            LazyVStack(spacing: 0) {
                                ForEach(Array(day.stays.enumerated()), id: \.element.id) { index, stay in
                                    if index > 0 { FootprintNight.hairline.frame(height: 1).padding(.leading, 58) }
                                    Button { selected = stay } label: {
                                        NightPlaceRow(stay: stay, name: stay.displayName, detail: Self.times(stay))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 24)
        }
        }
        .nightDetailPage(title: stint.city)
        .sheet(item: $selected) { StayDetailView(stay: $0) }
        .sheet(isPresented: $showingGallery) {
            PhotoGallerySheet(title: stint.city, subtitle: CityStintRow.dates(stint), assets: photos)
        }
        .fullScreenCover(item: Binding(get: { viewing.map { AssetPagerStart(id: $0.localIdentifier) } }, set: { viewing = $0 == nil ? nil : viewing })) {
            AssetPager(assets: photos, selection: $0.id)
        }
        .task {
            guard DayPhotos.canRead else { return }
            photos = PlacePhotos.assets(in: stint.interval, near: stint.center, within: 30_000)
        }
    }

    /// When it was, and how long: the day and the city are already said above.
    private static func times(_ stay: Stay) -> String {
        let zone = stay.localTimeZone
        let end = stay.departure.map { Format.time($0, in: zone) } ?? String(localized: "现在", bundle: .appLanguage)
        var parts = ["\(Format.time(stay.arrival, in: zone)) – \(end)"]
        if stay.departure != nil, stay.duration >= 60 { parts.append(Format.duration(stay.duration)) }
        return parts.joined(separator: " · ")
    }
}

/// A tile with the first character of a name on a colour of its own: places without a
/// photo or a category still look different from each other, and one city keeps one colour.
struct Monogram: View {
    let text: String
    let colorKey: String
    let size: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        let hue = Self.hue(colorKey)
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.95),
                                          Color(hue: (hue + 0.06).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.78)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                Text(String(text.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                    .font(.system(size: size * 0.44, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// The same name always gets the same colour, whatever the run.
    static func hue(_ key: String) -> Double {
        var hash: UInt64 = 5381
        for byte in key.utf8 { hash = (hash &* 33) &+ UInt64(byte) }
        return Double(hash % 360) / 360
    }
}

/// A day opened from Places: its map, numbers and timeline, the same as on the Today tab.
struct DayRoute: Hashable {
    let day: Date
}

struct DayPage: View {
    let day: Date

    var body: some View {
        DayContentView(day: day)
            .navigationTitle(Format.dayTitle(day))
            .navigationSubtitle(Format.daySubtitle(day))
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// A stretch of time's photos, folded: one row to swipe through sideways. Opened, they run
/// down the page three across, with a way to fold them again at the bottom, where the reading
/// ends. Past a few rows the rest wait behind the last tile, in the gallery by day.
struct PhotoStack: View {
    let assets: [PHAsset]
    /// Something to do with the photos beside the title, such as adding more.
    var accessory: AnyView?
    /// Called as the photos fold, so the page can come back up to them.
    var onFold: () -> Void = {}
    let openAll: () -> Void
    @State private var expanded = false
    @State private var viewing: AssetPagerStart?

    /// The id the header carries, for scrolling back to it.
    static let anchor = "photo-stack"
    /// Ten rows; more than that is a gallery, not a section of a page.
    private static let most = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("照片").font(.title3.bold())
                Text("\(assets.count)").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if let accessory { accessory }
                if assets.count > 3 {
                    Button { toggle() } label: {
                        HStack(spacing: 3) {
                            Text(expanded ? "收起" : "展开")
                            Image(systemName: "chevron.down").font(.caption.weight(.bold))
                                .rotationEffect(.degrees(expanded ? 180 : 0))
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .padding(.leading, 10)
                }
            }
            .id(Self.anchor)
            if expanded { grid.transition(.opacity) } else { strip.transition(.opacity) }
        }
        .fullScreenCover(item: $viewing) { AssetPager(assets: assets, selection: $0.id) }
        .sensoryFeedback(.impact(weight: .light), trigger: expanded)
    }

    private func toggle() {
        let folding = expanded
        withAnimation(Theme.quick) {
            expanded.toggle()
            if folding { onFold() }
        }
    }

    /// One row, taller than wide like a print, swiped sideways.
    private var strip: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 6) {
                ForEach(assets, id: \.localIdentifier) { asset in
                    Button { viewing = AssetPagerStart(id: asset.localIdentifier) } label: {
                        AssetThumbnail(asset: asset, side: 148)
                            .frame(width: 116, height: 148)
                            .clipShape(.tile)
                    }
                    .buttonStyle(PressableStyle())
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .frame(height: 148)
    }

    /// Three across, down the page.
    private var grid: some View {
        let shown = Array(assets.prefix(Self.most))
        let more = assets.count - shown.count
        return VStack(spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                ForEach(Array(shown.enumerated()), id: \.element.localIdentifier) { index, asset in
                    let last = more > 0 && index == shown.count - 1
                    Button {
                        if last { openAll() } else { viewing = AssetPagerStart(id: asset.localIdentifier) }
                    } label: {
                        GeometryReader { geo in
                            AssetThumbnail(asset: asset, side: geo.size.width)
                                .overlay {
                                    if last {
                                        ZStack {
                                            Color.black.opacity(0.5)
                                            Text(verbatim: "+\(more + 1)")
                                                .font(.system(.title2, design: .rounded, weight: .bold)).foregroundStyle(.white)
                                        }
                                    }
                                }
                                .clipShape(.rect(cornerRadius: geo.size.width * 0.12, style: .continuous))
                        }
                        .aspectRatio(1, contentMode: .fit)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(last ? Text("全部") : Text("照片"))
                }
            }
            HStack(spacing: 10) {
                Button { toggle() } label: {
                    Label("收起", systemImage: "chevron.up")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                if assets.count > 9 {
                    Button(action: openAll) {
                        Label("按天查看", systemImage: "calendar")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// All the photos of a stretch of time, a grid that opens each one full screen.
struct PhotoGallerySheet: View {
    let title: String
    let subtitle: String
    let assets: [PHAsset]
    @Environment(\.dismiss) private var dismiss
    @State private var viewing: AssetPagerStart?

    private var byDay: [(day: Date, assets: [PHAsset])] {
        Dictionary(grouping: assets) { Calendar.current.startOfDay(for: $0.creationDate ?? .distantPast) }
            .map { ($0.key, $0.value) }
            .sorted { $0.day < $1.day }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4, pinnedViews: .sectionHeaders) {
                    ForEach(byDay, id: \.day) { day in
                        Section {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                                ForEach(day.assets, id: \.localIdentifier) { asset in
                                    Button { viewing = AssetPagerStart(id: asset.localIdentifier) } label: {
                                        GeometryReader { geo in AssetThumbnail(asset: asset, side: geo.size.width) }
                                            .aspectRatio(1, contentMode: .fit)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        } header: {
                            HStack {
                                Text(day.day.formatted(.dateTime.month().day().weekday(.wide).locale(appLocale)))
                                    .font(.headline)
                                Spacer()
                                Text("\(day.assets.count)").font(.subheadline).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(.bar)
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                }
            }
            .fullScreenCover(item: $viewing) { AssetPager(assets: assets, selection: $0.id) }
        }
    }
}
