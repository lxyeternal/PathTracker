import SwiftUI
import Photos
import SwiftData
import CoreLocation

struct TodayView: View {
    /// Debug builds launched with -storeShots leave out the button back to today, so a past day
    /// can stand in for today in the store screenshots.
    #if DEBUG
    private static let storeShots = ProcessInfo.processInfo.arguments.contains("-storeShots")
    #else
    private static let storeShots = false
    #endif

    @Binding var showingSettings: Bool
    @Environment(AppNavigator.self) private var navigator
    @State private var showingCalendar = false
    @State private var swipeEdge: Edge = .trailing
    @Environment(LocationEngine.self) private var engine

    var body: some View {
        @Bindable var navigator = navigator
        NavigationStack {
            DayContentView(day: day)
                .id(day)
                .transition(.asymmetric(insertion: .move(edge: swipeEdge).combined(with: .opacity),
                                        removal: .opacity))
                // Swipe sideways to move between days, like flipping pages.
                .simultaneousGesture(
                    DragGesture(minimumDistance: 30)
                        .onEnded { value in
                            let dx = value.translation.width, dy = value.translation.height
                            guard abs(dx) > 90, abs(dx) > abs(dy) * 2, !DaySwipe.isHeld else { return }
                            shift(by: dx > 0 ? -1 : 1)
                        }
                )
                .overlay(alignment: .bottom) {
                    // Opened from a trip, a place or a story: one tap back there. Otherwise,
                    // wherever the days have led, one tap back to today.
                    if let origin = navigator.origin {
                        Button(backTitle(origin), systemImage: "chevron.backward") { navigator.goBack() }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.glassProminent)
                            .foregroundStyle(Theme.onBrand)
                            .controlSize(.large)
                            .padding(.bottom, 10)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if !Calendar.current.isDateInToday(day) && !Self.storeShots {
                        Button("回到今天", systemImage: "arrow.uturn.forward") { backToToday() }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.glassProminent)
                            .foregroundStyle(Theme.onBrand)
                            .controlSize(.large)
                            .padding(.bottom, 10)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(Theme.quick, value: Calendar.current.isDateInToday(day))
                .animation(Theme.quick, value: navigator.origin)
                .navigationDestination(for: DayRoute.self) { DayPage(day: $0.day) }
                .navigationTitle(Format.dayTitle(day))
                // Beside the arrows, not on a line of its own: the day's map starts higher up.
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarLeading) {
                        Button("前一天", systemImage: "chevron.left") { shift(by: -1) }
                        Button("后一天", systemImage: "chevron.right") { shift(by: 1) }
                            .disabled(Calendar.current.isDateInToday(day))
                    }
                    // The day, centred between the arrows and the buttons.
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 1) {
                            Text(Format.dayTitle(day)).font(.headline)
                            Text(Format.daySubtitle(day)).font(.caption).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("选择日期", systemImage: "calendar") { showingCalendar = true }
                    }
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    ToolbarItem(placement: .topBarTrailing) {
                        ProfileToolbarButton(showingSettings: $showingSettings)
                    }
                }
                .sheet(isPresented: $showingCalendar) {
                    DayPickerSheet(day: $navigator.day)
                }
                .sensoryFeedback(.selection, trigger: day)
        }
    }

    private var day: Date { navigator.day }

    private func backTitle(_ section: AppNavigator.Section) -> LocalizedStringKey {
        switch section {
        case .trips: "返回旅程"
        case .world: "返回足迹"
        case .stats: "返回统计"
        case .today: "回到今天"
        }
    }

    private func backToToday() {
        swipeEdge = .trailing
        withAnimation(Theme.quick) { navigator.day = Calendar.current.startOfDay(for: Date()) }
    }

    private func shift(by days: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: days, to: day), next <= Date() else { return }
        swipeEdge = days > 0 ? .trailing : .leading
        withAnimation(Theme.quick) { navigator.day = next }
    }
}

private struct DayPickerSheet: View {
    @Binding var day: Date
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            RecordedDayCalendar(selection: day) { pick($0) }
                .padding(.horizontal)
                .frame(maxHeight: .infinity, alignment: .top)
                .navigationTitle("选择日期")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("今天") { pick(Date()) }
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭", systemImage: "xmark") { dismiss() }
                    }
                }
        }
        .presentationDetents([.height(520), .large])
    }

    private func pick(_ date: Date) {
        withAnimation(Theme.quick) { day = Calendar.current.startOfDay(for: date) }
        dismiss()
    }
}

/// Everything recorded on one calendar day.
struct DayContentView: View {
    @State private var photoAccess = DayPhotos.status
    @AppStorage("timeline.photosOffered") private var photosOffered = false
    /// The latest place at the top, where it can be seen without scrolling; or the day from its start.
    @AppStorage("timeline.newestFirst") private var newestFirst = true
    let day: Date
    @Environment(LocationEngine.self) private var engine
    @Environment(ActivityProvider.self) private var activityProvider
    @Environment(\.placeTagger) private var tagger
    /// Stays and tracks from some hours either side of the day, so a journey over midnight is
    /// seen whole and shown on the day it set off.
    @Query private var candidateStays: [Stay]
    @Query private var nearbyChunks: [TrackChunk]
    @State private var activity: DailyActivity?
    @State private var selectedStay: Stay?
    @State private var selectedMove: MoveSelection?
    /// A way being put in by hand: between two places, or from scratch.
    @State private var addingRoute: RouteGap?
    @State private var homes: HomeBases?
    @Environment(\.modelContext) private var context
    @State private var showingFullMap = false
    /// Whether the map was opened by the replay button, to start playing as it opens.
    @State private var opensReplay = false
    @State private var mapMoved = false
    @State private var mapRecentre = 0
    @State private var memories: [OnThisDayCard.Memory] = []
    @Namespace private var mapNamespace
    @Query(filter: #Predicate<Trip> { $0.endDate == nil }, sort: \Trip.startDate, order: .reverse) private var openTrips: [Trip]
    @Query private var allTrips: [Trip]
    @AppStorage("tripSuggestion.dismissed") private var tripDismissedKey = ""
    /// Breaks the person said need nothing put in.
    @AppStorage(DismissedGaps.key) private var dismissedGaps = ""
    /// Where the page is scrolled, read only by the map at its top so the rest isn't redrawn.
    @State private var scroll = PageScroll()
    /// The timeline entry being read, lit on the map; settles a moment after scrolling.
    @State private var focusID: String?
    @State private var focusTask: Task<Void, Never>?

    static let heroHeight: CGFloat = 460
    /// How small the map gets while the timeline is read under it.
    static let heroCollapsed: CGFloat = 330
    static let space = "dayPage"

    init(day: Date) {
        self.day = day
        let interval = Calendar.current.dayInterval(for: day)
        let start = interval.start.addingTimeInterval(-Timeline.dayReach), end = interval.end.addingTimeInterval(Timeline.dayReach)
        // Stays can begin days earlier (a long hotel stay); an open one has no departure yet.
        _candidateStays = Query(filter: #Predicate<Stay> { $0.arrival < end && ($0.departure ?? end) > start },
                                sort: \Stay.arrival)
        _nearbyChunks = Query(filter: #Predicate<TrackChunk> { $0.endDate >= start && $0.startDate < end },
                              sort: \TrackChunk.startDate)
    }

    private var interval: DateInterval { Calendar.current.dayInterval(for: day) }
    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    /// The stays that touch the day: a night at home shows on both days it spans.
    private var stays: [Stay] {
        let day = interval
        return candidateStays.filter { $0.arrival < day.end && ($0.departure ?? Date()) > day.start }
    }

    /// The day's visits and the journeys that set off on it, whole.
    private typealias DayTimeline = (entries: [TimelineEntry], chunks: [TrackChunk], before: TimelineEntry?)
    /// Built once for what's stored: the page reads it from many places on every redraw, and
    /// while recording it redraws with every fix.
    @State private var timelineMemo = TimelineMemo()
    private var timeline: DayTimeline {
        let key = TimelineMemo.key(interval, stays: candidateStays, chunks: nearbyChunks)
        if let built = timelineMemo.value, timelineMemo.key == key { return built }
        let built = Timeline.day(interval, stays: candidateStays, chunks: nearbyChunks)
        timelineMemo.key = key
        timelineMemo.value = built
        return built
    }
    private var entries: [TimelineEntry] { timeline.entries }
    /// The day's breaks to fill, the one from the day before included, less those let be.
    private func gaps(in timeline: DayTimeline) -> [RouteGap] {
        allGaps(in: timeline).open
    }
    /// The day's breaks, those to fill and those the person let be.
    private func allGaps(in timeline: DayTimeline) -> (open: [RouteGap], letBe: [RouteGap]) {
        let dismissed = DismissedGaps.ids(in: dismissedGaps)
        let all = Timeline.gaps(in: timeline.entries, after: timeline.before)
        return (all.filter { !dismissed.contains($0.key) }, all.filter { dismissed.contains($0.key) })
    }
    /// The tracks drawn for the day: its journeys, all of a journey that went on past midnight.
    private var chunks: [TrackChunk] { timeline.chunks }
    /// A journey counts in full on the day it set off, like its row in the timeline.
    private func trackedDistance(_ chunks: [TrackChunk]) -> Double {
        chunks.reduce(0) { $0 + $1.distance } + (isToday ? timelineMemo.distance(of: engine.livePoints) : 0)
    }

    /// Of the cards that can sit above the timeline, the one with most to say today.
    private var todayCard: TodayCard {
        let prompt = TripSuggestionCard.prompt(stays: stays, homes: homes, open: openTrips.first { !$0.isRecording }, trips: allTrips)
        return TodayCard.pick(tripSuggestion: prompt.map { $0.key != tripDismissedKey } ?? false, onThisDay: !memories.isEmpty)
    }

    var body: some View {
        let timeline = timeline
        let entries = timeline.entries
        let gaps = allGaps(in: timeline)
        // Read once here, not on every frame of the scroll as the map shrinks.
        let dayStays = stays
        ScrollView {
            VStack(spacing: 0) {
                PinnedHero(scroll: scroll, height: Self.heroHeight, collapsed: Self.heroCollapsed) { progress in
                    hero(progress: progress, chunks: timeline.chunks, stays: dayStays, entries: entries)
                }
                .zIndex(1)
                VStack(alignment: .leading, spacing: 14) {
                    if isToday {
                        TrackingStatusCard()
                        switch todayCard {
                        case .tripSuggestion: TripSuggestionCard(todayStays: stays, homes: homes)
                        case .onThisDay:
                            OnThisDayCard(memories: memories)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        case .echo: EchoCard()
                        }
                    }

                    if entries.isEmpty {
                        emptyTimeline
                    } else {
                        timelineHeader
                        TimelineList(entries: newestFirst ? entries.reversed() : entries, day: day, newestFirst: newestFirst,
                                     onSelect: { selectedStay = $0 }, onSelectMove: { selectedMove = $0 },
                                     gaps: gaps.open, letBe: gaps.letBe, before: timeline.before,
                                     onFillGap: { addingRoute = $0 },
                                     onDismissGap: { gap in withAnimation(Theme.quick) { dismissedGaps = DismissedGaps.adding(gap.key, to: dismissedGaps) } },
                                     onRestoreGap: { gap in withAnimation(Theme.quick) { dismissedGaps = DismissedGaps.removing(gap.key, from: dismissedGaps) } },
                                     space: Self.space, onFrame: { scroll.frames[$0] = $1 })
                            .id(photoAccess)
                        if let summary = eveningSummary(entries) { summaryLine(summary) }
                        if photoAccess == .notDetermined && !photosOffered { photosCard }
                    }
                }
                .padding(.horizontal)
                .padding(.top, 6)
                // Room for the end of the day to clear the floating button back to today.
                .padding(.bottom, 84)
            }
            .coordinateSpace(.named(Self.space))
        }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: PageScroll.Geometry.self) {
            PageScroll.Geometry(offset: $0.contentOffset.y + $0.contentInsets.top, height: $0.containerSize.height)
        } action: { _, geometry in
            scroll.offset = geometry.offset
            scroll.height = geometry.height
            follow()
        }
        .onChange(of: entries.map(\.id)) { scroll.frames = scroll.frames.filter { id, _ in entries.contains { $0.id == id } } }
        // The map runs up under the title and the status bar.
        .ignoresSafeArea(.container, edges: .top)
        // Stays put while the page scrolls, so the title never sits on the route or a card.
        .overlay(alignment: .top) {
            LinearGradient(colors: [Color(.systemBackground).opacity(0.88), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 130)
                .ignoresSafeArea(.container, edges: .top)
                .allowsHitTesting(false)
        }
        .refreshable { await load(force: true) }
        .task(id: day) {
            if isToday { homes = await HomeBases.find(in: context.container) }
            findMemories()
            await load(force: false)
        }
        .onChange(of: PlaceSummaries.shared.stays.count) { findMemories() }
        .onChange(of: PlaceSummaries.shared.revision) {
            guard isToday else { return }
            Task { homes = await HomeBases.find(in: context.container) }
        }
        .sheet(item: $selectedStay) { stay in
            StayDetailView(stay: stay, showsDayLink: false)
        }
        .sheet(item: $selectedMove) { selection in
            MoveDetailView(move: selection.move, from: selection.from, to: selection.to)
        }
        .sheet(item: $addingRoute) { gap in
            AddRouteSheet(gap: gap, day: day, places: stays, chunks: chunks, livePoints: isToday ? engine.livePoints : [])
        }
        .fullScreenCover(isPresented: $showingFullMap) {
            DayMapScreen(title: Format.dayTitle(day), chunks: chunks, stays: stays,
                         livePoints: isToday ? engine.livePoints : [],
                         subtitle: day.formatted(.dateTime.year().month().day().weekday(.wide).locale(appLocale)),
                         startsReplay: opensReplay)
                .navigationTransition(.zoom(sourceID: "map", in: mapNamespace))
        }
    }

    /// Where you were on this day in earlier years, for the card on today's page.
    private func findMemories() {
        guard isToday else { return }
        let found = OnThisDayCard.find(marks: PlaceSummaries.shared, today: Date(), home: homes?.usual)
        withAnimation(Theme.quick) { memories = found }
    }

    private func load(force: Bool) async {
        if force { tagger?.enqueue() }
        if isToday { await activityProvider.refreshToday() }
        let value = isToday ? activityProvider.today : await activityProvider.activity(for: day)
        withAnimation(Theme.quick) { activity = value }
    }

    private func hasRoute(_ chunks: [TrackChunk], _ stays: [Stay]) -> Bool { !(chunks.isEmpty && stays.isEmpty && (!isToday || engine.pendingPoints.isEmpty)) }

    /// The day as a picture: its map from edge to edge in the dark, the way travelled a line of
    /// light, fading into the page with how far it went written over the fade.
    private func hero(progress: CGFloat, chunks: [TrackChunk], stays: [Stay], entries: [TimelineEntry]) -> some View {
        ZStack(alignment: .bottom) {
            Group {
                // Two fingers pinch and move it where it is; a tap opens it full screen.
                // The "you are here" dot keeps GPS running for as long as the map is on screen,
                // so it only shows while you're on the move and GPS is on anyway.
                HeroMap(chunks: chunks, stays: stays, livePoints: isToday ? engine.livePoints : [],
                        showsUser: isToday && engine.activity == .moving,
                        moved: $mapMoved, recentre: mapRecentre, focus: mapFocus(in: entries))
                    .equatable()
                    // The route is framed in the clear middle, below the title and above the figures.
                    .safeAreaPadding(.top, 104)
                    .safeAreaPadding(.bottom, 110 - 70 * progress)
                    .overlay(Color.black.opacity(0.08).allowsHitTesting(false))
                    .simultaneousGesture(TapGesture().onEnded {
                        opensReplay = false
                        showingFullMap = true
                    })
            }
            .matchedTransitionSource(id: "map", in: mapNamespace)
            .accessibilityLabel("打开当天的地图")
            .accessibilityAddTraits(.isButton)

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                // A late, soft fade: the map runs on under the figures and only meets the page
                // at its very edge.
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: Color(.systemBackground).opacity(0.66), location: 0.4),
                                       .init(color: Color(.systemBackground).opacity(0.94), location: 0.74),
                                       .init(color: Color(.systemBackground), location: 1)], startPoint: .top, endPoint: .bottom)
                    // Shorter once the figures have gone, so the small map keeps its route.
                    .frame(height: 160 - 90 * progress)
            }
            .allowsHitTesting(false)

            VStack(alignment: .trailing, spacing: 14) {
                // On the map's corner, over the route rather than beside the figures.
                HStack(spacing: 10) {
                    if mapMoved {
                        // Back to the whole day after looking closely at one part of it.
                        mapButton("arrow.down.right.and.arrow.up.left", label: "回到整条路线") { mapRecentre += 1 }
                            .transition(.scale.combined(with: .opacity))
                    }
                    if !chunks.isEmpty {
                        // Watch the day being drawn: opens the map and starts at once.
                        mapButton("play.fill", label: "回放路线") {
                            opensReplay = true
                            showingFullMap = true
                        }
                    }
                }
                figures(chunks: chunks, stays: stays)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
            // While the timeline is read under the map, the figures step aside for the route.
            .opacity(1 - min(progress * 1.6, 1))
            .allowsHitTesting(progress < 0.5)
        }
        .clipped()
        // Read here so the map, built as it opens, sees the choice just made and not the last one.
        .onChange(of: opensReplay) {}
        .animation(Theme.quick, value: mapMoved)
    }

    private func mapButton(_ symbol: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.footnote.weight(.bold))
                .foregroundStyle(Theme.brand)
                .frame(width: 40, height: 40)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }

    private func sideFigure(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(verbatim: text)
                .monospacedDigit()
                .contentTransition(.numericText())
        } icon: {
            Image(systemName: symbol).foregroundStyle(Theme.brand)
        }
        .font(.subheadline.weight(.semibold))
    }

    /// The place or the way being read, as the map should light it.
    private func mapFocus(in entries: [TimelineEntry]) -> TrackMap.Focus? {
        guard let focusID, let entry = entries.first(where: { $0.id == focusID }) else { return nil }
        switch entry {
        case .stay(let stay, let rest):
            return TrackMap.Focus(stays: Set(([stay] + rest).map(\.persistentModelID)))
        case .move(let move):
            return TrackMap.Focus(chunks: Set(move.chunks.map(\.persistentModelID)))
        }
    }

    /// Picks the entry crossing a line a third of the way down the part of the screen below
    /// the map, and lights it once the page has stayed on it a moment: a quick flick past
    /// a few places doesn't set the map flickering.
    private func follow() {
        let candidate: String?
        if scroll.offset < 40 {
            candidate = nil
        } else {
            let top = max(Self.heroHeight - scroll.offset, Self.heroCollapsed)
            let probe = scroll.offset + top + (scroll.height - top) / 3
            candidate = TimelineFocus.entry(frames: scroll.frames, probe: probe)
        }
        guard candidate != focusID else { focusTask?.cancel(); focusTask = nil; return }
        focusTask?.cancel()
        focusTask = Task {
            try? await Task.sleep(for: .milliseconds(candidate == nil ? 150 : 350))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.5)) { focusID = candidate }
        }
    }

    /// The day's figures for the line that closes it, once it's evening or the day is over.
    private func eveningSummary(_ entries: [TimelineEntry]) -> EveningSummary? {
        guard EveningSummary.isDue(day: day) else { return nil }
        let visits = stays.map {
            EveningSummary.Visit(start: $0.arrival, end: $0.departure ?? Date(), coordinate: $0.coordinate, isHome: $0.category == .home)
        }
        let moves = entries.compactMap { entry -> DateInterval? in
            if case .move(let move) = entry, move.end > move.start { return DateInterval(start: move.start, end: move.end) }
            return nil
        }
        return EveningSummary.make(visits: visits, moves: moves, day: interval)
    }

    /// One quiet line under the day: where it went and how long it spent out.
    private func summaryLine(_ summary: EveningSummary) -> some View {
        let out = summary.timeOut.map { Format.duration(EveningSummary.rounded($0)) }
        let text: String = switch (isToday, out) {
        case (true, let out?): String(localized: "今天去了 \(summary.places) 个地方，在外面度过了 \(out)", bundle: .appLanguage)
        case (false, let out?): String(localized: "这一天去了 \(summary.places) 个地方，在外面度过了 \(out)", bundle: .appLanguage)
        case (true, nil): String(localized: "今天去了 \(summary.places) 个地方", bundle: .appLanguage)
        case (false, nil): String(localized: "这一天去了 \(summary.places) 个地方", bundle: .appLanguage)
        }
        return Text(verbatim: text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            // As the times on the timeline's rows are set.
            .monospacedDigit()
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            .padding(.top, 14)
            .padding(.horizontal, 8)
    }

    /// The recorded total when there's a track, else what the phone counted on foot. A way put in by hand is only
    /// a part of a day that wasn't recorded: the day doesn't get shorter by it.
    private func distance(_ chunks: [TrackChunk]) -> Double {
        let tracked = trackedDistance(chunks), walked = activity?.walkingDistance ?? 0
        guard tracked > 0 else { return walked }
        let isRecorded = (isToday && !engine.pendingPoints.isEmpty) || !chunks.allSatisfy(DrawnRoute.isDrawn)
        return isRecorded ? tracked : max(tracked, walked)
    }

    /// How far the day went, large, and beside it the steps and the places.
    private func figures(chunks: [TrackChunk], stays: [Stay]) -> some View {
        let distance = distance(chunks)
        // "10.3公里" and "10.3 km" alike: the number large, its unit small beside it.
        let text = Format.distance(distance)
        return HStack(alignment: .center, spacing: 16) {
            if hasRoute(chunks, stays) || distance > 0 {
                Figure(text: text, size: 54, weight: .bold)
            } else {
                Text("这一天还没有轨迹").font(.title3.weight(.semibold)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if activity != nil || !stays.isEmpty {
                HStack(spacing: 14) {
                    Rectangle().fill(.quaternary).frame(width: 1, height: 52)
                    VStack(alignment: .leading, spacing: 10) {
                        if let activity {
                            sideFigure("shoeprints.fill", String(localized: "\(Format.steps(activity.steps)) 步", bundle: .appLanguage))
                        }
                        if !stays.isEmpty {
                            sideFigure("mappin.and.ellipse", String(localized: "\(stays.count) 次到访", bundle: .appLanguage))
                        }
                    }
                }
                .fixedSize()
            }
        }
        .animation(Theme.quick, value: activity)
        .accessibilityElement(children: .combine)
    }

    /// The timeline's title, and which end of the day it starts from.
    private var timelineHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("时间线").font(.title3.bold())
            Spacer()
            Button {
                // The latest break of the day, ready to fill; from nothing when there is none.
                addingRoute = gaps(in: timeline).last ?? .open
            } label: {
                Image(systemName: "plus")
                    .font(.subheadline.weight(.medium))
                    .frame(width: 30, height: 30)
                    .contentShape(.rect)
            }
            .tint(.secondary)
            .accessibilityLabel("补一段路")
            Button {
                withAnimation(Theme.quick) { newestFirst.toggle() }
            } label: {
                Label(newestFirst ? "最新在前" : "最早在前", systemImage: "arrow.up.arrow.down")
                    .font(.subheadline)
                    .contentTransition(.opacity)
            }
            .tint(.secondary)
            .sensoryFeedback(.selection, trigger: newestFirst)
            .accessibilityHint("切换时间线的顺序")
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
    }

    /// Asked once, where it matters: photos make the timeline a diary.
    private var photosCard: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.title2)
                .foregroundStyle(Theme.brand)
            VStack(alignment: .leading, spacing: 6) {
                Text("在时间线上显示拍的照片").font(.subheadline.weight(.semibold))
                Text("每个地点下面会出现你在那里拍的照片。照片只在手机上读取，不会上传。")
                    .font(.footnote).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button("显示照片") {
                        Task {
                            photoAccess = await DayPhotos.requestAccess()
                            photosOffered = true
                        }
                    }
                    .cardAction()
                    .controlSize(.small)
                    Button("不用了") { withAnimation { photosOffered = true } }
                        .controlSize(.small)
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.background.secondary, in: .tile)
    }

    private var emptyTimeline: some View {
        ContentUnavailableView {
            Label(isToday ? "今天的故事刚刚开始" : "没有记录", systemImage: "figure.walk.departure")
        } description: {
            Text(isToday ? "带着手机出发吧，停留超过几分钟的地方会出现在这里。" : "这一天没有记录到轨迹或停留。")
        } actions: {
            // The phone was off or left at home: the way can still be put in by hand.
            Button("补一段路", systemImage: "plus") { addingRoute = .open }
                .secondaryAction()
        }
        .padding(.vertical, 24)
    }
}

/// The day's timeline as last built, and what it was built from. A plain class, so keeping it
/// up to date doesn't redraw the page.
final class TimelineMemo {
    var key: Int?
    var value: (entries: [TimelineEntry], chunks: [TrackChunk], before: TimelineEntry?)?

    private var live: (count: Int, last: Date?, distance: Double)?

    /// How far the fixes not yet saved go, measured again only when there are new ones.
    func distance(of points: [TrackPoint]) -> Double {
        if let live, live.count == points.count, live.last == points.last?.timestamp { return live.distance }
        let distance = TrackPoint.distance(of: points)
        live = (points.count, points.last?.timestamp, distance)
        return distance
    }

    /// Everything about the stays and tracks that the timeline is drawn from.
    static func key(_ interval: DateInterval, stays: [Stay], chunks: [TrackChunk]) -> Int {
        var hasher = Hasher()
        hasher.combine(interval.start)
        // An open stay reaches up to now: it shows on today, not on later days.
        hasher.combine(Calendar.current.startOfDay(for: Date()))
        for stay in stays {
            hasher.combine(ObjectIdentifier(stay))
            hasher.combine(stay.arrival)
            hasher.combine(stay.departure)
            hasher.combine(stay.latitude)
            hasher.combine(stay.longitude)
            hasher.combine(stay.customName)
            hasher.combine(stay.categoryRaw)
            hasher.combine(stay.sourceRaw)
        }
        for chunk in chunks {
            hasher.combine(ObjectIdentifier(chunk))
            hasher.combine(chunk.startDate)
            hasher.combine(chunk.endDate)
            hasher.combine(chunk.pointCount)
            hasher.combine(chunk.modeRaw)
            hasher.combine(chunk.distance)
        }
        return hasher.finalize()
    }
}

/// Where the day's page is scrolled, and where each timeline entry sits on it. Only the
/// offset is watched, by the map; the rest is read when needed.
@Observable
final class PageScroll {
    var offset: CGFloat = 0
    @ObservationIgnored var height: CGFloat = 0
    @ObservationIgnored var frames: [String: ClosedRange<CGFloat>] = [:]

    struct Geometry: Equatable {
        let offset: CGFloat
        let height: CGFloat
    }
}

/// The day's map at the top of its page: it shrinks as the page scrolls, then stays, so the
/// route is still in view beside the part of the timeline being read. Pulled down, it grows.
private struct PinnedHero<Content: View>: View {
    let scroll: PageScroll
    let height: CGFloat
    let collapsed: CGFloat
    @ViewBuilder let content: (CGFloat) -> Content

    var body: some View {
        let offset = scroll.offset
        let shown = max(collapsed, height - offset)
        let progress = min(max(offset / (height - collapsed), 0), 1)
        content(progress)
            .frame(height: shown)
            .offset(y: offset)
            .frame(height: height, alignment: .top)
    }
}

/// The day's map as the page shows it. Scrolling only changes the room around it, so its lines
/// and places are built again only when one of them changes.
private struct HeroMap: View, Equatable {
    let chunks: [TrackChunk]
    let stays: [Stay]
    let livePoints: [TrackPoint]
    let showsUser: Bool
    @Binding var moved: Bool
    let recentre: Int
    let focus: TrackMap.Focus?

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.chunks.elementsEqual(b.chunks, by: ===) && a.stays.elementsEqual(b.stays, by: ===)
            && a.livePoints.count == b.livePoints.count && a.livePoints.last?.timestamp == b.livePoints.last?.timestamp
            && a.showsUser == b.showsUser && a.recentre == b.recentre && a.focus == b.focus
    }

    var body: some View {
        TrackMap(chunks: chunks, stays: stays, livePoints: livePoints,
                 interactive: false, showsUser: showsUser,
                 mapStyle: .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll), glow: true,
                 twoFingers: true, moved: $moved, recentre: recentre, focus: focus)
    }
}

/// Scales slightly on press, the way Apple's cards respond to touch.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Theme.quick, value: configuration.isPressed)
    }
}

struct DayFigure: View {
    let value: String
    let label: LocalizedStringKey
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1).minimumScaleFactor(0.7)
            Label(label, systemImage: symbol)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .labelStyle(TintedIconLabel(tint: tint))
                // Units under figures: "steps", "moving", "places", not the mode's own "Moving".
                .textCase(.lowercase)
        }
        .frame(maxWidth: .infinity)
    }

    private struct TintedIconLabel: LabelStyle {
        let tint: Color
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 3) {
                configuration.icon.foregroundStyle(tint)
                configuration.title
            }
        }
    }
}

/// Sideways swipes inside the page (a photo strip, the memory cards) belong to them, not to
/// turning the day: while one is being dragged, the day swipe holds still.
@MainActor
enum DaySwipe {
    private static var heldUntil = Date.distantPast

    static var isHeld: Bool { Date() < heldUntil }
    static func hold() { heldUntil = Date().addingTimeInterval(0.5) }
}

extension View {
    /// Marks a horizontally scrolling area so dragging it doesn't also turn the day.
    func keepsDaySwipe() -> some View {
        simultaneousGesture(DragGesture(minimumDistance: 5).onChanged { _ in DaySwipe.hold() })
    }
}
