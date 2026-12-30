import SwiftUI
import MapKit

/// Country outlines from Natural Earth (public domain, 1:50m), loaded on first use. China is
/// the exception: its outline is the national boundary as China's standard map draws it, from
/// DataV.GeoAtlas (AutoNavi data), with Taiwan, Hainan and the South China Sea in it, and it is
/// always drawn whole. Hong Kong, Macao and Taiwan are their coastlines and local boundary from
/// Natural Earth 1:10m, as are countries too small to have a shape at 1:50m; overseas territories
/// counted on their own (French Guiana, Réunion, Svalbard…) are split from their countries.
/// India has no outline: its border as Natural Earth draws it is not an approved map in China,
/// so it shows its visited cities only.
enum CountryBorders {
    /// Countries whose outline is never drawn in part.
    static let drawnWhole: Set<String> = ["CN"]

    @MainActor private static var loaded: [String: [[CLLocationCoordinate2D]]]?

    /// The same, unpacked away from the main thread the first time.
    @MainActor
    static func load() async -> [String: [[CLLocationCoordinate2D]]] {
        if loaded == nil {
            let read = await Task.detached(priority: .utility) { read() }.value
            if loaded == nil { loaded = read ?? [:] }
        }
        return loaded ?? [:]
    }

    private static func read() -> [String: [[CLLocationCoordinate2D]]]? {
        guard let url = Bundle.main.url(forResource: "CountryBorders", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: [[[Double]]]].self, from: data) else { return nil }
        return raw.mapValues { rings in
            rings.map { ring in ring.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]).onMap } }
        }
    }

    /// Every outline there is, by country code.
    @MainActor
    static func all() -> [String: [[CLLocationCoordinate2D]]] {
        _ = rings(for: "CN")
        return loaded ?? [:]
    }

    @MainActor
    static func rings(for code: String) -> [[CLLocationCoordinate2D]] {
        if loaded == nil {
            guard let url = Bundle.main.url(forResource: "CountryBorders", withExtension: "json"),
                  let data = try? Data(contentsOf: url),
                  let raw = try? JSONDecoder().decode([String: [[[Double]]]].self, from: data) else {
                loaded = [:]
                return []
            }
            loaded = raw.mapValues { rings in
                rings.map { ring in ring.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]).onMap } }
            }
        }
        return loaded?[code] ?? []
    }

    static func contains(_ ring: [CLLocationCoordinate2D], _ point: CLLocationCoordinate2D) -> Bool {
        var inside = false
        var j = ring.count - 1
        for i in ring.indices {
            let a = ring[i], b = ring[j]
            if (a.latitude > point.latitude) != (b.latitude > point.latitude),
               point.longitude < (b.longitude - a.longitude) * (point.latitude - a.latitude) / (b.latitude - a.latitude) + a.longitude {
                inside.toggle()
            }
            j = i
        }
        return inside
    }
}

/// A city lit up on the country map: where its visits are, how far they spread, how many days.
struct CityGlow: Identifiable {
    /// The city this light stands for among the ones Places lists: the nearest, since the two
    /// may have settled on different names for it.
    func city(among cities: [CitySummary]) -> CityRoute? {
        let here = CLLocation(latitude: center.latitude, longitude: center.longitude)
        return cities.min { a, b in
            here.distance(from: CLLocation(latitude: a.center.latitude, longitude: a.center.longitude))
                < here.distance(from: CLLocation(latitude: b.center.latitude, longitude: b.center.longitude))
        }.map { CityRoute(key: $0.key, name: $0.name) }
    }

    let name: String
    let center: CLLocationCoordinate2D
    let radius: CLLocationDistance
    let days: Int
    /// The first visit, so cities with as many days keep one order.
    var since: Date = .distantPast
    var id: String { name }

    static func glows(for stays: [Stay]) -> [CityGlow] {
        let names = CityNames.canonical(for: stays)
        let calendar = Calendar.current
        let groups = Dictionary(grouping: stays.filter { CityNames.key($0) != nil }) { CityNames.key($0).flatMap { names[$0] } ?? "" }
        return groups.map { name, members in
            let lat = members.map(\.latitude).reduce(0, +) / Double(members.count)
            let lon = members.map(\.longitude).reduce(0, +) / Double(members.count)
            let center = CLLocation(latitude: lat, longitude: lon)
            // Big enough to cover most of the visits, small enough to stay a city.
            let distances = members.map { $0.location.distance(from: center) }.sorted()
            let spread = distances[min(distances.count - 1, Int(Double(distances.count) * 0.8))]
            let days = Set(members.map { calendar.startOfDay(for: $0.arrival) }).count
            return CityGlow(name: name, center: CLLocationCoordinate2D(latitude: lat, longitude: lon).onMap,
                            radius: min(max(spread, 3_000), 30_000), days: days,
                            since: members.map(\.arrival).min() ?? .distantPast)
        }
        .sorted { $0.days != $1.days ? $0.days > $1.days : $0.since != $1.since ? $0.since < $1.since : $0.name < $1.name }
    }
}

/// The country page's map: the country outlined and softly filled, each visited city glowing
/// with its name, and the places themselves once you zoom in.
struct CountryMap: View {
    let code: String
    let stays: [Stay]
    var onSelect: (Stay) -> Void = { _ in }
    /// A city's light tapped.
    var onSelectCity: (CityGlow) -> Void = { _ in }
    /// Set when the map has been moved away from where it opened.
    var moved: Binding<Bool>?
    /// Changes when the map should go back to where it opened.
    var recentre = 0

    @State private var home: MKCoordinateRegion?
    @State private var outline: [[CLLocationCoordinate2D]] = []
    @State private var glows: [CityGlow] = []
    @State private var dots: [MapDot] = []
    @State private var shown: [MapDot] = []
    @State private var position: MapCameraPosition = .automatic
    @State private var span: Double = 100
    @State private var ready = false
    /// Cities whose name is shown: a smaller city's label that would sit on a bigger one's is left off.
    @State private var labelled: Set<String> = []

    /// The light everything on the night pages is drawn in.
    private let tint = TrackMap.light

    var body: some View {
        // A thumb on the map scrolls the page: the map itself takes two fingers.
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            ForEach(outline.indices, id: \.self) { index in
                MapPolygon(coordinates: outline[index])
                    .foregroundStyle(tint.opacity(0.06))
                    .stroke(tint.opacity(0.7), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
            ForEach(glows) { glow in
                MapCircle(center: glow.center, radius: glow.radius * 1.6)
                    .foregroundStyle(tint.opacity(0.14))
                MapCircle(center: glow.center, radius: glow.radius)
                    .foregroundStyle(tint.opacity(0.28))
                    .stroke(tint.opacity(0.7), lineWidth: 1)
                Annotation("", coordinate: glow.center, anchor: .center) {
                    // A light of fixed size: at country scale the city's own area is a speck.
                    Button { onSelectCity(glow) } label: {
                    ZStack {
                        Circle()
                            .fill(RadialGradient(colors: [tint.opacity(0.75), tint.opacity(0)],
                                                 center: .center, startRadius: 2, endRadius: 30))
                            .frame(width: 60, height: 60)
                        Circle()
                            .fill(tint.gradient)
                            .frame(width: 11, height: 11)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                        if labelled.contains(glow.id) {
                        // The name alone: its days are on the city's card under the map.
                        Text(glow.name).font(.caption.weight(.bold)).lineLimit(1)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.regularMaterial, in: .capsule)
                            .fixedSize()
                            .offset(y: -24)
                        }
                    }
                    .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: glow.name))
                    .opacity(span < 0.6 ? 0 : 1)
                    .animation(Theme.quick, value: span < 0.6)
                }
                .annotationTitles(.hidden)
            }
            ForEach(shown) { dot in
                Annotation("", coordinate: dot.coordinate, anchor: .center) {
                    Button { if let stay = PlaceSummaries.shared.stay(dot.id) { onSelect(stay) } } label: {
                        Circle()
                            .fill(dot.isLandmark ? Color.yellow : tint)
                            .frame(width: 12, height: 12)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                            .shadow(color: (dot.isLandmark ? Color.yellow : tint).opacity(0.8), radius: 5)
                            .frame(width: 32, height: 32)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .background { OneFingerToThePage() }
        .onMapCameraChange(frequency: .onEnd) { context in
            span = context.region.span.latitudeDelta
            updateShown(region: context.region)
            updateLabels(span: context.region.span)
            if let moved, moved.wrappedValue != position.positionedByUser { moved.wrappedValue = position.positionedByUser }
        }
        .onChange(of: recentre) {
            guard let home else { return }
            withAnimation(.smooth(duration: 0.6)) { position = .region(home) }
            moved?.wrappedValue = false
        }
        .opacity(ready ? 1 : 0)
        .animation(Theme.quick, value: ready)
        .task(id: stays.count) { await load() }
    }

    private func load() async {
        guard !stays.isEmpty else { return }
        let told = await PlaceSummaries.shared.compute(among: stays) { (dots: MapDot.dots(for: $0), glows: CityGlow.glows(for: $0)) }
        let rings = await CountryBorders.load()[code] ?? []
        guard let told, !Task.isCancelled else { return }
        dots = told.dots
        glows = told.glows
        // Outline only the parts of the country that were visited (France without its
        // overseas regions, the US without Alaska unless you went), and frame on them.
        let visited = rings.filter { ring in dots.contains { CountryBorders.contains(ring, $0.coordinate) } }
        if CountryBorders.drawnWhole.contains(code) {
            outline = rings
        } else {
            // Nothing matched (a place just off the coastline as drawn): the mainland alone.
            outline = visited.isEmpty ? Array(rings.sorted { $0.count > $1.count }.prefix(1)) : visited
        }
        guard !ready else { return }
        ready = true
        // The whole of what's outlined, and every place; the places alone where there's no
        // outline (a province, or India).
        let places = dots.map(\.coordinate)
        let points = outline.flatMap { $0 } + places
        if let region = outline.isEmpty ? Self.region(around: points) : Self.region(fitting: points) {
            home = region
            position = .region(region)
            updateLabels(span: region.span)
        }
    }

    private func updateLabels(span: MKCoordinateSpan) {
        // A label, now a name alone, is about a ninth of the map wide and a twelfth tall.
        var kept: [CityGlow] = []
        for glow in glows where !kept.contains(where: {
            abs($0.center.latitude - glow.center.latitude) < span.latitudeDelta / 12
                && abs($0.center.longitude - glow.center.longitude) < span.longitudeDelta / 9
        }) {
            kept.append(glow)
        }
        labelled = Set(kept.map(\.id))
    }

    /// Places appear once you're zoomed in to a city; further out, the cities speak for them.
    private func updateShown(region: MKCoordinateRegion) {
        guard region.span.latitudeDelta < 0.6 else {
            shown = []
            return
        }
        let visible = dots.filter {
            abs($0.coordinate.latitude - region.center.latitude) <= region.span.latitudeDelta * 0.75
                && abs($0.coordinate.longitude - region.center.longitude) <= region.span.longitudeDelta * 0.75
        }
        shown = MapDot.thinned(visible, cell: max(region.span.latitudeDelta / 22, 0.001), limit: 200)
    }

    /// A whole country: just its extent with a little room round it, since the labels sit inside it.
    private static func region(fitting points: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        let lats = points.map(\.latitude), lons = points.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return nil }
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
                                  span: MKCoordinateSpan(latitudeDelta: min(max((maxLat - minLat) * 1.1, 0.08), 140),
                                                         longitudeDelta: min(max((maxLon - minLon) * 1.18, 0.08), 300)))
    }

    private static func region(around points: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        let lats = points.map(\.latitude), lons = points.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return nil }
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2 + (maxLat - minLat) * 0.08, longitude: (minLon + maxLon) / 2),
                                  // Extra room at the top for the labels above each city.
                                  span: MKCoordinateSpan(latitudeDelta: min(max((maxLat - minLat) * 1.45, 0.08), 140),
                                                         longitudeDelta: min(max((maxLon - minLon) * 1.25, 0.08), 300)))
    }
}
