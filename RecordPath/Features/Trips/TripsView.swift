import SwiftUI
import SwiftData
import CoreLocation

struct TripsView: View {
    @Binding var showingSettings: Bool
    @Environment(LocationEngine.self) private var engine
    @Query(sort: \Trip.startDate, order: .reverse) private var all: [Trip]
    @State private var showingNewTrip = false
    @State private var showingNewRecording = false
    @AppStorage("trips.list") private var list = ListKind.trips
    /// The year shown, or 0 for every year.
    @State private var year = 0
    /// The kind of workout shown, or nil for every kind.
    @State private var activity: ActivityType?
    /// How far each workout went, by its ID.
    @State private var distances: [UUID: Double] = [:]
    @Environment(\.modelContext) private var context
    @State private var importingPhotos = false
    @AppStorage("photoImport.lastRun") private var photoImportRun: Double = 0

    enum ListKind: String { case trips, recordings }

    private var openRecording: Trip? { all.first { $0.isActive && $0.isRecording } }
    private var openTrip: Trip? { all.first { $0.isActive && !$0.isRecording } }
    private var trips: [Trip] { all.filter { !$0.isActive && !$0.isRecording } }
    private var recordings: [Trip] { all.filter { !$0.isActive && $0.isRecording } }
    /// The workouts of the kind picked; all of them when that kind has none left.
    private var workouts: [Trip] {
        guard let activity, recordings.contains(where: { $0.activity == activity }) else { return recordings }
        return recordings.filter { $0.activity == activity }
    }

    var body: some View {
        // Sorted out once: each reads every trip.
        let trips = trips, recordings = recordings
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let openRecording {
                        NavigationLink(value: openRecording) { ActiveTripCard(trip: openRecording) }
                            .buttonStyle(PressableStyle())
                    }
                    if let openTrip {
                        NavigationLink(value: openTrip) { ActiveTripCard(trip: openTrip) }
                            .buttonStyle(PressableStyle())
                    } else if trips.isEmpty && recordings.isEmpty {
                        startCard
                    }

                    Picker("列表", selection: $list.animation(Theme.quick)) {
                        Text("旅程 \(trips.count)").tag(ListKind.trips)
                        Text("运动 \(recordings.count)").tag(ListKind.recordings)
                    }
                    .pickerStyle(.segmented)
                    .padding(.top, 4)

                    // Until the library has been scanned, past trips can only come from it.
                    if list == .trips && photoImportRun == 0 {
                        PhotoImportCard(title: "从相册找回以前的旅程",
                                        subtitle: "用照片的拍摄地点补上去过的地方，漫迹会从中找出过去的旅程") {
                            importingPhotos = true
                        }
                    }
                    if list == .trips { FoundTripsSection(trips: all.filter { !$0.isRecording }) }

                    let items = list == .trips ? trips : workouts
                    let years = years(of: items)
                    if items.isEmpty {
                        emptyState
                    } else {
                        if list == .recordings {
                            WorkoutSummary(workouts: shown(items), distances: distances)
                            if Set(recordings.compactMap(\.activity)).count > 1 || years.count > 1 { workoutFilter(items) }
                        } else if years.count > 1 {
                            yearFilter(items)
                        }
                        // A year at a time, with how much happened in it.
                        LazyVStack(alignment: .leading, spacing: 14, pinnedViews: .sectionHeaders) {
                            ForEach(byYear(items), id: \.year) { group in
                                Section {
                                    ForEach(group.trips) { trip in
                                        NavigationLink(value: trip) {
                                            if list == .trips { TripCard(trip: trip) } else { TripRow(trip: trip, distance: distances[trip.id] ?? 0) }
                                        }
                                        .buttonStyle(PressableStyle())
                                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                                    }
                                } header: {
                                    YearHeader(year: group.year, trips: group.trips, workouts: list == .recordings)
                                }
                            }
                        }
                        .id("\(list)-\(year)-\(activity?.rawValue ?? "")")
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .tabTitle("旅程")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("新建", systemImage: "plus") {
                        Button("新旅程", systemImage: "suitcase") { showingNewTrip = true }
                        Button("开始记录", systemImage: "record.circle") { showingNewRecording = true }
                            .disabled(engine.activeTripID != nil)
                    }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    ProfileToolbarButton(showingSettings: $showingSettings)
                }
            }
            .onChange(of: list) { year = 0 }
            .task(id: recordings.map(\.id)) { distances = await Self.distances(in: context.container) }
            .navigationDestination(for: Trip.self) { TripDetailView(trip: $0) }
            .sheet(isPresented: $showingNewTrip) { NewTripSheet() }
            .sheet(isPresented: $showingNewRecording) { NewRecordingSheet() }
            .sheet(isPresented: $importingPhotos) { PhotoImportSheet() }
        }
    }

    /// What the year picked leaves of the list.
    private func shown(_ items: [Trip]) -> [Trip] { byYear(items).flatMap(\.trips) }

    /// Every recording's distance: the tracks filed under it.
    private static func distances(in container: ModelContainer) async -> [UUID: Double] {
        await Task.detached(priority: .userInitiated) { distances(in: ModelContext(container)) }.value
    }

    nonisolated private static func distances(in context: ModelContext) -> [UUID: Double] {
        var descriptor = FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.tripID != nil })
        descriptor.propertiesToFetch = [\.tripID, \.distance]
        var sums: [UUID: Double] = [:]
        for chunk in (try? context.fetch(descriptor)) ?? [] {
            if let id = chunk.tripID { sums[id, default: 0] += chunk.distance }
        }
        return sums
    }

    /// One row for the workouts: the kinds to pick from, and the year at its end.
    private func workoutFilter(_ items: [Trip]) -> some View {
        let kinds = ActivityType.allCases.filter { kind in recordings.contains { $0.activity == kind } }
        return HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    if kinds.count > 1 {
                        kindChip(nil)
                        ForEach(kinds) { kindChip($0) }
                    }
                }
            }
            .scrollIndicators(.hidden)
            // Chips running under the year fade out rather than being cut off.
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
            if years(of: items).count > 1 {
                Menu {
                    Picker("年份", selection: $year.animation(Theme.quick)) {
                        Text(verbatim: String(localized: "route.span.all", defaultValue: "全部", bundle: .appLanguage)).tag(0)
                        ForEach(years(of: items), id: \.self) { Text(verbatim: String($0)).tag($0) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(verbatim: year == 0 ? String(localized: "年份", bundle: .appLanguage) : String(year))
                            .font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold)).opacity(0.6)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .foregroundStyle(year == 0 ? Color.primary : Color.black)
                    .background(year == 0 ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(Theme.brand), in: .capsule)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func kindChip(_ kind: ActivityType?) -> some View {
        let selected = activity == kind
        return Button {
            withAnimation(Theme.quick) { activity = kind }
        } label: {
            HStack(spacing: 5) {
                if let kind { Image(systemName: kind.symbol).font(.footnote.weight(.semibold)) }
                Text(verbatim: kind?.title ?? String(localized: "route.span.all", defaultValue: "全部", bundle: .appLanguage)).font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .foregroundStyle(selected ? Color.black : Color.primary)
            .background(selected ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(.quaternary.opacity(0.6)), in: .capsule)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: activity)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func years(of items: [Trip]) -> [Int] {
        Set(items.map { Calendar.current.component(.year, from: $0.startDate) }).sorted(by: >)
    }

    private func byYear(_ items: [Trip]) -> [(year: Int, trips: [Trip])] {
        let groups = Dictionary(grouping: items) { Calendar.current.component(.year, from: $0.startDate) }
        return groups
            .filter { year == 0 || $0.key == year || groups[year] == nil }
            .map { ($0.key, $0.value.sorted { $0.startDate > $1.startDate }) }
            .sorted { $0.year > $1.year }
    }

    private func yearFilter(_ items: [Trip]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip(String(localized: "route.span.all", defaultValue: "全部", bundle: .appLanguage), count: items.count, value: 0)
                ForEach(years(of: items), id: \.self) { y in
                    chip(String(y), count: items.filter { Calendar.current.component(.year, from: $0.startDate) == y }.count, value: y)
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func chip(_ title: String, count: Int, value: Int) -> some View {
        let selected = year == value
        return Button {
            withAnimation(Theme.quick) { year = value }
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: title).font(.subheadline.weight(.semibold))
                Text("\(count)").font(.caption.weight(.bold)).opacity(0.7)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .foregroundStyle(selected ? Color.black : Color.primary)
            .background(selected ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(.quaternary.opacity(0.6)), in: .capsule)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: year)
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: list == .trips ? "suitcase" : "figure.hiking")
                .font(.largeTitle)
                .foregroundStyle(.tertiary)
            Text(list == .trips
                 ? "旅程把几天的轨迹、地点和照片收在一起。也可以为已经过去的日子补建旅程，轨迹会自动归入。"
                 : "徒步、跑步和骑行会出现在这里。在“今天”页右上角开始记录，在 Apple Watch 上记录，或者在设置里从“健康”导入。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if list == .recordings, engine.activeTripID == nil {
                Button("开始记录", systemImage: "record.circle") { showingNewRecording = true }
                    .buttonStyle(.bordered)
                    .tint(Theme.brand)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 20)
    }

    private var startCard: some View {
        Button { showingNewTrip = true } label: {
            HStack(spacing: 16) {
                Image(systemName: "suitcase.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.8))
                    .frame(width: 64, height: 64)
                    .background(RoundedRectangle.tile.fill(Theme.brand.gradient))
                VStack(alignment: .leading, spacing: 4) {
                    Text("开始一段旅程").font(.title3.bold())
                    Text("出游或出差的几天，轨迹和地点会自动收进来。").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "plus.circle.fill").font(.title).foregroundStyle(Theme.brand)
            }
            .padding(16)
            .background(.background.secondary, in: .card)
        }
        .buttonStyle(PressableStyle())
    }
}

private struct ActiveTripCard: View {
    let trip: Trip
    @Query private var chunks: [TrackChunk]
    @Environment(LocationEngine.self) private var engine

    init(trip: Trip) {
        self.trip = trip
        let start = trip.startDate
        _chunks = Query(filter: #Predicate<TrackChunk> { $0.endDate >= start })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                PulsingDot(color: Theme.recording)
                Text(trip.activity.map { String(localized: "\($0.title)记录中", bundle: .appLanguage) }
                     ?? String(localized: "旅程进行中", bundle: .appLanguage))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.recording)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            HStack(spacing: 12) {
                Text(trip.coverEmoji).font(.system(size: 40))
                Text(trip.title).font(.title2.bold()).lineLimit(2)
            }
            HStack(spacing: 24) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    statistic(title: "用时", value: Format.duration(context.date.timeIntervalSince(trip.startDate)), splits: false)
                }
                statistic(title: "距离", value: Format.distance(chunks.reduce(0) { $0 + $1.distance }
                                                             + TrackPoint.distance(of: engine.pendingPoints)))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle.card
                .fill(.background.secondary)
                .overlay(RoundedRectangle.card.stroke(Theme.recording.opacity(0.4), lineWidth: 1))
        }
        .foregroundStyle(.primary)
    }

    private func statistic(title: LocalizedStringKey, value: String, splits: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Figure(text: value, size: 22, splits: splits)
        }
    }
}

/// The workouts on show in three figures: how many, how far, how long.
private struct WorkoutSummary: View {
    let workouts: [Trip]
    let distances: [UUID: Double]

    var body: some View {
        let count = workouts.count
        HStack(spacing: 0) {
            DayFigure(value: "\(count)", label: count == 1 && appLocalization == "en" ? "workout" : "次运动",
                      symbol: "figure.run", tint: .orange)
            Divider().frame(height: 34)
            DayFigure(value: Format.distance(workouts.reduce(0) { $0 + (distances[$1.id] ?? 0) }), label: "距离",
                      symbol: "point.topright.arrow.triangle.backward.to.point.bottomleft.scurvepath", tint: Theme.brand)
            Divider().frame(height: 34)
            DayFigure(value: time, label: "用时", symbol: "clock.fill", tint: .secondary)
        }
        .padding(.vertical, 12)
        .background(.background.secondary, in: .tile)
    }

    /// The time in one unit, so it stays as short as the figures beside it: "1.5小时", "40分钟".
    private var time: String {
        let seconds = workouts.reduce(0) { $0 + $1.interval.duration }
        guard seconds >= 3600 else { return Format.duration(seconds) }
        return Measurement(value: seconds / 3600, unit: UnitDuration.hours)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                    numberFormatStyle: .number.precision(.fractionLength(0...1))).locale(appLocale))
    }
}

/// A workout as a picture card: its route, how far and how long on the picture, and under it
/// one line with what and where on the left and when on the right.
struct TripRow: View {
    let trip: Trip
    var distance: Double = 0
    @Environment(\.modelContext) private var context
    @State private var city: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TripCover(trip: trip)
                .frame(height: 132)
                .overlay(alignment: .topLeading) {
                    Text(trip.coverEmoji)
                        .font(.title3)
                        .frame(width: 38, height: 38)
                        .background(.regularMaterial, in: .circle)
                        .padding(10)
                }
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 6) {
                        if let count = trip.photos?.count, count > 0 {
                            Label("\(count)", systemImage: "photo.fill").labelStyle(.titleAndIcon)
                        }
                        Text(verbatim: figures)
                    }
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.regularMaterial, in: .capsule)
                    .padding(10)
                }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: name).font(.headline).lineLimit(1)
                Spacer(minLength: 0)
                Text(verbatim: when).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary)
        .clipShape(.tile)
        .contentShape(.tile)
        .foregroundStyle(.primary)
        .task(id: trip.id) { city = await Self.city(of: trip.id, in: context.container) }
    }

    /// The name it was given; one that was never named ("骑行 · 10月22日") reads as what it was
    /// and where, since the date stands beside it.
    private var name: String {
        guard let activity = trip.activity, Self.isUnnamed(trip.title) else { return trip.title }
        return city.map { "\($0) · \(activity.title)" } ?? activity.title
    }

    /// "10月22日 09:00–10:00": the year is the heading the card sits under.
    private var when: String {
        let interval = trip.interval
        guard interval.duration > 0 else { return interval.start.formatted(.dateTime.month().day().locale(appLocale)) }
        return (interval.start..<interval.end).formatted(.interval.month().day().hour().minute().locale(appLocale))
    }

    private var figures: String {
        let time = Format.duration(trip.interval.duration)
        return distance > 0 ? "\(Format.distance(distance)) · \(time)" : time
    }

    /// Whether a title is the one given when none was typed: a kind, a dot and a date, in
    /// whichever language the app was in that day.
    static func isUnnamed(_ title: String) -> Bool {
        let parts = title.components(separatedBy: " · ")
        return parts.count == 2 && !parts[0].contains(where: \.isNumber) && parts[1].contains(where: \.isNumber) && parts[1].count <= 20
    }

    private static var cities: [UUID: String] = [:]

    /// The city of the nearest named place to where the workout began, if one is close by.
    @MainActor
    private static func city(of trip: UUID, in container: ModelContainer) async -> String? {
        if let known = cities[trip] { return known }
        let city = await Task.detached(priority: .userInitiated) { () -> String? in
            let context = ModelContext(container)
            let id: UUID? = trip
            var first = FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.tripID == id }, sortBy: [SortDescriptor(\.startDate)])
            first.fetchLimit = 1
            guard let chunk = try? context.fetch(first).first else { return nil }
            let latitude = (chunk.minLatitude + chunk.maxLatitude) / 2, longitude = (chunk.minLongitude + chunk.maxLongitude) / 2
            let south = latitude - 0.3, north = latitude + 0.3, west = longitude - 0.3, east = longitude + 0.3
            let near = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate {
                $0.city != nil && $0.latitude > south && $0.latitude < north && $0.longitude > west && $0.longitude < east
            }))) ?? []
            let here = CLLocation(latitude: latitude, longitude: longitude)
            return near.min { $0.location.distance(from: here) < $1.location.distance(from: here) }?.city
        }.value
        cities[trip] = city
        return city
    }
}

struct NewTripSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var emoji = "🧭"
    @State private var startsNow = true
    @State private var startDate = Calendar.current.date(byAdding: .day, value: -3, to: Date()) ?? Date()
    @State private var endDate = Date()
    @FocusState private var titleFocused: Bool

    var body: some View {
        NavigationStack {
            CardForm {
                CardSection {
                    TextField("名称（可不填），例如“京都赏枫”", text: $title)
                        .focused($titleFocused)
                        .font(.title3)
                    EmojiPicker(selection: $emoji)
                }

                CardSection {
                    Picker("时间", selection: $startsNow.animation()) {
                        Text("从现在开始").tag(true)
                        Text("已经过去的").tag(false)
                    }
                    .pickerStyle(.segmented)
                    if !startsNow {
                        // Past trips are thought of in whole days: first day 00:00 to last day 24:00.
                        DatePicker("第一天", selection: $startDate, in: ...endDate, displayedComponents: .date)
                        DatePicker("最后一天", selection: $endDate, in: startDate...Date(), displayedComponents: .date)
                    }
                } footer: {
                    Text(startsNow ? "从现在起全天记录的轨迹和地点会自动收进这段旅程，回来后在旅程里点“结束旅程”。"
                                   : "这几天里记录的轨迹和地点会自动归入这段旅程。")
                }
            }
            .navigationTitle("新旅程")
            .solidSheetBarWhenScrolled()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(startsNow ? "开始" : "创建", systemImage: "checkmark", action: create)
                }
            }
            .onAppear { titleFocused = true }
            .onChange(of: startsNow) { titleFocused = false }
        }
        .presentationDetents(startsNow ? [.medium, .large] : [.large])
    }

    /// A past trip is named after where it happened ("杭州 · 10月5日"); a new one after when it began.
    private func defaultName(start: Date) -> String {
        guard !startsNow else {
            return String(localized: "\(start.formatted(.dateTime.month().day().hour().minute().locale(appLocale))) 的记录", bundle: .appLanguage)
        }
        let calendar = Calendar.current
        let firstDay = calendar.startOfDay(for: startDate)
        let lastDay = calendar.startOfDay(for: endDate)
        let end = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay
        let days = calendar.isDate(firstDay, inSameDayAs: lastDay)
            ? firstDay.formatted(.dateTime.month().day().locale(appLocale))
            : (firstDay..<lastDay).formatted(.interval.month().day().locale(appLocale))
        let stays = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival >= firstDay && $0.arrival < end }))) ?? []
        let city = Dictionary(grouping: stays.compactMap(\.city), by: { $0 }).max { $0.value.count < $1.value.count }?.key
        return city.map { "\($0) · \(days)" } ?? String(localized: "\(days) 的旅程", bundle: .appLanguage)
    }

    private func create() {
        let calendar = Calendar.current
        let start = startsNow ? Date() : calendar.startOfDay(for: startDate)
        // A name is optional so recording can start with one tap.
        let name = title.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? defaultName(start: start)
        let trip = Trip(title: name, startDate: start)
        trip.coverEmoji = emoji
        if !startsNow {
            let dayAfterLast = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: endDate)) ?? endDate
            trip.endDate = min(dayAfterLast, Date())
        }
        context.insert(trip)
        try? context.save()
        if startsNow {
            // One trip in progress at a time; a recording during it carries on.
            let others = (try? context.fetch(FetchDescriptor<Trip>())) ?? []
            for other in others where other.id != trip.id && other.isActive && !other.isRecording { other.endDate = Date() }
            try? context.save()
        }
        dismiss()
    }
}

/// A row of trip icons to pick from.
struct EmojiPicker: View {
    @Binding var selection: String
    static let options = ["🧭", "🏔️", "🏖️", "🏙️", "✈️", "🚗", "🚲", "🥾", "🏕️", "🎒", "🗻", "🌸", "🍜", "🎡", "🚆", "⛷️"]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Self.options, id: \.self) { item in
                    Button {
                        withAnimation(Theme.quick) { selection = item }
                    } label: {
                        Text(item)
                            .font(.system(size: 28))
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(selection == item ? Theme.brand.opacity(0.2) : .clear))
                            .overlay(Circle().stroke(selection == item ? Theme.brand : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == item ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// "2026 · 6 段 · 41 天", pinned while scrolling through that year.
private struct YearHeader: View {
    let year: Int
    let trips: [Trip]
    /// Workouts are counted, not measured in days.
    var workouts = false

    var body: some View {
        let days = trips.reduce(0) { total, trip in
            let calendar = Calendar.current
            let last = max(trip.interval.start, trip.interval.end.addingTimeInterval(-1))
            return total + (calendar.dateComponents([.day], from: calendar.startOfDay(for: trip.interval.start),
                                                    to: calendar.startOfDay(for: last)).day ?? 0) + 1
        }
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: String(year)).font(.system(.title, design: .rounded, weight: .heavy))
            Text(workouts ? "\(trips.count) 次运动" : "\(trips.count) 段 · \(days) 天")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)
        .background(.background)
    }
}
