import SwiftUI

/// The roads travelled in one place, or everywhere: how far, over how many visits, and a small drawing of them.
struct RoadsHere: Sendable {
    /// Nil for everywhere.
    let place: RoutePlace?
    let distance: Double
    /// The roads of the part of it travelled most, each a line across a square one unit wide.
    let strokes: [[CGPoint]]

    /// Every place's as they were last worked out, so a page opened again has its row at once.
    @MainActor private static var kept: [String: RoadsHere] = [:]
    @MainActor static func ready(_ id: String) -> RoadsHere? { kept[id] }
    @MainActor static func forgetAll() { kept = [:] }
    static let everywhere = "everywhere"

    /// The roads of a country, province or city, from the places in it. Nil when none was recorded there: a visit known
    /// from photos has no road.
    @MainActor
    static func find(_ level: RoutePlace.Level, id: String, name: String, within: (PlaceDigest) -> Bool) async -> RoadsHere? {
        let marks = PlaceSummaries.shared.marks.filter(within)
        await RouteAtlas.shared.load()
        let lines = RouteAtlas.shared.lines
        let found = await Task.detached(priority: .userInitiated) { () -> RoadsHere? in
            guard let place = RoutePlace.one(level, id: id, name: name, marks: marks) else { return nil }
            return RoadsHere(place: place, lines: lines.filter(place.contains))
        }.value
        kept[id] = found
        return found
    }

    @MainActor
    static func findEverywhere() async -> RoadsHere? {
        await RouteAtlas.shared.load()
        let lines = RouteAtlas.shared.lines
        let found = await Task.detached(priority: .userInitiated) { RoadsHere(place: nil, lines: lines) }.value
        kept[everywhere] = found
        return found
    }

    init?(place: RoutePlace?, lines: [AtlasLine]) {
        guard !lines.isEmpty else { return nil }
        self.place = place
        distance = lines.reduce(0) { $0 + $1.distance }
        strokes = Self.sketch(lines)
    }

    /// A town's worth of roads: a country's drawn whole would be a few specks.
    static func sketch(_ lines: [AtlasLine], limit: Int = 260) -> [[CGPoint]] {
        let ground = lines.filter { $0.mode != .flying }
        // About twenty kilometres each way.
        let side: Float = 0.2
        let cells = Dictionary(grouping: ground) { line in
            SIMD2(Int(((line.box.minLat + line.box.maxLat) / 2 / side).rounded()), Int(((line.box.minLon + line.box.maxLon) / 2 / side).rounded()))
        }
        guard let busiest = cells.values.max(by: { ($0.count, $1[0].start) < ($1.count, $0[0].start) }) else { return [] }
        let drawn = busiest.suffix(limit).map { $0.levels[AtlasLine.Detail.city.rawValue] }.filter { $0.count > 1 }
        let points = drawn.joined()
        // The middle nineteen in twenty: one long way out of town would shrink all the others.
        let lats = points.map(\.x).sorted(), lons = points.map(\.y).sorted()
        guard lats.count > 1 else { return [] }
        func span(_ sorted: [Float]) -> (low: Float, high: Float) { (sorted[sorted.count / 40], sorted[sorted.count - 1 - sorted.count / 40]) }
        let down = span(lats), across = span(lons)
        let squeeze = Float(cos(Double(down.low + down.high) / 2 * .pi / 180))
        let size = max((across.high - across.low) * squeeze, down.high - down.low, 0.004)
        let middle = SIMD2((down.low + down.high) / 2, (across.low + across.high) / 2)
        return drawn.map { line in
            line.map { CGPoint(x: Double((($0.y - middle.y) * squeeze) / size + 0.5), y: Double(0.5 - ($0.x - middle.x) / size)) }
        }
    }
}

/// The way in to the roads of a place, from the page about it: a line of its threads, and the whole map a tap away,
/// already narrowed to it, with its visits and the stretch of time to choose there.
struct RoadsRow: View {
    let roads: RoadsHere?
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            WideRow {
                RoadThreads(strokes: roads?.strokes ?? []).frame(width: 76, height: 70)
            } text: {
                Text("走过的路").font(.headline).foregroundStyle(.white)
                Group {
                    if let place = roads?.place {
                        Text(verbatim: "\(Format.distance(roads?.distance ?? 0)) · \(String(localized: "\(place.visits.count) 次到访", bundle: .appLanguage))")
                    } else {
                        Text("按时间和地点查找")
                    }
                }
                .font(.footnote).foregroundStyle(FootprintNight.secondary)
            } trailing: {
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(FootprintNight.tertiary)
            }
        }
        .buttonStyle(PressableStyle())
        .fullScreenCover(isPresented: $open) { RouteAtlasScreen(place: roads?.place) }
    }
}

/// Roads as threads of light on nothing: faint on their own, bright where they lie over each other, as on the map they open.
private struct RoadThreads: View {
    let strokes: [[CGPoint]]

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height) - 6
            let left = (size.width - side) / 2, top = (size.height - side) / 2
            let faint = min(0.75, max(0.2, 9 / Double(max(strokes.count, 1))))
            for stroke in strokes {
                var path = Path()
                path.addLines(stroke.map { CGPoint(x: left + $0.x * side, y: top + $0.y * side) })
                context.stroke(path, with: .color(FootprintNight.glow.opacity(faint)), style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
            }
        }
        .mask {
            // The ones running out of the picture fade rather than being cut.
            RadialGradient(stops: [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)], center: .center, startRadius: 0, endRadius: 44)
        }
        .accessibilityHidden(true)
    }
}
