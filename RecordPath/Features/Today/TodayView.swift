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
    @State private var showingNewRecording = false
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
                            .controlSize(.large)
                            .padding(.bottom, 10)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    } else if !Calendar.current.isDateInToday(day) && !Self.storeShots {
                        Button("回到今天", systemImage: "arrow.uturn.forward") { backToToday() }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.glassProminent)
                            .controlSize(.large)
                            .padding(.bottom, 10)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.45, dampingFraction: 0.82), value: Calendar.current.isDateInToday(day))
                .animation(.spring(response: 0.45, dampingFraction: 0.82), value: navigator.origin)
                .navigationDestination(for: DayRoute.self) { DayPage(day: $0.day) }
                .navigationTitle(Format.dayTitle(day))
                .navigationSubtitle(Format.daySubtitle(day))
                // Beside the arrows, not on a line of its own: the day's map starts higher up.
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarLeading) {
                        Button("前一天", systemImage: "chevron.left") { shift(by: -1) }
                        Button("后一天", systemImage: "chevron.right") { shift(by: 1) }
                            .disabled(Calendar.current.isDateInToday(day))
                    }
                    // Not while today's card below already offers the same big button.
                    if engine.activeTripID == nil && !startPromptShowing {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("开始记录", systemImage: "record.circle") { showingNewRecording = true }
                                .tint(.orange)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("选择日期", systemImage: "calendar") { showingCalendar = true }
                    }
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    ToolbarItem(placement: .topBarTrailing) {
                        ProfileToolbarButton(showingSettings: $showingSettings)
                    }
                }
                .sheet(isPresented: $showingNewRecording) {
                    NewRecordingSheet()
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
        withAnimation(.smooth) { navigator.day = Calendar.current.startOfDay(for: Date()) }
    }

    /// Today's status card is asking to start a recording (the same test it uses).
    private var startPromptShowing: Bool {
        guard Calendar.current.isDateInToday(day) else { return false }
        let paused = engine.pausedUntil != nil && engine.isPaused && engine.activeTripID == nil
        return !paused && !engine.isRecording
    }

    private func shift(by days: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: days, to: day), next <= Date() else { return }
        swipeEdge = days > 0 ? .trailing : .leading
        withAnimation(.smooth) { navigator.day = next }
    }
}

private struct DayPickerSheet: View {
    @Binding var day: Date
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Date

    init(day: Binding<Date>) {
        _day = day
        _selection = State(initialValue: day.wrappedValue)
    }

    var body: some View {
        NavigationStack {
            RecordedDayCalendar(selection: $selection)
                .padding(.horizontal)
                .frame(maxHeight: .infinity, alignment: .top)
                .onChange(of: selection) { _, newValue in pick(newValue) }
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
        withAnimation(.smooth) { day = Calendar.current.startOfDay(for: date) }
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
    @Query private var candidateStays: [Stay]
    @Query private var chunks: [TrackChunk]
    @State private var activity: DailyActivity?
    @State private var selectedStay: Stay?
    @State private var selectedMove: MoveSelection?
    @State private var home: CLLocation?
    @Environment(\.modelContext) private var context
    @State private var showingFullMap = false
    /// Whether the map was opened by the replay button, to start playing as it opens.
    @State private var opensReplay = false
    @State private var mapMoved = false
    @State private var mapRecentre = 0
    @State private var memories: [OnThisDayCard.Memory] = []
    @Namespace private var mapNamespace

    init(day: Date) {
        self.day = day
        let interval = Calendar.current.dayInterval(for: day)
        let start = interval.start, end = interval.end
        // Stays can begin days earlier (a long hotel stay); an open one has no departure yet.
        _candidateStays = Query(filter: #Predicate<Stay> { $0.arrival < end && ($0.departure ?? end) > start },
                                sort: \Stay.arrival)
        _chunks = Query(filter: #Predicate<TrackChunk> { $0.endDate >= start && $0.startDate < end },
                        sort: \TrackChunk.startDate)
    }

    private var interval: DateInterval { Calendar.current.dayInterval(for: day) }
    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    private var stays: [Stay] {
        candidateStays.filter { ($0.departure ?? Date()) > interval.start }
    }

    private var entries: [TimelineEntry] { Timeline.entries(stays: stays, chunks: chunks) }
    /// The day's share of each track: one that runs past midnight counts on each day for its part.
    private var trackedDistance: Double {
        let day = interval
        let tracked = chunks.reduce(0) { total, chunk in
            let length = chunk.endDate.timeIntervalSince(chunk.startDate)
            guard length > 0 else { return total + chunk.distance }
            let inside = min(chunk.endDate, day.end).timeIntervalSince(max(chunk.startDate, day.start))
            return total + chunk.distance * min(max(inside / length, 0), 1)
        }
        return tracked + (isToday ? TrackPoint.distance(of: engine.pendingPoints) : 0)
    }

    var body: some View {
        ScrollView {
            hero
            VStack(alignment: .leading, spacing: 14) {
                if isToday {
                    TrackingStatusCard()
                    TripSuggestionCard(todayStays: stays, home: home)
                    EchoCard()
                    if !memories.isEmpty {
                        OnThisDayCard(memories: memories)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }

                if entries.isEmpty {
                    emptyTimeline
                } else {
                    timelineHeader
                    TimelineList(entries: newestFirst ? entries.reversed() : entries, day: day, newestFirst: newestFirst,
                                 onSelect: { selectedStay = $0 }, onSelectMove: { selectedMove = $0 })
                        .id(photoAccess)
                    if photoAccess == .notDetermined && !photosOffered { photosCard }
                }
            }
            .padding(.horizontal)
            .padding(.top, 6)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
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
            if isToday { home = TripSuggestionCard.homeBase(in: context) }
            findMemories()
            await load(force: false)
        }
        .onChange(of: PlaceSummaries.shared.stays.count) { findMemories() }
        .sheet(item: $selectedStay) { stay in
            StayDetailView(stay: stay, showsDayLink: false)
        }
        .sheet(item: $selectedMove) { selection in
            MoveDetailView(move: selection.move, from: selection.from, to: selection.to)
        }
        .fullScreenCover(isPresented: $showingFullMap) {
            DayMapScreen(title: Format.dayTitle(day), chunks: chunks, stays: stays,
                         livePoints: isToday ? engine.pendingPoints : [],
                         subtitle: day.formatted(.dateTime.year().month().day().weekday(.wide).locale(appLocale)),
                         startsReplay: opensReplay)
                .navigationTransition(.zoom(sourceID: "map", in: mapNamespace))
        }
    }

    /// Where you were on this day in earlier years, for the card on today's page.
    private func findMemories() {
        guard isToday else { return }
        let found = OnThisDayCard.find(stays: PlaceSummaries.shared.stays, today: Date(), home: home)
        withAnimation(.smooth) { memories = found }
    }

    private func load(force: Bool) async {
        if force { tagger?.enqueue() }
        if isToday { await activityProvider.refreshToday() }
        let value = isToday ? activityProvider.today : await activityProvider.activity(for: day)
        withAnimation(.smooth) { activity = value }
    }

    private var hasRoute: Bool { !(chunks.isEmpty && stays.isEmpty && (!isToday || engine.pendingPoints.isEmpty)) }

    /// The day as a picture: its map from edge to edge in the dark, the way travelled a line of
    /// light, fading into the page with how far it went written over the fade.
    private var hero: some View {
        ZStack(alignment: .bottom) {
            Group {
                // Two fingers pinch and move it where it is; a tap opens it full screen.
                // The "you are here" dot keeps GPS running for as long as the map is on screen,
                // so it only shows while you're on the move and GPS is on anyway.
                TrackMap(chunks: chunks, stays: stays, livePoints: isToday ? engine.pendingPoints : [],
                         interactive: false, showsUser: isToday && engine.activity == .moving,
                         mapStyle: .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll), glow: true,
                         twoFingers: true, moved: $mapMoved, recentre: mapRecentre)
                    // The route is framed in the clear middle, below the title and above the figures.
                    .safeAreaPadding(.top, 104)
                    .safeAreaPadding(.bottom, 110)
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
                    .frame(height: 160)
            }
            .allowsHitTesting(false)

            HStack(alignment: .bottom, spacing: 12) {
                figures
                Spacer(minLength: 0)
                if mapMoved {
                    // Back to the whole day after looking closely at one part of it.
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
                    .accessibilityLabel("回到整条路线")
                }
                if !chunks.isEmpty {
                    // Watch the day being drawn: opens the map and starts at once.
                    Button {
                        opensReplay = true
                        showingFullMap = true
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("回放路线")
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
        }
        .frame(height: 460)
        .clipped()
        // Read here so the map, built as it opens, sees the choice just made and not the last one.
        .onChange(of: opensReplay) {}
        .animation(.smooth(duration: 0.25), value: mapMoved)
    }

    /// How far the day went, large, and under it the steps and the places. Distance is the
    /// recorded total when there's a track, else what the phone counted on foot.
    private var figures: some View {
        let distance = trackedDistance > 0 ? trackedDistance : (activity?.walkingDistance ?? 0)
        // "10.3公里" and "10.3 km" alike: the number large, its unit small beside it.
        let text = Format.distance(distance)
        let cut = text.firstIndex { !($0.isNumber || $0 == "." || $0 == ",") } ?? text.endIndex
        let parts = [String(text[..<cut]), text[cut...].trimmingCharacters(in: .whitespaces)].filter { !$0.isEmpty }
        var line: [String] = []
        if let activity { line.append(String(localized: "\(Format.steps(activity.steps)) 步", bundle: .appLanguage)) }
        if !stays.isEmpty { line.append(String(localized: "\(stays.count) 个地点", bundle: .appLanguage)) }
        return VStack(alignment: .leading, spacing: 0) {
            if hasRoute || distance > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: parts.first ?? "")
                        .font(.system(size: 54, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    if parts.count > 1 {
                        Text(verbatim: parts[1]).font(.system(.title3, design: .rounded, weight: .semibold)).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("这一天还没有轨迹").font(.title3.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 6)
            }
            if !line.isEmpty {
                Text(verbatim: line.joined(separator: " · "))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
        }
        .animation(.smooth, value: activity)
        .accessibilityElement(children: .combine)
    }

    /// The timeline's title, and which end of the day it starts from.
    private var timelineHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("时间线").font(.title3.bold())
            Spacer()
            Button {
                withAnimation(.smooth) { newestFirst.toggle() }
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
                .foregroundStyle(.blue)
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
                    .buttonStyle(.glassProminent)
                    .controlSize(.small)
                    Button("不用了") { withAnimation { photosOffered = true } }
                        .controlSize(.small)
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.background.secondary, in: .rect(cornerRadius: 12, style: .continuous))
    }

    private var emptyTimeline: some View {
        ContentUnavailableView {
            Label(isToday ? "今天的故事刚刚开始" : "没有记录", systemImage: "figure.walk.departure")
        } description: {
            Text(isToday ? "带着手机出发吧，停留超过几分钟的地方会出现在这里。" : "这一天没有记录到轨迹或停留。")
        }
        .padding(.vertical, 24)
    }
}

/// Scales slightly on press, the way Apple's cards respond to touch.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.3), value: configuration.isPressed)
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
