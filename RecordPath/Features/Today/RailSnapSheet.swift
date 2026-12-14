import SwiftUI
import SwiftData
import MapKit

/// Lays a metro ride on the line it went along. The stations nearest where it began and
/// ended are taken as where it was boarded and left, the way between them is worked out, and
/// either station can be changed before the ride is laid on it.
struct RailSnapSheet: View {
    let move: Move
    let network: RailNetwork
    var onSnap: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var from: Int
    @State private var to: Int
    /// What was recorded in the hours after the ride, where the rest of it may be.
    @State private var later: [TrackChunk] = []
    @State private var laterStays: [Stay] = []

    init(move: Move, network: RailNetwork, onSnap: @escaping () -> Void) {
        self.move = move
        self.network = network
        self.onSnap = onSnap
        let points = move.chunks.flatMap(\.points)
        _from = State(initialValue: points.first.map { network.nearest(to: $0.coordinate) } ?? 0)
        _to = State(initialValue: points.last.map { network.nearest(to: $0.coordinate) } ?? 0)
    }

    private var legs: [RailNetwork.Leg]? { network.way(from: from, to: to) }
    /// The rest of the ride, when the recording broke it into pieces and the station left at
    /// is where a later piece ends.
    private var tail: RailSnap.Tail? {
        RailSnap.tail(after: move, to: network.stations[to].coordinate, chunks: later, stays: laterStays)
    }
    /// On the map's own coordinates, which in China are offset from GPS.
    private func recorded(_ tail: RailSnap.Tail?) -> [CLLocationCoordinate2D] {
        (move.chunks + (tail?.chunks ?? [])).flatMap(\.points).map(\.coordinate.onMap)
    }

    var body: some View {
        let legs = legs
        let tail = tail
        let track = recorded(tail)
        NavigationStack {
            CardForm {
                map(legs ?? [], recorded: track)
                    .frame(height: 320)
                    .clipShape(.card)
                CardSection {
                    stationRow("上车站", selection: $from)
                    stationRow("下车站", selection: $to)
                } footer: {
                    if let legs { summary(legs, merging: tail) } else if from == to {
                        Text("上车站和下车站是同一站。").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                // ODbL asks for the source to be named where its data is shown.
                Text("线路数据 © OpenStreetMap 贡献者")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
            }
            .navigationTitle("对齐到地铁线路")
            .solidSheetBarWhenScrolled()
            .task { loadLater() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("对齐", systemImage: "checkmark") {
                        guard let legs else { return }
                        RailSnap.snap(move, along: legs, absorbing: tail, in: context)
                        dismiss()
                        onSnap()
                    }
                    .disabled(legs == nil)
                }
            }
        }
    }

    private func loadLater() {
        let start = move.end.addingTimeInterval(-60), end = move.end.addingTimeInterval(4 * 3600)
        later = (try? context.fetch(FetchDescriptor<TrackChunk>(
            predicate: #Predicate { $0.startDate >= start && $0.startDate <= end },
            sortBy: [SortDescriptor(\.startDate)]))) ?? []
        laterStays = (try? context.fetch(FetchDescriptor<Stay>(
            predicate: #Predicate { $0.arrival >= start && $0.arrival <= end }))) ?? []
    }

    private func map(_ legs: [RailNetwork.Leg], recorded: [CLLocationCoordinate2D]) -> some View {
        Map(initialPosition: framing(legs, recorded: recorded), interactionModes: [.pan, .zoom]) {
            MapPolyline(coordinates: recorded)
                .stroke(.white.opacity(0.45), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 5]))
            ForEach(legs.indices, id: \.self) { index in
                MapPolyline(coordinates: legs[index].coordinates.map(\.onMap))
                    .stroke(network.lines[legs[index].line].swatch, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            ForEach(Self.stops(of: legs, from: from, to: to), id: \.self) { station in
                Annotation(network.name(of: station), coordinate: network.stations[station].coordinate.onMap) {
                    Circle().fill(.white).frame(width: 10, height: 10)
                        .overlay(Circle().stroke(.black.opacity(0.6), lineWidth: 2))
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        // A new way frames itself.
        .id("\(from)-\(to)")
    }

    /// The ride and its way with room around them, more below so the last station's name
    /// stays clear of the map's legal line.
    private func framing(_ legs: [RailNetwork.Leg], recorded: [CLLocationCoordinate2D]) -> MapCameraPosition {
        let coordinates = recorded + legs.flatMap(\.coordinates).map(\.onMap)
        guard !coordinates.isEmpty else { return .automatic }
        var rect = MKMapRect.null
        for coordinate in coordinates {
            rect = rect.union(MKMapRect(origin: MKMapPoint(coordinate), size: MKMapSize(width: 0, height: 0)))
        }
        let side = max(rect.width, rect.height, 1_000 * MKMapPointsPerMeterAtLatitude(coordinates[0].latitude))
        return .rect(MKMapRect(x: rect.minX - side * 0.18, y: rect.minY - side * 0.14,
                               width: rect.width + side * 0.36, height: rect.height + side * 0.36))
    }

    /// Where the ride was boarded, where it changed and where it was left.
    private static func stops(of legs: [RailNetwork.Leg], from: Int, to: Int) -> [Int] {
        legs.isEmpty ? [from, to].removingDuplicates() : ([legs[0].from] + legs.map(\.to)).removingDuplicates()
    }

    private func stationRow(_ title: LocalizedStringKey, selection: Binding<Int>) -> some View {
        CardLinkRow {
            StationList(network: network, selection: selection, title: title)
        } label: {
            HStack(spacing: 12) {
                Text(title)
                Spacer(minLength: 8)
                Text(verbatim: network.name(of: selection.wrappedValue)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    /// "东西线 → 环线 · 8 站 · 换乘 1 次", each line in its own colour.
    private func summary(_ legs: [RailNetwork.Leg], merging tail: RailSnap.Tail?) -> some View {
        let stops = legs.reduce(0) { $0 + $1.stops }
        return VStack(alignment: .leading, spacing: 8) {
            FlowLine(legs.map { (RailLines.name(network.lines[$0.line].ref), network.lines[$0.line].swatch) })
            Group {
                if legs.count > 1 { Text("\(stops) 站 · 换乘 \(legs.count - 1) 次") } else { Text("\(stops) 站 · 不用换乘") }
                if let tail { Text("后面 \(tail.moves) 段会并进来，合成一段") }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}

/// Lines one after another, each a dot of its colour before its name.
private struct FlowLine: View {
    let lines: [(String, Color)]
    init(_ lines: [(String, Color)]) { self.lines = lines }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { items }
            VStack(alignment: .leading, spacing: 6) { items }
        }
        .font(.subheadline.weight(.semibold))
    }

    @ViewBuilder private var items: some View {
        ForEach(lines.indices, id: \.self) { index in
            HStack(spacing: 6) {
                if index > 0 { Image(systemName: "arrow.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary) }
                Circle().fill(lines[index].1).frame(width: 9, height: 9)
                Text(verbatim: lines[index].0)
            }
        }
    }
}

/// Every station, by name, to pick one.
private struct StationList: View {
    let network: RailNetwork
    @Binding var selection: Int
    let title: LocalizedStringKey

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var stations: [Int] {
        let all = network.stations.indices.sorted { network.name(of: $0).localizedStandardCompare(network.name(of: $1)) == .orderedAscending }
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return all }
        return all.filter {
            let s = network.stations[$0]
            return [network.name(of: $0), s.n, s.zh ?? ""].contains { $0.localizedStandardContains(query) }
        }
    }

    var body: some View {
        List(stations, id: \.self) { station in
            Button {
                selection = station
                dismiss()
            } label: {
                HStack(spacing: 10) {
                    HStack(spacing: 3) {
                        ForEach(lines(at: station), id: \.self) { line in
                            Circle().fill(network.lines[line].swatch).frame(width: 8, height: 8)
                        }
                    }
                    .frame(width: 30, alignment: .leading)
                    Text(verbatim: network.name(of: station)).foregroundStyle(.primary)
                    Spacer()
                    if station == selection { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                }
            }
        }
        .tint(.primary)
        .searchable(text: $query)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func lines(at station: Int) -> [Int] {
        network.lines.indices.filter { network.lines[$0].routes.contains { $0.stops.contains(station) } }
    }
}

/// The lines' names in the app's language.
enum RailLines {
    static func name(_ ref: String) -> String {
        switch ref {
        case "NS": String(localized: "南北线", bundle: .appLanguage)
        case "EW": String(localized: "东西线", bundle: .appLanguage)
        case "CG": String(localized: "樟宜机场支线", bundle: .appLanguage)
        case "NE": String(localized: "东北线", bundle: .appLanguage)
        case "CC": String(localized: "环线", bundle: .appLanguage)
        case "DT": String(localized: "滨海市区线", bundle: .appLanguage)
        case "TE": String(localized: "汤申—东海岸线", bundle: .appLanguage)
        case "BP": String(localized: "武吉班让轻轨", bundle: .appLanguage)
        case "SK": String(localized: "盛港轻轨", bundle: .appLanguage)
        case "PG": String(localized: "榜鹅轻轨", bundle: .appLanguage)
        case "PJ": String(localized: "浦江线", bundle: .appLanguage)
        // Shanghai's lines go by number.
        default: Int(ref).map { String(localized: "\($0)号线", bundle: .appLanguage) } ?? ref
        }
    }
}

extension RailNetwork.Line {
    /// The line's own colour, from its "#RRGGBB".
    var swatch: Color {
        let value = UInt32(color.dropFirst(), radix: 16) ?? 0x888888
        return Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}
