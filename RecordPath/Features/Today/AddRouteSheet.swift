import SwiftUI
import SwiftData
import MapKit

/// A stretch of the day that went unrecorded, put in by hand: where it set off and where it
/// arrived (the places either side, a spot on the map or one looked up), how it was travelled
/// and when. Ways with roads follow them as Apple Maps would go; the rest are a straight line.
struct AddRouteSheet: View {
    /// One end of the way, in GPS coordinates.
    struct End: Equatable {
        var coordinate: CLLocationCoordinate2D
        var name: String

        static func == (a: End, b: End) -> Bool {
            a.name == b.name && a.coordinate.latitude == b.coordinate.latitude && a.coordinate.longitude == b.coordinate.longitude
        }

        init(coordinate: CLLocationCoordinate2D, name: String) {
            self.coordinate = coordinate
            self.name = name
        }

        init(_ stay: Stay) {
            self.init(coordinate: stay.coordinate, name: stay.displayName)
        }

        init(_ end: RouteGap.End) {
            self.init(coordinate: end.coordinate, name: end.name ?? String(localized: "地图上的位置", bundle: .appLanguage))
        }

        func isSpot(of other: RouteGap.End?) -> Bool {
            guard let other else { return false }
            return coordinate.latitude == other.coordinate.latitude && coordinate.longitude == other.coordinate.longitude
        }
    }

    enum Side { case start, end }

    /// The places of the day, to pick an end from.
    let places: [Stay]
    var onAdd: () -> Void = {}
    /// The break the sheet was opened for: its ends, and the places either side.
    private let gap: RouteGap

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var start: End?
    @State private var end: End?
    /// The end a tap on the map, a place or a search result moves.
    @State private var side: Side
    @State private var mode: MovementMode
    @State private var departure: Date
    @State private var arrival: Date
    /// Once the arrival is known (the next place's, or set by hand) the way no longer moves it.
    @State private var arrivalFixed: Bool
    /// False when the place before was left only as the next was reached (GPS woke on the way):
    /// the way then sets off as long before the arrival as it takes, and that stay ends there.
    @State private var departureFixed: Bool
    @State private var path: DrawnRoute.Path?
    @State private var routing = false
    @State private var camera: MapCameraPosition = .automatic
    @State private var query = ""
    @State private var searching = false
    @State private var completer = WishPlaceSearch.Completer()

    init(gap: RouteGap, day: Date, places: [Stay], onAdd: @escaping () -> Void = {}) {
        self.places = places
        self.onAdd = onAdd
        self.gap = gap
        let start = gap.from.map(End.init)
        let end = gap.to.map(End.init)
        _start = State(initialValue: start)
        _end = State(initialValue: end)
        _side = State(initialValue: start == nil ? .start : .end)
        var leave = gap.from?.at ?? gap.to.map { $0.at.addingTimeInterval(-1_800) }
            ?? (Calendar.current.isDateInToday(day) ? Date().addingTimeInterval(-3_600) : day.addingTimeInterval(12 * 3_600))
        var arrive = gap.to?.at ?? leave.addingTimeInterval(1_800)
        var arrivalFixed = gap.to != nil
        var departureFixed = true
        // No time between the two ends: the record picked up only once there. A place before
        // gives up the minutes the way took; after a journey, the way runs on from it instead.
        if let from = gap.from, gap.to != nil, arrive.timeIntervalSince(leave) < 60 {
            if let stay = from.stay {
                leave = Self.departure(arriving: arrive, travel: 60, earliest: stay.arrival)
                departureFixed = false
            } else {
                arrive = leave.addingTimeInterval(60)
                arrivalFixed = false
            }
        }
        _departure = State(initialValue: leave)
        _arrival = State(initialValue: arrive)
        _arrivalFixed = State(initialValue: arrivalFixed)
        _departureFixed = State(initialValue: departureFixed)
        let apart = start.flatMap { a in end.map { b in Self.distance(a.coordinate, b.coordinate) } } ?? 0
        let seconds = arrivalFixed && departureFixed ? arrive.timeIntervalSince(leave) : 0
        // On the way between two parts of a walk, it was most likely a walk too.
        if let suggested = gap.suggestedMode, seconds <= 0 || !DrawnRoute.isTooFast(distance: apart, seconds: seconds, mode: suggested) {
            _mode = State(initialValue: suggested)
        } else {
            let likely = Self.likelyMode(distance: apart, seconds: seconds)
            _mode = State(initialValue: likely)
            _guessed = State(initialValue: likely)
            // On foot either side and a ride's pace between: underground, if both ends are at stations.
            _mayBeSubway = State(initialValue: Self.mayBeSubway(gap: gap, guess: likely))
        }
    }

    /// A guess a lookup may still change, for as long as the person hasn't picked a way themselves.
    @State private var guessed: MovementMode?
    @State private var mayBeSubway = false

    /// Walked to the break and walked on from it, and too fast between for anything but a ride:
    /// the usual shape of a subway, where there is no signal.
    static func mayBeSubway(gap: RouteGap, guess: MovementMode) -> Bool {
        let onFoot: Set<MovementMode> = [.walking, .running]
        let sides = [gap.modeBefore, gap.modeAfter].compactMap { $0 }
        return guess == .automotive && !sides.isEmpty && sides.allSatisfy(onFoot.contains)
    }

    /// Both ends by a station: the ride between was underground.
    private func checkStations() async {
        guard mayBeSubway, let start, let end else { return }
        async let left = TransitStations.isNear(CLLocation(latitude: start.coordinate.latitude, longitude: start.coordinate.longitude))
        async let reached = TransitStations.isNear(CLLocation(latitude: end.coordinate.latitude, longitude: end.coordinate.longitude))
        let (atStart, atEnd) = await (left, reached)
        guard atStart, atEnd, mode == guessed else { return }
        mode = .subway
    }

    /// A first guess from how far and how fast; one tap to change.
    static func likelyMode(distance: Double, seconds: TimeInterval) -> MovementMode {
        let kmh = seconds > 0 ? distance / seconds * 3.6 : 0
        if distance > 400_000 || kmh > 300 { return .flying }
        if distance < 2_500 && kmh < 8 { return .walking }
        if kmh > 0 && kmh < 18 && distance < 15_000 { return .cycling }
        return .automotive
    }

    /// When to set off so a way that takes `travel` arrives on time, but not before the place
    /// it leaves from was reached.
    static func departure(arriving: Date, travel: TimeInterval, earliest: Date) -> Date {
        max(arriving.addingTimeInterval(-max(60, travel)), earliest.addingTimeInterval(60))
    }

    private static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    private var seconds: TimeInterval { arrival.timeIntervalSince(departure) }
    private var distance: Double { path?.distance ?? 0 }
    /// Recorded travel already in those minutes: the two would read as one journey.
    private var overlapsRecording: Bool {
        let from = departure.addingTimeInterval(60), to = arrival.addingTimeInterval(-60)
        guard from < to else { return false }
        let descriptor = FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.startDate < to && $0.endDate > from })
        return ((try? context.fetchCount(descriptor)) ?? 0) > 0
    }

    private var canAdd: Bool { start != nil && end != nil && path != nil && !routing && seconds >= 60 && distance > 50 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                map
                    .frame(maxHeight: .infinity)
                    .overlay {
                        if searching { results }
                    }
                controls
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("补一段路")
            .solidSheetBarWhenScrolled()
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .automatic),
                        prompt: Text(side == .start ? "搜索起点" : "搜索终点"))
            .onChange(of: query) { _, text in completer.search(text) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加", systemImage: "checkmark") { add() }
                        .disabled(!canAdd)
                }
            }
        }
        .presentationDetents([.large])
        .task(id: RouteKey(start: start, end: end, mode: mode)) { await route() }
        .task { await checkStations() }
        // A journey's end has no place name: say what's there.
        .task {
            if let from = gap.from, from.name == nil { await name(.start, at: from.coordinate) }
            if let to = gap.to, to.name == nil { await name(.end, at: to.coordinate) }
        }
        // Leaving later moves an arrival the way only reckoned along with it.
        .onChange(of: departure) { old, new in
            if !arrivalFixed { arrival = arrival.addingTimeInterval(new.timeIntervalSince(old)) }
        }
    }

    private struct RouteKey: Equatable {
        let start: End?
        let end: End?
        let mode: MovementMode
    }

    // MARK: Map

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if let path, path.coordinates.count > 1 {
                    let line = path.coordinates.map(\.onMap)
                    MapPolyline(coordinates: line)
                        .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: line)
                        .stroke(mode.color, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round, dash: [6, 8]))
                }
                if let start { pin(start, side: .start) }
                if let end { pin(end, side: .end) }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControlVisibility(.hidden)
            // Alongside the map's own gestures, which otherwise take the tap.
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                guard let coordinate = proxy.convert(tap.location, from: .local) else { return }
                place(End(coordinate: ChinaCoordinates.gps(fromMap: coordinate), name: String(localized: "地图上的位置", bundle: .appLanguage)), named: false)
            })
        }
    }

    private func pin(_ at: End, side: Side) -> some MapContent {
        Annotation("", coordinate: at.coordinate.onMap, anchor: .center) {
            let chosen = side == self.side
            Text(side == .start ? "起" : "终")
                .font(.caption.weight(.bold))
                .foregroundStyle(side == .start ? Theme.onBrand : .white)
                .frame(width: 28, height: 28)
                .background(Circle().fill(side == .start ? Theme.brand : Color.black.opacity(0.8)))
                .overlay(Circle().strokeBorder(.white, lineWidth: chosen ? 3 : 2))
                .shadow(color: .black.opacity(0.35), radius: chosen ? 6 : 3)
                .scaleEffect(chosen ? 1.12 : 1)
                .onTapGesture { withAnimation(Theme.quick) { self.side = side } }
        }
    }

    /// Search results over the map, while the search field is open.
    private var results: some View {
        List {
            ForEach(completer.results, id: \.self) { result in
                Button { pick(result) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: result.title).foregroundStyle(.primary)
                        if !result.subtitle.isEmpty {
                            Text(verbatim: result.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.plain)
        .background(Color(uiColor: .systemBackground))
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                endRow(.start)
                Divider().padding(.leading, 52)
                endRow(.end)
            }
            .card()
            VStack(spacing: 0) {
                modeRow
                Divider().padding(.leading, 52)
                timeRow("出发", symbol: "clock", selection: Binding(get: { departure }, set: { picked in
                    departure = picked
                    departureFixed = true
                }))
                Divider().padding(.leading, 52)
                timeRow("到达", symbol: "flag.checkered", selection: Binding(get: { arrival }, set: { picked in
                    // Only the time is picked: an arrival earlier than the departure is the next morning.
                    var at = picked
                    while at <= departure { at = at.addingTimeInterval(86_400) }
                    while at.timeIntervalSince(departure) > 86_400 { at = at.addingTimeInterval(-86_400) }
                    arrival = at
                    arrivalFixed = true
                }))
            }
            .card()
            summary
        }
        .padding(.horizontal)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private func endRow(_ which: Side) -> some View {
        let value = which == .start ? start : end
        let chosen = which == side
        return HStack(spacing: 12) {
            Text(which == .start ? "起" : "终")
                .font(.caption.weight(.bold))
                .foregroundStyle(which == .start ? Theme.onBrand : .white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(which == .start ? Theme.brand : Color.black.opacity(0.8)))
                .frame(width: 28)
            Group {
                if let value {
                    Text(verbatim: value.name).foregroundStyle(.primary)
                } else {
                    Text("在地图上点一下").foregroundStyle(.secondary)
                }
            }
            .font(.subheadline.weight(chosen ? .semibold : .regular))
            .lineLimit(1)
            Spacer(minLength: 8)
            if !places.isEmpty {
                Menu {
                    ForEach(uniquePlaces, id: \.persistentModelID) { stay in
                        Button(stay.displayName) {
                            side = which
                            place(End(stay), named: true)
                        }
                    }
                } label: {
                    Image(systemName: "list.bullet").font(.subheadline).foregroundStyle(.secondary)
                        .frame(width: 32, height: 32).contentShape(.rect)
                }
            }
            Button { side = which; searching = true } label: {
                Image(systemName: "magnifyingglass").font(.subheadline).foregroundStyle(.secondary)
                    .frame(width: 32, height: 32).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(chosen ? Theme.brand.opacity(0.1) : .clear)
        .contentShape(.rect)
        .onTapGesture { withAnimation(Theme.quick) { side = which } }
    }

    /// The day's places, each once.
    private var uniquePlaces: [Stay] {
        var seen = Set<String>()
        return places.sorted { $0.arrival < $1.arrival }.filter { seen.insert($0.displayName).inserted }
    }

    private var modeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: mode.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(mode.color)
                .frame(width: 28)
            Text("出行方式").font(.subheadline)
            Spacer(minLength: 8)
            Picker(selection: $mode) {
                ForEach(MovementMode.choosable, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            } label: { EmptyView() }
                .pickerStyle(.menu).labelsHidden().tint(.secondary)
                .padding(.trailing, -10)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func timeRow(_ title: LocalizedStringKey, symbol: String, selection: Binding<Date>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 28)
            Text(title).font(.subheadline)
            Spacer(minLength: 8)
            DatePicker(selection: selection, displayedComponents: .hourAndMinute) { EmptyView() }
                .labelsHidden()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
    }

    /// How far, along what, and a word when the times can't be right.
    private var summary: some View {
        HStack(spacing: 6) {
            if routing {
                ProgressView().controlSize(.small)
            } else if let path, start != nil, end != nil {
                Image(systemName: path.onRoads ? "point.topleft.down.to.point.bottomright.curvepath" : "line.diagonal")
                    .foregroundStyle(.secondary)
                Text(verbatim: summaryText(path))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if seconds < 60 {
                    warning(String(localized: "到达要晚于出发", bundle: .appLanguage))
                } else if overlapsRecording {
                    warning(String(localized: "这段时间已有记录", bundle: .appLanguage))
                } else if DrawnRoute.isTooFast(distance: distance, seconds: seconds, mode: mode) {
                    warning(String(localized: "平均 \(Format.speed(distance / seconds))，比\(mode.title)快太多", bundle: .appLanguage))
                }
            }
            Spacer(minLength: 0)
        }
        .font(.footnote)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 6)
        .frame(minHeight: 22)
    }

    private func summaryText(_ path: DrawnRoute.Path) -> String {
        let way = path.onRoads ? String(localized: "沿道路", bundle: .appLanguage) : String(localized: "直线", bundle: .appLanguage)
        let time = seconds >= 60 ? " · \(Format.duration(seconds))" : ""
        return "\(way) \(Format.distance(path.distance))\(time)"
    }

    private func warning(_ text: String) -> some View {
        Label { Text(verbatim: text) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
            .labelStyle(.titleAndIcon)
            .foregroundStyle(.orange)
    }

    // MARK: Actions

    /// Puts the end being chosen at a spot, then turns to the other end if it is still open.
    private func place(_ at: End, named: Bool) {
        withAnimation(Theme.quick) {
            if side == .start { start = at } else { end = at }
        }
        let placed = side
        if !named { Task { await name(placed, at: at.coordinate) } }
        if placed == .start, end == nil { side = .end } else if placed == .end, start == nil { side = .start }
    }

    /// A spot tapped on the map gets the name of what's there.
    private func name(_ which: Side, at coordinate: CLLocationCoordinate2D) async {
        guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)) else { return }
        request.preferredLocale = appLocale
        guard let item = try? await request.mapItems.first,
              let name = item.name ?? item.address?.shortAddress else { return }
        if which == .start, start?.coordinate.latitude == coordinate.latitude { start?.name = name }
        if which == .end, end?.coordinate.latitude == coordinate.latitude { end?.name = name }
    }

    private func pick(_ result: MKLocalSearchCompletion) {
        Task {
            guard let item = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: result)).start().mapItems.first else { return }
            searching = false
            query = ""
            place(End(coordinate: ChinaCoordinates.gps(fromMap: item.location.coordinate), name: item.name ?? result.title), named: true)
        }
    }

    private func route() async {
        guard let start, let end else {
            path = nil
            frame()
            return
        }
        routing = true
        let found = await DrawnRoute.path(from: start.coordinate, to: end.coordinate, mode: mode)
        guard !Task.isCancelled else { return }
        routing = false
        path = found
        let typical: Double = switch mode {
        case .walking: 1.3
        case .running: 2.8
        case .cycling: 4.5
        case .flying: 220
        case .train: 40
        default: 12
        }
        let travel = max(60, (found.expected ?? found.distance / typical).rounded())
        if !departureFixed, let stay = gap.from?.stay {
            departure = Self.departure(arriving: arrival, travel: travel, earliest: stay.arrival)
        } else if !arrivalFixed {
            arrival = departure.addingTimeInterval(travel)
        }
        frame()
    }

    /// Keeps both ends and the way in view.
    private func frame() {
        let coordinates = (path?.coordinates ?? []) + [start?.coordinate, end?.coordinate].compactMap { $0 }
        guard !coordinates.isEmpty else { return }
        let map = coordinates.map(\.onMap)
        let lats = map.map(\.latitude), lons = map.map(\.longitude)
        let center = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2, longitude: (lons.min()! + lons.max()!) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max(0.01, (lats.max()! - lats.min()!) * 1.6),
                                    longitudeDelta: max(0.01, (lons.max()! - lons.min()!) * 1.6))
        withAnimation(Theme.quick) { camera = .region(MKCoordinateRegion(center: center, span: span)) }
    }

    private func add() {
        guard let path, canAdd else { return }
        // Setting off before the place's stay was over: it was left then. Arriving after the
        // next place's stay began: it began then. Either way the way sits between the two.
        // What they gave up is noted, to go back to them if the way is deleted.
        var taken: [DrawnRouteLoan.Taken] = []
        if let stay = gap.from?.stay, start?.isSpot(of: gap.from) == true, let left = stay.departure, departure < left {
            stay.departure = max(departure, stay.arrival)
            taken.append(.init(stay: stay.id, edge: .departure, was: left, now: stay.departure ?? left))
        }
        if let stay = gap.to?.stay, end?.isSpot(of: gap.to) == true, arrival > stay.arrival {
            let latest = stay.departure.map { $0.addingTimeInterval(-60) } ?? arrival
            if latest > stay.arrival {
                let was = stay.arrival
                stay.arrival = min(arrival, latest)
                taken.append(.init(stay: stay.id, edge: .arrival, was: was, now: stay.arrival))
            }
        }
        if let chunk = DrawnRoute.add(path, start: departure, end: arrival, mode: mode, in: context) {
            DrawnRouteLoan.record(start: chunk.startDate, end: chunk.endDate, taken: taken)
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
        onAdd()
    }
}

private extension View {
    func card() -> some View {
        background(Color(uiColor: .secondarySystemGroupedBackground),
                   in: .rect(cornerRadius: CardSection<EmptyView, EmptyView, EmptyView>.corner, style: .continuous))
            .clipShape(.rect(cornerRadius: CardSection<EmptyView, EmptyView, EmptyView>.corner, style: .continuous))
    }
}
