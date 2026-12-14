import SwiftUI
import SwiftData
import MapKit

struct WorldView: View {
    @Binding var showingSettings: Bool
    private var summaries = PlaceSummaries.shared
    @Environment(\.placeTagger) private var tagger
    private var stays: [Stay] { summaries.stays }
    private var insights: WorldInsights { summaries.world }
    /// The figures under the globe are the whole world's, or China's.
    @AppStorage("footprint.scope") private var scope = ExploreProgress.Scope.world
    /// Only people from China get the switch to China; for everyone else the page is the world.
    private var showsChina: Bool { ExploreProgress.showsChina(home: summaries.stamps.home) }
    private var shownScope: ExploreProgress.Scope { showsChina ? scope : .world }
    @State private var travelled: [ExploreProgress.Scope: Double] = [:]
    private var progress: ExploreProgress {
        let total = Continent.all.reduce(0) { $0 + $1.regions.count }
        if let year = lookBack, let world = yearly[year], let end = Self.end(of: year) {
            return ExploreProgress(scope: shownScope, world: world, provinces: summaries.stamps.provinces.count { $0.date < end },
                                   countryTotal: total, distance: yearlyTravelled[year]?[shownScope] ?? 0)
        }
        return ExploreProgress(scope: shownScope, world: insights, provinces: summaries.stamps.provinces.count,
                               countryTotal: total, distance: travelled[shownScope] ?? 0)
    }
    /// Looking back at the end of a year on the globe and its figures; nil is now.
    @State private var lookBack: Int?
    @State private var globeYears = GlobeYears.empty
    /// The figures as they stood at the end of each year looked back over.
    @State private var yearly: [Int: WorldInsights] = [:]
    @State private var yearlyTravelled: [Int: [ExploreProgress.Scope: Double]] = [:]
    @State private var openedCity: CityRoute?

    private static func end(of year: Int) -> Date? {
        Calendar.current.date(from: DateComponents(year: year + 1, month: 1, day: 1))
    }
    @State private var importingPhotos = false
    @State private var selectedStay: Stay?
    @State private var showingMap = false
    @State private var search = ""
    /// Search opens from its button in the top bar; it isn't hidden above the globe.
    @State private var searching = false
    /// The sights shown: "" for all, "mustSee", or a country's code.
    @State private var sightFilter = ""
    @Namespace private var namespace

    var body: some View {
        NavigationStack {
            ScrollView {
                // Edge to edge, outside the page's margins: the globe isn't in a box, it's in the sky.
                if !stays.isEmpty, search.isEmpty { globe }
                // Lazy: sections further down are built when they come into view, so the tab
                // opens at once however many places there are.
                LazyVStack(alignment: .leading, spacing: 34) {
                    if stays.isEmpty {
                        ContentUnavailableView("足迹会在这里出现",
                                               systemImage: "globe.asia.australia",
                                               description: Text("去过的国家、城市和景点会被自动整理出来。"))
                            .padding(.top, 60)
                        PhotoImportCard { importingPhotos = true }
                    } else if !search.isEmpty {
                        PlaceSearchResults(query: search, stays: stays, countries: insights.countries)
                    } else {
                        // The globe, the figures and the flags are one picture: the world at
                        // night with what you've seen of it written across the sky.
                        VStack(spacing: 18) {
                            FootprintFigures(scope: Binding(get: { shownScope }, set: { scope = $0 }), progress: progress,
                                             showsScopes: showsChina) { places }
                                .padding(.top, 4)
                                .animation(Theme.quick, value: progress)
                                .task(id: stays.count) {
                                    await RouteAtlas.shared.load()
                                    travelled = ExploreProgress.distances(lines: RouteAtlas.shared.lines, stays: stays)
                                }
                                .task(id: globeYears) { await lookBackFigures() }
                        }
                        FootprintCollections(book: summaries.stamps)
                        if !insights.cities.isEmpty { cities }
                        GalleryPreview()
                        if !insights.frequentPlaces.isEmpty { frequentPlaces }
                        if !insights.landmarks.isEmpty { landmarks }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
                // The whole page is the night sky the globe hangs in.
                .environment(\.colorScheme, .dark)
            }
            .background { FootprintNight.background }
            // Pulling the globe down past the top of the page opens it full screen.
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, pulled in
                if pulled < -110, !showingMap, !stays.isEmpty, search.isEmpty, !searching {
                    showingMap = true
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: showingMap) { _, open in open }
            .scrollIndicators(.hidden)
            .navigationTitle("足迹")
            .navigationBarTitleDisplayMode(.inline)
            // A bar the colour of the sky, so the title reads white and nothing shows its edge.
            .toolbarBackground(Color.black, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .modifier(FootprintSearch(text: $search, active: $searching))
            .navigationDestination(for: PlaceVisits.self) { PlaceVisitsView(place: $0) }
            .navigationDestination(for: PlaceAround.self) { route in
                if let stay = summaries.stay(route.id) {
                    PlaceVisitsView(place: PlaceVisits.around(stay, in: summaries.stays))
                }
            }
            .toolbar {
                // The title is drawn on the page itself; the bar only holds the buttons.
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("搜索", systemImage: "magnifyingglass") { searching = true }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    ProfileToolbarButton(showingSettings: $showingSettings)
                }
            }
            .navigationDestination(for: CountrySummary.self) { country in
                CountryDetailView(country: country)
            }
            .navigationDestination(for: CountriesRoute.self) { CountriesListView(route: $0) }
            .navigationDestination(for: CityRoute.self) { CityDetailView(route: $0) }
            .navigationDestination(item: $openedCity) { CityDetailView(route: $0) }
            // Leaving the page brings the globe back to now.
            .onDisappear { lookBack = nil }
            .navigationDestination(for: PlacesList.self) { list in
                PlacesListView(list: list)
            }
            .navigationDestination(for: StampBookRoute.self) { route in
                StampBookView(opening: route.opening)
            }
            .navigationDestination(for: VisaWalletRoute.self) { _ in VisaWalletView() }
            .navigationDestination(for: GalleryRoute.self) { _ in GalleryView() }
            .navigationDestination(for: MustSeeRoute.self) { MustSeeView(list: $0.list) }
            .navigationDestination(for: BlindBoxRoute.self) { _ in BlindBoxView() }
            .navigationDestination(for: Province.self) { ProvinceDetailView(province: $0) }
            .navigationDestination(for: CityStint.self) { CityStintView(stint: $0) }
            .navigationDestination(for: DayRoute.self) { DayPage(day: $0.day) }
            .navigationDestination(for: MustSeeFromPlaceRoute.self) { route in
                if let place = (MustSee.china + MustSee.world).first(where: { $0.id == route.id }) { MustSeePlaceView(place: place) }
            }
            .sheet(isPresented: $importingPhotos) { PhotoImportSheet() }
            .sheet(item: $selectedStay) { StayDetailView(stay: $0) }
            .task(id: insights.frequentPlaces.map(\.id)) {
                tagger?.nameFrequentPlaces(insights.frequentPlaces.map(\.representative))
            }
            .fullScreenCover(isPresented: $showingMap) {
                FootprintExplorer(countries: insights.countries, cities: insights.cities, dots: summaries.dots,
                                  home: insights.frequentPlaces.first?.representative.coordinate)
                    .navigationTransition(.zoom(sourceID: "world", in: namespace))
            }
        }
    }

    private var globe: some View {
        VStack(spacing: 0) {
            FootprintGlobe(dots: summaries.dots,
                           home: insights.frequentPlaces.first?.representative.coordinate,
                           cities: insights.cities,
                           china: shownScope == .china,
                           year: lookBack,
                           onYears: { globeYears = $0 },
                           onOpenMap: { showingMap = true },
                           onOpenCity: { openedCity = $0 })
                .frame(height: 290)
                .frame(maxWidth: .infinity)
                // The page's title is written in the sky above the Earth.
                .overlay(alignment: .topLeading) {
                    Text("足迹")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.leading, 20)
                        .accessibilityAddTraits(.isHeader)
                        .allowsHitTesting(false)
                }
                .matchedTransitionSource(id: "world", in: namespace)
            if globeYears.spansYears {
                GlobeYearScrubber(years: globeYears.years, year: $lookBack)
                    .padding(.top, 2)
            }
        }
    }

    /// The figures at the end of every year but this one, worked out once so dragging through
    /// the years doesn't wait on them.
    private func lookBackFigures() async {
        let years = globeYears.years.dropLast()
        guard !years.isEmpty else { yearly = [:]; yearlyTravelled = [:]; return }
        var computed: [Int: WorldInsights] = [:]
        for year in years.reversed() {
            guard let end = Self.end(of: year) else { continue }
            computed[year] = WorldInsights(stays: stays, until: end)
            await Task.yield()
            if Task.isCancelled { return }
        }
        yearly = computed
        await RouteAtlas.shared.load()
        yearlyTravelled = ExploreProgress.distances(lines: RouteAtlas.shared.lines, stays: stays, years: Array(years))
    }

    /// The places you stayed longest in, one round coin each in a row that fits the screen:
    /// countries by their flags, or in China its provinces by their seals. The last circle says
    /// how many more there are and opens them all.
    @ViewBuilder private var places: some View {
        if shownScope == .china {
            let visits = summaries.lightUp.provinces
            // Looking back, only the provinces stamped by then.
            let reached = lookBack.flatMap(Self.end).map { end in
                Set(summaries.stamps.provinces.filter { $0.date < end }.compactMap(\.provinceID))
            }
            let provinces = Province.all.filter { visits[$0.id] != nil && reached?.contains($0.id) != false }
                .sorted { (visits[$0.id]?.days.count ?? 0) > (visits[$1.id]?.days.count ?? 0) }
            coinRow(provinces, all: StampBookRoute(opening: .provinces)) { province in
                NavigationLink(value: province) { ProvinceCoin(province: province) }
            }
        } else {
            coinRow(lookBack.flatMap { yearly[$0]?.countries } ?? insights.countries, all: CountriesRoute(continent: "")) { country in
                NavigationLink(value: country) { CountryCoin(country: country) }
            }
        }
    }

    private func coinRow<Item: Identifiable, Coin: View>(_ all: [Item], all route: some Hashable,
                                                          @ViewBuilder coin: @escaping (Item) -> Coin) -> some View {
        let shown = Array(all.prefix(Self.flagsShown))
        let more = all.count - shown.count
        // A full row runs edge to edge; a short one keeps to the left.
        let full = shown.count == Self.flagsShown
        return HStack(spacing: full ? 0 : 10) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                if index > 0, full { Spacer(minLength: 4) }
                coin(item).buttonStyle(PressableStyle())
            }
            if full { Spacer(minLength: 4) }
            NavigationLink(value: route) {
                Group {
                    if more > 0 {
                        Text(verbatim: "+\(more)")
                            .font(.footnote.weight(.semibold)).monospacedDigit()
                    } else {
                        Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                    }
                }
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 38, height: 38)
                .background(Circle().fill(.white.opacity(0.06)).overlay(Circle().strokeBorder(FootprintNight.hairline, lineWidth: 0.5)))
                .padding(2)
                .accessibilityLabel("全部")
            }
            .buttonStyle(PressableStyle())
            if !full { Spacer(minLength: 0) }
        }
        .padding(.horizontal, 4)
        .animation(Theme.quick, value: shownScope)
    }

    private static let flagsShown = 6

    /// Cities as small night maps, most days first.
    private var cities: some View {
        VStack(alignment: .leading, spacing: 12) {
            NightHeader(title: "城市") { EmptyView() }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(insights.cities.prefix(30)) { city in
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

    private var frequentPlaces: some View {
        VStack(alignment: .leading, spacing: 10) {
            NightHeader(title: "常去的地方") {
                NavigationLink(value: PlacesList.frequent) {
                    HStack(spacing: 3) {
                        Text("全部")
                        Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                    }
                }
            }
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(insights.frequentPlaces) { place in
                        NavigationLink(value: PlaceAround(place.representative)) {
                            FrequentPlaceCard(place: place)
                        }
                        .buttonStyle(PressableStyle())
                        .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                            content.scaleEffect(phase.isIdentity ? 1 : 0.94).opacity(phase.isIdentity ? 1 : 0.8)
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
    }

    /// What the sights can be narrowed to: the places worth a lifetime, then each country
    /// with sights in it, most first. Only offered when there's a choice to make.
    private var sightFilters: [(id: String, title: String)] {
        let sights = insights.landmarks
        var options: [(String, String)] = []
        if sights.contains(where: { MustSee.place(for: $0) != nil }) {
            options.append(("mustSee", String(localized: "此生必去", bundle: .appLanguage)))
        }
        let byCountry = Dictionary(grouping: sights.compactMap(\.countryCode), by: { $0 }).mapValues(\.count)
        if byCountry.count > 1 {
            for code in byCountry.keys.sorted(by: { byCountry[$0]! > byCountry[$1]! }) {
                options.append((code, "\(String.flag(for: code)) \(WorldInsights.countryName(code: code, fallback: nil))"))
            }
        }
        return options.isEmpty ? [] : [("", String(localized: "route.span.all", defaultValue: "全部", bundle: .appLanguage))] + options
    }

    private var filteredSights: [Stay] {
        switch sightFilter {
        case "": insights.landmarks
        case "mustSee": insights.landmarks.filter { MustSee.place(for: $0) != nil }
        case let code: insights.landmarks.filter { $0.countryCode == code }
        }
    }

    private var landmarks: some View {
        let filters = sightFilters
        return VStack(alignment: .leading, spacing: 12) {
            NightHeader(title: "景点") {
                NavigationLink(value: PlacesList.landmarks) {
                    HStack(spacing: 3) {
                        Text("全部")
                        Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                    }
                }
            }
            if filters.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 20) {
                        ForEach(filters, id: \.id) { option in
                            Button {
                                withAnimation(Theme.quick) { sightFilter = option.id }
                            } label: {
                                // Words, the one chosen lit and underlined in gold: a quiet
                                // choice that leaves the pictures below to speak.
                                let on = sightFilter == option.id
                                Text(verbatim: option.title)
                                    .font(.subheadline.weight(on ? .semibold : .regular))
                                    .foregroundStyle(on ? Color.white : FootprintNight.secondary)
                                    .padding(.vertical, 6)
                                    .overlay(alignment: .bottom) {
                                        Capsule().fill(FootprintNight.glow)
                                            .frame(height: 2)
                                            .opacity(on ? 1 : 0)
                                    }
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .sensoryFeedback(.selection, trigger: sightFilter)
            }
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(filteredSights.prefix(20)) { stay in
                        NavigationLink(value: PlaceAround(stay)) { SightPoster(stay: stay) }
                            .buttonStyle(PressableStyle())
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content.scaleEffect(phase.isIdentity ? 1 : 0.94).opacity(phase.isIdentity ? 1 : 0.8)
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
            .id(sightFilter)
        }
    }
}

/// A place you keep going back to, drawn like the cities above it: its map or photo to the
/// edges, its mark lifted clear of the words across the bottom.
struct FrequentPlaceCard: View {
    let place: FrequentPlace

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            PlacePicture(stay: place.representative, markOffset: -40)
                .environment(\.colorScheme, .dark)
            LinearGradient(colors: [.clear, .black.opacity(0.35), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                // A long name takes a second line rather than losing its end.
                Text(place.representative.displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text("\(place.visits) 次 · \(Format.duration(place.totalTime))")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            // Above the map's own attribution in the corner.
            .padding(.bottom, 34)
        }
        .frame(width: 150, height: 150)
        .clipShape(.tile)
        .contentShape(.tile)
    }
}

struct PlaceRow: View {
    let stay: Stay
    /// Within a day's list, show the time range instead of the date.
    var timeOnly = false

    var body: some View {
        HStack(spacing: 14) {
            PlaceThumb(stay: stay)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(stay.displayName).font(.body.weight(.semibold)).lineLimit(1)
                    if MustSee.place(for: stay) != nil { MustSeeTag(compact: true) }
                }
                Text([stay.city, timeOnly ? timeRange : stay.arrival.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: appLocale))].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(.rect)
    }

    private var timeRange: String {
        let zone = stay.localTimeZone
        let end = stay.departure.map { Format.time($0, in: zone) } ?? String(localized: "现在", bundle: .appLanguage)
        return "\(Format.time(stay.arrival, in: zone)) – \(end)"
    }
}

/// One dot per place visited (merged when close together) and flags per country.
struct WorldMap: View {
    let dots: [MapDot]
    var interactive = true
    /// Opens on where the person has been lately rather than on everywhere at once.
    var focused = false
    var onSelect: ((Stay) -> Void)?

    @State private var position: MapCameraPosition = .automatic
    @State private var region: MKCoordinateRegion?
    @State private var shown: [MapDot]

    init(dots: [MapDot], interactive: Bool = true, focused: Bool = false, onSelect: ((Stay) -> Void)? = nil) {
        self.dots = dots
        self.interactive = interactive
        self.focused = focused
        self.onSelect = onSelect
        let framed = focused ? MapDot.focus(dots) : dots
        _shown = State(initialValue: Self.overview(framed))
        // Framed once from the places themselves. An automatic camera re-frames whenever the
        // dots change, and the dots change when the camera moves: the two would chase each other.
        _position = State(initialValue: Self.framing(framed))
    }

    var body: some View {
        Map(position: $position, interactionModes: interactive ? .all : []) {
            ForEach(shown) { dot in
                Annotation("", coordinate: dot.coordinate, anchor: .center) {
                    Button { if let stay = PlaceSummaries.shared.stay(dot.id) { onSelect?(stay) } } label: {
                        Circle()
                            .fill(dot.isLandmark ? Color.yellow : Theme.brand)
                            .frame(width: interactive ? 14 : 10, height: interactive ? 14 : 10)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .disabled(onSelect == nil)
                    .accessibilityHidden(onSelect == nil)
                    .accessibilityLabel(onSelect == nil ? "" : PlaceSummaries.shared.stay(dot.id)?.displayName ?? "")
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
        .onMapCameraChange(frequency: .onEnd) { context in
            guard interactive else { return }
            region = context.region
            updateShown()
        }
        .onChange(of: dots.count) {
            region = nil
            updateShown()
            position = Self.framing(focused ? MapDot.focus(dots) : dots)
        }
    }

    /// A few hundred dots at most: the ones in view, spread out at a spacing that suits the
    /// zoom. Thousands of annotations at once make the map crawl.
    private static func framing(_ dots: [MapDot]) -> MapCameraPosition {
        let lats = dots.map(\.coordinate.latitude)
        guard let minLat = lats.min(), let maxLat = lats.max() else { return .automatic }
        // Longitudes wrap: San Francisco and Tokyo are close across the Pacific. The places
        // fill the circle except for its widest empty stretch.
        let lons = Set(dots.map { ($0.coordinate.longitude * 10).rounded() / 10 }).sorted()
        var widest = lons.first! + 360 - lons.last!, west = lons.first!
        for (a, b) in zip(lons, lons.dropFirst()) where b - a > widest {
            widest = b - a
            west = b
        }
        let lonSpan = 360 - widest
        var centerLon = west + lonSpan / 2
        if centerLon > 180 { centerLon -= 360 }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: centerLon)
        let span = MKCoordinateSpan(latitudeDelta: min(max((maxLat - minLat) * 1.4, 0.02), 150),
                                    longitudeDelta: min(max(lonSpan * 1.4, 0.02), 340))
        return .region(MKCoordinateRegion(center: center, span: span))
    }

    /// Spaced to the area the places cover: a city's worth of dots doesn't become a blot.
    private static func overview(_ dots: [MapDot]) -> [MapDot] {
        let lats = dots.map(\.coordinate.latitude), lons = dots.map(\.coordinate.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return [] }
        let span = max(maxLat - minLat, maxLon - minLon)
        return MapDot.thinned(dots, cell: max(span / 18, 0.002), limit: 150)
    }

    private func updateShown() {
        guard let region else {
            shown = Self.overview(focused ? MapDot.focus(dots) : dots)
            return
        }
        let span = region.span
        let visible = dots.filter {
            abs($0.coordinate.latitude - region.center.latitude) <= span.latitudeDelta * 0.75
                && abs(($0.coordinate.longitude - region.center.longitude).remainder(dividingBy: 360)) <= span.longitudeDelta * 0.75
        }
        shown = MapDot.thinned(visible, cell: max(span.latitudeDelta / 22, 0.002), limit: 200)
    }
}

/// The search field is there only while searching: pulling the page down opens the globe, not a hidden field.
private struct FootprintSearch: ViewModifier {
    @Binding var text: String
    @Binding var active: Bool

    func body(content: Content) -> some View {
        if active {
            content.searchable(text: $text, isPresented: $active,
                               placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索地点、城市或国家")
                .onChange(of: active) { _, open in if !open { text = "" } }
        } else {
            content
        }
    }
}
