import SwiftUI
import MapKit
import UIKit
import WidgetKit

/// Keeps the Home Screen widgets fed: the counts, today's figures, and the pictures of the
/// world, China, the footprints and today's route, drawn here and left in the App Group.
@MainActor
final class WidgetFeed {
    static let shared = WidgetFeed()

    private var task: Task<Void, Never>?
    private var lastRun = Date.distantPast
    private var lastSaved: WidgetSnapshot?
    /// What each picture was last drawn from, so it's drawn again only when that changes.
    private var drawn: [WidgetSnapshot.Picture: String] = [:]
    /// The distances take a pass over every route; they're worked out again when a route is added.
    private var travelled: [ExploreProgress.Scope: Double]?
    private var travelledKey = -1
    private static let interval: TimeInterval = 5 * 60

    private init() {}

    /// `today` builds today's figures; the Watch bridge already knows how.
    func schedule(immediately: Bool = false, today: @escaping @MainActor () -> WatchSnapshot) {
        let wait = immediately ? 1 : max(1, Self.interval - Date().timeIntervalSince(lastRun))
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await self?.refresh(today: today())
        }
    }

    private func refresh(today: WatchSnapshot) async {
        lastRun = Date()
        let summaries = PlaceSummaries.shared
        let world = summaries.world
        var snapshot = WidgetSnapshot.load() ?? WidgetSnapshot()
        snapshot.generatedAt = Date()
        snapshot.language = LanguageSettings.shared.language.rawValue
        let total = Continent.all.reduce(0) { $0 + $1.regions.count }
        // Before the summaries are in there's nothing to say; keep what the widgets have.
        if !summaries.stays.isEmpty {
            let china = ExploreProgress(scope: .china, world: world, provinces: summaries.stamps.provinces.count, countryTotal: total, distance: 0)
            snapshot.countries = world.countries.count
            snapshot.cities = world.cityCount
            snapshot.sights = world.landmarks.count
            snapshot.days = world.trackedDays
            snapshot.countryTotal = total
            snapshot.chinaProvinces = china.regions
            snapshot.chinaCities = china.cities
            snapshot.chinaCityTotal = ExploreProgress.chinaCities
            if RouteAtlas.shared.isLoaded, travelledKey != RouteAtlas.shared.lines.count {
                travelledKey = RouteAtlas.shared.lines.count
                let lines = RouteAtlas.shared.lines
                if let distances = await summaries.compute({ ExploreProgress.distances(lines: lines, stays: $0) }) { travelled = distances }
            }
            if let travelled {
                snapshot.distance = travelled[.world] ?? 0
                snapshot.chinaDistance = travelled[.china] ?? 0
            }
        }
        snapshot.todayDistance = today.distance
        snapshot.todaySteps = today.steps
        snapshot.todayPlaces = today.places.count
        snapshot.place = today.currentPlace?.name
        snapshot.isPaused = today.pausedUntil != nil

        var changed = false
        if !summaries.stays.isEmpty {
            let visited = Set(world.countries.map(\.code))
            let dots = summaries.dots.map(\.coordinate)
            let key = "\(visited.sorted().joined())|\(dots.count)"
            for picture in [WidgetSnapshot.Picture.world, .china, .footprint, .globe] where drawn[picture] != key {
                let borders = await CountryBorders.load()
                // Drawn and packed in the background: four large pictures at launch held up the page.
                let made = await Task.detached(priority: .utility) {
                    let image = picture == .globe ? WidgetMapArt.globe(visited: visited, dots: dots, borders: borders)
                        : WidgetMapArt.draw(picture, visited: visited, dots: dots, borders: borders)
                    return Self.write(image, to: picture)
                }.value
                if made {
                    drawn[picture] = key
                    changed = true
                }
            }
        }
        let segments = today.segments.map { $0.map(\.clCoordinate) }.filter { $0.count > 1 }
        let points = segments.reduce(0) { $0 + $1.count }
        let day = Calendar.current.startOfDay(for: Date())
        let todayKey = "\(day.timeIntervalSince1970)|\(points)"
        if segments.isEmpty {
            snapshot.todayPictureDay = nil
        } else if drawn[.today] != todayKey || snapshot.todayPictureDay != day {
            if await Task.detached(priority: .utility, operation: { Self.write(WidgetMapArt.route(segments), to: .today) }).value {
                drawn[.today] = todayKey
                snapshot.todayPictureDay = day
                changed = true
            }
        }

        if snapshot.comparable != lastSaved?.comparable || changed {
            snapshot.save()
            lastSaved = snapshot
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    nonisolated private static func write(_ image: UIImage?, to picture: WidgetSnapshot.Picture) -> Bool {
        guard let image, let url = WidgetSnapshot.url(for: picture), let data = image.pngData() else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }
}

/// The pictures on the widgets, drawn on nothing so each lies on the widget's own night sky:
/// land as one faint shape with no borders, the countries you've been to lit in amber, a
/// light on each place; the same on a globe turned to face them; and a day's route as a
/// line of light.
enum WidgetMapArt {
    /// Pixels: a medium widget at 3x.
    static let size = CGSize(width: 1092, height: 510)
    private static let amber = UIColor(red: 1, green: 0.76, blue: 0.38, alpha: 1)
    private static let land = UIColor(red: 0.74, green: 0.82, blue: 1, alpha: 0.13)
    private static let rgb = CGColorSpaceCreateDeviceRGB()

    private static func renderer(_ size: CGSize) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format)
    }

    private static func gradient(_ colors: [UIColor]) -> CGGradient? {
        CGGradient(colorsSpace: rgb, colors: colors.map(\.cgColor) as CFArray, locations: nil)
    }

    /// All the land as one shape, then the lit countries glowing over it.
    private static func paint(land all: UIBezierPath, lit: UIBezierPath, fill: CGFloat, stroke: CGFloat, glow: CGFloat, in cg: CGContext) {
        land.setFill()
        all.fill()
        guard !lit.isEmpty else { return }
        cg.saveGState()
        cg.setShadow(offset: .zero, blur: glow, color: amber.withAlphaComponent(0.9).cgColor)
        amber.withAlphaComponent(fill).setFill()
        lit.fill()
        cg.restoreGState()
        amber.withAlphaComponent(0.95).setStroke()
        lit.lineWidth = stroke
        lit.lineJoinStyle = .round
        lit.stroke()
    }

    /// One light per place; nearby ones merge into one glow.
    private static func lights(_ points: [CGPoint], glow: CGFloat, in cg: CGContext) {
        guard let halo = gradient([amber.withAlphaComponent(0.6), amber.withAlphaComponent(0)]) else { return }
        var placed: [CGPoint] = []
        for p in points where !placed.contains(where: { hypot($0.x - p.x, $0.y - p.y) < glow * 0.5 }) { placed.append(p) }
        cg.setBlendMode(.screen)
        for p in placed { cg.drawRadialGradient(halo, startCenter: p, startRadius: 0, endCenter: p, endRadius: glow, options: []) }
        cg.setBlendMode(.normal)
        UIColor(red: 1, green: 0.96, blue: 0.86, alpha: 1).setFill()
        let core = glow * 0.2
        for p in placed { UIBezierPath(ovalIn: CGRect(x: p.x - core, y: p.y - core, width: core * 2, height: core * 2)).fill() }
    }

    static func draw(_ picture: WidgetSnapshot.Picture, visited: Set<String>, dots: [CLLocationCoordinate2D],
                     borders: [String: [[CLLocationCoordinate2D]]]) -> UIImage? {
        guard !borders.isEmpty else { return nil }
        // West, east, south, north.
        var box: (w: Double, e: Double, s: Double, n: Double)
        switch picture {
        case .world: box = (-170, 190, -56, 78)
        case .china: box = (72, 137, 16, 55)
        case .footprint:
            guard let first = dots.first else { return nil }
            box = (first.longitude, first.longitude, first.latitude, first.latitude)
            for dot in dots {
                box = (min(box.w, dot.longitude), max(box.e, dot.longitude), min(box.s, dot.latitude), max(box.n, dot.latitude))
            }
            let padLon = max(4, (box.e - box.w) * 0.25), padLat = max(3, (box.n - box.s) * 0.25)
            box = (box.w - padLon, box.e + padLon, max(-80, box.s - padLat), min(84, box.n + padLat))
        case .globe, .today: return nil
        }
        // Degrees of longitude shrink away from the equator; the world as a whole stays a plain grid.
        let squeeze = picture == .world ? 1 : cos((box.s + box.n) / 2 * .pi / 180)
        var width = (box.e - box.w) * squeeze, height = box.n - box.s
        let aspect = size.width / size.height
        if width / height < aspect {
            let grow = (height * aspect - width) / squeeze
            box.w -= grow / 2; box.e += grow / 2
            width = height * aspect
        } else {
            let grow = width / aspect - height
            box.s -= grow / 2; box.n += grow / 2
            height = width / aspect
        }
        let scale = size.width / width
        func point(_ c: CLLocationCoordinate2D) -> CGPoint {
            var lon = c.longitude
            // The world is cut in the Pacific east of the date line, so Chukotka stays with Asia.
            if picture == .world, lon < box.w { lon += 360 }
            return CGPoint(x: (lon - box.w) * squeeze * scale, y: (box.n - c.latitude) * scale)
        }

        return renderer(size).image { context in
            let cg = context.cgContext
            let frame = CGRect(origin: .zero, size: size).insetBy(dx: -40, dy: -40)
            let all = UIBezierPath(), lit = UIBezierPath()
            // Antarctica is a streak along the bottom edge at this cut.
            for (code, rings) in borders where code != "AQ" {
                for ring in rings where ring.count > 2 {
                    let points = ring.map(point)
                    guard points.contains(where: frame.contains) else { continue }
                    for path in visited.contains(code) ? [all, lit] : [all] {
                        path.move(to: points[0])
                        // A ring that crosses the cut would draw a streak across the picture.
                        var previous = points[0]
                        for p in points.dropFirst() {
                            if abs(p.x - previous.x) > size.width / 2 { path.move(to: p) } else { path.addLine(to: p) }
                            previous = p
                        }
                        path.close()
                    }
                }
            }
            // Close in, a country fills the picture: lit more faintly there, or it's a slab.
            paint(land: all, lit: lit, fill: picture == .world ? 0.36 : 0.17, stroke: picture == .world ? 1.6 : 2.4, glow: picture == .world ? 22 : 34, in: cg)
            lights(dots.map { point($0.onMap) }.filter(frame.contains), glow: picture == .world ? 13 : 22, in: cg)
        }
    }

    /// The Earth at night, turned so the places you've been sit in its upper left: the part
    /// a small widget shows when the globe rises from its corner.
    static func globe(visited: Set<String>, dots: [CLLocationCoordinate2D],
                     borders: [String: [[CLLocationCoordinate2D]]]) -> UIImage? {
        guard !borders.isEmpty else { return nil }
        let side = 600.0, radius = 250.0
        let centre = CGPoint(x: side / 2, y: side / 2)
        func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
        var sum = (x: 0.0, y: 0.0, z: 0.0)
        for dot in dots {
            let lat = radians(dot.latitude), lon = radians(dot.longitude)
            sum.x += cos(lat) * cos(lon); sum.y += cos(lat) * sin(lon); sum.z += sin(lat)
        }
        var lat0 = 30.0, lon0 = 105.0
        if hypot(hypot(sum.x, sum.y), sum.z) > 0.001 {
            lon0 = atan2(sum.y, sum.x) * 180 / .pi
            lat0 = atan2(sum.z, hypot(sum.x, sum.y)) * 180 / .pi
        }
        let faceLat = radians(min(40, max(-40, lat0 - 16))), faceLon = radians(lon0 + 20)
        /// Where a coordinate lands, and whether it's on the side facing us.
        func project(_ c: CLLocationCoordinate2D) -> (point: CGPoint, front: Bool) {
            let lat = radians(c.latitude), turn = radians(c.longitude) - faceLon
            var x = cos(lat) * sin(turn)
            var y = cos(faceLat) * sin(lat) - sin(faceLat) * cos(lat) * cos(turn)
            let depth = sin(faceLat) * sin(lat) + cos(faceLat) * cos(lat) * cos(turn)
            if depth < 0 {
                // Behind the globe: out to just past the rim, where the clip hides it.
                let length = max(hypot(x, y), 0.0001)
                x = x / length * 1.03; y = y / length * 1.03
            }
            return (CGPoint(x: centre.x + x * radius, y: centre.y - y * radius), depth >= 0)
        }

        return renderer(CGSize(width: side, height: side)).image { context in
            let cg = context.cgContext
            let air = UIColor(red: 0.36, green: 0.58, blue: 1, alpha: 1)
            // The air, as a thin light around the rim.
            if let halo = gradient([air.withAlphaComponent(0.42), air.withAlphaComponent(0.12), air.withAlphaComponent(0)]) {
                cg.drawRadialGradient(halo, startCenter: centre, startRadius: radius * 0.97, endCenter: centre, endRadius: radius + 46, options: [])
            }
            cg.saveGState()
            cg.addEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
            cg.clip()
            // The sea, lit a little from the upper left.
            if let sea = gradient([UIColor(red: 0.10, green: 0.15, blue: 0.31, alpha: 1), UIColor(red: 0.03, green: 0.045, blue: 0.11, alpha: 1),
                                   UIColor(red: 0.01, green: 0.014, blue: 0.035, alpha: 1)]) {
                let light = CGPoint(x: centre.x - radius * 0.4, y: centre.y - radius * 0.4)
                cg.drawRadialGradient(sea, startCenter: light, startRadius: 0, endCenter: centre, endRadius: radius, options: [.drawsAfterEndLocation])
            }
            let all = UIBezierPath(), lit = UIBezierPath()
            for (code, rings) in borders {
                for ring in rings where ring.count > 2 {
                    let projected = ring.map(project)
                    guard projected.contains(where: \.front) else { continue }
                    for path in visited.contains(code) ? [all, lit] : [all] {
                        path.move(to: projected[0].point)
                        for p in projected.dropFirst() { path.addLine(to: p.point) }
                        path.close()
                    }
                }
            }
            paint(land: all, lit: lit, fill: 0.3, stroke: 2.2, glow: 30, in: cg)
            lights(dots.map { project($0.onMap) }.filter(\.front).map(\.point), glow: 20, in: cg)
            // Darker toward the rim, as a ball is, then the air seen edge-on.
            if let shade = gradient([UIColor.black.withAlphaComponent(0), UIColor.black.withAlphaComponent(0.62)]) {
                cg.drawRadialGradient(shade, startCenter: centre, startRadius: radius * 0.55, endCenter: centre, endRadius: radius, options: [])
            }
            if let rim = gradient([air.withAlphaComponent(0), air.withAlphaComponent(0.5)]) {
                cg.drawRadialGradient(rim, startCenter: centre, startRadius: radius * 0.9, endCenter: centre, endRadius: radius, options: [])
            }
            cg.restoreGState()
        }
    }

    /// A day's route as a line of light: dim where it began, bright where it has got to.
    static func route(_ segments: [[CLLocationCoordinate2D]]) -> UIImage? {
        guard let first = segments.first?.first else { return nil }
        let squeeze = cos(first.latitude * .pi / 180)
        let flat = segments.map { $0.map { CGPoint(x: $0.longitude * squeeze, y: -$0.latitude) } }
        let every = flat.flatMap { $0 }
        guard let minX = every.map(\.x).min(), let maxX = every.map(\.x).max(),
              let minY = every.map(\.y).min(), let maxY = every.map(\.y).max() else { return nil }
        let canvas = CGSize(width: 660, height: 420), margin = 52.0
        // A few steps around the house shouldn't fill the picture: never closer than about 400 m across.
        let least = 400.0 / 111_000
        let scale = min((canvas.width - margin * 2) / max(maxX - minX, least), (canvas.height - margin * 2) / max(maxY - minY, least))
        let middle = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
        // Points closer than a pixel or two add nothing but joints.
        let lines: [[CGPoint]] = flat.map { line in
            var kept: [CGPoint] = []
            for p in line {
                let q = CGPoint(x: canvas.width / 2 + (p.x - middle.x) * scale, y: canvas.height / 2 + (p.y - middle.y) * scale)
                if let last = kept.last, hypot(q.x - last.x, q.y - last.y) < 2, p != line.last { continue }
                kept.append(q)
            }
            return kept
        }.filter { $0.count > 1 }
        guard let start = lines.first?.first, let end = lines.last?.last else { return nil }
        let total = lines.reduce(0.0) { sum, line in sum + zip(line, line.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) } }

        return renderer(canvas).image { context in
            let cg = context.cgContext
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            let whole = UIBezierPath()
            for line in lines {
                whole.move(to: line[0])
                for p in line.dropFirst() { whole.addLine(to: p) }
            }
            cg.saveGState()
            cg.setShadow(offset: .zero, blur: 26, color: amber.withAlphaComponent(0.85).cgColor)
            amber.withAlphaComponent(0.5).setStroke()
            whole.lineWidth = 6
            whole.lineCapStyle = .round
            whole.lineJoinStyle = .round
            whole.stroke()
            cg.restoreGState()
            var walked = 0.0
            cg.setLineWidth(6)
            for line in lines {
                for (a, b) in zip(line, line.dropFirst()) {
                    walked += hypot(b.x - a.x, b.y - a.y)
                    let t = total > 0 ? walked / total : 1
                    cg.setStrokeColor(UIColor(red: 0.66 + 0.34 * t, green: 0.45 + 0.45 * t, blue: 0.2 + 0.46 * t, alpha: 1).cgColor)
                    cg.move(to: a)
                    cg.addLine(to: b)
                    cg.strokePath()
                }
            }
            // Where the day began: a ring. Where it has got to: a light.
            let ring = CGRect(x: start.x - 8, y: start.y - 8, width: 16, height: 16)
            cg.setBlendMode(.clear)
            cg.fillEllipse(in: ring)
            cg.setBlendMode(.normal)
            cg.setStrokeColor(UIColor(red: 0.78, green: 0.56, blue: 0.28, alpha: 1).cgColor)
            cg.setLineWidth(3.5)
            cg.strokeEllipse(in: ring)
            if let halo = gradient([amber.withAlphaComponent(0.75), amber.withAlphaComponent(0)]) {
                cg.drawRadialGradient(halo, startCenter: end, startRadius: 0, endCenter: end, endRadius: 40, options: [])
            }
            cg.setFillColor(UIColor(red: 1, green: 0.97, blue: 0.9, alpha: 1).cgColor)
            cg.fillEllipse(in: CGRect(x: end.x - 9, y: end.y - 9, width: 18, height: 18))
        }
    }
}
