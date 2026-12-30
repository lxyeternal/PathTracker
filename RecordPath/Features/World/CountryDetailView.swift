import SwiftUI
import SwiftData

/// A country opened from Places: the country at night with each city you went to lit on it,
/// how much of your time it holds, its cities and sights, the stamps in your passport, and
/// every visit.
struct CountryDetailView: View {
    let country: CountrySummary
    private var summaries = PlaceSummaries.shared
    /// Every stay there, newest first, and the sights among them.
    @State private var stays: [Stay] = []
    @State private var landmarks: [Stay] = []
    @State private var stints: [CityStint] = []
    @State private var places = 0
    @State private var moved = false
    @State private var recentre = 0
    @State private var openedPlace: PlaceVisits?
    @State private var openedCity: CityRoute?
    @State private var roads: RoadsHere?

    init(country: CountrySummary) {
        self.country = country
        _roads = State(initialValue: RoadsHere.ready("country|\(country.code)"))
    }

    /// Most days first.
    private var cities: [CitySummary] { summaries.world.cities.filter { $0.countryCode == country.code } }

    private var borderStamps: [Stamp] { summaries.stamps.passport(for: country.code) }

    var body: some View {
        let cities = cities
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                NightHero(title: country.name, subtitle: NightSpan.text(from: country.firstVisit, to: country.lastVisit),
                          recentreLabel: "回到这个国家", moved: moved, onRecentre: { recentre += 1 }, mark: country.flag, footInset: 70) {
                    CountryMap(code: country.code, stays: stays,
                               onSelect: { openedPlace = PlaceVisits.around($0, in: stays) },
                               onSelectCity: { openedCity = $0.city(among: cities) },
                               moved: $moved, recentre: recentre)
                } eyebrow: {
                    EmptyView()
                }
                Group {
                    HStack(alignment: .top, spacing: 10) {
                        DetailFigure(text: "\(country.days.count)", label: String(localized: "停留天数", bundle: .appLanguage))
                        DetailFigure(text: "\(cities.count)", label: String(localized: "城市", bundle: .appLanguage))
                        DetailFigure(text: "\(places)", label: String(localized: "地点", bundle: .appLanguage))
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, -8)

                    if let roads { RoadsRow(roads: roads) }
                    if !cities.isEmpty { NightCitiesRow(cities: cities) }
                    if !landmarks.isEmpty { NightSightsRow(sights: landmarks) }
                    if !borderStamps.isEmpty { passport }

                    // Every visit, as runs of days in one city, year by year.
                    VStack(alignment: .leading, spacing: 14) { StintsByYear(stints: stints) }
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 24)
        }
        .nightDetailPage(title: country.name)
        .navigationDestination(item: $openedPlace) { PlaceVisitsView(place: $0) }
        .navigationDestination(item: $openedCity) { CityDetailView(route: $0) }
        .task(id: summaries.revision) { await load() }
    }

    private func load() async {
        let mine = summaries.stays { $0.countryCode == country.code }
        stays = mine
        let told = await summaries.compute(among: mine) { stays -> (places: Int, sights: [PersistentIdentifier]) in
            var names = Set<String>()
            let sights = stays.filter { $0.isLandmark && names.insert($0.displayName).inserted }.map(\.persistentModelID)
            return (Set(stays.map(\.displayName)).count, sights)
        }
        guard !Task.isCancelled else { return }
        landmarks = (told?.sights ?? []).compactMap { summaries.stay($0) }
        places = told?.places ?? 0
        let runs = await summaries.grouped(mine).stints
        if !Task.isCancelled { stints = runs }
        let found = await RoadsHere.find(.country, id: "country|\(country.code)", name: country.name) { $0.countryCode == country.code }
        if !Task.isCancelled { withAnimation(roads == nil ? Theme.quick : nil) { roads = found } }
    }

    /// The stamps this country put in the passport, on the passport's own paper.
    private var passport: some View {
        VStack(alignment: .leading, spacing: 12) {
            NightHeader(title: "护照上的印章") { Text("\(borderStamps.filter { $0.kind == .entry }.count) 次入境") }
            ScrollView(.horizontal) {
                // Lazy: someone who crosses a border every week has hundreds of these.
                LazyHStack(spacing: 4) {
                    ForEach(borderStamps.reversed()) { stamp in
                        StampArt(stamp: stamp)
                            .frame(width: 128, height: 104)
                            .stampIn(stamp, delay: 0.2)
                            .padding(.vertical, 14)
                    }
                }
                .padding(.horizontal, 12)
            }
            .scrollIndicators(.hidden)
            .background { StampPaper(style: .passport) }
            .clipShape(.card)
            .environment(\.colorScheme, .light)
        }
    }
}

/// The days a place was in your life, first to latest; one day when that is all there was.
enum NightSpan {
    static func text(from first: Date, to last: Date) -> String {
        guard first <= last else { return "" }
        if Calendar.current.isDate(first, inSameDayAs: last) {
            return first.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: appLocale))
        }
        return (first..<last).formatted(Date.IntervalFormatStyle(date: .abbreviated, time: .omitted, locale: appLocale))
    }
}

enum PlacesList: Hashable { case frequent, landmarks }

/// Full lists behind the "全部" buttons, searchable.
struct PlacesListView: View {
    let list: PlacesList
    private var summaries = PlaceSummaries.shared
    @State private var search = ""
    @State private var selected: Stay?
    @State private var filter = SightFilter.all

    var body: some View {
        let insights = summaries.world
        let sights = list == .landmarks ? filter.narrowing(insights.landmarks).filter(matches) : []
        Group {
            switch list {
            case .frequent:
                ScrollView {
                    let places = insights.frequentPlaces.filter { matches($0.representative) }
                    LazyVStack(spacing: 0) {
                        ForEach(Array(places.enumerated()), id: \.element.id) { index, place in
                            if index > 0 { FootprintNight.hairline.frame(height: 1).padding(.leading, 58) }
                            NavigationLink(value: PlaceAround(place.representative)) {
                                NightPlaceRow(stay: place.representative, name: place.representative.displayName,
                                              detail: [place.representative.city,
                                                       String(localized: "\(place.visits) 次 · 共 \(Format.duration(place.totalTime))", bundle: .appLanguage)]
                                                  .compactMap { $0 }.joined(separator: " · "))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 24)
                }
            case .landmarks:
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(sights) { stay in
                            NavigationLink(value: PlaceAround(stay)) { SightCard(stay: stay, width: nil) }
                                .buttonStyle(PressableStyle())
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 24)
                }
                // From the top again for each choice, however far down the last one was.
                .id(filter)
                .safeAreaBar(edge: .top) {
                    let options = SightFilter.options(insights.landmarks)
                    if options.count > 1 {
                        SightFilterBar(options: options, selection: $filter, showsCounts: true)
                            .padding(.horizontal)
                            .padding(.bottom, 8)
                    }
                }
            }
        }
        .overlay {
            if !search.isEmpty && (list == .frequent ? insights.frequentPlaces.filter({ matches($0.representative) }).isEmpty
                                                     : sights.isEmpty) {
                ContentUnavailableView.search(text: search)
            }
        }
        .searchable(text: $search, prompt: "搜索地点")
        .navigationTitle(list == .frequent ? "常去的地方" : "去过的景点")
        .navigationBarTitleDisplayMode(.inline)
        .solidBarWhenScrolled()
        .background { FootprintNight.background }
        .environment(\.colorScheme, .dark)
        .sheet(item: $selected) { StayDetailView(stay: $0) }
    }

    private func matches(_ stay: Stay) -> Bool {
        search.isEmpty || stay.displayName.localizedStandardContains(search)
            || (stay.city?.localizedStandardContains(search) ?? false)
    }
}
