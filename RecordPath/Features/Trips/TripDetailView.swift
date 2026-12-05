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
    @Namespace private var namespace

    init(trip: Trip) {
        self.trip = trip
        let start = trip.startDate
        let end = trip.endDate ?? Date.distantFuture
        _chunks = Query(filter: #Predicate<TrackChunk> { $0.endDate >= start && $0.startDate <= end }, sort: \TrackChunk.startDate)
        _candidateStays = Query(filter: #Predicate<Stay> { $0.arrival <= end }, sort: \Stay.arrival)
    }

    private var stays: [Stay] {
        candidateStays.filter { ($0.departure ?? Date()) >= trip.startDate }
    }

    private var photos: [TripPhoto] { (trip.photos ?? []).sorted { $0.takenAt < $1.takenAt } }

    private var countries: [String] {
        stays.compactMap(\.countryCode).removingDuplicates()
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // The route first, then what it added up to; the photos sit with the notes,
                    // as the telling of it.
                    mapCard
                    if trip.isActive { endButton }
                    metrics
                    photosSection(proxy)
                    if libraryPhotos.isEmpty && photos.isEmpty { addPhotosRow }
                    notesSection
                    if !trip.isActive && !stays.isEmpty {
                        PostcardInvite(trip: trip, stays: stays, chunks: chunks, assets: libraryPhotos)
                    }
                    if !trip.isRecording && !stays.isEmpty { daysSection }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
        }
        .navigationTitle("\(trip.coverEmoji) \(trip.title)")
        .navigationBarTitleDisplayMode(.inline)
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

    /// The trip day by day, each day opening its full timeline.
    private var tripDays: [(day: Date, stays: [Stay])] {
        let calendar = Calendar.current
        let days = calendar.days(in: trip.interval)
        return days.map { day in
            let interval = calendar.dayInterval(for: day)
            return (day, stays.filter { $0.arrival < interval.end && ($0.departure ?? Date()) > interval.start })
        }
    }

    private var daysSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "每一天", trailing: "\(tripDays.count) 天")
            ForEach(Array(tripDays.enumerated()), id: \.offset) { index, entry in
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        navigator.show(day: entry.day)
                    } label: {
                        HStack {
                            Text("第 \(index + 1) 天").font(.headline)
                            Text(entry.day.formatted(.dateTime.month().day().weekday(.abbreviated).locale(appLocale)))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Label("当天轨迹", systemImage: "calendar").font(.subheadline).foregroundStyle(.tint)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    if entry.stays.isEmpty {
                        Text("这一天没有停留记录").font(.subheadline).foregroundStyle(.secondary)
                            .padding(.horizontal, 16).padding(.bottom, 12)
                    }
                    ForEach(entry.stays) { stay in
                        Button { selectedStay = stay } label: { PlaceRow(stay: stay, timeOnly: true) }.buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 4)
                .background(.background.secondary, in: .rect(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private var mapCard: some View {
        Button { showingMap = true } label: {
            TrackMap(chunks: chunks, stays: stays, livePoints: trip.isActive ? engine.pendingPoints : [], interactive: false)
                .allowsHitTesting(false)
                .frame(height: 280)
                .clipShape(.rect(cornerRadius: 16, style: .continuous))
                .overlay {
                    if chunks.isEmpty && stays.isEmpty {
                        ZStack {
                            Rectangle().fill(.ultraThinMaterial)
                            Label(trip.isActive ? "出发后轨迹会出现在这里" : "这段时间没有轨迹", systemImage: "map")
                                .font(.headline).foregroundStyle(.secondary)
                        }
                        .clipShape(.rect(cornerRadius: 16, style: .continuous))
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
        .buttonStyle(.glassProminent)
        .tint(.orange)
    }

    private var distance: Double {
        chunks.reduce(0) { $0 + $1.distance } + (trip.isActive ? TrackPoint.distance(of: engine.pendingPoints) : 0)
    }

    private var elevationGain: Double {
        chunks.reduce(0) { $0 + TrackPoint.elevationGain(of: $1.points) }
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

    @ViewBuilder
    private var metrics: some View {
        if trip.isRecording {
            MetricGrid {
                MetricTile(title: "距离", value: Format.distance(distance),
                           symbol: "point.topright.arrow.triangle.backward.to.point.bottomleft.scurvepath", tint: .blue)
                MetricTile(title: "用时", value: Format.duration(trip.interval.duration), symbol: "clock.fill", tint: .orange)
                MetricTile(title: trip.activity == .cycling ? "均速" : "配速", value: paceText, symbol: "speedometer", tint: .green)
                MetricTile(title: "爬升", value: Format.elevation(elevationGain), symbol: "mountain.2.fill", tint: .brown)
            }
        } else {
            tripMetrics
        }
    }

    private var tripMetrics: some View {
        MetricGrid {
            MetricTile(title: "距离", value: Format.distance(distance),
                       symbol: "point.topright.arrow.triangle.backward.to.point.bottomleft.scurvepath", tint: .blue)
            MetricTile(title: "用时", value: Format.duration(trip.interval.duration), symbol: "clock.fill", tint: .orange)
            MetricTile(title: "地点", value: "\(stays.count)", symbol: "mappin.and.ellipse", tint: .pink)
            MetricTile(title: "国家与地区", value: countries.isEmpty ? "—" : countries.map { String.flag(for: $0) }.joined(),
                       symbol: "flag.fill", tint: .red)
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
                                    PhotoThumbnail(photo: photo, cornerRadius: 12)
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
            .background(.background.secondary, in: .rect(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "备注")
            TextField(trip.isRecording ? "记下这次的感受…" : "记下这段旅程的故事…", text: $trip.notes, axis: .vertical)
                .lineLimit(3...12)
                .padding(16)
                .background(.background.secondary, in: .rect(cornerRadius: 14, style: .continuous))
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
