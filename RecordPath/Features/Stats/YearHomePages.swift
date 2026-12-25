import SwiftUI
import MapKit
import CoreLocation

// MARK: - Where home is: every way gone, each a thread of its own

/// The city most of the year was spent in, and every way gone there.
struct YearHome: Sendable {
    let name: String
    let distance: Double
    let days: Int
    /// Each way, in the order they were gone.
    let ways: [[CLLocationCoordinate2D]]

    /// Nil without a city lived in, or with too little on record there to draw.
    init?(stays: [Stay], ground: [TrackChunk]) {
        let passingThrough = StampBook.passingThrough(stays)
        let named = stays.filter { !passingThrough.contains($0.persistentModelID) && CityNames.key($0) != nil }
        let names = CityNames.canonical(for: stays)
        let cities = Dictionary(grouping: named) { CityNames.key($0).flatMap { names[$0] } ?? "" }
        func time(_ stays: [Stay]) -> TimeInterval { stays.reduce(0) { $0 + $1.duration } }
        guard let (name, members) = cities.max(by: { time($0.value) < time($1.value) }), !name.isEmpty,
              // A few weeks at least: less is a visit.
              time(members) > 21 * 86_400,
              let longest = members.max(by: { $0.duration < $1.duration }) else { return nil }
        let near = ground.filter {
            $0.pointCount > 2 && CLLocation(latitude: ($0.minLatitude + $0.maxLatitude) / 2, longitude: ($0.minLongitude + $0.maxLongitude) / 2)
                .distance(from: longest.location) < 40_000
        }
        let ways = near.map { $0.points.simplified(tolerance: 8).map(\.coordinate) }.filter { $0.count > 1 }
        guard ways.count >= 5 else { return nil }
        self.name = name
        self.ways = ways
        distance = near.reduce(0) { $0 + $1.distance }
        days = Set(near.map { Calendar.current.startOfDay(for: $0.startDate) }).count
    }

    /// Where most of the ways are; one long drive out of town doesn't shrink the rest to a dot.
    func region(size: CGSize, lift: Double) -> MKCoordinateRegion? {
        let all = ways.flatMap { $0 }
        let lats = all.map(\.latitude).sorted(), lons = all.map(\.longitude).sorted()
        guard lats.count > 1 else { return nil }
        func at(_ values: [Double], _ share: Double) -> Double { values[Int(Double(values.count - 1) * share)] }
        let south = at(lats, 0.06), north = at(lats, 0.94), west = at(lons, 0.06), east = at(lons, 0.94)
        let squeeze = max(cos((south + north) / 2 * .pi / 180), 0.1)
        let wide = max((east - west) * 1.35, 0.02, (north - south) * 1.7 / squeeze * size.width / size.height)
        let tall = wide * squeeze * size.height / size.width
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (south + north) / 2 - tall * lift, longitude: (west + east) / 2),
                                  span: MKCoordinateSpan(latitudeDelta: tall, longitudeDelta: wide))
    }

    @MainActor
    func render(size: CGSize, lift: Double) async -> UIImage? {
        guard let region = region(size: size, lift: lift), let map = await MapBackdrop.render(region: region, size: size, lines: ways) else { return nil }
        struct Scene: @unchecked Sendable { let image: UIImage; let lines: [[CGPoint]] }
        let scene = Scene(image: map.image, lines: map.lines.map { $0.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) } })
        return await Task.detached(priority: .userInitiated) { Self.paint(scene.lines, on: scene.image, size: size) }.value
    }

    private static func paint(_ lines: [[CGPoint]], on image: UIImage, size: CGSize) -> UIImage {
        let strands = Weave.strands(lines, in: CGRect(origin: .zero, size: size))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            image.draw(in: CGRect(origin: .zero, size: size))
            let context = renderer.cgContext
            context.setFillColor(UIColor(red: 0.02, green: 0.03, blue: 0.08, alpha: 0.3).cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            context.setLineCap(.round)
            context.setLineJoin(.round)
            func stroke(_ strand: Weave.Strand) {
                context.addLines(between: strand.points)
                context.strokePath()
            }
            // A little light under them all, then the threads: some brighter and some deeper, so
            // that where hundreds run together they still read as threads and never as one band.
            for strand in strands {
                context.setStrokeColor(UIColor(red: 1, green: 0.62, blue: 0.22, alpha: 0.05 / max(1, CGFloat(strand.crowd) / 12)).cgColor)
                context.setLineWidth(7)
                stroke(strand)
            }
            let inks = [UIColor(red: 1, green: 0.76, blue: 0.36, alpha: 1), UIColor(red: 1, green: 0.88, blue: 0.62, alpha: 1), UIColor(red: 0.86, green: 0.52, blue: 0.18, alpha: 1)]
            for (index, strand) in strands.enumerated() {
                context.setStrokeColor(inks[index % inks.count].withAlphaComponent(Weave.opacity(strand.crowd)).cgColor)
                context.setLineWidth(Weave.width(strand.crowd))
                stroke(strand)
            }
        }
    }
}

/// Lays ways gone again and again along the same street side by side, a thread for each time,
/// where drawn as they are they'd lie on one another and look like one.
enum Weave {
    struct Strand {
        let points: [CGPoint]
        /// How many threads run along with it, itself included.
        let crowd: Int
    }

    /// Between the samples along a way.
    private static let step: CGFloat = 3
    private static let cell: CGFloat = 5
    /// Between two threads while there are few enough to be told apart.
    private static let gap: CGFloat = 1.7

    static func width(_ crowd: Int) -> CGFloat { crowd <= 8 ? 0.9 : crowd <= 30 ? 0.65 : 0.45 }

    /// Thinner the more there are, so the dark still shows between them.
    static func opacity(_ crowd: Int) -> CGFloat {
        guard crowd > 8 else { return 0.95 }
        let layers = CGFloat(crowd) * width(crowd) / (2.5 * scatter(crowd))
        return min(0.9, max(0.1, 0.95 / max(1, layers)))
    }

    /// How far from the middle of the road the threads of a crowded one lie, for the most part.
    private static func scatter(_ crowd: Int) -> CGFloat { min(9, 4.5 + CGFloat(crowd) * 0.03) }

    /// How far to the side a thread runs. A few lie in lanes, one to each side in turn from the
    /// middle outwards; in a crowd each has a place of its own and wanders about it.
    private static func offset(rank: Int, crowd: Int, thread: Int, along: Int) -> CGFloat {
        let lane = CGFloat((rank + 1) / 2) * (rank.isMultiple(of: 2) ? 1 : -1) * gap
        guard crowd > 9 else { return lane }
        // Evenly spread shares, turned into places thick in the middle and thin at the edge.
        let share = (Double(thread) * 0.618_034).truncatingRemainder(dividingBy: 1), other = (Double(thread) * 0.754_878).truncatingRemainder(dividingBy: 1)
        let bell = min(2.2, sqrt(-2 * log(max(share, 0.02)))) * cos(2 * .pi * other)
        let wander = sin(Double(along) / (9 + 8 * other) + share * 2 * .pi) * 0.35
        let place = CGFloat(bell + wander) * scatter(crowd)
        let blend = min(1, CGFloat(crowd - 9) / 9)
        return lane * (1 - blend) + place * blend
    }

    private struct Key: Hashable { let x: Int32, y: Int32, turn: Int8 }

    static func strands(_ lines: [[CGPoint]], in bounds: CGRect) -> [Strand] {
        let room = bounds.insetBy(dx: -30, dy: -30)
        let ways = lines.flatMap { sampled($0, in: room) }.filter { $0.count > 1 }
        var times: [Key: Int] = [:]
        // For every sample, how many had gone along there before.
        let ranks = ways.map { way -> [Int] in
            var mine: [Key: (last: Int, rank: Int)] = [:]
            return way.indices.map { index in
                let keys = keys(way, index)
                // The same way back later on counts as another time.
                let known = keys.compactMap { mine[$0] }.filter { index - $0.last < 10 }.map(\.rank).min()
                let rank = known ?? times[keys[0], default: 0]
                for key in keys {
                    if mine[key].map({ index - $0.last >= 10 }) ?? true { times[key, default: 0] += 1 }
                    mine[key] = (index, rank)
                }
                return rank
            }
        }
        return zip(ways, ranks).enumerated().map { thread, line in
            let (way, ranks) = line
            let crowds = way.indices.map { max(times[keys(way, $0)[0], default: 1], ranks[$0] + 1) }
            let offsets = way.indices.map { offset(rank: ranks[$0], crowd: crowds[$0], thread: thread, along: $0) }
            var normal: CGVector?
            let points = way.indices.map { index -> CGPoint in
                let window = max(0, index - 5)...min(way.count - 1, index + 5)
                let offset = offsets[window].reduce(0, +) / CGFloat(window.count)
                let a = way[max(0, index - 2)], b = way[min(way.count - 1, index + 2)]
                let length = hypot(b.x - a.x, b.y - a.y)
                if length > 0.01 {
                    var side = CGVector(dx: -(b.y - a.y) / length, dy: (b.x - a.x) / length)
                    // There and back alike have the same first side; round a bend it stays on it.
                    let flips = normal.map { $0.dx * side.dx + $0.dy * side.dy < 0 } ?? (side.dy < 0 || (side.dy == 0 && side.dx < 0))
                    if flips { side = CGVector(dx: -side.dx, dy: -side.dy) }
                    normal = side
                }
                return CGPoint(x: way[index].x + (normal?.dx ?? 0) * offset, y: way[index].y + (normal?.dy ?? 0) * offset)
            }
            return Strand(points: points, crowd: crowds.sorted()[crowds.count / 2])
        }
    }

    /// Where a sample counts: its own cell and direction first, then those it nearly falls in,
    /// so two passes on either side of a cell's edge still know of each other.
    private static func keys(_ way: [CGPoint], _ index: Int) -> [Key] {
        let p = way[index], a = way[max(0, index - 1)], b = way[min(way.count - 1, index + 1)]
        var turn = atan2(b.y - a.y, b.x - a.x) / (.pi / 4)
        if turn < 0 { turn += 4 }
        let x = p.x / cell, y = p.y / cell
        func both(_ value: CGFloat) -> [Int] {
            let own = Int(value.rounded(.down))
            return [own, value - value.rounded(.down) < 0.5 ? own - 1 : own + 1]
        }
        var keys: [Key] = []
        for t in both(turn + 0.5) {
            for cx in both(x) { for cy in both(y) { keys.append(Key(x: Int32(cx), y: Int32(cy), turn: Int8(((t % 4) + 4) % 4))) } }
        }
        return keys
    }

    /// The parts of a line in view, with a point every few steps along it.
    private static func sampled(_ line: [CGPoint], in room: CGRect) -> [[CGPoint]] {
        var parts: [[CGPoint]] = [], part: [CGPoint] = []
        func finish() {
            if part.count > 1 { parts.append(part) }
            part = []
        }
        guard let first = line.first else { return [] }
        if room.contains(first) { part.append(first) }
        var carried: CGFloat = 0
        for (a, b) in zip(line, line.dropFirst()) {
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length > 0, length < 20_000 else { continue }
            var along = step - carried
            while along <= length {
                let p = CGPoint(x: a.x + (b.x - a.x) * along / length, y: a.y + (b.y - a.y) * along / length)
                if room.contains(p) { part.append(p) } else { finish() }
                along += step
            }
            carried = length - (along - step)
        }
        if let last = line.last, room.contains(last), part.last != last { part.append(last) }
        finish()
        return parts
    }
}

struct StoryHomePage: View {
    let home: YearHome
    /// Still being drawn while nil.
    let map: UIImage?
    let isActive: Bool

    var body: some View {
        ZStack {
            YearInk.night.ignoresSafeArea()
            if let map { BackdropImage(image: map, isActive: isActive).transition(.opacity) }
            PageText {
                Kicker(text: "常住地", tint: YearInk.gold).comesIn(isActive, after: 0.2)
                Text(verbatim: home.name)
                    .font(.system(size: 46, weight: .black, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .comesIn(isActive, after: 0.3)
                HomeFigures(home: home).padding(.top, 6).comesIn(isActive, after: 0.45)
            }
        }
    }
}

private struct HomeFigures: View {
    let home: YearHome

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            YearFigure(value: Format.distance(home.distance), label: String(localized: "移动距离", bundle: .appLanguage))
            // One for each thread on the map.
            YearFigure(value: home.ways.count.formatted(.number.locale(appLocale)), label: String(localized: "段路程", bundle: .appLanguage))
            YearFigure(value: "\(home.days)", label: String(localized: "记录天数", bundle: .appLanguage))
        }
    }
}

struct YearHomeCard: View {
    let year: Int
    let home: YearHome
    let map: UIImage

    var body: some View {
        ZStack(alignment: .topLeading) {
            Image(uiImage: map).resizable()
            LinearGradient(stops: [.init(color: .black.opacity(0.7), location: 0), .init(color: .clear, location: 0.26),
                                   .init(color: .clear, location: 0.68), .init(color: .black.opacity(0.85), location: 0.92)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                YearCardHeader(year: year, title: LocalizedStringKey(home.name), tint: YearInk.gold)
                Spacer()
                HomeFigures(home: home)
            }
            .foregroundStyle(.white)
            .padding(24)
            // Clear of the map's maker mark in the corner.
            .padding(.bottom, 18)
        }
    }
}

// MARK: - One's own country: what has been lit in it

/// The country of one's passport on Apple's map. In China every province been to is coloured in
/// its own outline, this year's brightly and those of the years before palely; elsewhere the
/// country is outlined and the year's cities are lights.
struct YearCountry: Sendable {
    let code: String
    /// Provinces been to this year, and those only before it.
    let provinces: [String]
    let earlier: [String]
    let cities: [YearReport.Spot]
    /// The country's parts, for one without provinces.
    let outline: [[CLLocationCoordinate2D]]
    /// The year was spent nowhere else.
    let isWholeYear: Bool

    var name: String { WorldInsights.countryName(code: code, fallback: nil) }
    var isChina: Bool { code == "CN" }

    /// Nil in a year without a visit.
    init?(code: String, report: YearReport, borders: [String: [[CLLocationCoordinate2D]]]) {
        let codes: Set<String> = code == "CN" ? Province.countryCodes : [code]
        guard report.countries.contains(where: codes.contains) else { return nil }
        self.code = code
        provinces = code == "CN" ? report.provinces : []
        earlier = code == "CN" ? report.earlierProvinces.filter { !report.provinces.contains($0) } : []
        cities = report.citySpots.filter { codes.contains($0.code) }
        isWholeYear = report.countries.allSatisfy(codes.contains)
        // The parts been to: France without its islands on the other side of the world.
        let rings = code == "CN" ? [] : (borders[code] ?? [])
        let spots = report.citySpots.filter { $0.code == code }
        let visited = rings.filter { ring in spots.contains { CountryBorders.contains(ring, $0.coordinate.onMap) } }
        outline = visited.isEmpty ? Array(rings.sorted { $0.count > $1.count }.prefix(1)) : visited
    }

    // MARK: The map

    /// What of the map is to be in view, all of it.
    private var extent: MKMapRect {
        func rect(_ coordinates: [CLLocationCoordinate2D]) -> MKMapRect {
            coordinates.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize(width: 1, height: 1))) }
        }
        // China is always whole, from the Pamirs to the Ussuri and down to the reefs of the south.
        if isChina { return rect([CLLocationCoordinate2D(latitude: 53.6, longitude: 73.4), CLLocationCoordinate2D(latitude: 3.4, longitude: 135.1)]) }
        let all = rect(outline.flatMap { $0 } + cities.map(\.coordinate.onMap))
        let least = 200_000 * MKMapPointsPerMeterAtLatitude(all.isNull ? 0 : MKMapPoint(x: all.midX, y: all.midY).coordinate.latitude)
        return all.insetBy(dx: -max(0, least - all.width) / 2, dy: -max(0, least - all.height) / 2)
    }

    /// The country within `room`, on a map filling `size`.
    @MainActor
    func render(size: CGSize, room: CGRect, provinces borders: [String: ProvinceBorders.Rings]) async -> UIImage? {
        let extent = extent
        guard !extent.isNull, extent.width > 0 else { return nil }
        let scale = max(extent.width / room.width, extent.height / room.height)
        let options = MKMapSnapshotter.Options()
        options.mapRect = MKMapRect(x: extent.midX - room.midX * scale, y: extent.midY - room.midY * scale, width: size.width * scale, height: size.height * scale)
        options.size = size
        options.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
        // The land itself, without names of its own that would run into the provinces'.
        options.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else { return nil }
        struct Scene: @unchecked Sendable { let snapshot: MKMapSnapshotter.Snapshot; let country: YearCountry; let borders: [String: ProvinceBorders.Rings] }
        let scene = Scene(snapshot: snapshot, country: self, borders: borders)
        return await Task.detached(priority: .userInitiated) { scene.country.paint(scene.borders, on: scene.snapshot, size: size) }.value
    }

    /// The colour of a province been to this year, and of one only before.
    static let bright = UIColor(red: 1, green: 0.62, blue: 0.16, alpha: 1)
    static let pale = UIColor(red: 0.97, green: 0.88, blue: 0.72, alpha: 1)

    private func paint(_ borders: [String: ProvinceBorders.Rings], on snapshot: MKMapSnapshotter.Snapshot, size: CGSize) -> UIImage {
        func shape(_ rings: [[CLLocationCoordinate2D]]) -> UIBezierPath {
            let path = UIBezierPath()
            path.lineJoinStyle = .round
            for ring in rings where ring.count > 2 {
                for (index, point) in ring.map(snapshot.point(for:)).enumerated() {
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.close()
            }
            return path
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            snapshot.image.draw(in: CGRect(origin: .zero, size: size))
            UIColor(red: 0.02, green: 0.03, blue: 0.09, alpha: 0.45).setFill()
            renderer.fill(CGRect(origin: .zero, size: size), blendMode: .normal)
            if isChina {
                // Reefs a point across are filled but not outlined: the line would be all there was to see.
                let edges = borders.mapValues { rings in
                    shape(rings.filter { ring in
                        let lats = ring.map(\.latitude), lons = ring.map(\.longitude)
                        return max(lats.max()! - lats.min()!, lons.max()! - lons.min()!) > 0.25
                    })
                }
                paintProvinces(borders.mapValues(shape), edges, borders, snapshot, size)
            } else { paintCities(shape(outline), snapshot, size) }
        }
    }

    private func paintProvinces(_ shapes: [String: UIBezierPath], _ edges: [String: UIBezierPath], _ borders: [String: ProvinceBorders.Rings], _ snapshot: MKMapSnapshotter.Snapshot, _ size: CGSize) {
        // Every province in outline, so those not been to yet are there to see.
        for (id, shape) in shapes {
            UIColor.white.withAlphaComponent(id == ProvinceBorders.line ? 0.6 : 0.07).setFill()
            shape.fill()
            guard id != ProvinceBorders.line else { continue }
            UIColor.white.withAlphaComponent(0.32).setStroke()
            shape.lineWidth = 0.5
            shape.stroke()
        }
        for (ids, colour, strength) in [(earlier, Self.pale, 0.46), (provinces, Self.bright, 0.9)] {
            for id in ids {
                guard let shape = shapes[id] else { continue }
                colour.withAlphaComponent(strength).setFill()
                shape.fill()
                UIColor(red: 1, green: 0.95, blue: 0.86, alpha: 0.95).setStroke()
                edges[id]?.lineWidth = 0.9
                edges[id]?.stroke()
                // Too small to be seen at this size: a dot of its colour.
                if shape.bounds.width < 9 || shape.bounds.height < 7, let middle = Self.middle(of: id, borders).map(snapshot.point(for:)) {
                    let dot = UIBezierPath(ovalIn: CGRect(x: middle.x - 3.5, y: middle.y - 3.5, width: 7, height: 7))
                    colour.setFill()
                    dot.fill()
                    dot.lineWidth = 1
                    dot.stroke()
                }
            }
        }

        let named = (provinces + earlier).compactMap { id -> (name: String, point: CGPoint, room: [CGPoint], isBright: Bool)? in
            guard let province = Province.all.first(where: { $0.id == id }), let middle = Self.middle(of: id, borders), let largest = borders[id]?.first else { return nil }
            return (province.name, snapshot.point(for: middle), largest.map(snapshot.point(for:)), provinces.contains(id))
        }
        let labels = Self.labels(named.map(\.name), at: named.map(\.point), within: named.map(\.room), in: CGRect(origin: .zero, size: size))
        for (entry, label) in zip(named, labels) {
            guard let label else { continue }
            Self.write(entry.name, at: label.spot, dark: label.isInside && entry.isBright)
        }
    }

    private func paintCities(_ shape: UIBezierPath, _ snapshot: MKMapSnapshotter.Snapshot, _ size: CGSize) {
        Self.bright.withAlphaComponent(0.16).setFill()
        shape.fill()
        UIColor(red: 1, green: 0.8, blue: 0.45, alpha: 0.95).setStroke()
        shape.lineWidth = 1.1
        shape.stroke()
        let points = cities.map { snapshot.point(for: $0.coordinate.onMap) }
        for point in points {
            for (radius, colour) in [(6.0, Self.bright.withAlphaComponent(0.3)), (3, UIColor(red: 1, green: 0.86, blue: 0.6, alpha: 1))] {
                colour.setFill()
                UIBezierPath(ovalIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)).fill()
            }
        }
        let named = Array(cities.map(\.name).prefix(14))
        for (name, label) in zip(named, Self.labels(named, at: Array(points.prefix(14)), within: [], in: CGRect(origin: .zero, size: size))) {
            if let label { Self.write(name, at: label.spot, dark: false) }
        }
    }

    private static func write(_ name: String, at spot: CGPoint, dark: Bool) {
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(dark ? 0 : 0.85)
        shadow.shadowBlurRadius = 3
        let text = NSAttributedString(string: name, attributes: [.font: UIFont.systemFont(ofSize: labelSize, weight: .bold), .shadow: shadow,
                                                                .foregroundColor: dark ? UIColor(red: 0.2, green: 0.1, blue: 0, alpha: 1) : .white])
        let size = text.size()
        text.draw(at: CGPoint(x: spot.x - size.width / 2, y: spot.y - size.height / 2))
    }

    // MARK: Names

    /// Where a province's name goes: the middle of its largest part, or its capital where that lies outside of it.
    static func middle(of id: String, _ borders: [String: ProvinceBorders.Rings]) -> CLLocationCoordinate2D? {
        let capital = Province.all.first { $0.id == id }?.capital
        guard let ring = borders[id]?.first, ring.count > 2 else { return capital }
        var area = 0.0, x = 0.0, y = 0.0
        for (a, b) in zip(ring, ring.dropFirst() + ring.prefix(1)) {
            let cross = (a.longitude - ring[0].longitude) * (b.latitude - ring[0].latitude) - (b.longitude - ring[0].longitude) * (a.latitude - ring[0].latitude)
            area += cross
            x += (a.longitude + b.longitude + ring[0].longitude) / 3 * cross
            y += (a.latitude + b.latitude + ring[0].latitude) / 3 * cross
        }
        guard abs(area) > 1e-9 else { return capital }
        let middle = CLLocationCoordinate2D(latitude: y / area, longitude: x / area)
        return CountryBorders.contains(ring, middle) ? middle : capital
    }

    static let labelSize: CGFloat = 10

    struct Label: Equatable {
        let spot: CGPoint
        /// On its own province, not beside it.
        let isInside: Bool
    }

    private static func covers(_ ring: [CGPoint], _ p: CGPoint) -> Bool {
        var inside = false
        for (a, b) in zip(ring, ring.dropFirst() + ring.prefix(1)) where (a.y > p.y) != (b.y > p.y) {
            if p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
        }
        return inside
    }

    /// The box of a name wholly inside a place's outline, as near its middle as there's space for it.
    static func box(_ size: CGSize, within ring: [CGPoint], near middle: CGPoint) -> CGRect? {
        guard ring.count > 2 else { return nil }
        let bounds = ring.reduce(CGRect(origin: ring[0], size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        guard bounds.width > size.width, bounds.height > size.height else { return nil }
        var best: (box: CGRect, away: CGFloat)?
        let step: CGFloat = 2
        for x in stride(from: bounds.minX + size.width / 2, through: bounds.maxX - size.width / 2, by: step) {
            for y in stride(from: bounds.minY + size.height / 2, through: bounds.maxY - size.height / 2, by: step) {
                let away = hypot(x - middle.x, y - middle.y)
                guard away < best?.away ?? .infinity else { continue }
                let box = CGRect(x: x - size.width / 2, y: y - size.height / 2, width: size.width, height: size.height)
                let edge = stride(from: box.minX, through: box.maxX, by: size.width / 4).flatMap { [CGPoint(x: $0, y: box.minY), CGPoint(x: $0, y: box.maxY)] }
                if edge.allSatisfy({ covers(ring, $0) }) { best = (box, away) }
            }
        }
        return best?.box
    }

    /// Each name on its place where that has the space for it (`rooms` are their outlines), else
    /// beside it, clear of the other names and places; none where that can't be.
    static func labels(_ names: [String], at points: [CGPoint], within rooms: [[CGPoint]], in bounds: CGRect) -> [Label?] {
        let options = names.indices.map { index -> [CGRect] in
            let spot = points[index]
            let wide = names[index].unicodeScalars.reduce(CGFloat(4)) { $0 + ($1.value > 0x2E7F ? labelSize : labelSize * 0.6) }
            if rooms.indices.contains(index), let box = box(CGSize(width: wide - 4, height: 10), within: rooms[index], near: spot) { return [box] }
            let side = wide / 2 + 5
            let places: [(CGFloat, CGFloat)] = [(side, 0), (-side, 0), (0, -12), (0, 12), (side, -8), (side, 8), (-side, -8), (-side, 8),
                                                (side, -14), (-side, -14), (side, 14), (-side, 14), (0, -20), (0, 20),
                                                (side + 8, 0), (side + 8, -8), (side + 8, 8), (side + 8, -16), (side + 8, 16), (side + 18, 0), (side + 18, -8), (side + 18, 8),
                                                (side + 18, -16), (side + 18, 16)]
            return places.map { CGRect(x: spot.x + $0.0 - wide / 2, y: spot.y + $0.1 - 6, width: wide, height: 12) }
        }
        let room = bounds.insetBy(dx: 4, dy: 4)
        // On another place a name would be taken for that one's.
        let bounds = rooms.map { ring in ring.dropFirst().reduce(CGRect(origin: ring.first ?? .zero, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) } }
        let astray = options.indices.map { index in
            options[index].map { box -> Int in
                guard options[index].count > 1 else { return 0 }
                let core = box.insetBy(dx: 3, dy: 3)
                let spots = [core.minX, core.midX, core.maxX].flatMap { x in [core.minY, core.maxY].map { CGPoint(x: x, y: $0) } }
                return rooms.indices.filter { other in
                    other != index && bounds[other].intersects(core) && spots.contains { covers(rooms[other], $0) }
                }.count
            }
        }
        // A name on its own place stays there; those beside theirs make way.
        let small = options.indices.filter { options[$0].count > 1 }
        var chosen: [CGRect?] = options.map { $0[0] }
        func blocked(_ box: CGRect, _ index: Int) -> Int {
            let names = chosen.indices.filter { $0 != index && chosen[$0]?.intersects(box) == true }.count
            let covered = small.filter { $0 != index && box.insetBy(dx: -2, dy: -2).contains(points[$0]) }.count
            return names * 4 + covered * 3 + (room.contains(box) ? 0 : 5)
        }
        for _ in 0..<8 {
            for index in small {
                chosen[index] = options[index].enumerated()
                    .map { (box: $0.element, cost: Double(blocked($0.element, index) + astray[index][$0.offset] * 3) + Double($0.offset) * 0.1) }
                    .min { $0.cost < $1.cost }!.box
            }
        }
        // Those still in each other's way: the later one goes without, one beside its place first.
        for index in small.reversed() + options.indices.filter({ options[$0].count == 1 }).reversed() {
            if let box = chosen[index], blocked(box, index) >= 4 { chosen[index] = nil }
        }
        return chosen.indices.map { index in chosen[index].map { Label(spot: CGPoint(x: $0.midX, y: $0.midY), isInside: options[index].count == 1) } }
    }
}

/// How many provinces in all, and of them this year's and the earlier ones in their colours on the map.
private struct CountryFigures: View {
    let country: YearCountry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            if country.isChina {
                YearFigure(value: "\(country.provinces.count + country.earlier.count)/\(Province.all.count)", label: String(localized: "去过的省份", bundle: .appLanguage))
                YearFigure(value: "\(country.provinces.count)", label: String(localized: "这一年", bundle: .appLanguage), mark: Color(YearCountry.bright))
                if !country.earlier.isEmpty {
                    YearFigure(value: "\(country.earlier.count)", label: String(localized: "以前", bundle: .appLanguage), mark: Color(YearCountry.pale).opacity(0.6))
                }
            } else {
                YearFigure(value: "\(country.cities.count)", label: String(localized: "城市", bundle: .appLanguage))
            }
        }
    }
}

struct StoryCountryPage: View {
    let country: YearCountry
    /// Still being drawn while nil.
    let map: UIImage?
    let isActive: Bool

    private var chips: [String] {
        let names = country.cities.map(\.name)
        return names.count > 12 ? Array(names.prefix(11)) + ["+\(names.count - 11)"] : names
    }

    var body: some View {
        ZStack {
            YearInk.night.ignoresSafeArea()
            if let map { BackdropImage(image: map, isActive: isActive).transition(.opacity) }
            PageText {
                Kicker(text: "我的国家", tint: YearInk.gold).comesIn(isActive, after: 0.2)
                Text(verbatim: country.name)
                    .font(.system(size: 46, weight: .black, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .comesIn(isActive, after: 0.3)
                CountryFigures(country: country).padding(.top, 6).comesIn(isActive, after: 0.45)
                if !chips.isEmpty { FlowChips(items: chips).padding(.top, 8).comesIn(isActive, after: 0.6) }
            }
        }
    }
}

struct YearCountryCard: View {
    let year: Int
    let country: YearCountry
    let map: UIImage

    var body: some View {
        ZStack(alignment: .topLeading) {
            Image(uiImage: map).resizable()
            LinearGradient(stops: [.init(color: .black.opacity(0.75), location: 0), .init(color: .clear, location: 0.24),
                                   .init(color: .clear, location: 0.66), .init(color: .black.opacity(0.88), location: 0.84)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 12) {
                YearCardHeader(year: year, title: LocalizedStringKey(country.name), tint: YearInk.gold)
                Spacer()
                CountryFigures(country: country)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(YearPlacesList.lines(country.cities.map(\.name), width: YearPlacesList.width, size: 14, limit: 2), id: \.self) { line in
                        Text(verbatim: line).font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(24)
            // Clear of the map's maker mark in the corner.
            .padding(.bottom, 14)
        }
    }
}
