import SwiftUI
import SwiftData
import MapKit
import Photos

/// One stay, to look at first: where and when, the photos and words, the day's route. Naming
/// the place, its type, privacy and deleting sit behind Edit. Where the user can name the place (applies to every visit
/// nearby), mark it as home/school/work or a sight, post photos and words, open it in Maps or delete it.
struct StayDetailView: View {
    @Bindable var stay: Stay
    /// Hidden when the sheet is already shown from that day.
    var showsDayLink = true
    @Environment(AppNavigator.self) private var navigator
    private var zones = PrivacyZones.shared
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.placeTagger) private var tagger
    @Environment(LocationEngine.self) private var engine

    @State private var name = ""
    @State private var kind: PlaceKind = .none
    @State private var composing = false
    @State private var pagerStart: TripPhoto?
    @State private var confirmingDelete = false
    @State private var photos: [PHAsset] = []
    @State private var isEditing = false
    @State private var viewingAsset: AssetPagerStart?
    @State private var mapMoved = false
    @State private var mapRecentre = 0
    /// A sight's picture: yours, else Wikipedia's. The map stays a tap away.
    @State private var picture: SightPicture?
    @State private var showsMap = false
    @State private var arrival = Date()
    @State private var departure = Date()
    /// What comes before and after, worked out when editing starts.
    @State private var neighbours: StayNeighbours?
    @State private var merging: Stay?

    enum PlaceKind: String, CaseIterable, Identifiable {
        case none, home, school, work, sight, mall, restaurant, cafe, bar, park, museum, fun, gym, hotel, hospital, station
        var id: String { rawValue }
        var title: String {
            switch self {
            case .none: String(localized: "自动识别", bundle: .appLanguage)
            case .sight: String(localized: "place.kind.sight", defaultValue: "景点", bundle: .appLanguage)
            case .home: String(localized: "家", bundle: .appLanguage)
            case .school: String(localized: "学校", bundle: .appLanguage)
            case .work: String(localized: "公司", bundle: .appLanguage)
            case .mall: String(localized: "place.kind.mall", defaultValue: "商场", bundle: .appLanguage)
            case .restaurant: String(localized: "place.kind.restaurant", defaultValue: "餐厅", bundle: .appLanguage)
            default: PlaceCategory(rawValue: rawValue).label ?? ""
            }
        }
        /// What the place is called when it has no name of its own. A sight, a mall or a
        /// restaurant keeps the name it has.
        var name: String {
            switch self {
            case .home: String(localized: "家", bundle: .appLanguage)
            case .school: String(localized: "学校", bundle: .appLanguage)
            case .work: String(localized: "公司", bundle: .appLanguage)
            default: ""
            }
        }
        var symbol: String {
            switch self {
            case .none: "sparkle.magnifyingglass"
            case .sight: "binoculars.fill"
            case .home: "house.fill"
            case .school: "graduationcap.fill"
            case .work: "briefcase.fill"
            case .mall: "bag.fill"
            case .restaurant: "fork.knife"
            default: PlaceCategory(rawValue: rawValue).symbol
            }
        }
    }

    private var posted: [TripPhoto] { (stay.photos ?? []).sorted { $0.takenAt < $1.takenAt } }

    /// The post for this visit: its photos and words, or an invitation to write one.
    @ViewBuilder
    private var postSection: some View {
        CardSection {
            if posted.isEmpty && (stay.note ?? "").isEmpty {
                // What the camera roll already holds from this visit is the post's first draft.
                if !photos.isEmpty {
                    StayPhotoGrid(assets: photos) { viewingAsset = AssetPagerStart(id: $0.localIdentifier) }
                        .cardRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 8, trailing: 12))
                }
                Button { composing = true } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "photo.badge.plus")
                            .font(.title3)
                            .foregroundStyle(TrackMap.light)
                            .frame(width: 44, height: 44)
                            .background(RoundedRectangle.tile.fill(TrackMap.light.opacity(0.16)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("记下这一刻").font(.headline).foregroundStyle(.primary)
                            // With photos taken here, a line on picking from them; without, the title says it all.
                            if !photos.isEmpty {
                                Text(String(localized: "从这 \(photos.count) 张里挑几张，写下这一刻", bundle: .appLanguage))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                // Its own colours: a white title and a grey line, not the accent all through.
                .buttonStyle(CardRowButtonStyle(tinted: false))
            } else {
                if let note = stay.note, !note.isEmpty {
                    Text(note).font(.body)
                }
                if !posted.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                        ForEach(posted) { photo in
                            Button { pagerStart = photo } label: { PhotoThumbnail(photo: photo, cornerRadius: Theme.tileRadius) }
                                .buttonStyle(.plain)
                        }
                    }
                    .cardRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                }
                Button("编辑", systemImage: "square.and.pencil") { composing = true }
            }
        } header: {
            Text("随记")
        }
    }

    private var ground: Color { Color(uiColor: .systemGroupedBackground) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    hero
                    VStack(alignment: .leading, spacing: 30) {
                        if isEditing { editing } else { reading }
                    }
                    .padding(.horizontal)
                    .padding(.top, isEditing ? 26 : 14)
                    .padding(.bottom, 32)
                }
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            // The map runs up under the bar, as on the Today page.
            .ignoresSafeArea(.container, edges: .top)
            .background(ground)
            .labelStyle(CardLabelStyle())
            .buttonStyle(CardRowButtonStyle())
            .animation(Theme.quick, value: isEditing)
            .fullScreenCover(item: $viewingAsset) { AssetPager(assets: photos, selection: $0.id) }
            .task { photos = await DayPhotos.taken(in: DayPhotos.interval(of: stay), near: stay.location) }
            // Writing a post can be where photo access is first given, and what was posted is now its picture.
            .sheet(isPresented: $composing, onDismiss: lookAgain) { PostComposer(stay: stay) }
            .fullScreenCover(item: $pagerStart) { PhotoPager(photos: posted, selection: $0.id) }
            .navigationBarTitleDisplayMode(.inline)
            // Once the place's name has gone up under the bar, the bar takes it.
            .scrolledTitle(stay.displayName, after: 330, ground: Color(.systemBackground))
            .toolbar {
                if isEditing {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消", systemImage: "xmark") {
                            load()
                            isEditing = false
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成", systemImage: "checkmark") { save() }
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭", systemImage: "xmark") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("编辑") {
                            load()
                            // A place from a photo or put in by hand has no times of its own to put right.
                            neighbours = stay.isRecalled ? nil : StayNeighbours(of: stay, in: context)
                            isEditing = true
                        }
                    }
                }
            }
            .confirmationDialog("删除这条停留记录？", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    DeletedPhotoVisits.remember(stay)
                    PlaceSummaries.shared.forget([stay.persistentModelID])
                    context.delete(stay)
                    try? context.save()
                    engine.reloadAfterDataChange(discardPending: false)
                    dismiss()
                }
            } message: {
                Text("轨迹会保留，只删除这个地点的停留记录。")
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.large])
    }

    /// The place itself, as on the Today page: the map from edge to edge in the dark with the
    /// place a bead of light, fading into the page, and what it is and its name over the fade.
    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            if let picture, !showsMap {
                SightPictureView(picture: picture)
                    .transition(.opacity)
            } else {
                TrackMap(chunks: [], stays: [stay], interactive: false,
                         mapStyle: .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll), glow: true,
                         twoFingers: true, moved: $mapMoved, recentre: mapRecentre)
                    .safeAreaPadding(.top, 70)
                    .safeAreaPadding(.bottom, 120)
                    .overlay(Color.black.opacity(0.16).allowsHitTesting(false))
                    .transition(.opacity)
            }

            VStack(spacing: 0) {
                LinearGradient(colors: [ground.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom).frame(height: 90)
                Spacer(minLength: 0)
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: ground.opacity(0.9), location: 0.4),
                                       .init(color: ground, location: 0.62)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 190)
            }
            .allowsHitTesting(false)

            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if let kind = kindMark {
                        Label(kind.title, systemImage: kind.symbol)
                            .labelStyle(.titleAndIcon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(kind.tint)
                    }
                    Text(stay.displayName)
                        .font(.system(size: 30, weight: .bold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                    if !address.isEmpty {
                        Text(address).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                if picture != nil {
                    Button {
                        withAnimation(Theme.quick) { showsMap.toggle() }
                    } label: {
                        Image(systemName: showsMap ? "photo" : "map")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel(showsMap ? "看照片" : "看地图")
                }
                if mapMoved && (showsMap || picture == nil) {
                    Button {
                        mapRecentre += 1
                    } label: {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("回到这个地点")
                }
            }
            .padding(.horizontal, 20)
        }
        .frame(height: picture != nil && !showsMap ? 430 : 380)
        .clipped()
        .animation(Theme.quick, value: mapMoved)
        .task(id: stay.id) {
            guard stay.isLandmark, picture == nil else { return }
            let found = await SightPictures.picture(for: [stay], name: stay.displayName)
            withAnimation(Theme.quick) { picture = found }
        }
    }

    /// Reads the library again and, unless a posted photo already heads the page, picks its picture again.
    private func lookAgain() {
        Task { photos = await DayPhotos.taken(in: DayPhotos.interval(of: stay), near: stay.location) }
        guard stay.isLandmark else { return }
        if case .posted = picture { return }
        Task {
            let found = await SightPictures.picture(for: [stay], name: stay.displayName)
            withAnimation(Theme.quick) { picture = found }
        }
    }

    /// Who took a photograph from Wikipedia, as its licence asks; opens its page on Commons.
    @ViewBuilder
    private var pictureCredit: some View {
        if let credit = picture?.credit, !showsMap {
            Link(destination: credit.page) {
                Text("照片：\(credit.artist) · \(credit.license) · 维基共享资源")
                    .font(.caption2)
                    .lineLimit(1)
            }
            .tint(Color(uiColor: .tertiaryLabel))
            .padding(.horizontal, 4)
            .padding(.top, -2)
            .padding(.bottom, -16)
        }
    }

    /// What kind of place it is, in its own colour; nothing when that isn't known.
    private var kindMark: (title: String, symbol: String, tint: Color)? {
        if stay.isLandmark {
            return (String(localized: "place.kind.sight", defaultValue: "景点", bundle: .appLanguage), "star.fill", .yellow)
        }
        guard stay.category != .other, let label = stay.category.label else { return nil }
        return (label, stay.category.symbol, stay.category.tint)
    }

    /// The day, then the city and country (the street where no city is known), without
    /// whichever of them the place is already called.
    private var address: String {
        let zone = stay.localTimeZone ?? .current
        var calendar = Calendar.current
        calendar.timeZone = zone
        let style = Date.FormatStyle(locale: appLocale, timeZone: zone).month().day().weekday(.abbreviated)
        let thisYear = calendar.component(.year, from: stay.arrival) == calendar.component(.year, from: .now)
        var seen = Set([stay.displayName])
        let place = [stay.city ?? stay.street, stay.countryCode.flatMap { appLocale.regionName($0) } ?? stay.country].compactMap { $0 }.filter { seen.insert($0).inserted }
        return ([stay.arrival.formatted(thisYear ? style : style.year())] + place).joined(separator: " · ")
    }

    /// Looking: when, then the post (or the photos taken there, waiting to be one), the sky, and where to go next.
    @ViewBuilder
    private var reading: some View {
        pictureCredit
        when
        postSection
        SkySection(stay: stay)
        CardSection {
            if showsDayLink {
                Button("查看这一天的轨迹", systemImage: "point.topright.arrow.triangle.backward.to.point.bottomleft.scurvepath") {
                    dismiss()
                    navigator.show(day: stay.arrival)
                }
            }
            Button("在“地图”中打开", systemImage: "map") { openInMaps() }
            if stay.tagState != .tagged {
                Button("重新识别地点", systemImage: "arrow.clockwise") {
                    stay.tagState = .pending
                    try? context.save()
                    tagger?.enqueue()
                }
            }
        }
    }

    /// Changing: its name and kind, whether it is hidden when sharing, and deleting it.
    @ViewBuilder
    private var editing: some View {
        CardSection {
            TextField(stay.placeName ?? stay.street ?? String(localized: "给这个地方起个名字", bundle: .appLanguage), text: $name)
                .submitLabel(.done)
            CardPickerRow("类型", selection: $kind) {
                ForEach(PlaceKind.allCases) { kind in
                    Label(kind.title, systemImage: kind.symbol).tag(kind)
                }
            }
        } header: {
            Text("名称")
        } footer: {
            Text(kindFooter)
        }

        if let neighbours { times(neighbours) }

        CardSection {
            let hidden = zones.isHidden(stay.coordinate)
            Toggle(isOn: Binding(
                get: { hidden },
                set: { hide in
                    if hide {
                        zones.add(name: stay.displayName, at: stay.coordinate)
                    } else if let zone = zones.zone(near: stay.coordinate) {
                        zones.remove(zone)
                    }
                })) {
                Label("分享和导出时隐藏这里", systemImage: "eye.slash")
            }
        } footer: {
            Text("周围 300 米内的轨迹和地点不会出现在分享图片和 GPX 文件里，你自己仍然能看到。适合家和其他私人地点。")
        }

        CardSection {
            Button("删除这条记录", systemImage: "trash", role: .destructive) { confirmingDelete = true }
        }
    }

    /// When you came and went, and the visits either side that are really this one.
    private func times(_ limits: StayNeighbours) -> some View {
        let shortest = StayNeighbours.shortest
        let ongoing = stay.departure == nil
        return CardSection("时间") {
            DatePicker("到达", selection: $arrival,
                       in: limits.earliest...max(limits.earliest, ongoing ? limits.latest : departure.addingTimeInterval(-shortest)))
            if !ongoing {
                DatePicker("离开", selection: $departure,
                           in: arrival.addingTimeInterval(shortest)...max(arrival.addingTimeInterval(shortest), limits.latest))
            }
            ForEach([limits.before, limits.after].compactMap { $0 }) { other in
                Button { merging = other } label: {
                    HStack(spacing: 8) {
                        Label("与“\(other.displayName)”合并", systemImage: "arrow.triangle.merge").lineLimit(1)
                        Spacer(minLength: 8)
                        Text(verbatim: timesText(other.arrival, other.departure))
                            .font(.subheadline).foregroundStyle(Color.secondary).monospacedDigit().fixedSize()
                    }
                }
                .confirmationDialog("与“\(other.displayName)”合并？", isPresented: Binding(
                    get: { merging === other }, set: { if !$0 { merging = nil } }), titleVisibility: .visible) {
                    Button("合并") { merge(other) }
                } message: {
                    Text("合并后是 \(mergedTimes(with: other))，两条的随记和照片都会留下。合并后不能再拆开。")
                }
            }
        }
        // Times read as they were at the place, as they do on the page.
        .environment(\.timeZone, stay.localTimeZone ?? .current)
    }

    /// "20:10 – 07:52", with the day where either end isn't on the day of this visit.
    private func timesText(_ from: Date, _ to: Date?) -> String {
        let zone = stay.localTimeZone ?? .current
        var calendar = Calendar.current
        calendar.timeZone = zone
        func text(_ date: Date) -> String {
            let day = Date.FormatStyle(locale: appLocale, timeZone: zone).month(.defaultDigits).day()
            return (calendar.isDate(date, inSameDayAs: stay.arrival) ? "" : date.formatted(day) + " ") + Format.time(date, in: stay.localTimeZone)
        }
        return text(from) + " – " + (to.map(text) ?? String(localized: "现在", bundle: .appLanguage))
    }

    private func mergedTimes(with other: Stay) -> String {
        let end: Date? = if stay.departure != nil, let left = other.departure { max(departure, left) } else { nil }
        return timesText(min(arrival, other.arrival), end)
    }

    private func merge(_ other: Stay) {
        save()
        StayEdit.absorb(other, into: stay)
        // The photos change hands before the visit they came from goes, or they'd go with it.
        try? context.save()
        PlaceSummaries.shared.forget([other.persistentModelID])
        context.delete(other)
        try? context.save()
        engine.reloadAfterDataChange(discardPending: false)
        neighbours = nil
        load()
        lookAgain()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    /// The day, when you came and went, and how long you stayed, in one row straight on the page.
    private var when: some View {
        let zone = stay.localTimeZone ?? .current
        var calendar = Calendar.current
        calendar.timeZone = zone
        let day = Date.FormatStyle(locale: appLocale, timeZone: zone)
        let left: String = if let departure = stay.departure {
            // Leaving on a later day says which.
            (calendar.isDate(departure, inSameDayAs: stay.arrival) ? "" : departure.formatted(day.month(.defaultDigits).day()) + " ")
                + Format.time(departure, in: stay.localTimeZone)
        } else {
            String(localized: "现在", bundle: .appLanguage)
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                DetailFigure(text: Format.time(stay.arrival, in: stay.localTimeZone), splits: false,
                             label: String(localized: "到达", bundle: .appLanguage))
                DetailFigure(text: left, splits: false, label: String(localized: "离开", bundle: .appLanguage))
                DetailFigure(text: Format.duration(stay.duration), splits: false, label: String(localized: "停留", bundle: .appLanguage))
            }
            // Only where the clock there isn't the one on this phone.
            if zone.secondsFromGMT(for: stay.arrival) != TimeZone.current.secondsFromGMT(for: stay.arrival) {
                Text("当地时间（\(zone.localizedName(for: .generic, locale: appLocale) ?? zone.identifier)）")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
    }

    private var kindFooter: String {
        switch kind {
        case .none where stay.isLandmark:
            String(localized: "已自动识别为景点。名称和类型会应用到附近 150 米内的所有到访记录。", bundle: .appLanguage)
        case .none:
            String(localized: "漫迹会自动识别景点和店铺。没认出来的景点，可以在这里选“景点”。名称和类型会应用到附近 150 米内的所有到访记录。", bundle: .appLanguage)
        case .sight:
            String(localized: "这里会算作景点，出现在旅程和年度足迹里。名称和类型会应用到附近 150 米内的所有到访记录。", bundle: .appLanguage)
        case .home:
            String(localized: "回到这里不算旅程。名称和类型会应用到附近 150 米内的所有到访记录。", bundle: .appLanguage)
        default:
            String(localized: "名称和类型会应用到附近 150 米内的所有到访记录。", bundle: .appLanguage)
        }
    }

    private static func kind(of stay: Stay) -> PlaceKind {
        if let personal = PlaceKind(rawValue: stay.categoryRaw ?? ""), personal != .sight { return personal }
        return stay.isLandmark && UserMarkedSights.contains(stay) ? .sight : .none
    }

    private func load() {
        name = stay.customName ?? ""
        kind = Self.kind(of: stay)
        arrival = stay.arrival
        departure = stay.departure ?? Date()
    }

    private func save() {
        let previousKind = Self.kind(of: stay)
        var newName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // A name that was only the old type's ("家") follows the type, rather than sticking.
        if kind != previousKind, !previousKind.name.isEmpty, newName == previousKind.name { newName = "" }
        if newName != (stay.customName ?? "") || kind != previousKind {
            let change: KnownPlaces.CategoryChange = switch kind {
            case .sight: .sight
            case .none: previousKind != .none ? .clear : .keep
            default: .set(kind.rawValue)
            }
            let personal = kind != .none && kind != .sight
            KnownPlaces.rename(stay, to: newName.isEmpty && personal ? kind.name : newName, category: change, in: context)
            if kind == .sight { UserMarkedSights.add(stay) } else if previousKind == .sight { UserMarkedSights.remove(stay) }
            if kind == .home || previousKind == .home { Homes.shared.placeChanged(at: stay.location, isHome: kind == .home, name: stay.displayName) }
            // Back to automatic: look the place up again for its real category.
            if case .clear = change { tagger?.enqueue() }
        }
        if let neighbours, arrival != stay.arrival || (stay.departure != nil && departure != stay.departure) {
            StayEdit.setTimes(of: stay, arrival: arrival, departure: stay.departure == nil ? nil : departure, within: neighbours)
            // The photos shown are the ones taken while there.
            lookAgain()
        }
        try? context.save()
        isEditing = false
    }

    private func openInMaps() {
        let item = MKMapItem(location: stay.location, address: nil)
        item.name = stay.displayName
        item.openInMaps()
    }
}

/// Places the user marked as sights by hand, so the picker shows "景点" for them rather than
/// "自动识别". Kept as coordinates in iCloud key-value storage, like privacy zones.
enum UserMarkedSights {
    private static let key = "places.userSights"
    private static var store: NSUbiquitousKeyValueStore { .default }

    private static var all: [[Double]] {
        get { (store.array(forKey: key) as? [[Double]]) ?? (UserDefaults.standard.array(forKey: key) as? [[Double]]) ?? [] }
        set {
            store.set(newValue, forKey: key)
            UserDefaults.standard.set(newValue, forKey: key)
        }
    }

    /// For a backup, and out of one.
    static var rows: [[Double]] { all }

    static func restore(_ kept: [[Double]]) {
        let here = all
        let new = kept.filter { $0.count == 2 && !here.contains($0) }
        if !new.isEmpty { all = here + new }
    }

    static func contains(_ stay: Stay) -> Bool {
        all.contains { CLLocation(latitude: $0[0], longitude: $0[1]).distance(from: stay.location) <= KnownPlaces.radius }
    }

    static func add(_ stay: Stay) {
        guard !contains(stay) else { return }
        all.append([stay.latitude, stay.longitude])
    }

    static func remove(_ stay: Stay) {
        all.removeAll { CLLocation(latitude: $0[0], longitude: $0[1]).distance(from: stay.location) <= KnownPlaces.radius }
    }
}

/// The photos taken at a place: two rows to begin with, opening downward when there are more.
struct StayPhotoGrid: View {
    let assets: [PHAsset]
    let open: (PHAsset) -> Void
    @State private var expanded = false

    private static let columns = 4
    private static let collapsedCount = columns * 2

    private var shown: [PHAsset] { expanded ? assets : Array(assets.prefix(Self.collapsedCount)) }

    var body: some View {
        VStack(spacing: 10) {
            // Plain rows, not a lazy grid: inside a Form row a lazy grid misjudges its height when it grows.
            VStack(spacing: 6) {
                ForEach(Array(stride(from: 0, to: shown.count, by: Self.columns)), id: \.self) { start in
                    HStack(spacing: 6) {
                        ForEach(start..<(start + Self.columns), id: \.self) { index in
                            if index < shown.count {
                                tile(shown[index])
                            } else {
                                Color.clear.aspectRatio(1, contentMode: .fit)
                            }
                        }
                    }
                }
            }
            if assets.count > Self.collapsedCount {
                Button {
                    withAnimation(Theme.quick) { expanded.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Text(expanded ? String(localized: "收起照片", bundle: .appLanguage)
                                      : String(localized: "展开全部 \(assets.count) 张", bundle: .appLanguage))
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.bold))
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .sensoryFeedback(.selection, trigger: expanded)
            }
        }
    }

    private func tile(_ asset: PHAsset) -> some View {
        Button { open(asset) } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { GeometryReader { AssetThumbnail(asset: asset, side: $0.size.width) } }
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }
}
