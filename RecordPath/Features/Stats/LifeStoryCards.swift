import SwiftUI
import SwiftData
import MapKit
import Photos

/// The stories of everyday life at the end of the stats page, on the same plain cards as the
/// charts at its top: the everyday on its own map, the cities lived in, and the places not
/// been to in a while. Each is there only when the records can say it.
struct LifeStoriesSection: View {
    let stories: LifeStories

    var body: some View {
        if !stories.isEmpty {
            let together = EverydayMap.shareOneMap(stories.radius, stories.route)
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "生活的样子")
                if let radius = stories.radius { EverydayCard(radius: radius, route: together ? stories.route : nil) }
                if let route = stories.route, !together { EverydayCard(radius: nil, route: route) }
                if !stories.cities.isEmpty || !stories.years.isEmpty { CitiesCard(cities: stories.cities, years: stories.years) }
                if !stories.lapsed.isEmpty { LapsedCard(places: stories.lapsed) }
            }
        }
    }
}

/// What a card or a part of it is about, as the charts above say it.
private struct CardTitle: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
    }
}

// MARK: The everyday on a map

/// How far the everyday reached, as a ring on the real map around the middle of it, and the
/// way travelled most drawn where it runs. The two share a map when both can be read on it.
private struct EverydayCard: View {
    let radius: LifeStories.Radius?
    let route: LifeStories.Route?

    var body: some View {
        VStack(spacing: 0) {
            EverydayMap(radius: radius, route: route)
                .frame(height: 200)
            VStack(alignment: .leading, spacing: 14) {
                if let radius { reach(radius) }
                if radius != nil, route != nil { Divider() }
                if let route { way(route) }
            }
            .padding(16)
        }
        .background(.background.secondary)
        .clipShape(.card)
    }

    private func reach(_ radius: LifeStories.Radius) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            CardTitle("生活半径")
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Figure(text: Format.distance(radius.current.meters), size: 28, weight: .bold)
                Spacer(minLength: 0)
                if let previous = radius.previous {
                    HStack(spacing: 6) {
                        // The dashed ring on the map.
                        Circle().strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.2, dash: [2.5, 2.2])).frame(width: 12, height: 12)
                        Text(verbatim: String(localized: "\(String(previous.year)) 年 \(Format.distance(previous.meters))", bundle: .appLanguage))
                            .monospacedDigit()
                    }
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(verbatim: String(localized: "\(String(radius.current.year)) 年，\n八成的日子在这个范围里", bundle: .appLanguage)))
    }

    private func way(_ route: LifeStories.Route) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            CardTitle("走得最多的路")
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: "\(route.from) ⇄ \(route.to)")
                    .font(.headline).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Figure(text: String(localized: "\(route.times) 次", bundle: .appLanguage), size: 22, weight: .bold)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The night map under the everyday card, drawn once in the background and kept.
struct EverydayMap: View {
    let radius: LifeStories.Radius?
    let route: LifeStories.Route?
    @State private var drawn: UIImage?

    private static let night = Color(red: 0.04, green: 0.05, blue: 0.11)
    /// The share of the map's height the ring reaches to from its middle.
    private static let reach = 0.41

    var body: some View {
        GeometryReader { proxy in
            let size = CGSize(width: proxy.size.width.rounded(), height: proxy.size.height.rounded())
            ZStack {
                Self.night
                if let image = drawn ?? PictureStore.ready(key(size))?.image {
                    Image(uiImage: image).resizable().transition(.opacity)
                }
            }
            .task(id: key(size)) {
                guard size.width > 0 else { return }
                if PictureStore.ready(key(size)) == nil {
                    // At the very end of the page: everything above it goes first.
                    try? await Task.sleep(for: .seconds(0.6))
                    guard !Task.isCancelled else { return }
                }
                let picture = await PictureStore.picture(key(size)) { await Self.draw(radius, route, size: size) }
                guard !Task.isCancelled else { return }
                withAnimation(Theme.quick) { drawn = picture?.image }
            }
        }
        .accessibilityHidden(true)
    }

    private func key(_ size: CGSize) -> String {
        var parts = ["everyday-2", "\(Int(size.width))x\(Int(size.height))"]
        if let radius {
            parts += ["\(Int(radius.current.meters))", "\(Int(radius.previous?.meters ?? 0))", "\(radius.points.count)",
                      radius.home.map { "\($0.x),\($0.y)" } ?? ""]
        }
        if let route { parts += [route.from, route.to, "\(route.path.count)", route.ends.map { "\($0.x),\($0.y)" }.joined(separator: ";")] }
        return parts.joined(separator: "|")
    }

    // MARK: Framing

    private static func outer(_ radius: LifeStories.Radius) -> Double {
        // Last year's ring may leave the picture; this year's never does.
        max(radius.current.meters, min(radius.previous?.meters ?? 0, radius.current.meters * 1.5), 150)
    }

    /// Whether the way can be read on the ring's map: neither off its edge nor a speck in it.
    static func shareOneMap(_ radius: LifeStories.Radius?, _ route: LifeStories.Route?) -> Bool {
        guard let radius, let route, let home = radius.home, route.ends.count == 2 else { return false }
        let outer = outer(radius)
        guard route.span >= outer * 0.3 else { return false }
        return route.ends.allSatisfy { end in
            let north = abs(Double(end.x) - home.x) * 111_320
            let east = abs(Double(end.y) - home.y) * 111_320 * cos(home.x * .pi / 180)
            return north <= outer * 1.05 && east <= outer * 1.6
        }
    }

    // MARK: Drawing

    private struct Scene: @unchecked Sendable {
        let snapshot: MKMapSnapshotter.Snapshot
        let radius: LifeStories.Radius?
        let home: CLLocationCoordinate2D?
        let route: LifeStories.Route?
        let ends: [CLLocationCoordinate2D]
        let pointsPerMeter: Double
        let size: CGSize
    }

    @MainActor
    static func draw(_ radius: LifeStories.Radius?, _ route: LifeStories.Route?, size: CGSize) async -> MapBackdrop? {
        let home = radius?.home.map { CLLocationCoordinate2D(latitude: $0.x, longitude: $0.y).onMap }
        let ends = (route?.ends ?? []).map { CLLocationCoordinate2D(latitude: Double($0.x), longitude: Double($0.y)).onMap }
        let rect: MKMapRect
        if let radius, let home {
            let metersPerPoint = outer(radius) / (size.height * reach)
            rect = Self.rect(around: MKMapPoint(home), metersPerPoint: metersPerPoint, latitude: home.latitude, size: size)
        } else {
            let along = (route?.path ?? []).map { MKMapPoint(CLLocationCoordinate2D(latitude: Double($0.x), longitude: Double($0.y))) } + ends.map(MKMapPoint.init)
            guard let first = along.first else { return nil }
            let all = along.reduce(MKMapRect(origin: first, size: .init())) { $0.union(MKMapRect(origin: $1, size: .init())) }
            let latitude = MKMapPoint(x: all.midX, y: all.midY).coordinate.latitude
            let perMeter = MKMapPointsPerMeterAtLatitude(latitude)
            // Room above and below for the two places' names.
            let metersPerPoint = max(all.width / perMeter / (size.width * 0.66), all.height / perMeter / (size.height * 0.5), 400 / size.height)
            rect = Self.rect(around: MKMapPoint(x: all.midX, y: all.midY), metersPerPoint: metersPerPoint, latitude: latitude, size: size)
        }
        let options = MKMapSnapshotter.Options()
        options.mapRect = rect
        options.size = size
        options.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
        let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        configuration.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = configuration
        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else { return nil }
        let middle = MKMapPoint(x: rect.midX, y: rect.midY).coordinate.latitude
        let scene = Scene(snapshot: snapshot, radius: radius, home: home, route: route, ends: ends,
                          pointsPerMeter: size.width / (rect.width / MKMapPointsPerMeterAtLatitude(middle)), size: size)
        let image = await Task.detached(priority: .utility) { paint(scene) }.value
        return MapBackdrop(image: image, lines: [], pins: [])
    }

    private static func rect(around middle: MKMapPoint, metersPerPoint: Double, latitude: Double, size: CGSize) -> MKMapRect {
        let scale = metersPerPoint * MKMapPointsPerMeterAtLatitude(latitude)
        let (width, height) = (size.width * scale, size.height * scale)
        return MKMapRect(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height)
    }

    nonisolated private static func paint(_ scene: Scene) -> UIImage {
        let size = scene.size, gold = UIColor(red: 1.0, green: 0.76, blue: 0.36, alpha: 1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            scene.snapshot.image.draw(in: CGRect(origin: .zero, size: size))
            // The map is the ground, not something to read. (A plain fill would replace it.)
            UIColor(red: 0.02, green: 0.03, blue: 0.08, alpha: 0.38).setFill()
            context.fill(CGRect(origin: .zero, size: size), blendMode: .normal)
            let cg = context.cgContext
            func dot(_ p: CGPoint, _ r: CGFloat, _ color: UIColor) {
                color.setFill()
                UIBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)).fill()
            }
            let ends = scene.ends.map { scene.snapshot.point(for: $0) }

            if let radius = scene.radius, let home = scene.home {
                let centre = scene.snapshot.point(for: home)
                func ring(_ meters: Double) -> UIBezierPath {
                    let r = meters * scene.pointsPerMeter
                    return UIBezierPath(ovalIn: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2))
                }
                let current = ring(radius.current.meters)
                gold.withAlphaComponent(0.09).setFill()
                current.fill()
                // Each day's farthest point, where it was.
                for point in radius.points {
                    let r = point.meters * scene.pointsPerMeter
                    dot(CGPoint(x: centre.x + sin(point.bearing) * r, y: centre.y - cos(point.bearing) * r), 1.4, gold.withAlphaComponent(0.55))
                }
                if let previous = radius.previous {
                    let path = ring(previous.meters)
                    path.lineWidth = 1.2
                    path.setLineDash([4, 4], count: 2, phase: 0)
                    UIColor.white.withAlphaComponent(0.55).setStroke()
                    path.stroke()
                }
                current.lineWidth = 1.8
                gold.setStroke()
                current.stroke()
                // Home itself, unless the way starts or ends there and marks it already.
                if !ends.contains(where: { hypot($0.x - centre.x, $0.y - centre.y) < 12 }) { dot(centre, 3.5, .white) }
            }

            guard let route = scene.route, ends.count == 2 else { return }
            let recorded = route.path.count > 1
            let along = recorded
                ? route.path.map { scene.snapshot.point(for: CLLocationCoordinate2D(latitude: Double($0.x), longitude: Double($0.y))) } : ends
            let line = UIBezierPath()
            line.move(to: along[0])
            along.dropFirst().forEach(line.addLine)
            line.lineCapStyle = .round
            line.lineJoinStyle = .round
            // Between the two places as the crow flies when the way itself was never recorded.
            if !recorded { line.setLineDash([1, 7], count: 2, phase: 0) }
            cg.saveGState()
            cg.setShadow(offset: .zero, blur: 8, color: gold.withAlphaComponent(0.8).cgColor)
            gold.setStroke()
            line.lineWidth = 3
            line.stroke()
            cg.restoreGState()
            for end in ends { dot(end, 5, UIColor(white: 0, alpha: 0.35)); dot(end, 4, .white) }
            // Each place is named on the side the way doesn't leave by.
            func leavesDownward(_ end: CGPoint) -> Bool {
                var sum = 0.0
                for (a, b) in zip(along, along.dropFirst()) {
                    let steps = max(1, Int(hypot(b.x - a.x, b.y - a.y) / 5))
                    for step in 0...steps {
                        let t = CGFloat(step) / CGFloat(steps)
                        let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                        if hypot(p.x - end.x, p.y - end.y) < 45 { sum += p.y - end.y }
                    }
                }
                return sum > 0
            }
            var above = ends.map(leavesDownward)
            // Side by side, the two names would meet: one above, one below.
            if above[0] == above[1], abs(ends[0].x - ends[1].x) < 130, abs(ends[0].y - ends[1].y) < 24 {
                above = [ends[0].y <= ends[1].y, ends[0].y > ends[1].y]
            }
            for (name, end, above) in [(route.from, ends[0], above[0]), (route.to, ends[1], above[1])] {
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = .byTruncatingTail
                style.alignment = .center
                let text = NSAttributedString(string: name, attributes: [.font: UIFont.systemFont(ofSize: 12, weight: .semibold),
                                                                          .foregroundColor: UIColor.white, .paragraphStyle: style])
                let measured = text.size()
                let width = min(ceil(measured.width) + 2, size.width * 0.55)
                let x = min(max(end.x - width / 2, 12), size.width - width - 12)
                let y = min(max(above ? end.y - 8 - measured.height : end.y + 8, 8), size.height - measured.height - 8)
                cg.saveGState()
                cg.setShadow(offset: .zero, blur: 4, color: UIColor.black.cgColor)
                text.draw(with: CGRect(x: x, y: y, width: width, height: measured.height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
                cg.restoreGState()
            }
        }
    }
}

// MARK: Cities

/// Where life was, year by year along the top, and the cities of the most days under it.
private struct CitiesCard: View {
    let cities: [LifeStories.CityDays]
    let years: [LifeStories.Year]

    /// Years in a row in one city, told as one.
    private struct Era: Identifiable {
        var first: Int
        var last: Int
        let city: String
        var id: Int { first }
        var label: String { first == last ? String(first) : "\(first)–\(last)" }
    }

    /// Oldest first.
    private var eras: [Era] {
        years.reversed().reduce(into: []) { eras, year in
            if eras.last?.city == year.city { eras[eras.count - 1].last = year.year } else {
                eras.append(Era(first: year.year, last: year.year, city: year.city))
            }
        }
    }

    /// "从杭州到上海" when the main city moved; "这几年都在上海" when it stayed.
    private var headline: String? {
        guard let newest = years.first, let oldest = years.last else { return nil }
        return newest.city == oldest.city
            ? String(localized: "这几年都在\(newest.city)", bundle: .appLanguage)
            : String(localized: "从\(oldest.city)到\(newest.city)", bundle: .appLanguage)
    }

    var body: some View {
        let eras = eras
        Card {
            VStack(alignment: .leading, spacing: 16) {
                if let headline {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(verbatim: headline).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.7)
                        if eras.count > 1 { timeline(eras) }
                    }
                }
                if !cities.isEmpty {
                    if headline != nil { Divider() }
                    VStack(alignment: .leading, spacing: 12) {
                        CardTitle("待得最久的城市")
                        ranking
                    }
                }
            }
        }
    }

    private func timeline(_ eras: [Era]) -> some View {
        HStack(alignment: .top, spacing: 6) {
            ForEach(eras) { era in
                let isNow = era.id == eras.last?.id
                VStack(alignment: .leading, spacing: 3) {
                    Capsule().fill(isNow ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(.quaternary))
                        .frame(height: 4)
                        .padding(.bottom, 5)
                    Text(verbatim: era.label).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Text(verbatim: era.city).font(.subheadline.weight(.semibold))
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var ranking: some View {
        let most = Double(max(cities.first?.days ?? 1, 1))
        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 11) {
            ForEach(cities, id: \.name) { city in
                GridRow {
                    Text(verbatim: city.name).font(.subheadline).lineLimit(1)
                        .frame(maxWidth: 130, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                    GeometryReader { proxy in
                        Capsule()
                            .fill(LinearGradient(colors: [Theme.brand.opacity(0.55), Theme.brand], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(8, proxy.size.width * Double(city.days) / most), height: 8)
                            .frame(maxHeight: .infinity)
                    }
                    .frame(height: 8)
                    Text(verbatim: String(localized: "\(city.days) 天", bundle: .appLanguage))
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        .gridColumnAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: Not been in a while

/// The places that used to be everyday, as pictures side by side, each with how long it has been.
private struct LapsedCard: View {
    let places: [LifeStories.Lapsed]
    @State private var photos: [String: PHAsset] = [:]

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle("好久没去了")
                HStack(alignment: .top, spacing: 10) {
                    ForEach(places, id: \.photoKey) { place in tile(place) }
                }
            }
        }
        .task(id: places) {
            photos = LapsedPhotos.kept(for: places)
            // The library is looked through last, once the page is drawn.
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            let found = await LapsedPhotos.find(for: places)
            guard !Task.isCancelled else { return }
            withAnimation(Theme.quick) { photos = found }
        }
    }

    private func tile(_ place: LifeStories.Lapsed) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            picture(place)
                .frame(height: 106)
                .frame(maxWidth: .infinity)
                .clipShape(.tile)
                .padding(.bottom, 6)
            Text(verbatim: place.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(verbatim: Self.elapsed(since: place.last))
                .font(.footnote).foregroundStyle(Theme.brand).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func picture(_ place: LifeStories.Lapsed) -> some View {
        if let asset = photos[place.photoKey] {
            GeometryReader { proxy in
                let side = max(proxy.size.width, proxy.size.height)
                AssetThumbnail(asset: asset, side: side)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
        } else if let id = place.stay, let stay = PlaceSummaries.shared.stays(where: { $0.id == id }).first {
            PlacePicture(stay: stay)
        } else {
            Color(uiColor: .tertiarySystemFill)
        }
    }

    /// "1年2个月": whole years and months, never less than one month.
    static func elapsed(since last: Date, now: Date = Date()) -> String {
        var calendar = Calendar.current
        calendar.locale = appLocale
        var parts = calendar.dateComponents([.year, .month], from: last, to: now)
        if parts.year ?? 0 == 0 { parts.month = max(parts.month ?? 0, 1) }
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.allowedUnits = [.year, .month]
        formatter.unitsStyle = .short
        return formatter.string(from: parts) ?? ""
    }
}

extension LifeStories.Lapsed {
    fileprivate var photoKey: String { "\(name)|\(latitude)|\(longitude)" }
}

/// A photo taken at each place, on whichever day: found in one look through the library, and kept.
@MainActor
private enum LapsedPhotos {
    private static var kept: [String: PHAsset] = [:]
    private static var looked: Set<String> = []

    static func kept(for places: [LifeStories.Lapsed]) -> [String: PHAsset] {
        Dictionary(places.compactMap { place in kept[place.photoKey].map { (place.photoKey, $0) } }) { first, _ in first }
    }

    static func find(for places: [LifeStories.Lapsed]) async -> [String: PHAsset] {
        let wanted = places.filter { !looked.contains($0.photoKey) }
        guard DayPhotos.canRead, !wanted.isEmpty else { return kept(for: places) }
        let spots = wanted.map { (key: $0.photoKey, location: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) }
        let found = await Task.detached(priority: .utility) {
            var found: [String: PHAsset] = [:]
            // Oldest first, so the last to fit is the latest; a favourite is never given up for one that isn't.
            for asset in DayPhotos.assets(in: DateInterval(start: .distantPast, end: Date())) {
                guard let taken = asset.location else { continue }
                for spot in spots where abs(taken.coordinate.latitude - spot.location.coordinate.latitude) < 0.003
                    && taken.distance(from: spot.location) < 200 && (asset.isFavorite || found[spot.key]?.isFavorite != true) {
                    found[spot.key] = asset
                }
            }
            return found
        }.value
        looked.formUnion(wanted.map(\.photoKey))
        kept.merge(found) { _, new in new }
        return kept(for: places)
    }
}
