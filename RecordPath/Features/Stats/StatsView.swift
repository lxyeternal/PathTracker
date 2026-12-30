import SwiftUI
import SwiftData
import Charts

struct StatsView: View {
    @Binding var showingSettings: Bool
    @Environment(ActivityProvider.self) private var activityProvider
    private var summaries = PlaceSummaries.shared

    enum Period: String, CaseIterable, Identifiable {
        case week, month, year
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .week: "周"
            case .month: "月"
            case .year: "年"
            }
        }
        var days: Int {
            switch self {
            case .week: 7
            case .month: 30
            case .year: 365
            }
        }
    }

    @State private var period: Period = .week
    @State private var daily: [DailyActivity] = []
    @State private var movement: [Date: [MovementMode: Double]] = [:]
    @State private var hasMovement = false
    @State private var selectedDay: Date?
    @State private var distanceSelection: Date?
    @State private var isLoading = true
    private var lifetime: WorldInsights { summaries.world }
    @State private var showingYearReport = false
    @State private var path = NavigationPath()
    private var atlas = RouteAtlas.shared
    @Environment(AppNavigator.self) private var navigator
    @State private var showingPortrait = false
    @State private var sharing = ParallelSharing.shared
    /// The map opened from the card, with the days it was showing. One value, so the map
    /// can never open on the days of an earlier tap.
    @State private var openedRoutes: OpenedRoutes?
    private var milestones: MilestoneProgress { summaries.milestones }
    @Environment(Notifier.self) private var notifier
    @Environment(\.modelContext) private var context
    private var lifeStories = LifeStoriesCache.shared

    private var rangeStart: Date {
        let today = Calendar.current.startOfDay(for: Date())
        return Calendar.current.date(byAdding: .day, value: -(period.days - 1), to: today) ?? today
    }

    /// Where the chart's axis starts: for the year, the start of the first month, so its bar
    /// isn't cut off by the axis.
    private var chartStart: Date {
        period == .year ? (Calendar.current.dateInterval(of: .month, for: rangeStart)?.start ?? rangeStart) : rangeStart
    }

    private var rangeEnd: Date {
        let today = Calendar.current.startOfDay(for: Date())
        return Calendar.current.date(byAdding: period == .year ? .month : .day, value: 1,
                                     to: period == .year ? (Calendar.current.dateInterval(of: .month, for: today)?.start ?? today) : today) ?? Date()
    }

    /// Year view groups into months so the bars stay readable.
    private var bucketUnit: Calendar.Component { period == .year ? .month : .day }

    private var averageSteps: Double {
        let counted = daily.filter { $0.steps > 0 }
        return counted.isEmpty ? 0 : counted.reduce(0) { $0 + $1.steps } / Double(counted.count)
    }

    /// Ground travel only: one flight would otherwise dwarf every other day.
    private var groundMovement: [Date: [MovementMode: Double]] {
        movement.mapValues { $0.filter { $0.key != .flying } }
    }

    private var totalMovement: Double { groundMovement.values.flatMap(\.values).reduce(0, +) }

    private var modeTotals: [(mode: MovementMode, distance: Double)] {
        var totals: [MovementMode: Double] = [:]
        for day in movement.values { for (mode, value) in day { totals[mode, default: 0] += value } }
        return totals.map { ($0.key, $0.value) }.filter { $0.distance > 0 }.sorted { $0.distance > $1.distance }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Everything so far first, under the page's name; then the map, where a stretch
                    // of time is chosen, with the charts that follow that choice right under it.
                    lifetimeCard
                    RoutesPanel(period: $period.animation(Theme.quick), start: rangeStart) { span in
                        openedRoutes = OpenedRoutes(span: span)
                    }
                    distanceCard
                    stepsCard
                    storiesSection
                    if let stories = lifeStories.stories { LifeStoriesSection(stories: stories) }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .tabTitle("统计")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ProfileToolbarButton(showingSettings: $showingSettings)
                }
            }
            .task(id: period) {
                selectedDay = nil
                distanceSelection = nil
                await load()
            }
            .fullScreenCover(isPresented: $showingYearReport) { YearReportView() }
            // waytrace://year: open the year's story once any sheet the jump closed is gone.
            .onChange(of: navigator.wantsYearReport, initial: true) {
                guard navigator.wantsYearReport else { return }
                navigator.wantsYearReport = false
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(0.5))
                    showingYearReport = true
                }
            }
            // The weekly notification: that week, with every other week behind it.
            .onChange(of: navigator.wantsWeek, initial: true) {
                guard let start = navigator.wantsWeek else { return }
                navigator.wantsWeek = nil
                var weeks = NavigationPath()
                weeks.append(WeeksRoute())
                weeks.append(WeekRoute(start: start))
                path = weeks
            }
            .sheet(isPresented: $showingPortrait) { PortraitSheet(portrait: summaries.portrait) }
            .fullScreenCover(item: $openedRoutes) { RouteAtlasScreen(span: $0.span) }
            .navigationDestination(for: MilestonesRoute.self) { _ in MilestonesView(progress: milestones) }
            .navigationDestination(for: FirstsRoute.self) { _ in FirstsView(firsts: summaries.firsts, extremes: summaries.extremes) }
            .navigationDestination(for: JourneyRoute.self) { _ in JourneyView(distance: groundLifetime, home: summaries.home) }
            .navigationDestination(for: DayRoute.self) { DayPage(day: $0.day) }
            .navigationDestination(for: ParallelRoute.self) { _ in ParallelView() }
            .navigationDestination(for: WeeksRoute.self) { _ in WeeksView() }
            .navigationDestination(for: WeekRoute.self) { WeekRecapView(start: $0.start) }
            .refreshable { await load() }
            // The long views of everyday life, worked out again when the places or the roads change.
            .task(id: "\(summaries.revision)-\(atlas.lines.count)") {
                await atlas.load()
                lifeStories.update(container: context.container, revision: summaries.revision, lines: atlas.lines)
            }
        }
    }

    private func load() async {
        isLoading = true
        let start = rangeStart, container = context.container, byMonth = period == .year
        // Health answers in its own time: the distances don't wait for the steps.
        async let steps = activityProvider.activity(from: start, days: period.days)
        // A year is thousands of stretches: added up in the background.
        let byDay = await Task.detached(priority: .userInitiated) {
            var descriptor = FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.endDate >= start })
            descriptor.propertiesToFetch = [\.startDate, \.distance, \.modeRaw]
            var byDay: [Date: [MovementMode: Double]] = [:]
            let calendar = Calendar.current
            for chunk in (try? ModelContext(container).fetch(descriptor)) ?? [] {
                var day = calendar.startOfDay(for: max(chunk.startDate, start))
                if byMonth { day = calendar.dateInterval(of: .month, for: day)?.start ?? day }
                byDay[day, default: [:]][chunk.mode, default: 0] += chunk.distance
            }
            return byDay
        }.value
        guard !Task.isCancelled else { return }
        withAnimation(Theme.quick) {
            movement = byDay
            hasMovement = true
        }
        let activity = await steps
        guard !Task.isCancelled else { return }
        withAnimation(Theme.quick) {
            daily = activity
            isLoading = false
        }
    }

    // MARK: Cards

    private var stepsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                header(title: "步数", symbol: "shoeprints.fill", isKnown: !daily.isEmpty,
                       value: selectedValue(\.steps).map(Format.steps) ?? Format.steps(averageSteps),
                       caption: snapped(selectedDay).map(dayLabel) ?? String(localized: "日均", bundle: .appLanguage))
                Chart {
                    ForEach(bucketed(\.steps), id: \.date) { item in
                        BarMark(x: .value("日期", item.date, unit: bucketUnit), y: .value("步数", item.value), width: .ratio(0.55))
                            .foregroundStyle(Self.bar)
                            .cornerRadius(5, style: .continuous)
                            .opacity(selectedDay == nil || Calendar.current.isDate(item.date, equalTo: selectedDay!, toGranularity: bucketUnit) ? 1 : 0.35)
                    }
                    if averageSteps > 0 && period != .year && selectedDay == nil {
                        RuleMark(y: .value("日均", averageSteps))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .foregroundStyle(.secondary)
                    }
                    if let day = snapped(selectedDay) {
                        RuleMark(x: .value("日期", day, unit: bucketUnit))
                            .foregroundStyle(TrackMap.light.opacity(0.25))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                    }
                }
                .chartXSelection(value: $selectedDay)
                .sensoryFeedback(.selection, trigger: snapped(selectedDay))
                .chartYAxis { yAxis }
                .chartXAxis { xAxis }
                .frame(height: 100)
                .overlay { if daily.allSatisfy({ $0.steps == 0 }) && !isLoading { activityProvider.isAuthorizationRequested
                    ? noData("还没有步数记录", detail: "步数来自“健康”App，带着 iPhone 或 Apple Watch 走动后就会出现。")
                    : noData("没有步数数据", detail: "在“设置”中允许读取“健康”数据。") } }
            }
        }
    }

    /// How far, day by day, and under the bars what it was made of: one strip divided among
    /// the ways of getting around, and each way's distance. Touching a bar turns all of it
    /// to that day.
    private var distanceCard: some View {
        let picked = snapped(distanceSelection)
        let parts = picked.map(breakdown) ?? groundModeTotals
        let ground = groundMovement
        return Card {
            VStack(alignment: .leading, spacing: 10) {
                header(title: "移动距离", symbol: "point.topright.arrow.triangle.backward.to.point.bottomleft.scurvepath", isKnown: hasMovement,
                       value: Format.distance(picked.map(groundTotal) ?? totalMovement),
                       caption: picked.map(dayLabel) ?? String(localized: "合计 · 不含飞行", bundle: .appLanguage))
                Chart {
                    ForEach(ground.keys.sorted(), id: \.self) { day in
                        BarMark(x: .value("日期", day, unit: bucketUnit),
                                y: .value("距离", (ground[day] ?? [:]).values.reduce(0, +) / 1000), width: .ratio(0.55))
                            .foregroundStyle(Self.bar)
                            .cornerRadius(5, style: .continuous)
                            .opacity(picked.map { Calendar.current.isDate($0, equalTo: day, toGranularity: bucketUnit) } ?? true ? 1 : 0.35)
                    }
                    if let day = picked {
                        RuleMark(x: .value("日期", day, unit: bucketUnit))
                            .foregroundStyle(TrackMap.light.opacity(0.25))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                    }
                }
                .chartXSelection(value: $distanceSelection)
                .sensoryFeedback(.selection, trigger: picked)
                .chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.quaternary)
                        AxisValueLabel { if let km = value.as(Double.self) { Text(Measurement(value: km, unit: UnitLength.kilometers).formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))).locale(appLocale))) } }
                    }
                }
                .chartXScale(domain: chartStart...rangeEnd)
                .chartXAxis { xAxis }
                .frame(height: 100)
                .overlay { if movement.isEmpty && !isLoading { noData("还没有轨迹", detail: "开启自动记录后，这里会显示每天的移动距离。") } }
                if !parts.isEmpty {
                    modeShares(parts).padding(.top, 6)
                }
                if picked == nil, let flight = modeTotals.first(where: { $0.mode == .flying }) {
                    Text("另有飞行 \(Format.distance(flight.distance))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Ground travel by mode; a single flight would otherwise outweigh everything else.
    private var groundModeTotals: [(mode: MovementMode, distance: Double)] { modeTotals.filter { $0.mode != .flying } }

    /// The one place on the page with a colour for each way of travelling: a thin strip
    /// divided among them, and their distances two to a row.
    private func modeShares(_ items: [(mode: MovementMode, distance: Double)]) -> some View {
        let total = max(items.reduce(0) { $0 + $1.distance }, 1)
        return VStack(alignment: .leading, spacing: 12) {
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(items, id: \.mode) { item in
                        Capsule().fill(item.mode.color)
                            .frame(width: max(3, (proxy.size.width - CGFloat(items.count - 1) * 2) * item.distance / total))
                    }
                }
            }
            .frame(height: 6)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible())], spacing: 9) {
                ForEach(items, id: \.mode) { item in
                    HStack(spacing: 7) {
                        Circle().fill(item.mode.color).frame(width: 7, height: 7)
                        Text(item.mode.title).foregroundStyle(.primary)
                        Spacer(minLength: 4)
                        Text(Format.distance(item.distance)).foregroundStyle(.secondary).monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .font(.footnote)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }
            }
        }
        .animation(Theme.quick, value: items.map(\.distance))
    }

    // MARK: Chart selection

    /// The bar a scrub position falls on.
    private func snapped(_ date: Date?) -> Date? {
        guard let date else { return nil }
        return Calendar.current.dateInterval(of: bucketUnit, for: date)?.start
    }

    private func dayLabel(_ date: Date) -> String {
        period == .year ? date.formatted(.dateTime.year().month(.wide).locale(appLocale))
                        : date.formatted(.dateTime.month().day().weekday(.abbreviated).locale(appLocale))
    }

    private func breakdown(_ day: Date) -> [(mode: MovementMode, distance: Double)] {
        let modes = groundMovement.first { Calendar.current.isDate($0.key, equalTo: day, toGranularity: bucketUnit) }?.value ?? [:]
        return modes.filter { $0.value > 0 }.map { ($0.key, $0.value) }.sorted { $0.distance > $1.distance }
    }

    private func groundTotal(_ day: Date) -> Double { breakdown(day).reduce(0) { $0 + $1.distance } }

    /// Every metre travelled on the ground, ever, as the distance milestones count it.
    private var groundLifetime: Double {
        (milestones.all.first { $0.milestone.kind == .distance }?.current ?? 0) * 1000
    }

    /// The year, the portrait, the virtual road, the firsts, the footprints shared with friends
    /// and the medals: the small ones as tiles of one size, the road and the firsts across the page.
    @ViewBuilder private var storiesSection: some View {
        let pair = [GridItem(.flexible(), spacing: 10), GridItem(.flexible())]
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "你的故事")
            NavigationLink(value: WeeksRoute()) { weeksTile }
            LazyVGrid(columns: pair, spacing: 10) {
                Button { showingYearReport = true } label: {
                    StoryTile(title: String(localized: "年度足迹", bundle: .appLanguage),
                              detail: String(localized: "这一年的回顾", bundle: .appLanguage)) {
                        Text(verbatim: String(Calendar.current.component(.year, from: Date())))
                            .font(.system(size: 32, weight: .heavy, design: .rounded))
                            .foregroundStyle(Theme.brand)
                    }
                }
                // A month of days and some distance before the portrait says who you are.
                if lifetime.trackedDays >= 30 && summaries.portrait.distance >= 20_000 {
                    Button { showingPortrait = true } label: {
                        StoryTile(title: summaries.portrait.archetype.title,
                                  detail: String(localized: "旅人画像", bundle: .appLanguage)) {
                            HourDial(hours: summaries.portrait.hours, symbol: summaries.portrait.archetype.symbol, tint: TrackMap.light)
                                .frame(width: 100, height: 100).scaleEffect(0.56).frame(width: 56, height: 56)
                        }
                    }
                } else {
                    StoryTile(title: String(localized: "旅人画像", bundle: .appLanguage),
                              detail: String(localized: "再走一阵子，画像就会出现。", bundle: .appLanguage)) {
                        HourDial(hours: [], symbol: TravellerPortrait.Archetype.explorer.symbol, tint: .white.opacity(0.5))
                            .frame(width: 100, height: 100).scaleEffect(0.56).frame(width: 56, height: 56)
                    }
                }
            }
            // The road and the firsts are told along a line, so they keep the page's width.
            if !summaries.stays.isEmpty {
                JourneyCard(distance: groundLifetime, home: summaries.home)
                if !summaries.firsts.isEmpty { FirstsCard(firsts: summaries.firsts) }
            }
            LazyVGrid(columns: pair, spacing: 10) {
                NavigationLink(value: ParallelRoute()) { parallelTile }
                NavigationLink(value: MilestonesRoute()) {
                    StoryTile(title: String(localized: "里程碑", bundle: .appLanguage),
                              detail: "\(milestones.reached.count) / \(milestones.all.count)") {
                        milestoneArt
                    }
                }
            }
        }
        .buttonStyle(PressableStyle())
        .task { if ParallelSharing.shared.hasConsented { await sharing.refresh() } }
    }

    /// Last week: what it came to, and its days as bars.
    private var weeksTile: some View {
        // The distances come from the roads at once; the places, which take looking through all
        // of them, a moment later the first time and from then on straight away.
        let week = WeekRecap.lastWeek()
        return WeekTile(recap: Self.lastWeek.flatMap { $0.week == week ? $0 : nil } ?? lastWeekRecap
                        ?? WeekRecap.make(week: week, stays: [], lines: atlas.lines))
            .task(id: "\(summaries.revision)-\(atlas.lines.count)-\(week.start.timeIntervalSince1970)") {
                let lines = atlas.lines
                guard let made = await summaries.compute({ WeekRecap.make(week: week, stays: $0, lines: lines) }), !Task.isCancelled else { return }
                Self.lastWeek = made
                lastWeekRecap = made
            }
    }
    @State private var lastWeekRecap: WeekRecap?
    private static var lastWeek: WeekRecap?

    /// The friends whose footprints are shared, or the invitation.
    private var parallelTile: some View {
        let mutual = sharing.friends.filter { $0.state == .mutual }
        return StoryTile(title: String(localized: "平行足迹", bundle: .appLanguage),
                         detail: mutual.isEmpty ? String(localized: "邀请一个朋友", bundle: .appLanguage)
                                                : ListFormatter.localizedString(byJoining: mutual.prefix(3).map(\.name))) {
            // Two roads across the whole tile, meeting in the middle.
            CrossingPaths(framed: false).frame(maxWidth: .infinity).frame(height: 56)
        }
    }

    /// The last medals won, laid one over the next across the tile, the newest first and in front;
    /// before the first, the one being worked towards with how far along.
    @ViewBuilder private var milestoneArt: some View {
        let recent = Array(milestones.reached.prefix(3))
        if recent.isEmpty, let next = milestones.next.first {
            MilestoneBadge(milestone: next.milestone, isReached: false, progress: next.fraction, size: 52)
        } else {
            HStack(spacing: -14) {
                ForEach(Array(recent.enumerated()), id: \.offset) { index, item in
                    MilestoneBadge(milestone: item.milestone, size: index == 0 ? 56 : 46)
                        .opacity(index == 0 ? 1 : 0.85)
                        .zIndex(Double(-index))
                }
            }
        }
    }

    /// At the top of the page: the day it all began, and four numbers written straight on the page.
    private var lifetimeCard: some View {
        let figures = summaries.lifetime
        return VStack(alignment: .leading, spacing: 12) {
            // Says what the four numbers cover, which the page's name alone doesn't.
            if let first = figures.firstDay {
                Text("从 \(first.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: appLocale))) 开始记录")
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            HStack(alignment: .top, spacing: 10) {
                DetailFigure(text: "\(figures.countries)", splits: false,
                             label: String(localized: "figure.countries", defaultValue: "国家和地区", bundle: .appLanguage))
                DetailFigure(text: "\(figures.cities)", splits: false, label: String(localized: "城市", bundle: .appLanguage))
                DetailFigure(text: "\(figures.days)", splits: false, label: String(localized: "记录天数", bundle: .appLanguage))
                DetailFigure(text: "\(figures.visits)", splits: false, label: String(localized: "到访次数", bundle: .appLanguage))
            }
            // The first opening of all has nothing to go by yet.
            .opacity(summaries.isTold || figures.visits > 0 ? 1 : 0)
            // Countries and cities are counted from named places only: say so while a big
            // photo import is still being named, or the numbers look wrong next to the year's.
            if summaries.unnamed > 0 {
                Label("还有 \(summaries.unnamed) 个地点正在识别，国家和城市的数字还会增加。", systemImage: "hourglass")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 8)
    }

    // MARK: Helpers

    /// A few fine rules across, faint, with their values beside them.
    private var yAxis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 3)) { _ in
            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(.quaternary)
            AxisValueLabel()
        }
    }

    private var xAxis: some AxisContent {
        // No vertical rules: the bars mark the days well enough on their own.
        AxisMarks(values: .automatic(desiredCount: period == .week ? 7 : 5)) { value in
            AxisValueLabel(centered: period != .month, collisionResolution: .greedy) {
                if let date = value.as(Date.self) {
                    let format: Date.FormatStyle = period == .year ? .dateTime.month(.abbreviated)
                        : period == .week ? .dateTime.weekday(.narrow) : .dateTime.day()
                    Text(date.formatted(format.locale(appLocale)))
                }
            }
        }
    }

    /// The bars of both charts, in the light the roads are drawn in.
    private static let bar = LinearGradient(colors: [TrackMap.light, TrackMap.light.opacity(0.55)], startPoint: .top, endPoint: .bottom)

    private func header(title: LocalizedStringKey, symbol: String, isKnown: Bool, value: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Figure(text: value, size: 28, weight: .bold)
                Text(caption).font(.subheadline).foregroundStyle(.secondary)
            }
            // Not a nought before anything has been added up.
            .opacity(isKnown ? 1 : 0)
        }
    }

    private func noData(_ title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding()
        .background(.background.secondary.opacity(0.9), in: .tile)
    }

    private func bucketed(_ keyPath: KeyPath<DailyActivity, Double>) -> [(date: Date, value: Double)] {
        guard period == .year else { return daily.map { ($0.day, $0[keyPath: keyPath]) } }
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: daily) { calendar.dateInterval(of: .month, for: $0.day)?.start ?? $0.day }
        // Monthly bars show the daily average for that month.
        return grouped.map { month, days in
            let counted = days.filter { $0[keyPath: keyPath] > 0 }
            return (month, counted.isEmpty ? 0 : counted.reduce(0) { $0 + $1[keyPath: keyPath] } / Double(counted.count))
        }
        .sorted { $0.date < $1.date }
    }

    private func selectedValue(_ keyPath: KeyPath<DailyActivity, Double>) -> Double? {
        guard let selectedDay else { return nil }
        return bucketed(keyPath).first { Calendar.current.isDate($0.date, equalTo: selectedDay, toGranularity: bucketUnit) }?.value
    }
}

/// Every road of the week, month or year on a night map, there on the page: choosing another
/// stretch of time redraws it and moves the map to where those roads are, and "总览" lays out
/// every road there is. Two fingers zoom and move it where it sits; the corner opens the whole
/// atlas, with its ways of travelling to pick from.
private struct OpenedRoutes: Identifiable {
    let id = UUID()
    let span: RouteSpan
}

private struct RoutesPanel: View {
    @Binding var period: StatsView.Period
    let start: Date
    let open: (RouteSpan) -> Void

    private var atlas = RouteAtlas.shared
    @Environment(LocationEngine.self) private var engine
    @State private var shown: [AtlasLine] = []
    /// Every year at once: the map's own choice, which the charts below have no answer to.
    @State private var everything = false

    init(period: Binding<StatsView.Period>, start: Date, open: @escaping (RouteSpan) -> Void) {
        _period = period
        (self.start, self.open) = (start, open)
    }

    var body: some View {
        ZStack {
            Color(red: 0.04, green: 0.05, blue: 0.11)
            if atlas.isLoaded {
                RouteAtlasMap(lines: shown, kind: .all, focus: everything ? "all" : period.rawValue, fitsWhole: false,
                              everywhere: atlas.lines, compact: true, closeUp: !everything)
                    .transition(.opacity)
                if shown.isEmpty {
                    VStack(spacing: 4) {
                        Text("这段时间还没有路线").font(.headline)
                        Text("出门走走，路线会在这里亮起来。").font(.subheadline).opacity(0.65)
                    }
                    .multilineTextAlignment(.center)
                    .padding(.top, 70)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            } else {
                ProgressView().tint(.white).padding(.top, 70)
            }
            // A light dusk at the top, just enough for the words; the map shows through it.
            LinearGradient(stops: [.init(color: Color(red: 0.02, green: 0.03, blue: 0.08).opacity(0.92), location: 0),
                                   .init(color: Color(red: 0.02, green: 0.03, blue: 0.08).opacity(0.72), location: 0.55),
                                   .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                .frame(height: 124)
                .frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
            heading.allowsHitTesting(false)
            HStack(alignment: .bottom) {
                Spacer(minLength: 0)
                spans
                Spacer(minLength: 0)
            }
            .overlay(alignment: .trailing) {
                Button { open(span) } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.footnote.weight(.bold))
                        .frame(width: 38, height: 38)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("查看地图")
                .accessibilityHint("打开全部轨迹的地图")
            }
            .padding(12)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .foregroundStyle(.white)
        .frame(height: 284)
        .clipShape(.card)
        .environment(\.colorScheme, .dark)
        .animation(Theme.quick, value: shown.isEmpty)
        .animation(Theme.quick, value: atlas.isLoaded)
        .task { await atlas.load() }
        .onChange(of: atlas.lines.count, initial: true) { update() }
        .onChange(of: start) { update() }
        .onChange(of: everything) { update() }
        // Picking a stretch of time above the card is asking for that stretch here too.
        .onChange(of: period) { everything = false }
        .onChange(of: engine.pendingPoints.count / 20) { update() }
    }

    /// Week, month, year, and all of it.
    private var spans: some View {
        HStack(spacing: 2) {
            ForEach(StatsView.Period.allCases) { option in
                chip(Text(option.title), selected: !everything && period == option) {
                    everything = false
                    period = option
                }
            }
            chip(Text("总览"), selected: everything) { withAnimation(Theme.quick) { everything = true } }
        }
        .padding(4)
        .glassEffect(.regular, in: .capsule)
        .sensoryFeedback(.selection, trigger: everything)
    }

    private func chip(_ title: Text, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? Color.black : .white)
                .lineLimit(1)
                .padding(.horizontal, 15).padding(.vertical, 8)
                .background { if selected { Capsule().fill(RouteKind.all.tint) } }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// What the whole atlas opens on: the very days this card shows. The card counts back
    /// from today (the last seven days), which isn't the atlas's own "this week", and opening
    /// on that gave a different distance from the one just tapped.
    private var span: RouteSpan {
        everything ? .all : .custom(DateInterval(start: start, end: max(start, Date())))
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("走过的路").font(.system(.headline, design: .serif, weight: .bold))
                Spacer(minLength: 8)
                Text(verbatim: rangeText)
                    .font(.footnote.weight(.medium)).opacity(0.65)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .contentTransition(.opacity)
            }
            // The distance alone: the dates beside the title already say which days these are.
            let distance = Format.distance(shown.reduce(0) { $0 + $1.distance })
            Figure(text: distance, size: 28, weight: .bold, unitColor: .primary.opacity(0.65))
                .animation(Theme.quick, value: distance)
                .opacity(atlas.isLoaded ? 1 : 0)
        }
        .padding(.horizontal, 18).padding(.top, 14)
        // Words read on the map without a dark band behind them.
        .shadow(color: .black.opacity(0.55), radius: 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(Theme.quick, value: rangeText)
    }


    /// The stretch being recorded now isn't a saved chunk yet; it's drawn all the same.
    private var live: AtlasLine? {
        let points = engine.livePoints
        guard engine.isRecording, points.count > 1 else { return nil }
        return AtlasLine(points: points, mode: MotionClassifier.mode(forSpeeds: points.map(\.speed)))
    }

    private func update() {
        let all = atlas.lines + (live.map { [$0] } ?? [])
        shown = everything ? all : all.filter { $0.start >= start }
    }

    /// The same days the charts below cover; for all of it, since when.
    private var rangeText: String {
        if everything {
            guard let first = atlas.lines.first?.start else { return "" }
            return String(localized: "从 \(first.formatted(.dateTime.year().month().locale(appLocale))) 至今", bundle: .appLanguage)
        }
        let last = Calendar.current.startOfDay(for: Date())
        guard start < last else { return start.formatted(.dateTime.month().day().locale(appLocale)) }
        return period == .year ? (start..<last).formatted(.interval.year().month().locale(appLocale))
                               : (start..<last).formatted(.interval.month().day().locale(appLocale))
    }
}
