import SwiftUI
import SwiftData

/// One stretch of travel between two places: where from and to, how long it took, how fast,
/// and how it was travelled. The user can correct the mode or delete a bad segment.
struct MoveDetailView: View {
    let move: Move
    let from: Stay?
    let to: Stay?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppNavigator.self) private var navigator
    @State private var mode: MovementMode = .unknown
    @State private var confirmingDelete = false
    @State private var splitting = false
    @State private var snapping = false
    @State private var history: [RouteHistory.Trip] = []
    @State private var mapMoved = false
    @State private var mapRecentre = 0
    @State private var month = Date.now

    /// The fixes unpacked once for the sheet: its figures ask for them many times over.
    @State private var unpacked = Unpacked()
    private final class Unpacked { var chunks: [[TrackPoint]]? }
    private var pointsByChunk: [[TrackPoint]] {
        if let chunks = unpacked.chunks { return chunks }
        let chunks = move.chunks.map(\.points)
        unpacked.chunks = chunks
        return chunks
    }
    private var points: [TrackPoint] { pointsByChunk.flatMap { $0 } }

    /// The metro the ride was on, when it was by metro somewhere one is known.
    private var network: RailNetwork? {
        guard mode == .subway, let first = points.first, let last = points.last else { return nil }
        return RailNetwork.covering(first.coordinate, last.coordinate)
    }

    private var averageSpeed: Double {
        move.duration > 0 ? move.distance / move.duration : 0
    }

    private var maxSpeed: Double {
        // Ignore single-sample spikes so one bad fix doesn't claim 300 km/h on a bicycle.
        let speeds = points.map(\.speed).filter { $0 > 0 }.sorted()
        guard !speeds.isEmpty else { return 0 }
        // Recorded speeds are instantaneous; never show a top speed below the average.
        return max(speeds[min(speeds.count - 1, Int(Double(speeds.count) * 0.95))], averageSpeed)
    }

    private var climb: Double { pointsByChunk.reduce(0) { $0 + TrackPoint.elevationGain(of: $1) } }
    /// On foot or on a bicycle a climb is felt; in a car or a train it says nothing.
    private var showsClimb: Bool { [.walking, .running, .cycling].contains(move.mode) && climb >= 10 }
    private var ground: Color { Color(uiColor: .systemGroupedBackground) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    hero
                    VStack(alignment: .leading, spacing: 30) {
                        figures
                        ends
                        if history.count > 1 { routeHistorySection }

                        CardSection {
                            CardPickerRow("出行方式", selection: $mode) {
                                ForEach(MovementMode.choosable, id: \.self) { mode in
                                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                                }
                            }
                            if network != nil {
                                Button("对齐到地铁线路", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { snapping = true }
                            }
                            if RailSnap.isSnapped(move) {
                                Button("恢复原始轨迹", systemImage: "arrow.uturn.backward") {
                                    RailSnap.restore(move, in: context)
                                    dismiss()
                                }
                            }
                            if move.end.timeIntervalSince(move.start) > 180 {
                                Button("拆分路线", systemImage: "scissors") { splitting = true }
                            }
                            Button("删除这段轨迹", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.top, 14)
                    .padding(.bottom, 32)
                }
            }
            .scrollIndicators(.hidden)
            // The map runs up under the bar, as on the Today page.
            .ignoresSafeArea(.container, edges: .top)
            .background(ground)
            .labelStyle(CardLabelStyle())
            .buttonStyle(CardRowButtonStyle())
            .navigationBarTitleDisplayMode(.inline)
            // Once the figures have gone up under the bar, the bar says what this was.
            .scrolledTitle("\(mode.title) · \(Format.distance(move.distance))", after: 330, ground: Color(.systemBackground))
            .toolbar {
                // Nothing here waits to be confirmed, so a quiet close and not a bright tick over the
                // map, on the left as on every other sheet.
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                }
            }
            .onAppear {
                mode = move.mode == .unknown ? .walking : move.mode
                month = move.start
            }
            .task {
                if let from, let to { history = await RouteHistory.trips(from: from.location, to: to.location, in: context.container) }
            }
            .onChange(of: mode) { old, newValue in
                // The first value is only what the picker shows; a change is the person's own.
                guard old != .unknown, newValue != move.mode else { return }
                for chunk in move.chunks {
                    chunk.modeRaw = newValue.rawValue
                    ManualModes.mark(chunk)
                }
                try? context.save()
            }
            .confirmationDialog("删除这段轨迹？", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    // A way put in by hand hands back the minutes it took from the places either side.
                    DrawnRouteLoan.giveBack(for: move.chunks, in: context)
                    for chunk in move.chunks { context.delete(chunk) }
                    try? context.save()
                    dismiss()
                }
            } message: {
                if move.isDrawn {
                    Text("这段路是补上的。删掉后，前后地点的时间会回到补之前的样子。")
                } else {
                    Text("这段路线的定位记录会一起删除，无法恢复。只是出行方式不对的话，可以改出行方式，或者拆成两段。停留记录不受影响。")
                }
            }
            .sheet(isPresented: $splitting) {
                SplitMoveSheet(move: move) { dismiss() }
            }
            .sheet(isPresented: $snapping) {
                if let network { RailSnapSheet(move: move, network: network) { dismiss() } }
            }
        }
    }

    /// The way itself, as on the Today page: the map from edge to edge in the dark with the
    /// route a line of light, fading into the page, and how it was travelled and how far
    /// written over the fade.
    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            TrackMap(chunks: move.chunks, stays: [from, to].compactMap { $0 }, interactive: false, tight: true,
                     mapStyle: .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll), glow: true,
                     twoFingers: true, moved: $mapMoved, recentre: mapRecentre)
                .safeAreaPadding(.top, 70)
                .safeAreaPadding(.bottom, 110)
                .overlay(Color.black.opacity(0.16).allowsHitTesting(false))

            VStack(spacing: 0) {
                LinearGradient(colors: [ground.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom).frame(height: 90)
                Spacer(minLength: 0)
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: ground.opacity(0.9), location: 0.4),
                                       .init(color: ground, location: 0.62)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 170)
            }
            .allowsHitTesting(false)

            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Label(move.mode.title, systemImage: move.mode.symbol)
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(move.mode.color)
                    distance
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                if mapMoved {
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
                    .padding(.bottom, 8)
                }
            }
            .padding(.horizontal, 20)
        }
        .frame(height: 400)
        .clipped()
        .animation(Theme.quick, value: mapMoved)
    }

    /// "11.2 公里" and "11.2 km" alike: the number large, its unit small beside it.
    private var distance: some View {
        let text = Format.distance(move.distance)
        let cut = text.firstIndex { !($0.isNumber || $0 == "." || $0 == ",") } ?? text.endIndex
        let unit = text[cut...].trimmingCharacters(in: .whitespaces)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verbatim: String(text[..<cut]))
                .font(.system(size: 50, weight: .bold, design: .rounded))
                .monospacedDigit()
            if !unit.isEmpty {
                Text(verbatim: unit).font(.system(.title3, design: .rounded, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
    }

    /// Where from and where to, as two beads on a line of the route's light, each with its time.
    private var ends: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                bead
                Rectangle().fill(TrackMap.light.opacity(0.75)).frame(width: 2.5).frame(maxHeight: .infinity)
                bead
            }
            .padding(.vertical, 6)
            VStack(spacing: 18) {
                endpoint(title: from?.displayName ?? String(localized: "出发", bundle: .appLanguage), time: move.start)
                endpoint(title: to?.displayName ?? String(localized: "到达", bundle: .appLanguage), time: move.end)
            }
        }
        .padding(.horizontal, 4)
    }

    private var bead: some View {
        Circle().fill(TrackMap.light)
            .frame(width: 9, height: 9)
            .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1.5))
    }

    private func endpoint(title: String, time: Date) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.headline).lineLimit(1)
            Spacer(minLength: 8)
            Text(Format.time(time)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    /// How long it took and how fast, straight on the page under the distance; on foot or by
    /// bicycle, the climb as well. A top speed no higher than the average says nothing new.
    private var figures: some View {
        let average = Format.speed(averageSpeed), top = Format.speed(maxSpeed)
        return HStack(alignment: .top, spacing: 0) {
            figure(Format.duration(move.duration), splits: false, label: "用时")
            figure(average, label: "平均速度")
            if top != average { figure(top, label: "最高速度") }
            if showsClimb { figure(Format.elevation(climb), label: "爬升") }
            // Two alone still stand in the thirds the route's own figures keep below.
            if top == average, !showsClimb { Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
        }
        .padding(.horizontal, 4)
    }

    /// A figure over its name. "13.6公里/时" is its number large and its unit small beside it,
    /// so four of them sit side by side; a time ("1小时7分钟") stays whole.
    private func figure(_ text: String, splits: Bool = true, label: LocalizedStringKey) -> some View {
        let cut = splits ? (text.firstIndex { !($0.isNumber || $0 == "." || $0 == ",") } ?? text.endIndex) : text.endIndex
        let unit = text[cut...].trimmingCharacters(in: .whitespaces)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: String(text[..<cut]))
                    .font(.system(.title3, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                if !unit.isEmpty {
                    Text(verbatim: unit).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Every time this same way was travelled (home → school): how often and how long, then a
    /// month at a time with the days it was travelled lit and how long it took under each.
    /// A lit day opens that day.
    private var routeHistorySection: some View {
        let durations = history.map(\.duration)
        let average = durations.reduce(0, +) / Double(durations.count)
        // What came before reads straight down the page; this is a thing of its own with rows
        // and columns inside it, so it gets a ground to stand on.
        return VStack(alignment: .leading, spacing: 8) {
            // Headed like the sections of a place's sheet, which opens from the same timeline.
            Text("这条路线")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 16)
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 0) {
                    figure(String(history.count), splits: false, label: "走过次数")
                    figure(Format.duration(average), splits: false, label: "平均用时")
                    figure(Format.duration(durations.min() ?? 0), splits: false, label: "最快")
                }
                Divider()
                RouteCalendar(trips: history, current: move.start, month: $month) { trip in
                    dismiss()
                    navigator.show(day: trip.departure)
                }
            }
            .padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .card)
        }
    }
}

/// A month of one route: the days it was travelled are lit in the route's light with how long
/// it took under the date, the day being looked at is solid, and the arrows step through the
/// months that have any.
private struct RouteCalendar: View {
    let trips: [RouteHistory.Trip]
    let current: Date
    @Binding var month: Date
    let open: (RouteHistory.Trip) -> Void

    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.locale = appLocale
        return calendar
    }

    /// The quickest trip of each day, by the day's start.
    private var byDay: [Date: RouteHistory.Trip] {
        Dictionary(trips.map { (calendar.startOfDay(for: $0.departure), $0) }) { $0.duration <= $1.duration ? $0 : $1 }
    }

    private func start(ofMonth date: Date) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    private var first: Date { start(ofMonth: trips.map(\.departure).min() ?? current) }
    private var last: Date { start(ofMonth: max(trips.map(\.departure).max() ?? current, current)) }

    var body: some View {
        let shown = start(ofMonth: month)
        let days = calendar.range(of: .day, in: .month, for: shown)?.count ?? 30
        let lead = (calendar.component(.weekday, from: shown) - calendar.firstWeekday + 7) % 7
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let lit = byDay
        let quickest = trips.map(\.duration).min() ?? 0
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0, alignment: .top), count: 7)

        VStack(spacing: 10) {
            HStack {
                Text(shown.formatted(.dateTime.year().month(.wide).locale(appLocale)))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                step(-1, symbol: "chevron.left", label: "上个月", enabled: shown > first)
                step(1, symbol: "chevron.right", label: "下个月", enabled: shown < last)
            }
            .padding(.trailing, -8)

            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(0..<7, id: \.self) { column in
                    Text(verbatim: symbols[(column + calendar.firstWeekday - 1) % 7])
                        .font(.caption2.weight(.medium)).foregroundStyle(.tertiary)
                }
                ForEach(0..<lead, id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach(1...days, id: \.self) { number in
                    let day = calendar.date(byAdding: .day, value: number - 1, to: shown) ?? shown
                    cell(number, day: day, trip: lit[day], quickest: quickest)
                }
            }
            // The first and last columns' numbers sit near the card's own margins.
            .padding(.horizontal, -8)
        }
    }

    private func step(_ by: Int, symbol: String, label: LocalizedStringKey, enabled: Bool) -> some View {
        Button {
            if let next = calendar.date(byAdding: .month, value: by, to: start(ofMonth: month)) {
                withAnimation(Theme.quick) { month = next }
            }
        } label: {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .frame(width: 36, height: 32)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? AnyShapeStyle(.secondary) : AnyShapeStyle(.quaternary))
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func cell(_ number: Int, day: Date, trip: RouteHistory.Trip?, quickest: TimeInterval) -> some View {
        let here = calendar.isDate(day, inSameDayAs: current)
        let face = VStack(spacing: 3) {
            Text(verbatim: "\(number)")
                .font(.system(.footnote, design: .rounded, weight: trip == nil ? .regular : .semibold))
                .monospacedDigit()
                .foregroundStyle(trip == nil ? AnyShapeStyle(.tertiary) : here ? AnyShapeStyle(.black) : AnyShapeStyle(TrackMap.light))
                .frame(width: 30, height: 30)
                .background {
                    if trip != nil { Circle().fill(TrackMap.light.opacity(here ? 1 : 0.16)) }
                }
            // A week with none of them stays a single short row.
            if let trip {
                Text(verbatim: Self.short(trip.duration))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(trip.duration == quickest ? AnyShapeStyle(TrackMap.light) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)

        if let trip, !here {
            Button { open(trip) } label: { face }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: day.formatted(.dateTime.month().day().weekday(.wide).locale(appLocale)) + " " + Format.duration(trip.duration)))
        } else if let trip {
            face.accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: day.formatted(.dateTime.month().day().weekday(.wide).locale(appLocale)) + " " + Format.duration(trip.duration)))
        } else {
            face.accessibilityHidden(true)
        }
    }

    /// "49分钟" under a date; over an hour, "1:07", which still fits.
    private static func short(_ duration: TimeInterval) -> String {
        let minutes = Int((duration / 60).rounded())
        return minutes < 60 ? Format.duration(duration) : String(format: "%d:%02d", minutes / 60, minutes % 60)
    }
}

/// A move with the places on either side, for presenting as a sheet.
struct MoveSelection: Identifiable {
    let move: Move
    let from: Stay?
    let to: Stay?
    var id: String { move.id }
}

/// Finds earlier trips between the same two places by looking at consecutive stays.
enum RouteHistory {
    struct Trip: Identifiable {
        let departure: Date
        let duration: TimeInterval
        var id: Date { departure }
    }

    @MainActor
    static func trips(from: Stay, to: Stay, in context: ModelContext) -> [Trip] {
        trips(from: from.location, to: to.location, in: context)
    }

    /// Looks through every place, so away from the main thread.
    static func trips(from: CLLocation, to: CLLocation, in container: ModelContainer) async -> [Trip] {
        await Task.detached(priority: .userInitiated) { trips(from: from, to: to, in: ModelContext(container)) }.value
    }

    nonisolated private static func trips(from: CLLocation, to: CLLocation, in context: ModelContext) -> [Trip] {
        let stays = (try? context.fetch(FetchDescriptor<Stay>(sortBy: [SortDescriptor(\.arrival)]))) ?? []
        var trips: [Trip] = []
        for (a, b) in zip(stays, stays.dropFirst()) {
            guard let left = a.departure, b.arrival > left,
                  a.location.distance(from: from) <= KnownPlaces.radius,
                  b.location.distance(from: to) <= KnownPlaces.radius else { continue }
            let duration = b.arrival.timeIntervalSince(left)
            if duration < 4 * 3600 { trips.append(Trip(departure: left, duration: duration)) }
        }
        return trips.sorted { $0.departure > $1.departure }
    }
}
