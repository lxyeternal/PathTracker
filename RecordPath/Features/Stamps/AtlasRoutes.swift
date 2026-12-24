import CoreGraphics
import CoreLocation

/// The passport map's lines, one for every journey, laid so that each can be made out along its
/// whole length: lines out of one place fan out from it at angles of their own and don't meet
/// again, and the way out and the way back between two places bow to opposite sides.
/// Worked out on a map 300 wide, the way the page is.
struct AtlasRoute: Equatable, Sendable {
    let from: String
    let to: String
    let start: CGPoint
    let control: CGPoint
    let end: CGPoint

    static let width: CGFloat = 300
    static var height: CGFloat { width * AtlasShapes.aspect }

    /// At most this many lines in all; past it, the often travelled ways show fewer of theirs.
    private static let most = 44

    func point(_ t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * start.x + 2 * u * t * control.x + t * t * end.x,
                       y: u * u * start.y + 2 * u * t * control.y + t * t * end.y)
    }

    /// `crossings` oldest first. Leaving a country lived in is the way out and coming back to it
    /// the way back; between two others, the way taken first is the way out.
    static func lay(_ crossings: [Crossing], residences: Set<String>) -> [AtlasRoute] {
        let anchors = Crossing.gateways(crossings).mapValues { coordinate -> CGPoint in
            let point = AtlasShapes.point(coordinate)
            return CGPoint(x: point.x * width, y: point.y * height)
        }
        let ways = crossings.map { Way(from: $0.from.code, to: $0.to.code) }.filter { way in
            guard let a = anchors[way.from], let b = anchors[way.to] else { return false }
            // Next door: the dots alone say it.
            return a.distance(to: b) > 4.5
        }
        let options = thinned(ways).map { way in
            Option.all(way, start: anchors[way.from]!, end: anchors[way.to]!, back: isBack(way, in: ways, residences: residences),
                       bothWays: ways.contains(way.reversed), dots: anchors)
        }
        // Each line takes the course that gets on best with those already down; then, now that all
        // of them are there, each looks again whether another would do better.
        var chosen: [Option] = []
        func best(_ options: [Option], beside others: [Option]) -> Option {
            var best = options[0], least = CGFloat.infinity
            for option in options {
                var cost = option.cost
                for other in others where cost < least { cost += option.clash(with: other) }
                if cost < least { (best, least) = (option, cost) }
            }
            return best
        }
        for list in options { chosen.append(best(list, beside: chosen)) }
        for _ in 0..<4 {
            var moved = false
            for index in options.indices {
                var others = chosen
                others.remove(at: index)
                let better = best(options[index], beside: others)
                if better.route != chosen[index].route { chosen[index] = better; moved = true }
            }
            guard moved else { break }
        }
        return chosen.map(\.route)
    }

    private struct Way: Hashable {
        let from: String, to: String
        var reversed: Way { Way(from: to, to: from) }
    }

    /// As many times each way as there is room for, the same number for all.
    private static func thinned(_ ways: [Way]) -> [Way] {
        var kept: [Way] = []
        for limit in stride(from: 5, through: 1, by: -1) {
            var count: [Way: Int] = [:]
            kept = ways.filter { count[$0, default: 0] += 1; return count[$0]! <= limit }
            if kept.count <= most { break }
        }
        return kept
    }

    private static func isBack(_ way: Way, in ways: [Way], residences: Set<String>) -> Bool {
        switch (residences.contains(way.from), residences.contains(way.to)) {
        case (true, false): false
        case (false, true): true
        default: ways.first { $0 == way || $0 == way.reversed } != way
        }
    }

    /// One course a line could take, and what speaks against it.
    private struct Option {
        let route: AtlasRoute
        let outline: [CGPoint]
        /// The way it sets off from each of its ends, in radians.
        let leaving: Double, arriving: Double
        let cost: CGFloat

        private static let steps = 14

        /// How far the control point stands off the straight line, as a share of its length.
        private static let lifts: [CGFloat] = [0.2, 0.16, 0.24, 0.12, 0.28, 0.08, 0.33, 0.04, 0.38, 0.44, 0.5, 0.57, 0.65, 0.74, 0.84, 0.95]

        static func all(_ way: Way, start: CGPoint, end: CGPoint, back: Bool, bothWays: Bool, dots: [String: CGPoint]) -> [Option] {
            let length = start.distance(to: end)
            var normal = CGPoint(x: (end.y - start.y) / length, y: (start.x - end.x) / length)
            if abs(normal.y) < 0.15 ? normal.x > 0 : normal.y > 0 { normal = CGPoint(x: -normal.x, y: -normal.y) }
            // Over the top, or underneath between two places in the south, and to the left where
            // the line runs straight up or down. The way back takes the other side.
            let equator = AtlasShapes.point(CLLocationCoordinate2D(latitude: 0, longitude: 0)).y * height
            let under = start.y > equator && end.y > equator
            let side: CGFloat = under != (back && bothWays) ? -1 : 1
            // Travelled one way only, it may take either side, whichever is clear.
            let sides = bothWays ? [side] : [side, -side]
            let others = dots.filter { $0.key != way.from && $0.key != way.to }.values
            let options = sides.flatMap { turn in
                lifts.compactMap { lift -> Option? in
                    let off = lift * length * turn
                    let control = CGPoint(x: (start.x + end.x) / 2 + normal.x * off, y: (start.y + end.y) / 2 + normal.y * off)
                    let route = AtlasRoute(from: way.from, to: way.to, start: start, control: control, end: end)
                    let outline = (0...steps).map { route.point(CGFloat($0) / CGFloat(steps)) }
                    // Never off one edge of the map and in at the other.
                    guard outline.allSatisfy({ $0.x > 1 && $0.x < width - 1 && $0.y > 1 && $0.y < height - 1 }) else { return nil }
                    // Through another country's dot it would look like a stop there.
                    let through = others.filter { dot in
                        dot.distance(to: start) > 4 && dot.distance(to: end) > 4 && dot.distance(to: outline) < 3
                    }.count
                    return Option(route: route, outline: outline, cost: (lift - 0.2) * (lift - 0.2) * 3.5 + (turn == side ? 0 : 0.35) + CGFloat(through) * 2)
                }
            }
            if !options.isEmpty { return options }
            let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
            let straight = AtlasRoute(from: way.from, to: way.to, start: start, control: middle, end: end)
            return [Option(route: straight, outline: (0...steps).map { straight.point(CGFloat($0) / CGFloat(steps)) }, cost: 0)]
        }

        private init(route: AtlasRoute, outline: [CGPoint], cost: CGFloat) {
            self.route = route
            self.outline = outline
            self.cost = cost
            leaving = atan2(route.control.y - route.start.y, route.control.x - route.start.x)
            arriving = atan2(route.control.y - route.end.y, route.control.x - route.end.x)
        }

        private func angle(at code: String) -> Double? {
            code == route.from ? leaving : code == route.to ? arriving : nil
        }

        /// What it costs to lie beside `other`: setting off from the same place in nearly the same
        /// direction, running close together, and crossing, most of all after starting together.
        func clash(with other: Option) -> CGFloat {
            var cost: CGFloat = 0
            var shared: [CGPoint] = []
            for (code, place) in [(route.from, route.start), (route.to, route.end)] {
                guard let mine = angle(at: code), let theirs = other.angle(at: code) else { continue }
                shared.append(place)
                var apart = abs(mine - theirs)
                if apart > .pi { apart = 2 * .pi - apart }
                let wanted = 0.3
                if apart < wanted { cost += 4 * (1 - apart / wanted) }
            }
            let close: CGFloat = 3
            for sample in outline.dropFirst().dropLast() where shared.allSatisfy({ $0.distance(to: sample) > 5 }) {
                let distance = sample.distance(to: other.outline)
                if distance < close { cost += 0.5 * (1 - distance / close) }
            }
            for (a, b) in zip(outline, outline.dropFirst()) {
                for (c, d) in zip(other.outline, other.outline.dropFirst()) where Self.cross(a, b, c, d) {
                    // The first steps out of a shared place touch there; that's no crossing.
                    if shared.contains(where: { $0.distance(to: a) < 0.01 || $0.distance(to: b) < 0.01 }) { continue }
                    cost += shared.isEmpty ? 0.35 : 3
                }
            }
            return cost
        }

        private static func cross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
            guard max(a.x, b.x) >= min(c.x, d.x), max(c.x, d.x) >= min(a.x, b.x),
                  max(a.y, b.y) >= min(c.y, d.y), max(c.y, d.y) >= min(a.y, b.y) else { return false }
            func side(_ p: CGPoint, _ q: CGPoint, _ r: CGPoint) -> Bool { (q.x - p.x) * (r.y - p.y) > (q.y - p.y) * (r.x - p.x) }
            return side(a, b, c) != side(a, b, d) && side(c, d, a) != side(c, d, b)
        }
    }
}

private extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat { ((x - other.x) * (x - other.x) + (y - other.y) * (y - other.y)).squareRoot() }

    func distance(to line: [CGPoint]) -> CGFloat {
        var least = CGFloat.infinity
        for index in 1..<line.count {
            let a = line[index - 1], b = line[index]
            let dx = b.x - a.x, dy = b.y - a.y, square = dx * dx + dy * dy
            let t = square == 0 ? 0 : min(1, max(0, ((x - a.x) * dx + (y - a.y) * dy) / square))
            least = min(least, distance(to: CGPoint(x: a.x + t * dx, y: a.y + t * dy)))
        }
        return least
    }
}
