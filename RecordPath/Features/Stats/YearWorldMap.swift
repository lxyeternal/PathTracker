import SwiftUI
import CoreLocation

/// The year on one map, of the world or the part of it the year was in: every country and region the report counts under its flag,
/// every city a light, every province a white point on its capital, and the ways between them.
/// Laid out away from the screen on a map `width` wide; the view scales it to the room it has.
struct YearWorld: Sendable {
    struct Flag: Equatable, Sendable {
        let code: String
        /// The place it stands for.
        let anchor: CGPoint
        /// The middle of the flag, moved aside where the places are close together.
        let spot: CGPoint
    }

    struct Way: Equatable, Sendable {
        let start: CGPoint, control: CGPoint, end: CGPoint

        /// Laid out for the whole world, a way can bow out of a closer map: bowed less, until it doesn't.
        func kept(within height: CGFloat) -> Way {
            var way = self
            let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            for _ in 0..<14 {
                let heights = (0...12).map { step -> CGFloat in
                    let t = CGFloat(step) / 12
                    return (1 - t) * (1 - t) * way.start.y + 2 * t * (1 - t) * way.control.y + t * t * way.end.y
                }
                guard heights.min()! < min(10, start.y, end.y) || heights.max()! > max(height - 10, start.y, end.y) else { break }
                way = Way(start: start, control: CGPoint(x: middle.x + (way.control.x - middle.x) * 0.8, y: middle.y + (way.control.y - middle.y) * 0.8), end: end)
            }
            return way
        }
    }

    /// One place's roads, on a tile of their own.
    struct Roads: Sendable {
        let name: String
        let code: String
        let distance: Double
        let lines: [[CLLocationCoordinate2D]]
    }

    static let width: CGFloat = 390
    /// As tall as the pages and cards have room for.
    static let tallest: CGFloat = 270

    let frame: Frame
    let codes: [String]
    let flags: [Flag]
    let flagSize: CGFloat
    let cities: [CGPoint]
    let capitals: [CGPoint]
    /// Between countries, one line for every journey, and inside one country, a finer line.
    let crossings: [Way]
    let legs: [Way]
    var roads: [Roads] = []
    /// The land on this map, and the year's countries, drawn finer than on the whole world.
    /// Nil on the whole world, which has its own.
    let land: Path?
    let lit: Path?
    /// In a year inside China: the lines between its provinces, those visited being what's lit.
    var divisions: Path?

    var height: CGFloat { frame.height }
    var hasWays: Bool { !crossings.isEmpty || !legs.isEmpty }

    init(report: YearReport, routes: [AtlasRoute] = [], borders: [String: [[CLLocationCoordinate2D]]] = [:],
         provinces: [String: ProvinceBorders.Rings] = [:]) {
        let frame = Frame.around(report.countrySpots + report.citySpots, codes: report.countries, borders: borders)
        self.frame = frame
        let atlas = frame.atlas
        func point(_ c: CLLocationCoordinate2D) -> CGPoint { AtlasShapes.point(c).applying(atlas) }

        codes = report.countries
        capitals = report.provinces.compactMap { id in Province.all.first { $0.id == id }?.capital.map(point) }
        // A capital's own light would only blur it.
        cities = report.citySpots.map { point($0.coordinate) }

        // Mainland China and Taiwan share a flag, as they do in every row of flags.
        let flagged = report.countrySpots.filter { $0.code != "TW" || !report.countries.contains("CN") }
        flagSize = flagged.count > 45 ? 15 : flagged.count > 28 ? 18 : flagged.count > 16 ? 22 : 26
        let anchors = flagged.map { point($0.coordinate) }
        let places = Self.spread(anchors, size: flagSize, around: cities + capitals,
                                 in: CGRect(x: 4, y: -10, width: Self.width - 8, height: frame.height + 14))
        flags = zip(flagged, zip(anchors, places)).map { Flag(code: $0.code, anchor: $1.0, spot: $1.1) }

        let unit = CGAffineTransform(scaleX: 1 / AtlasRoute.width, y: 1 / AtlasRoute.height).concatenating(atlas)
        crossings = routes.map { Way(start: $0.start.applying(unit), control: $0.control.applying(unit), end: $0.end.applying(unit)).kept(within: frame.height) }
        legs = report.legs.map { leg in
            let a = point(leg.from.coordinate), b = point(leg.to.coordinate)
            let bow = CGPoint(x: (b.y - a.y) * 0.18, y: (a.x - b.x) * 0.18)
            let side: CGFloat = bow.y > 0 ? -1 : 1
            return Way(start: a, control: CGPoint(x: (a.x + b.x) / 2 + bow.x * side, y: (a.y + b.y) / 2 + bow.y * side), end: b)
        }

        if frame.isWorld || borders.isEmpty {
            (land, lit) = (nil, nil)
        } else {
            let view = CGRect(x: 0, y: 0, width: Self.width, height: frame.height), halfway = 180 * Self.width / (frame.east - frame.west)
            func outline(_ rings: [[CLLocationCoordinate2D]]) -> Path {
                var path = Path()
                for ring in rings where ring.count > 2 {
                    let points = ring.map(point)
                    var box = CGRect(origin: points[0], size: .zero)
                    for p in points { box = box.union(CGRect(origin: p, size: .zero)) }
                    // A ring across the date line would streak from one edge to the other.
                    guard box.width < halfway, box.insetBy(dx: -1, dy: -1).intersects(view) else { continue }
                    path.addLines(points)
                    path.closeSubpath()
                }
                return path
            }
            land = outline(borders.values.flatMap { $0 })
            if !provinces.isEmpty, codes.allSatisfy(Province.countryCodes.contains) {
                lit = outline(report.provinces.flatMap { provinces[$0] ?? [] })
                divisions = outline(provinces.values.flatMap { $0 })
            } else {
                lit = outline(codes.flatMap { borders[$0] ?? [] })
            }
        }
    }

    // MARK: How much of the world

    /// The part of the world on the map: China alone for a year inside China, the region for
    /// countries close together, and the whole world once they lie far apart.
    struct Frame: Equatable, Sendable {
        let west: Double, east: Double, south: Double, north: Double
        /// How much taller a degree of latitude is than one of longitude.
        let stretch: Double
        let isWorld: Bool

        var height: CGFloat { YearWorld.width / (east - west) * (north - south) * stretch }

        /// From the atlas's unit square to this map.
        var atlas: CGAffineTransform {
            let scale = YearWorld.width / (east - west), tall = scale * stretch
            return CGAffineTransform(a: 360 * scale, b: 0, c: 0, d: (AtlasShapes.north - AtlasShapes.south) * tall,
                                     tx: -(180 + west) * scale, ty: (north - AtlasShapes.north) * tall)
        }

        /// The Pacific is left out while nobody has been there: the rest has more room. Taller
        /// than true, as maps of the middle latitudes are drawn, so Europe has some room.
        static func world(from west: Double) -> Frame {
            Frame(west: max(-180, min(-128, west - 6)), east: 180, south: AtlasShapes.south, north: AtlasShapes.north, stretch: 1.28, isWorld: true)
        }

        static func around(_ spots: [YearReport.Spot], codes: [String], borders: [String: [[CLLocationCoordinate2D]]]) -> Frame {
            guard var west = spots.map(\.longitude).min(), var east = spots.map(\.longitude).max(),
                  var south = spots.map(\.latitude).min(), var north = spots.map(\.latitude).max() else { return world(from: 0) }
            let whole = world(from: west)
            func take(_ w: Double, _ e: Double, _ s: Double, _ n: Double) {
                (west, east, south, north) = (min(west, w), max(east, e), min(south, s), max(north, n))
            }
            // China is never drawn in part. The others are taken in whole unless that would push
            // the places visited into a corner.
            if codes.contains(where: Province.countryCodes.contains) { take(73.5, 135.1, 3.4, 53.6) }
            for code in codes where code != "CN" {
                guard let mainland = borders[code]?.max(by: { $0.count < $1.count }), let first = mainland.first else { continue }
                var box = (w: first.longitude, e: first.longitude, s: first.latitude, n: first.latitude)
                for c in mainland { box = (min(box.w, c.longitude), max(box.e, c.longitude), min(box.s, c.latitude), max(box.n, c.latitude)) }
                if box.e - box.w < 16 && box.n - box.s < 16 { take(box.w, box.e, box.s, box.n) }
            }

            // Air round the edge, and never so close that a coast loses its shape.
            let across = max((east - west) * 1.16, 18), up = max((north - south) * 1.26, 9)
            let middle = (lon: (west + east) / 2, lat: (south + north) / 2)
            let stretch = min(1.6, max(1, 1 / cos(middle.lat * .pi / 180)))
            // As wide as it takes to stand no taller than there's room for, and no flatter than half of it.
            let wide = max(across, up * stretch * YearWorld.width / tallest)
            let tall = max(up, wide * tallest * 0.7 / YearWorld.width / stretch)
            // Barely closer than the whole world: then the whole world.
            guard wide < (whole.east - whole.west) * 0.72 else { return whole }
            let left = wide >= 360 ? -180 : max(-180, min(middle.lon - wide / 2, 180 - wide)), bottom = max(-60, min(middle.lat - tall / 2, AtlasShapes.north - tall))
            return Frame(west: left, east: left + wide, south: bottom, north: bottom + tall, stretch: stretch, isWorld: false)
        }
    }

    // MARK: Flags apart from each other

    /// Where each flag goes: near its place, on top of no other flag, its thread crossing none.
    static func spread(_ anchors: [CGPoint], size: CGFloat, around marks: [CGPoint], in bounds: CGRect) -> [CGPoint] {
        let room = bounds.insetBy(dx: size / 2, dy: size / 2)
        let reaches: [CGFloat] = [0.85, 1.15, 1.5, 1.9, 2.4, 3, 3.7, 4.5, 5.5]
        struct Option { let spot: CGPoint; let cost: CGFloat }
        let options = anchors.map { anchor -> [Option] in
            var list: [Option] = []
            for reach in reaches {
                for step in 0..<20 {
                    // Straight up first.
                    let turn = CGFloat(step) / 20 * 2 * .pi
                    let spot = CGPoint(x: anchor.x + sin(turn) * reach * size, y: anchor.y - cos(turn) * reach * size)
                    guard room.contains(spot) else { continue }
                    let hidden = marks.filter { hypot($0.x - spot.x, $0.y - spot.y) < size / 2 + 1 }.count
                    list.append(Option(spot: spot, cost: reach + (1 - cos(turn)) * 0.25 + CGFloat(min(hidden, 6)) * 0.5))
                }
            }
            return list.isEmpty ? [Option(spot: CGPoint(x: min(max(anchor.x, room.minX), room.maxX), y: min(max(anchor.y, room.minY), room.maxY)), cost: 0)] : list
        }
        func clash(_ a: CGPoint, _ anchorA: CGPoint, _ b: CGPoint, _ anchorB: CGPoint) -> CGFloat {
            var cost: CGFloat = 0
            let gap = hypot(a.x - b.x, a.y - b.y)
            if gap < size + 2 { cost += 14 + (size + 2 - gap) }
            // A flag over another's thread, or over the place it points at.
            if distance(a, anchorB, b) < size / 2 + 1 { cost += 6 }
            if distance(b, anchorA, a) < size / 2 + 1 { cost += 6 }
            if crosses(anchorA, a, anchorB, b) { cost += 5 }
            return cost
        }
        var chosen: [CGPoint?] = Array(repeating: nil, count: anchors.count)
        for _ in 0..<8 {
            var moved = false
            for index in anchors.indices {
                var best = options[index][0].spot, least = CGFloat.infinity
                for option in options[index] where option.cost < least {
                    var cost = option.cost
                    for other in anchors.indices where other != index && cost < least {
                        if let spot = chosen[other] { cost += clash(option.spot, anchors[index], spot, anchors[other]) }
                    }
                    if cost < least { (best, least) = (option.spot, cost) }
                }
                if chosen[index] != best { chosen[index] = best; moved = true }
            }
            guard moved else { break }
        }
        return chosen.map { $0! }
    }

    private static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, square = dx * dx + dy * dy
        let t = square == 0 ? 0 : min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / square))
        return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
    }

    private static func crosses(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
        func side(_ p: CGPoint, _ q: CGPoint, _ r: CGPoint) -> Bool { (q.x - p.x) * (r.y - p.y) > (q.y - p.y) * (r.x - p.x) }
        return side(a, b, c) != side(a, b, d) && side(c, d, a) != side(c, d, b)
    }
}

extension YearWorld {
    /// The year's roads gathered by where they were, the most travelled first. Every place with
    /// roads on record has its own, however far from home.
    static func roads(_ chunks: [TrackChunk], report: YearReport, limit: Int = 6) -> [Roads] {
        var areas: [(centre: CLLocation, chunks: [TrackChunk])] = []
        for chunk in chunks.sorted(by: { $0.distance > $1.distance }) {
            let middle = CLLocation(latitude: (chunk.minLatitude + chunk.maxLatitude) / 2, longitude: (chunk.minLongitude + chunk.maxLongitude) / 2)
            if let index = areas.indices.min(by: { areas[$0].centre.distance(from: middle) < areas[$1].centre.distance(from: middle) }),
               areas[index].centre.distance(from: middle) < 60_000 {
                areas[index].chunks.append(chunk)
            } else {
                areas.append((middle, [chunk]))
            }
        }
        let places = areas.map { area in
            (centre: area.centre, chunks: area.chunks, distance: area.chunks.reduce(0) { $0 + $1.distance },
             city: report.citySpots.min { $0.location.distance(from: area.centre) < $1.location.distance(from: area.centre) }
                .flatMap { $0.location.distance(from: area.centre) < 80_000 ? $0 : nil })
        }
        // A few steps between two trains aren't a place's roads.
        .filter { $0.distance > 1_000 }
        .sorted { $0.distance > $1.distance }
        // One place from every country before a second from any.
        var seen = Set<String>()
        let first = places.indices.filter { places[$0].city.map { seen.insert($0.code).inserted } ?? false }
        let chosen = (first + places.indices.filter { !first.contains($0) }).prefix(limit).sorted()
        return chosen.map { places[$0] }
            .compactMap { centre, chunks, distance, city in
                let lines = chunks.map { $0.points.simplified(tolerance: 40).map(\.coordinate) }.filter { $0.count > 1 }
                guard !lines.isEmpty else { return nil }
                let known = city == nil ? WorldCities.near(centre).map { ContentText.pick($0.chinese, $0.english) } : nil
                return Roads(name: city?.name ?? known ?? "", code: city?.code ?? "", distance: distance, lines: lines)
            }
    }
}

// MARK: - Drawn

enum YearInk {
    static let gold = Color(red: 1, green: 0.8, blue: 0.45)
    static let night = LinearGradient(colors: [Color(red: 0.04, green: 0.06, blue: 0.15), Color(red: 0.02, green: 0.025, blue: 0.07)],
                                      startPoint: .top, endPoint: .bottom)
}

struct YearWorldMap: View {
    let world: YearWorld
    var showsFlags = true
    var showsWays = false
    /// False while its page is off screen: the lights and flags come in when it's turned to.
    var isActive = true

    var body: some View {
        GeometryReader { geo in
            let k = geo.size.width / YearWorld.width
            ZStack(alignment: .topLeading) {
                YearWorldLand(world: world).equatable()
                if showsWays { YearWorldWays(world: world, k: k) }
                Canvas { context, _ in draw(in: &context, k: k) }
                    .opacity(isActive ? 1 : 0)
                    .animation(.easeOut(duration: 0.9).delay(isActive ? 0.3 : 0), value: isActive)
                if showsFlags {
                    ForEach(Array(world.flags.enumerated()), id: \.element.code) { index, flag in
                        YearFlag(code: flag.code, size: world.flagSize * k)
                            .scaleEffect(isActive ? 1 : 0.1)
                            .opacity(isActive ? 1 : 0)
                            .position(x: flag.spot.x * k, y: flag.spot.y * k)
                            .animation(.spring(response: 0.5, dampingFraction: 0.6).delay(isActive ? 0.45 + min(0.07, 1.2 / Double(world.flags.count)) * Double(index) : 0),
                                       value: isActive)
                    }
                }
            }
        }
        .aspectRatio(YearWorld.width / world.height, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: world.codes.map { WorldInsights.countryName(code: $0, fallback: nil) }.listed))
    }

    private func draw(in context: inout GraphicsContext, k: CGFloat) {
        func disc(_ p: CGPoint, _ r: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: (p.x - r) * k, y: (p.y - r) * k, width: 2 * r * k, height: 2 * r * k))
        }
        if showsFlags {
            var threads = Path()
            for flag in world.flags {
                threads.move(to: CGPoint(x: flag.anchor.x * k, y: flag.anchor.y * k))
                threads.addLine(to: CGPoint(x: flag.spot.x * k, y: flag.spot.y * k))
            }
            context.stroke(threads, with: .color(.white.opacity(0.6)), lineWidth: 0.8 * k)
        }
        var glow = context
        glow.addFilter(.shadow(color: Color(red: 1, green: 0.6, blue: 0.25), radius: 3 * k))
        for city in world.cities { glow.fill(disc(city, 1.5), with: .color(Color(red: 1, green: 0.84, blue: 0.55))) }
        for capital in world.capitals {
            context.fill(disc(capital, 1.9), with: .color(Color(red: 0.05, green: 0.07, blue: 0.16)))
            context.fill(disc(capital, 1.4), with: .color(.white))
        }
    }
}

/// The land, and the year's countries lit. Drawn once: nothing on it moves.
private struct YearWorldLand: View, Equatable {
    let world: YearWorld

    nonisolated static func == (a: Self, b: Self) -> Bool { a.world.codes == b.world.codes && a.world.frame == b.world.frame && a.world.capitals == b.world.capitals }

    var body: some View {
        let atlas = world.frame.atlas
        let land = world.land ?? AtlasShapes.land().applying(atlas)
        let lit = world.lit.map { [$0] } ?? world.codes.map { AtlasShapes.country($0).applying(atlas) }
        let whole = world.frame.isWorld
        Canvas { context, size in
            let k = size.width / YearWorld.width
            let place = CGAffineTransform(scaleX: k, y: k)
            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            let ground = land.applying(place), blue = Color(red: 0.2, green: 0.26, blue: 0.4)
            context.fill(ground, with: .color(blue))
            // Neighbours filled together can leave a hair of night along their border.
            if !whole { context.stroke(ground, with: .color(blue), lineWidth: 0.5 * k) }
            var glow = context
            glow.addFilter(.shadow(color: Color(red: 1, green: 0.55, blue: 0.2).opacity(0.55), radius: 4 * k))
            for country in lit { glow.fill(country.applying(place), with: .color(Color(red: 0.74, green: 0.42, blue: 0.2))) }
            if let divisions = world.divisions { context.stroke(divisions.applying(place), with: .color(.white.opacity(0.28)), lineWidth: 0.5 * k) }
        }
        // The far north and south fade out instead of ending at a cut.
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: whole ? 0.16 : 0.09),
                                     .init(color: .black, location: whole ? 0.92 : 0.91), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
    }
}

private struct YearWorldWays: View {
    let world: YearWorld
    let k: CGFloat

    var body: some View {
        Canvas { context, size in
            context.clip(to: Path(CGRect(origin: .zero, size: size)))
            func path(_ ways: [YearWorld.Way]) -> Path {
                var path = Path()
                for way in ways {
                    path.move(to: way.start)
                    path.addQuadCurve(to: way.end, control: way.control)
                }
                return path.applying(CGAffineTransform(scaleX: k, y: k))
            }
            let far = path(world.crossings), near = path(world.legs)
            var glow = context
            glow.addFilter(.blur(radius: 3 * k))
            glow.stroke(far, with: .color(YearInk.gold.opacity(0.5)), lineWidth: 2.4 * k)
            context.stroke(far, with: .color(YearInk.gold), style: StrokeStyle(lineWidth: 1 * k, lineCap: .round))
            context.stroke(near, with: .color(YearInk.gold.opacity(0.85)), style: StrokeStyle(lineWidth: 0.7 * k, lineCap: .round))
        }
    }
}

private struct YearFlag: View {
    let code: String
    let size: CGFloat

    var body: some View {
        Text(String.flag(for: code))
            .font(.system(size: size * 0.62))
            .fixedSize()
            .frame(width: size, height: size)
            .background(.white, in: .circle)
            .shadow(color: .black.opacity(0.45), radius: size * 0.12, y: size * 0.06)
    }
}
