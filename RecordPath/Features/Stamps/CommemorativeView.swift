import SwiftUI
import SwiftData
import CoreLocation

/// The stamps that aren't about one place, on the night: the four corners of everywhere
/// you've been drawn on the map with the highest point, then lines crossed, where each year
/// began, and sets of cities. A stamp opens as a card.
struct CommemorativeView: View {
    let book: StampBook
    let onOpen: (Stamp) -> Void
    @Environment(\.modelContext) private var context
    @State private var highest: Stamp?
    @State private var showsOtherSets = false

    private static let directions = ["north", "south", "west", "east"]

    private func special(_ code: String) -> Stamp? { book.specials.first { $0.code == code } }
    private var corners: [(direction: String, stamp: Stamp)] {
        Self.directions.compactMap { direction in special("record.\(direction)").map { (direction, $0) } }
    }
    private var newYears: [Stamp] { book.specials.filter { ($0.code ?? "").hasPrefix("newyear") }.reversed() }
    private var started: [StampSet.Progress] {
        book.sets.filter { !$0.visited.isEmpty }
            .sorted { ($0.isComplete ? 1 : 0, Double($0.visited.count) / Double($0.group.members.count))
                > ($1.isComplete ? 1 : 0, Double($1.visited.count) / Double($1.group.members.count)) }
    }
    private var notStarted: [StampSet.Progress] { book.sets.filter(\.visited.isEmpty) }

    var body: some View {
        VStack(alignment: .leading, spacing: 34) {
            if corners.count == 4 || highest != nil { bounds }
            crossings
            if !newYears.isEmpty { newYearRow }
            sets
        }
        .padding(.top, 4)
        .task(id: book.since) {
            highest = await HighestPoint.find(container: context.container)
        }
    }

    // MARK: 四至

    /// The four corners, the way an old deed names a field's bounds: 东至、西至、南至、北至.
    /// On the map they mark out the box everything you've seen fits in.
    private var bounds: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("你的四至")
            if corners.count == 4 {
                CornersMap(corners: corners, visited: book.countries)
                    .frame(height: 236)
                    .background(CornersMap.sea, in: .rect(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.06), lineWidth: 0.5))
                    .clipShape(.rect(cornerRadius: 16, style: .continuous))
            }
            // The corners and the highest point, each set the same way.
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                if corners.count == 4 {
                    GridRow { figure(Self.reach(corners[0].direction), corners[0].stamp); figure(Self.reach(corners[1].direction), corners[1].stamp) }
                    GridRow { figure(Self.reach(corners[2].direction), corners[2].stamp); figure(Self.reach(corners[3].direction), corners[3].stamp) }
                }
                if let highest {
                    GridRow {
                        figure("最高", highest)
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    }
                }
            }
        }
    }

    /// "北至 / 雷克雅未克 / 64°08′N", opening its stamp.
    private func figure(_ label: LocalizedStringKey, _ stamp: Stamp) -> some View {
        Button { onOpen(stamp) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CornersMap.light)
                Text(verbatim: CityStampStyle.displayName(stamp))
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                Text(verbatim: stamp.value ?? "")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
    }

    private static func reach(_ direction: String) -> LocalizedStringKey {
        switch direction {
        case "north": "北至"
        case "south": "南至"
        case "east": "东至"
        default: "西至"
        }
    }

    // MARK: Lines crossed

    private var crossings: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("跨越")
            let items = crossingItems
            VStack(spacing: 22) {
                ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { row in
                    HStack(spacing: 16) {
                        ForEach(items[row..<min(row + 2, items.count)], id: \.id) { stamp in
                            crossing(stamp)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// Lines crossed, then the equator and the date line waiting if not yet. The polar
    /// circles stay out of sight until they happen.
    private var crossingItems: [Stamp] {
        ["equator", "dateline", "arctic", "antarctic"].compactMap { code in
            special(code) ?? ((code == "equator" || code == "dateline")
                ? Stamp(id: "waiting.\(code)", kind: .special, date: .distantPast, code: code, value: code == "equator" ? "0°00′" : "180°")
                : nil)
        }
        .sorted { ($0.date == .distantPast ? 1 : 0) < ($1.date == .distantPast ? 1 : 0) }
    }

    /// Every stamp in the same box, so a round one and a long one weigh about the same.
    @ViewBuilder
    private func crossing(_ stamp: Stamp) -> some View {
        if stamp.date != .distantPast {
            Button { onOpen(stamp) } label: {
                GlowingStamp(stamp: stamp)
                    .frame(width: 140, height: 104)
                    .stampIn(stamp, delay: 0.3, tilt: stamp.tilt * 0.6)
                    .contentShape(.rect)
            }
            .buttonStyle(PressableStyle())
            .frame(maxWidth: .infinity)
        } else {
            WaitingStamp(stamp: stamp)
                .frame(width: 140, height: 104)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(stamp.code == "equator" ? String(localized: "还没跨过赤道", bundle: .appLanguage)
                                                            : String(localized: "还没越过日期变更线", bundle: .appLanguage))
        }
    }

    // MARK: New Year's Eves

    private var newYearRow: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("跨年")
            ScrollView(.horizontal) {
                LazyHStack(spacing: 18) {
                    ForEach(newYears) { stamp in
                        Button { onOpen(stamp) } label: {
                            GlowingStamp(stamp: stamp)
                                .frame(width: 104, height: 104)
                                .stampIn(stamp, delay: 0.2, tilt: stamp.tilt * 0.6)
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.horizontal, 4)
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    // MARK: Sets

    private var sets: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("套章")
            if started.isEmpty {
                Text("去过其中任何一座城市，这一套就会出现在这里。")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            VStack(spacing: 22) {
                ForEach(started) { progress in SetRow(progress: progress, onOpen: onOpen) }
                if showsOtherSets {
                    ForEach(notStarted) { progress in SetRow(progress: progress, onOpen: onOpen) }
                }
            }
            if !notStarted.isEmpty {
                Button {
                    withAnimation(.smooth(duration: 0.4)) { showsOtherSets.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        if showsOtherSets { Text("收起") } else { Text("还有 \(notStarted.count) 套") }
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(showsOtherSets ? 180 : 0))
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 2)
                }
                .buttonStyle(.glass)
                .frame(maxWidth: .infinity)
                .padding(.top, 4)
            }
        }
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.title3.bold()).padding(.horizontal, 4)
    }
}

/// Any stamp as light on the dark: pressed in its own colour, lifted towards white, glowing.
struct GlowingStamp: View {
    let stamp: Stamp
    var glow: CGFloat = 9

    var body: some View {
        Group {
            if stamp.kind == .city { StampWithRoute(stamp: stamp, night: true) } else { StampArt(stamp: stamp, night: true) }
        }
        .shadow(color: StampArt.glow(for: stamp).opacity(0.95), radius: glow)
    }
}

/// A stamp not earned yet: its outline only, faint on the dark.
private struct WaitingStamp: View {
    let stamp: Stamp

    var body: some View {
        Color.white.opacity(0.12)
            // The blind impression's shape, so no worn specks show in the outline.
            .mask { StampArt(stamp: stamp, inked: false, night: true) }
    }
}

/// The corners of everywhere you've been on a dark map, framed by the box they make.
private struct CornersMap: View {
    let corners: [(direction: String, stamp: Stamp)]
    let visited: Set<String>
    @State private var appeared = false

    /// Warm, like a lamp seen from far off.
    static let light = Color(red: 1.0, green: 0.84, blue: 0.6)
    /// The sea at night, a shade above the page.
    static let sea = Color(red: 0.035, green: 0.04, blue: 0.055)

    /// Where the map is centred and how many points a degree is.
    private struct Frame {
        var latitude: Double, longitude: Double, scale: Double, squeeze: Double, size: CGSize

        func point(_ latitude: Double, _ longitude: Double) -> CGPoint {
            CGPoint(x: size.width / 2 + (longitude - self.longitude) * squeeze * scale,
                    y: size.height / 2 - (latitude - self.latitude) * scale)
        }

        /// From the atlas's 0…1 square to here.
        var atlas: CGAffineTransform {
            let n = AtlasShapes.north, s = AtlasShapes.south
            return CGAffineTransform(a: 360 * squeeze * scale, b: 0, c: 0, d: (n - s) * scale,
                                     tx: size.width / 2 - (180 + longitude) * squeeze * scale,
                                     ty: size.height / 2 - (n - latitude) * scale)
        }
    }

    private var points: [CLLocationCoordinate2D] {
        corners.map(\.stamp.coordinate)
    }

    private func frame(in size: CGSize) -> Frame {
        let lats = points.map(\.latitude), lons = points.map(\.longitude)
        let minLat = lats.min() ?? 0, maxLat = lats.max() ?? 0, minLon = lons.min() ?? 0, maxLon = lons.max() ?? 0
        let latitude = (minLat + maxLat) / 2, longitude = (minLon + maxLon) / 2
        let squeeze = max(0.3, cos(latitude * .pi / 180))
        // Room round the box for the labels and the glow.
        let width = Double(size.width) - 64, height = Double(size.height) - 64
        let scale = min(width / max((maxLon - minLon) * squeeze, 2), height / max(maxLat - minLat, 2))
        return Frame(latitude: latitude, longitude: longitude, scale: scale, squeeze: squeeze, size: size)
    }

    var body: some View {
        GeometryReader { proxy in
            let frame = frame(in: proxy.size)
            let byDirection = Dictionary(corners.map { ($0.direction, $0.stamp) }, uniquingKeysWith: { a, _ in a })
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    // Meridians and parallels, finer the closer in.
                    let step: Double = frame.scale > 40 ? 1 : frame.scale > 12 ? 5 : frame.scale > 4 ? 10 : 30
                    var grid = Path()
                    for lon in stride(from: -180.0, through: 180, by: step) {
                        let x = frame.point(0, lon).x
                        guard x > -1, x < size.width + 1 else { continue }
                        grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for lat in stride(from: -90.0, through: 90, by: step) {
                        let y = frame.point(lat, 0).y
                        guard y > -1, y < size.height + 1 else { continue }
                        grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    context.stroke(grid, with: .color(.white.opacity(0.05)), style: StrokeStyle(lineWidth: 0.5, dash: [1.5, 2.5]))

                    let atlas = frame.atlas
                    context.fill(AtlasShapes.land().applying(atlas), with: .color(.white.opacity(0.05)))
                    // Countries you've been to give off a little light of their own.
                    var lit = context
                    lit.addFilter(.shadow(color: Self.light.opacity(0.35), radius: 8))
                    for code in visited {
                        lit.fill(AtlasShapes.country(code).applying(atlas), with: .color(Self.light.opacity(0.11)))
                    }

                    // The box the four corners make.
                    if let north = byDirection["north"]?.latitude, let south = byDirection["south"]?.latitude,
                       let west = byDirection["west"]?.longitude, let east = byDirection["east"]?.longitude {
                        let a = frame.point(north, west), b = frame.point(south, east)
                        let box = Path(CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y))
                        context.fill(box, with: .color(Self.light.opacity(0.03)))
                        context.stroke(box, with: .color(Self.light.opacity(0.5)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
                    }
                }

                ForEach(Array(corners.enumerated()), id: \.element.direction) { index, corner in
                    marker(at: frame.point(corner.stamp.latitude, corner.stamp.longitude), direction: corner.direction)
                        .opacity(appeared ? 1 : 0)
                        .scaleEffect(appeared ? 1 : 0.4)
                        .animation(.spring(response: 0.5, dampingFraction: 0.7).delay(0.15 + Double(index) * 0.12), value: appeared)
                }
            }
        }
        .onAppear { appeared = true }
        .accessibilityHidden(true)
    }

    /// A point of light, its direction's character set outside the box.
    private func marker(at point: CGPoint, direction: String) -> some View {
        let offset: CGSize = switch direction {
        case "north": CGSize(width: 0, height: -15)
        case "south": CGSize(width: 0, height: 15)
        case "east": CGSize(width: 15, height: 0)
        default: CGSize(width: -15, height: 0)
        }
        return ZStack {
            Circle().fill(Self.light.opacity(0.45)).frame(width: 30, height: 30).blur(radius: 8)
            Circle().fill(.white).frame(width: 7, height: 7).shadow(color: Self.light, radius: 5)
            Text(verbatim: DirectionSeal.character(direction))
                .font(.caption2.weight(.bold))
                .foregroundStyle(Self.light)
                .offset(offset)
        }
        .position(point)
    }
}

/// One set: its stamp (faint until complete), the cities in it, and how far along.
private struct SetRow: View {
    let progress: StampSet.Progress
    let onOpen: (Stamp) -> Void

    private var ghost: Stamp {
        Stamp(id: "set.\(progress.group.id)", kind: .set, date: .distantPast, code: progress.group.id)
    }

    var body: some View {
        let light = progress.group.ink.lit(true)
        HStack(spacing: 16) {
            Group {
                if let stamp = progress.stamp {
                    Button { onOpen(stamp) } label: {
                        GlowingStamp(stamp: stamp).stampIn(stamp, delay: 0.3, tilt: stamp.tilt * 0.4)
                    }
                    .buttonStyle(PressableStyle())
                } else {
                    WaitingStamp(stamp: ghost)
                }
            }
            .frame(width: 76, height: 76)

            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: progress.group.localizedName).font(.headline).lineLimit(1)
                    Spacer()
                    Text(verbatim: "\(progress.visited.count) / \(progress.group.members.count)")
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(progress.isComplete ? light : .secondary)
                }
                // How far along, as a line of light.
                GeometryReader { proxy in
                    let share = Double(progress.visited.count) / Double(max(progress.group.members.count, 1))
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.08))
                        Capsule().fill(light)
                            .frame(width: max(3, proxy.size.width * share))
                            .shadow(color: light.opacity(0.8), radius: 4)
                    }
                }
                .frame(height: 3)
                members
            }
        }
        .padding(.horizontal, 4)
    }

    /// The cities, the ones visited lit.
    private var members: some View {
        progress.group.members.enumerated().reduce(Text(verbatim: "")) { text, item in
            let visited = progress.visited[item.element] != nil
            let name = Text(verbatim: StampSet.memberName(item.element))
                .foregroundStyle(visited ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .fontWeight(visited ? .semibold : .regular)
            return item.offset == 0 ? name : text + Text(verbatim: "  ") + name
        }
        .font(.footnote)
        .lineLimit(2)
    }
}

/// The highest point reached on the ground, from the altitudes along the tracks. Worked out
/// once in the background and remembered until there are new tracks.
enum HighestPoint {
    private struct Found: Codable {
        var latitude: Double, longitude: Double, altitude: Double, date: Date, city: String?, chunks: Int
    }
    private static let key = "stamps.highest"

    static func find(container: ModelContainer) async -> Stamp? {
        let cached = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Found.self, from: $0) }
        let found: Found? = await Task.detached(priority: .utility) {
            let context = ModelContext(container)
            let flying = MovementMode.flying.rawValue
            let descriptor = FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.modeRaw != flying })
            let count = (try? context.fetchCount(descriptor)) ?? 0
            if let cached, cached.chunks == count { return cached }
            var best: Found?
            for chunk in (try? context.fetch(descriptor)) ?? [] {
                // A high reading or two is GPS noise: take the 95th percentile of each track.
                let points = chunk.points.filter { $0.accuracy < 30 && $0.altitude != 0 }
                guard points.count >= 10 else { continue }
                let sorted = points.sorted { $0.altitude < $1.altitude }
                let point = sorted[Int(Double(sorted.count - 1) * 0.95)]
                if point.altitude > (best?.altitude ?? 300) {
                    best = Found(latitude: point.latitude, longitude: point.longitude, altitude: point.altitude,
                                 date: point.timestamp, city: nil, chunks: count)
                }
            }
            guard var result = best else { return nil }
            let lat = result.latitude, lon = result.longitude
            let near = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate {
                $0.latitude > lat - 0.3 && $0.latitude < lat + 0.3 && $0.longitude > lon - 0.3 && $0.longitude < lon + 0.3
            }))) ?? []
            let here = CLLocation(latitude: lat, longitude: lon)
            result.city = near.filter { $0.city != nil }.min { $0.location.distance(from: here) < $1.location.distance(from: here) }?.city
            return result
        }.value
        guard let found else { return nil }
        if let data = try? JSONEncoder().encode(found) { UserDefaults.standard.set(data, forKey: key) }
        return Stamp(id: "special.record.high", kind: .special, date: found.date, city: found.city,
                     latitude: found.latitude, longitude: found.longitude, code: "record.high",
                     value: "\(Int(found.altitude).formatted()) m")
    }
}
