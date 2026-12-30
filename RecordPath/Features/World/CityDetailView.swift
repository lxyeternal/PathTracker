import SwiftUI
import SwiftData
import MapKit

/// A city opened from Places: the whole city at night with every place you went lit on it,
/// how much of your time it holds, its sights, the places you keep going back to, and each
/// time you were there.
struct CityDetailView: View {
    let route: CityRoute
    private var summaries = PlaceSummaries.shared
    @State private var stays: [Stay] = []
    @State private var places: [PlaceVisits] = []
    @State private var stints: [CityStint] = []
    @State private var days = 0
    @State private var loaded = false
    @State private var opened: PlaceVisits?
    /// A place been to once opens straight on that visit.
    @State private var openedVisit: Stay?
    @State private var roads: RoadsHere?
    @Environment(\.placeTagger) private var tagger
    /// Lights on the map: past this a city is a blot, not a picture.
    private static let lights = 80

    init(route: CityRoute) {
        self.route = route
    }

    private var sights: [PlaceVisits] { places.filter { $0.latest.isLandmark } }
    /// Places with names of their own. A spot known only by its city (most of what photos
    /// bring) stays lit on the map and in each visit below, not as a row named after the city.
    private var others: [PlaceVisits] { places.filter { !$0.latest.isLandmark && !Self.isOnlyTheCity($0, city: route.name) } }

    /// Named only after the city it is in ("成都", "成都市"), so a row would say nothing.
    static func isOnlyTheCity(_ place: PlaceVisits, city: String) -> Bool {
        func bare(_ name: String?) -> String? {
            guard let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
            return name.hasSuffix("市") && name.count > 2 ? String(name.dropLast()) : name
        }
        let name = bare(place.name)
        return [city, place.latest.city, place.latest.country].contains { bare($0) == name }
    }

    var body: some View {
        ScrollView {
            if loaded, !stays.isEmpty {
                VStack(alignment: .leading, spacing: 30) {
                    hero
                    Group {
                        figures
                        if let roads { RoadsRow(roads: roads) }
                        if !sights.isEmpty { sightsRow }
                        if !others.isEmpty { placesList }
                        VStack(alignment: .leading, spacing: 14) { StintsByYear(stints: stints, showsCity: false) }
                    }
                    .padding(.horizontal)
                }
                .padding(.bottom, 24)
            }
        }
        .nightDetailPage(title: route.name)
        .navigationDestination(item: $opened) { PlaceVisitsView(place: $0) }
        .sheet(item: $openedVisit) { StayDetailView(stay: $0) }
        .task(id: summaries.revision) { await load() }
        .task(id: route.key) {
            // Spots known only by the city get the street or place they were at.
            try? await Task.sleep(for: .milliseconds(600))
            while !loaded, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
            let unnamed = places.filter { Self.isOnlyTheCity($0, city: route.name) && !$0.latest.isLandmark }
            if !unnamed.isEmpty { await tagger?.nameSpots(unnamed.map(\.visits)) }
        }
    }

    private func load() async {
        let mine = summaries.stays { $0.city == route.name && route.key.hasPrefix("\($0.countryCode ?? "")|") }
        let grouped = await PlaceSummaries.shared.grouped(mine)
        let calendar = Calendar.current
        let counted = await PlaceSummaries.shared.compute(among: mine) { stays in
            Set(stays.flatMap { calendar.days(in: DateInterval(start: $0.arrival, end: max($0.departure ?? Date(), $0.arrival))) }).count
        }
        guard !Task.isCancelled else { return }
        stays = mine
        // Most visited first; among equals, the latest.
        places = grouped.places.sorted {
            $0.visits.count != $1.visits.count ? $0.visits.count > $1.visits.count : $0.latest.arrival > $1.latest.arrival
        }
        stints = grouped.stints
        days = counted ?? 0
        loaded = true
        guard let code = mine.first?.countryCode else { return }
        let id = "city|\(code)|\(route.name)"
        if roads == nil { roads = RoadsHere.ready(id) }
        let found = await RoadsHere.find(.city, id: id, name: route.name) { $0.city == route.name && $0.countryCode == code }
        if !Task.isCancelled { withAnimation(roads == nil ? Theme.quick : nil) { roads = found } }
    }

    // MARK: The city

    private var hero: some View {
        NightMapHero(stays: places.prefix(Self.lights).map(\.latest), title: route.name, subtitle: span,
                     recentreLabel: "回到这座城市",
                     onSelect: { stay in places.first { $0.visits.contains(stay) }.map(open) }) {
            if let country {
                Text(verbatim: country).foregroundStyle(TrackMap.light)
            }
        }
    }

    /// The country it is in, behind its flag.
    private var country: String? {
        guard let code = stays.first?.countryCode else { return nil }
        return "\(String.flag(for: code)) \(WorldInsights.countryName(code: code, fallback: stays.first?.country))"
    }

    /// From the first day there to the latest; one day when that is all there was.
    private var span: String {
        guard let first = stays.map(\.arrival).min(), let last = stays.map({ max($0.departure ?? $0.arrival, $0.arrival) }).max() else { return "" }
        if Calendar.current.isDate(first, inSameDayAs: last) {
            return first.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: appLocale))
        }
        return (first..<last).formatted(Date.IntervalFormatStyle(date: .abbreviated, time: .omitted, locale: appLocale))
    }

    private var figures: some View {
        HStack(alignment: .top, spacing: 10) {
            DetailFigure(text: "\(days)", label: String(localized: "停留天数", bundle: .appLanguage))
            DetailFigure(text: "\(places.count)", label: String(localized: "地点", bundle: .appLanguage))
            DetailFigure(text: "\(stays.count)", label: String(localized: "到访次数", bundle: .appLanguage))
        }
        .padding(.horizontal, 4)
        .padding(.top, -8)
    }

    // MARK: What is in it

    private var sightsRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            NightHeader(title: "景点") { Text(verbatim: "\(sights.count)") }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(sights) { place in
                        NavigationLink(value: place) { SightPoster(stay: place.latest, showsCity: false) }
                            .buttonStyle(PressableStyle())
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
    }

    /// Every place, one row each: no folding, and one visit opens on the visit itself.
    private var placesList: some View {
        let all = others
        return VStack(alignment: .leading, spacing: 6) {
            NightHeader(title: "去过的地方") { Text(verbatim: "\(all.count)") }
            LazyVStack(spacing: 0) {
                ForEach(Array(all.enumerated()), id: \.element.id) { index, place in
                    if index > 0 { FootprintNight.hairline.frame(height: 1).padding(.leading, 58) }
                    Button { open(place) } label: {
                        NightPlaceRow(stay: place.latest, name: place.name, detail: detail(place))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func open(_ place: PlaceVisits) {
        if place.visits.count == 1, !place.latest.isLandmark { openedVisit = place.latest } else { opened = place }
    }

    /// How often and how long for a place gone back to; the day for one seen once.
    private func detail(_ place: PlaceVisits) -> String {
        if place.visits.count > 1 {
            return String(localized: "\(place.visits.count) 次 · 共 \(Format.duration(place.totalTime))", bundle: .appLanguage)
        }
        return place.latest.arrival.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: appLocale))
    }
}

/// The top of a night page about somewhere: a dark map with the places lit on it, fading into
/// the page, and over its foot a line saying what this is, its name, and a line under it.
struct NightMapHero<Eyebrow: View>: View {
    let stays: [Stay]
    let title: String
    let subtitle: String
    let recentreLabel: LocalizedStringKey
    var onSelect: ((Stay) -> Void)?
    /// A button beside the title, such as one that switches to a photograph.
    var accessory: AnyView?
    @ViewBuilder var eyebrow: Eyebrow
    @State private var moved = false
    @State private var recentre = 0

    var body: some View {
        NightHero(title: title, subtitle: subtitle, recentreLabel: recentreLabel, moved: moved, onRecentre: { recentre += 1 },
                  accessory: accessory) {
            TrackMap(chunks: [], stays: stays, interactive: false,
                     mapStyle: .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll),
                     onSelectStay: onSelect, glow: true, twoFingers: true, moved: $moved, recentre: recentre)
        } eyebrow: {
            eyebrow
        }
    }
}

/// What every night page's top is made of, whatever map is under it: the map running up under
/// the clock and fading into the page, the words over its foot, and a way back once it has
/// been moved.
struct NightHero<MapView: View, Eyebrow: View>: View {
    let title: String
    let subtitle: String
    let recentreLabel: LocalizedStringKey
    let moved: Bool
    let onRecentre: () -> Void
    var accessory: AnyView?
    /// Set before the title on its line, such as a country's flag.
    var mark: String?
    /// How much of the map's foot the words cover, so it frames above them. A whole country
    /// may reach further down, where only its far edge lies under the fade.
    var footInset: CGFloat = 130
    @ViewBuilder var map: MapView
    @ViewBuilder var eyebrow: Eyebrow

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            map
                .safeAreaPadding(.top, 90)
                .safeAreaPadding(.bottom, footInset)
                .overlay(Color.black.opacity(0.2).allowsHitTesting(false))

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.9), location: 0.45),
                                       .init(color: .black, location: 0.7)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 200)
            }
            .allowsHitTesting(false)

            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    eyebrow.font(.subheadline.weight(.semibold))
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        if let mark { Text(verbatim: mark).font(.system(size: 32)).accessibilityHidden(true) }
                        Text(verbatim: title)
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                    }
                    if !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.subheadline)
                            .foregroundStyle(FootprintNight.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                if let accessory { accessory }
                if moved {
                    Button(action: onRecentre) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel(Text(recentreLabel))
                }
            }
            .padding(.horizontal, 20)
        }
        .frame(height: 440)
        .clipped()
        .animation(Theme.quick, value: moved)
    }
}

/// Sights side by side as pictures, each opening the place.
struct NightSightsRow: View {
    let sights: [Stay]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NightHeader(title: "景点") { Text(verbatim: "\(sights.count)") }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(sights) { stay in
                        NavigationLink(value: PlaceAround(stay)) { SightPoster(stay: stay) }
                            .buttonStyle(PressableStyle())
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
    }
}

/// Cities side by side as small night maps, each opening the city.
struct NightCitiesRow: View {
    let cities: [CitySummary]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NightHeader(title: "城市") { Text(verbatim: "\(cities.count)") }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(cities) { city in
                        NavigationLink(value: CityRoute(key: city.key, name: city.name)) { CityCard(city: city) }
                            .buttonStyle(PressableStyle())
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
    }
}

/// A place in a list on the night: its picture or mark, its name, one line about it.
struct NightPlaceRow: View {
    let stay: Stay
    let name: String
    let detail: String

    var body: some View {
        HStack(spacing: 14) {
            PlaceThumb(stay: stay, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).font(.body.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                Text(verbatim: detail).font(.subheadline).foregroundStyle(FootprintNight.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(FootprintNight.tertiary)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 10)
        .contentShape(.rect)
    }
}

extension View {
    /// A page pushed from Places that opens on a picture: the night for its ground, the picture
    /// running up under the clock, its name on the picture and not in the bar, and whatever
    /// scrolls up there fading out. Once the name on the picture has scrolled away, it fades
    /// into the bar, so a page read further down still says what it is.
    func nightDetailPage(title: String, nameScrollsAway after: CGFloat = 330) -> some View {
        modifier(NightDetailPage(title: title, after: after))
    }
}

private struct NightDetailPage: ViewModifier {
    let title: String
    /// How far the page scrolls before the name on the picture is gone under the bar.
    let after: CGFloat
    @State private var named = false

    func body(content: Content) -> some View {
        content
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > after } action: { _, past in
                named = past
            }
            .ignoresSafeArea(.container, edges: .top)
            .background { FootprintNight.background }
            .overlay(alignment: .top) {
                // With the name in the bar, the shade under it goes solid, so nothing scrolling
                // past shows through the name.
                LinearGradient(stops: [.init(color: .black, location: 0),
                                       .init(color: .black.opacity(named ? 1 : 0.85), location: named ? 0.7 : 0.45),
                                       .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: named ? 150 : 130)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
                    .animation(Theme.quick, value: named)
            }
            .environment(\.colorScheme, .dark)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(verbatim: title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .opacity(named ? 1 : 0)
                        .animation(Theme.quick, value: named)
                        .accessibilityHidden(!named)
                }
            }
    }
}
