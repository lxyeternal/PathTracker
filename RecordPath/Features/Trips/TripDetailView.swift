import SwiftUI
import SwiftData
import PhotosUI
import Photos
import ImageIO
import CoreLocation

struct TripDetailView: View {
    @Bindable var trip: Trip

    var body: some View {
        // The page reads the trip's days once, so new dates (an edit, a merge) build it afresh.
        TripDetailContent(trip: trip)
            .id([trip.startDate, trip.endDate ?? .distantFuture])
    }
}

private struct TripDetailContent: View {
    @Bindable var trip: Trip
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(LocationEngine.self) private var engine
    @Environment(AppNavigator.self) private var navigator

    @Query private var chunks: [TrackChunk]
    @Query private var candidateStays: [Stay]
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var viewingPhoto: TripPhoto?
    @State private var selectedStay: Stay?
    @State private var showingMap = false
    @State private var showingEdit = false
    @State private var confirmingEnd = false
    @State private var confirmingDelete = false
    @State private var merging: Trip?
    @Query(filter: #Predicate<Trip> { $0.activityRaw == nil && $0.endDate != nil }, sort: \Trip.startDate)
    private var finishedTrips: [Trip]
    @State private var isImporting = false
    /// Photos in the library from the trip's days, read on the device.
    @State private var libraryPhotos: [PHAsset] = []
    @State private var showingGallery = false
    @State private var viewingDayAssets: DayAssets?
    @State private var viewingDayPosted: DayPosted?
    @Namespace private var namespace

    init(trip: Trip) {
        self.trip = trip
        let start = trip.startDate
        let end = trip.endDate ?? Date.distantFuture
        _chunks = Query(filter: #Predicate<TrackChunk> { $0.endDate >= start && $0.startDate <= end }, sort: \TrackChunk.startDate)
        _candidateStays = Query(filter: #Predicate<Stay> { $0.arrival <= end && ($0.departure ?? end) >= start }, sort: \Stay.arrival)
    }

    private var stays: [Stay] {
        candidateStays.filter { ($0.departure ?? Date()) >= trip.startDate }
    }

    private var photos: [TripPhoto] { (trip.photos ?? []).sorted { $0.takenAt < $1.takenAt } }


    var body: some View {
        Group {
            // A run or a ride keeps its figures first; a trip reads as an album, day by day.
            if trip.isRecording { workoutPage } else { albumPage }
        }
        .task(id: trip.interval) {
            guard DayPhotos.canRead else { return }
            let interval = trip.interval
            libraryPhotos = await Task.detached(priority: .userInitiated) { DayPhotos.assets(in: interval) }.value
        }
        .sheet(isPresented: $showingGallery) {
            PhotoGallerySheet(title: trip.title, subtitle: trip.dateRangeText, assets: libraryPhotos)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("更多", systemImage: "ellipsis") {
                    Button("编辑", systemImage: "pencil") { showingEdit = true }
                    ShareCardButton(makeContent: {
                        ShareCardContent(title: "\(trip.coverEmoji) \(trip.title)",
                                         subtitle: trip.dateRangeText,
                                         chunks: chunks, stays: stays,
                                         stats: shareStats)
                    })
                    ShareLink(item: GPXDocument(name: trip.title, chunks: chunks, stays: stays),
                              preview: SharePreview("\(trip.title).gpx")) {
                        Label("导出 GPX", systemImage: "square.and.arrow.up")
                    }
                    if !neighbours.isEmpty {
                        Divider()
                        ForEach(neighbours) { other in
                            Button { merging = other } label: {
                                Label("与“\(other.title)”合并", systemImage: "arrow.triangle.merge")
                                Text(other.dateRangeText)
                            }
                        }
                    }
                    Divider()
                    Button(trip.isRecording ? "删除记录" : "删除旅程", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                }
            }
        }
        .sheet(isPresented: $showingEdit) { EditTripSheet(trip: trip) }
        .sheet(item: $selectedStay) { StayDetailView(stay: $0) }
        .fullScreenCover(item: $viewingPhoto) { PhotoPager(photos: photos, selection: $0.id) }
        .fullScreenCover(item: $viewingDayAssets) { AssetPager(assets: $0.assets, selection: $0.id) }
        .fullScreenCover(item: $viewingDayPosted) { PhotoPager(photos: $0.photos, selection: $0.id) }
        .fullScreenCover(isPresented: $showingMap) {
            DayMapScreen(title: trip.title, chunks: chunks, stays: stays,
                         livePoints: trip.isActive ? engine.pendingPoints : [])
                .navigationTransition(.zoom(sourceID: "trip-map", in: namespace))
        }
        .confirmationDialog(trip.isRecording ? "结束这次记录？" : "结束这段旅程？", isPresented: $confirmingEnd, titleVisibility: .visible) {
            Button(trip.isRecording ? "结束记录" : "结束旅程") { withAnimation { engine.endTrip(trip) } }
        } message: {
            Text("之后仍会继续自动记录日常轨迹。")
        }
        .confirmationDialog("删除“\(trip.title)”？", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button(trip.isRecording ? "删除记录" : "删除旅程", role: .destructive) {
                if trip.isActive { engine.endTrip(trip) }
                PostcardMail.cancel(for: trip.id)
                context.delete(trip)
                try? context.save()
                dismiss()
            }
        } message: {
            Text("照片和备注会被删除，轨迹和地点仍保留在每天的记录里。")
        }
        .confirmationDialog("把“\(merging?.title ?? "")”并进这段旅程？", isPresented: Binding(
            get: { merging != nil }, set: { if !$0 { merging = nil } }), titleVisibility: .visible, presenting: merging) { other in
            Button("合并") { merge(other) }
        } message: { other in
            Text("合并后是\(Self.mergedRange(trip, other))，两段的照片和备注都会留下。")
        }
        .onChange(of: pickerItems) { _, items in importPhotos(items) }
    }

    private var workoutPage: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    mapCard
                    if trip.isActive { endButton }
                    metrics
                    photosSection(proxy)
                    if libraryPhotos.isEmpty && photos.isEmpty { addPhotosRow }
                    notesSection
                    if !trip.isActive && !stays.isEmpty {
                        PostcardInvite(trip: trip, stays: stays, chunks: chunks, assets: libraryPhotos)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
        }
        .navigationTitle("\(trip.coverEmoji) \(trip.title)")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: The album

    private var albumPage: some View {
        // Gone through once for the whole page, not again for every row on it.
        let tripStays = TripAlbum.stays(candidateStays, in: trip.interval)
        let days = TripAlbum.days(of: trip.interval, stays: tripStays)
        let cities = TripAlbum.cities(of: tripStays)
        let firsts = Self.mustSeeFirsts(tripStays)
        let spread = dayPhotos(days, stays: tripStays)
        return ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                cover(tripStays, cities: cities)
                // Lazy: a journey of months has hundreds of days, built as they come into view.
                LazyVStack(alignment: .leading, spacing: 40) {
                    VStack(alignment: .leading, spacing: 20) {
                        figures(tripStays, cities: cities.count)
                        if trip.isActive { endButton }
                    }
                    ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                        daySection(day, photos: spread[index], firsts: firsts)
                    }
                    ending
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 32)
        }
        .nightDetailPage(title: "\(trip.coverEmoji) \(trip.title)")
    }

    /// The map of where it went, its name over the map's foot, and when and through which cities.
    private func cover(_ tripStays: [Stay], cities: [String]) -> some View {
        NightHero(title: "\(trip.coverEmoji) \(trip.title)", subtitle: cities.joined(separator: " → "),
                         recentreLabel: "查看地图", moved: false, onRecentre: {},
                         accessory: chunks.isEmpty && tripStays.isEmpty ? nil : AnyView(mapButton)) {
            TrackMap(chunks: chunks, stays: tripStays, livePoints: trip.isActive ? engine.pendingPoints : [], interactive: false,
                     mapStyle: .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll), glow: true)
                .allowsHitTesting(false)
                .overlay {
                    if chunks.isEmpty && tripStays.isEmpty {
                        Label(trip.isActive ? "出发后轨迹会出现在这里" : "这段时间没有轨迹", systemImage: "map")
                            .font(.headline).foregroundStyle(FootprintNight.secondary)
                    }
                }
                .contentShape(.rect)
                .onTapGesture { if !(chunks.isEmpty && tripStays.isEmpty) { showingMap = true } }
        } eyebrow: {
            Text(verbatim: trip.dateRangeText).foregroundStyle(TrackMap.light)
        }
        .matchedTransitionSource(id: "trip-map", in: namespace)
    }

    private var mapButton: some View {
        Button { showingMap = true } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(Text("查看地图"))
    }

    /// How long, how many cities, how far, and in how many countries when more than one.
    private func figures(_ tripStays: [Stay], cities: Int) -> some View {
        let countries = TripAlbum.countries(of: tripStays)
        return HStack(alignment: .top, spacing: 10) {
            DetailFigure(text: "\(Calendar.current.days(in: trip.interval).count)", label: String(localized: "天数", bundle: .appLanguage))
            DetailFigure(text: "\(cities)", label: String(localized: "城市", bundle: .appLanguage))
            DetailFigure(text: Format.distance(distance), label: String(localized: "距离", bundle: .appLanguage))
            if countries.count > 1 {
                DetailFigure(text: "\(countries.count)", label: String(localized: "国家和地区", bundle: .appLanguage))
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, -8)
    }

    /// One day: which, when and where, its places in order, and the photos taken that day.
    private func daySection(_ day: TripAlbumDay, photos: [AlbumPhoto], firsts: Set<PersistentIdentifier>) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { navigator.show(day: day.date) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: String(format: "DAY %02d", day.number))
                        .font(.caption.weight(.bold))
                        .tracking(2)
                        .foregroundStyle(TrackMap.light)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: day.date.formatted(.dateTime.month().day().weekday(.abbreviated).locale(appLocale)))
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                        Image(systemName: "chevron.forward")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(FootprintNight.tertiary)
                    }
                    if !day.cities.isEmpty {
                        Text(verbatim: day.cities.joined(separator: " → "))
                            .font(.subheadline)
                            .foregroundStyle(FootprintNight.secondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 4)
            if !day.places.isEmpty { dayPlaces(day, firsts: firsts) }
            if !photos.isEmpty { daySpread(photos) }
        }
    }

    /// The day's places as on its timeline, one short line each: when, what kind, what.
    private func dayPlaces(_ day: TripAlbumDay, firsts: Set<PersistentIdentifier>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(day.places) { stay in
                Button { selectedStay = stay } label: {
                    HStack(spacing: 12) {
                        Text(verbatim: stay.arrival >= day.interval.start ? Self.clock(stay.arrival, zone: stay.localTimeZone) : "")
                            .font(.footnote)
                            .monospacedDigit()
                            .foregroundStyle(FootprintNight.secondary)
                            .frame(width: 44, alignment: .leading)
                        PlaceMark(category: stay.category, isLandmark: stay.isLandmark, size: 20)
                            .frame(width: 22, height: 22)
                        Text(verbatim: stay.displayName)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        // On the right, a place worth a lifetime says so, as it does on 足迹;
                        // any other says how long, where there was a stay to measure.
                        if firsts.contains(stay.persistentModelID) {
                            MustSeeTag(compact: true)
                        } else if let departure = stay.departure, !stay.isRecalled {
                            Text(Self.overnight(stay, until: departure) ? String(localized: "过夜", bundle: .appLanguage)
                                                                         : Format.duration(departure.timeIntervalSince(stay.arrival)))
                                .font(.footnote)
                                .monospacedDigit()
                                .foregroundStyle(FootprintNight.secondary)
                                .fixedSize()
                        }
                    }
                    .padding(.vertical, 8)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .background(alignment: .topLeading) {
            // The day's line, through the marks.
            if day.places.count > 1 {
                Rectangle().fill(TrackMap.light.opacity(0.25))
                    .frame(width: 1.5)
                    .padding(.vertical, 19)
                    .padding(.leading, Self.lineInset - 4)
            }
        }
        .padding(.horizontal, 4)
    }

    /// The first place of the trip under each place worth a lifetime: the tag goes there once,
    /// not on every temple in a city that counts as one.
    private static func mustSeeFirsts(_ stays: [Stay]) -> Set<PersistentIdentifier> {
        var seen = Set<String>(), firsts = Set<PersistentIdentifier>()
        for stay in stays {
            if let place = MustSee.place(for: stay), seen.insert(place.id).inserted { firsts.insert(stay.persistentModelID) }
        }
        return firsts
    }

    /// A night spent there: into the next morning, at a hotel or home, or any stay of most of a night.
    static func overnight(_ stay: Stay, until departure: Date) -> Bool {
        guard !Calendar.current.isDate(stay.arrival, inSameDayAs: departure) else { return false }
        return [.hotel, .home].contains(stay.category) || departure.timeIntervalSince(stay.arrival) >= 6 * 3600
    }

    /// From the day's left edge to its line: past the times and to the middle of the marks.
    /// The photos below start here too.
    static let lineInset: CGFloat = 4 + 44 + 12 + 10.25

    /// "08:36", as on the timeline.
    private static func clock(_ date: Date, zone: TimeZone?) -> String {
        date.formatted(.verbatim("\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                 timeZone: zone ?? .current, calendar: .current))
    }

    /// The day's photos in a row that swipes sideways; a tap opens them full screen.
    private func daySpread(_ photos: [AlbumPhoto]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 6) {
                ForEach(photos.indices, id: \.self) { index in
                    Button { open(photos, at: index) } label: {
                        Group {
                            switch photos[index] {
                            case .library(let asset): AssetThumbnail(asset: asset, side: 96)
                            case .posted(let photo): PhotoThumbnail(photo: photo, cornerRadius: 12).frame(width: 96, height: 96)
                            }
                        }
                    }
                    .buttonStyle(PressableStyle())
                }
            }
        }
        .scrollIndicators(.hidden)
        .frame(height: 96)
        // Lined up with the day's line, not with the times.
        .padding(.leading, Self.lineInset)
    }

    private func open(_ photos: [AlbumPhoto], at index: Int) {
        switch photos[index] {
        case .library(let asset):
            viewingDayAssets = DayAssets(id: asset.localIdentifier, assets: photos.compactMap(\.asset))
        case .posted(let photo):
            viewingDayPosted = DayPosted(id: photo.id, photos: photos.compactMap(\.posted))
        }
    }

    /// Each day's photos, in the order taken: the library's from that day, and any added by
    /// hand to the trip or to one of its places.
    private func dayPhotos(_ days: [TripAlbumDay], stays: [Stay]) -> [[AlbumPhoto]] {
        var result = Array(repeating: [AlbumPhoto](), count: days.count)
        let posted = (photos + stays.flatMap { $0.photos ?? [] }).removingDuplicates()
        let all = posted.map(AlbumPhoto.posted) + libraryPhotos.map(AlbumPhoto.library)
        for photo in all.sorted(by: { $0.date < $1.date }) {
            if let index = TripAlbum.dayIndex(for: photo.date, in: days) { result[index].append(photo) }
        }
        return result
    }

    /// After the days: the story in words, all the photos, and the postcard.
    private var ending: some View {
        VStack(alignment: .leading, spacing: 24) {
            notesSection
            HStack(spacing: 12) {
                PhotosPicker(selection: $pickerItems, maxSelectionCount: 30, matching: .images) {
                    Label("添加照片", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                if isImporting { ProgressView() }
            }
            .font(.subheadline.weight(.semibold))
            if !trip.isActive && !stays.isEmpty {
                PostcardInvite(trip: trip, stays: stays, chunks: chunks, assets: libraryPhotos)
            }
        }
    }

    /// The finished trips just before and just after this one, within a few days of it, that it
    /// could be joined with: often one stay split in two where no photos were taken.
    private var neighbours: [Trip] {
        guard !trip.isRecording, !trip.isActive else { return [] }
        let others = finishedTrips.filter { $0.id != trip.id }
        let reach: TimeInterval = 6 * 86_400
        let before = others.last { $0.interval.end <= trip.startDate && trip.startDate.timeIntervalSince($0.interval.end) <= reach }
        let after = others.first { $0.startDate >= trip.interval.end && $0.startDate.timeIntervalSince(trip.interval.end) <= reach }
        return [before, after].compactMap { $0 }
    }

    private static func mergedRange(_ a: Trip, _ b: Trip) -> String {
        Trip.rangeText(DateInterval(start: min(a.startDate, b.startDate), end: max(a.interval.end, b.interval.end)))
    }

    /// Keeps this trip's name, stretches it over both, and brings the other's photos and notes in.
    private func merge(_ other: Trip) {
        let start = min(trip.startDate, other.startDate)
        let end = max(trip.interval.end, other.interval.end)
        for photo in other.photos ?? [] { photo.trip = trip }
        let note = other.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty {
            trip.notes = trip.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? note : trip.notes + "\n\n" + note
        }
        PostcardMail.cancel(for: other.id)
        context.delete(other)
        trip.startDate = start
        trip.endDate = end
        try? context.save()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private var mapCard: some View {
        Button { showingMap = true } label: {
            TrackMap(chunks: chunks, stays: stays, livePoints: trip.isActive ? engine.pendingPoints : [], interactive: false)
                .allowsHitTesting(false)
                .frame(height: 280)
                .clipShape(.card)
                .overlay {
                    if chunks.isEmpty && stays.isEmpty {
                        ZStack {
                            Rectangle().fill(.black.opacity(0.55))
                            Label(trip.isActive ? "出发后轨迹会出现在这里" : "这段时间没有轨迹", systemImage: "map")
                                .font(.headline).foregroundStyle(.secondary)
                        }
                        .clipShape(.card)
                    } else {
                        Label("查看地图", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .glassEffect(.regular, in: .capsule)
                            .padding(12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    }
                }
        }
        .buttonStyle(PressableStyle())
        .matchedTransitionSource(id: "trip-map", in: namespace)
    }

    private var endButton: some View {
        Button { confirmingEnd = true } label: {
            Label(trip.isRecording ? "结束记录" : "结束旅程", systemImage: "flag.checkered")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
        }
        .cardAction()
    }

    private var distance: Double {
        chunks.reduce(0) { $0 + $1.distance } + (trip.isActive ? TrackPoint.distance(of: engine.pendingPoints) : 0)
    }

    /// Each stretch's climb, unpacked and added up once however often the page is drawn.
    @State private var climbs = Climbs()
    private final class Climbs {
        private var known: [PersistentIdentifier: (count: Int, end: Date, gain: Double)] = [:]
        func total(of chunks: [TrackChunk]) -> Double {
            chunks.reduce(0) { sum, chunk in
                if let kept = known[chunk.persistentModelID], kept.count == chunk.pointCount, kept.end == chunk.endDate { return sum + kept.gain }
                let gain = TrackPoint.elevationGain(of: chunk.points)
                known[chunk.persistentModelID] = (chunk.pointCount, chunk.endDate, gain)
                return sum + gain
            }
        }
    }

    private var elevationGain: Double {
        climbs.total(of: chunks)
    }

    /// Minutes per kilometre on foot, average speed on a bike, as fitness apps show them.
    private var paceText: String {
        let seconds = trip.interval.duration
        guard distance > 50, seconds > 0 else { return "—" }
        if trip.activity == .cycling { return Format.speed(distance / seconds) }
        return Format.pace(secondsPerKilometre: seconds / (distance / 1000))
    }

    private var shareStats: [(String, String)] {
        let distanceStat = (String(localized: "距离", bundle: .appLanguage), Format.distance(distance))
        if trip.isRecording {
            return [distanceStat,
                    (String(localized: "用时", bundle: .appLanguage), Format.duration(trip.interval.duration)),
                    (String(localized: "爬升", bundle: .appLanguage), Format.elevation(elevationGain))]
        }
        return [distanceStat,
                (String(localized: "天数", bundle: .appLanguage), "\(Calendar.current.days(in: trip.interval).count)"),
                (String(localized: "地点", bundle: .appLanguage), "\(stays.count)")]
    }

    /// A run or a ride's figures, as fitness apps show them.
    private var metrics: some View {
        MetricGrid {
            MetricTile(title: "距离", value: Format.distance(distance),
                       symbol: "point.topright.arrow.triangle.backward.to.point.bottomleft.scurvepath", tint: Theme.brand)
            MetricTile(title: "用时", value: Format.duration(trip.interval.duration), symbol: "clock.fill", tint: Theme.brand)
            MetricTile(title: trip.activity == .cycling ? "均速" : "配速", value: paceText, symbol: "speedometer", tint: Theme.brand)
            MetricTile(title: "爬升", value: Format.elevation(elevationGain), symbol: "mountain.2.fill", tint: Theme.brand)
        }
    }

    private var addButton: some View {
        HStack(spacing: 8) {
            if isImporting { ProgressView() }
            PhotosPicker(selection: $pickerItems, maxSelectionCount: 30, matching: .images) {
                Label("添加", systemImage: "plus").font(.subheadline.weight(.semibold))
            }
        }
    }

    /// One place for the trip's photos: the ones the library has from those days, in a row
    /// that opens down the page, and under them any added by hand (from another camera, or
    /// someone else's phone).
    @ViewBuilder
    private func photosSection(_ proxy: ScrollViewProxy) -> some View {
        if !libraryPhotos.isEmpty || !photos.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if libraryPhotos.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Text("照片").font(.title3.bold())
                        Text("\(photos.count)").font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        addButton
                    }
                } else {
                    PhotoStack(assets: libraryPhotos, accessory: AnyView(addButton),
                               onFold: { proxy.scrollTo(PhotoStack.anchor, anchor: .top) }) { showingGallery = true }
                }
                if !photos.isEmpty {
                    if !libraryPhotos.isEmpty {
                        Text("你添加的 \(photos.count) 张").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 6) {
                            ForEach(photos) { photo in
                                Button { viewingPhoto = photo } label: {
                                    PhotoThumbnail(photo: photo, cornerRadius: Theme.tileRadius)
                                        .frame(width: 96, height: 96)
                                }
                                .buttonStyle(PressableStyle())
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                    .frame(height: 96)
                }
            }
        }
    }

    /// With no photos at all, a quiet line rather than a second, empty photo section.
    private var addPhotosRow: some View {
        PhotosPicker(selection: $pickerItems, maxSelectionCount: 30, matching: .images) {
            HStack(spacing: 12) {
                Image(systemName: "photo.badge.plus").font(.title3).foregroundStyle(.tint)
                Text(trip.isRecording ? "为这次记录添加照片" : "为这段旅程添加照片").font(.subheadline.weight(.medium))
                Spacer()
                if isImporting { ProgressView() }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(16)
            .background(.background.secondary, in: .card)
        }
        .buttonStyle(.plain)
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "备注")
            TextField(trip.isRecording ? "记下这次的感受…" : "记下这段旅程的故事…", text: $trip.notes, axis: .vertical)
                .lineLimit(3...12)
                .padding(16)
                .background(.background.secondary, in: .card)
                .onSubmit { try? context.save() }
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        isImporting = true
        Task {
            for item in items {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      // Without a date or place of its own, a photo added to a past trip belongs to its
                      // start, not to now and here.
                      let photo = PhotoImport.makePhoto(from: data, fallbackDate: trip.isActive ? Date() : trip.startDate,
                                                        fallbackCoordinate: trip.isActive ? engine.currentLocation?.coordinate : nil) else { continue }
                photo.trip = trip
                context.insert(photo)
            }
            try? context.save()
            pickerItems = []
            isImporting = false
        }
    }
}

struct EditTripSheet: View {
    @Bindable var trip: Trip
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var emoji = ""
    @State private var startDate = Date()
    @State private var endDate = Date()

    var body: some View {
        NavigationStack {
            CardForm {
                CardSection("名称") {
                    TextField("旅程名称", text: $title)
                    EmojiPicker(selection: $emoji)
                }
                CardSection("时间") {
                    DatePicker("开始", selection: $startDate, in: ...(trip.isActive ? Date() : endDate))
                    if !trip.isActive {
                        DatePicker("结束", selection: $endDate, in: startDate...Date())
                    }
                }
            }
            .navigationTitle("编辑旅程")
            .solidSheetBarWhenScrolled()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", systemImage: "checkmark") {
                        trip.title = title.trimmingCharacters(in: .whitespaces)
                        trip.coverEmoji = emoji
                        trip.startDate = startDate
                        if !trip.isActive { trip.endDate = endDate }
                        try? context.save()
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                title = trip.title
                emoji = trip.coverEmoji
                startDate = trip.startDate
                endDate = trip.endDate ?? Date()
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A photo on a day of the album: one from the library, or one added by hand.
private enum AlbumPhoto {
    case library(PHAsset)
    case posted(TripPhoto)

    var date: Date {
        switch self {
        case .library(let asset): asset.creationDate ?? .distantPast
        case .posted(let photo): photo.takenAt
        }
    }

    var asset: PHAsset? { if case .library(let asset) = self { asset } else { nil } }
    var posted: TripPhoto? { if case .posted(let photo) = self { photo } else { nil } }
}

private struct DayAssets: Identifiable {
    let id: String
    let assets: [PHAsset]
}

private struct DayPosted: Identifiable {
    let id: UUID
    let photos: [TripPhoto]
}
