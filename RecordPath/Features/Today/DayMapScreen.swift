import SwiftUI
import CoreLocation
import MapKit

/// Full-screen, zoomable map of a day or trip.
struct DayMapScreen: View {
    let title: String
    let chunks: [TrackChunk]
    let stays: [Stay]
    var livePoints: [TrackPoint] = []
    var subtitle: String = ""

    @Environment(\.dismiss) private var dismiss
    @Environment(AppNavigator.self) private var navigator
    @AppStorage("map.style") private var styleChoice: MapStyleChoice = .standard
    @State private var selectedStay: Stay?
    @AppStorage("map.pastRoutes") private var showsPast = false
    @State private var pastLines: [AtlasLine] = []
    @State private var replay = RouteReplay()
    /// Opened to watch the route being drawn: it starts by itself.
    var startsReplay = false
    /// Where in the route it starts, 0…1.
    var replayFrom = 0.0

    private var modes: [MovementMode] {
        MovementMode.allCases.filter { mode in chunks.contains { $0.mode == mode } }
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                // The map runs under the bars, but its controls and its framing of the day stay
                // between them, not in the status bar's corner or under the summary.
                TrackMap(chunks: chunks, stays: stays, livePoints: livePoints, pastLines: showsPast ? pastLines : [], interactive: true,
                         showsUser: !livePoints.isEmpty, mapStyle: replay.isShown ? styleChoice.flat : styleChoice.style, onSelectStay: { selectedStay = $0 }, replay: replay)
                    // A tap in the hand as each place is reached.
                    .sensoryFeedback(.impact(weight: .light), trigger: replay.arrived)
                    .safeAreaPadding(.top, proxy.safeAreaInsets.top)
                    .safeAreaPadding(.bottom, proxy.safeAreaInsets.bottom)
                    .ignoresSafeArea()
            }
                .safeAreaInset(edge: .bottom) {
                    summary
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭", systemImage: "xmark") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        ShareCardButton(makeContent: {
                            ShareCardContent(title: title, subtitle: subtitle, chunks: chunks, stays: stays,
                                             stats: [(String(localized: "距离", bundle: .appLanguage), Format.distance(chunks.reduce(0) { $0 + $1.distance })),
                                                     (String(localized: "地点", bundle: .appLanguage), "\(stays.count)")])
                        })
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Toggle(isOn: $showsPast) {
                            Label("以往路线", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                        }
                        .toggleStyle(.button)
                        .accessibilityHint(Text("在这天的路线下面显示以前走过的路"))
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Menu("地图样式", systemImage: "square.3.layers.3d") {
                            Picker("地图样式", selection: $styleChoice.animation()) {
                                ForEach(MapStyleChoice.allCases) { choice in
                                    Text(choice.title).tag(choice)
                                }
                            }
                        }
                    }
                }
                .task(id: showsPast) { await loadPast() }
                .task(id: chunks.count) {
                    replay.style = styleChoice
                    await replay.load(chunks, stays: stays)
                    Task { await replay.fetchTheWayIn() }
                    guard startsReplay, !replay.isUnderWay else { return }
                    // After the map has settled on the route, not while it is still zooming in.
                    try? await Task.sleep(for: .milliseconds(700))
                    guard !Task.isCancelled else { return }
                    if replayFrom > 0 { replay.seek(to: replayFrom) }
                    replay.toggle()
                }
                .onChange(of: styleChoice) { replay.style = styleChoice }
                .onDisappear { replay.stop() }
                .animation(Theme.quick, value: showsPast)
                .sensoryFeedback(.selection, trigger: showsPast)
                .sheet(item: $selectedStay) { StayDetailView(stay: $0) }
                .onChange(of: navigator.jumpCount) { dismiss() }
        }
    }

    /// The roads from other days around this one's; the newest win when there are too many.
    private func loadPast() async {
        guard showsPast, !chunks.isEmpty || !stays.isEmpty else { return }
        let atlas = RouteAtlas.shared
        await atlas.load()
        // A still day has no track: the places it was spent at say where to look.
        let coordinates = chunks.flatMap { [CLLocationCoordinate2D(latitude: $0.minLatitude, longitude: $0.minLongitude),
                                             CLLocationCoordinate2D(latitude: $0.maxLatitude, longitude: $0.maxLongitude)].map(\.onMap) }
            + stays.map(\.coordinate.onMap)
        // The day's own track is left out: it's already drawn on top.
        let own = chunks.isEmpty ? nil : DateInterval(start: chunks.map(\.startDate).min() ?? .now,
                                                      end: max(chunks.map(\.endDate).max() ?? .now, chunks.map(\.startDate).min() ?? .now))
        let box = AtlasBox(coordinates, padding: chunks.isEmpty ? 0.05 : 0.02)
        // A single flight would pull in half the world.
        guard box.span < 3 else { pastLines = []; return }
        pastLines = atlas.lines(near: box, excluding: own, limit: 400)
            .filter { $0.mode != .flying }
    }

    private var summary: some View {
        VStack(spacing: 8) {
            if replay.isShown {
                ReplayScrubber(replay: replay, chunks: chunks)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            bar
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
        .animation(Theme.quick, value: replay.isShown)
    }

    private var bar: some View {
        HStack(spacing: 14) {
            if replay.hasRoute {
                Button { replay.toggle() } label: {
                    Image(systemName: replay.isPlaying ? "pause.fill" : "play.fill")
                        .font(.body.weight(.bold))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 30, height: 30)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .accessibilityLabel(replay.isPlaying ? Text("暂停") : Text("回放路线"))
            }
            // The figures never wrap; the ways travelled give way first, as many as fit.
            HStack(spacing: 14) {
                Label(Format.distance(chunks.reduce(0) { $0 + $1.distance }),
                      systemImage: "point.topright.arrow.triangle.backward.to.point.bottomleft.scurvepath")
                Label("\(stays.count)", systemImage: "mappin.and.ellipse")
            }
            .lineLimit(1)
            .fixedSize()
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                modeIcons(modes, spacing: 12)
                modeIcons(modes, spacing: 6)
                modeIcons(modes, spacing: 5).imageScale(.small)
                ForEach(Array(stride(from: modes.count - 1, through: 1, by: -1)), id: \.self) { shown in
                    modeIcons(Array(modes.prefix(shown)), spacing: 5, more: modes.count - shown).imageScale(.small)
                }
            }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .glassEffect(.regular, in: .capsule)
    }

    private func modeIcons(_ shown: [MovementMode], spacing: CGFloat, more: Int = 0) -> some View {
        HStack(spacing: spacing) {
            ForEach(shown, id: \.self) { mode in
                Image(systemName: mode.symbol)
                    .foregroundStyle(replay.isLit ? TrackMap.light : mode.color)
                    .accessibilityLabel(mode.title)
            }
            if more > 0 {
                Text("+\(more)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityHidden(true)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// The bar a replay is dragged along, and the moment it has reached.
private struct ReplayScrubber: View {
    let replay: RouteReplay
    /// One day says the time; a trip says which day too.
    private let oneDay: Bool

    init(replay: RouteReplay, chunks: [TrackChunk]) {
        self.replay = replay
        let first = chunks.map(\.startDate).min(), last = chunks.map(\.endDate).max()
        oneDay = first.flatMap { first in last.map { Calendar.current.isDate(first, inSameDayAs: $0) } } ?? true
    }

    private var mode: MovementMode { replay.mode(at: replay.progress) }

    private var clockText: String {
        let moment = replay.date(at: replay.progress)
        return oneDay ? moment.formatted(.dateTime.hour().minute().locale(appLocale))
                      : moment.formatted(.dateTime.month().day().hour().minute().locale(appLocale))
    }

    var body: some View {
        HStack(spacing: 12) {
            Slider(value: Binding(get: { replay.progress }, set: { replay.seek(to: $0) }))
                .accessibilityLabel("回放进度")
            // What the traveller on the map is going by.
            Image(systemName: mode.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TrackMap.light)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 24)
                .accessibilityLabel(Text(verbatim: mode.title))
            Text(verbatim: clockText)
                .font(.subheadline.weight(.semibold)).monospacedDigit()
                .contentTransition(.numericText())
        }
        .padding(.leading, 18).padding(.trailing, 20)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }
}
