import SwiftUI
import SwiftData

struct CountryDetailView: View {
    let country: CountrySummary
    @Query private var stays: [Stay]
    @State private var selected: Stay?

    init(country: CountrySummary) {
        self.country = country
        let code = country.code
        _stays = Query(filter: #Predicate<Stay> { $0.countryCode == code }, sort: \Stay.arrival, order: .reverse)
    }

    @State private var cities: [(name: String, visits: Int, days: Int)] = []
    @State private var stints: [CityStint] = []

    /// Counted once per change, not on every redraw: a country can hold thousands of visits.
    /// Grouped by the names the stamps use, so "杭州市" and "Hangzhou" are one city.
    private func countCities() -> [(name: String, visits: Int, days: Int)] {
        let names = CityNames.canonical(for: stays)
        return Dictionary(grouping: stays.filter { $0.city != nil }, by: { CityNames.key($0).flatMap { names[$0] } ?? $0.city! })
            .map { name, stays in
                let days = Set(stays.flatMap { Calendar.current.days(in: DateInterval(start: $0.arrival, end: max($0.departure ?? Date(), $0.arrival))) })
                return (name, stays.count, days.count)
            }
            .sorted { $0.days > $1.days }
    }

    private var borderStamps: [Stamp] { PlaceSummaries.shared.stamps.passport(for: country.code) }

    /// Most days first, like the list it replaces.
    private var cityStamps: [Stamp] {
        let order = Dictionary(uniqueKeysWithValues: cities.enumerated().map { ($1.name, $0) })
        return PlaceSummaries.shared.stamps.cities(in: country.code).sorted { (order[$0.city ?? ""] ?? .max) < (order[$1.city ?? ""] ?? .max) }
    }

    private var landmarks: [Stay] {
        var names = Set<String>()
        return stays.filter { $0.isLandmark && names.insert($0.displayName).inserted }
    }

    var body: some View {
        content
            .task(id: stays.count) {
                cities = countCities()
                stints = CityStint.group(stays)
            }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                CountryMap(code: country.code, stays: stays, onSelect: { selected = $0 })
                    .frame(height: 320)
                    .clipShape(.rect(cornerRadius: 16, style: .continuous))

                MetricGrid {
                    MetricTile(title: "停留天数", value: "\(country.days.count)", symbol: "calendar", tint: .teal)
                    MetricTile(title: "城市", value: "\(cities.count)", symbol: "building.2.fill", tint: .indigo)
                    MetricTile(title: "首次到访", value: country.firstVisit.formatted(.dateTime.year().month().day().locale(appLocale)),
                               symbol: "airplane.arrival", tint: .blue)
                    MetricTile(title: "最近一次", value: country.lastVisit.formatted(.dateTime.year().month().day().locale(appLocale)),
                               symbol: "clock.fill", tint: .orange)
                }

                if !borderStamps.isEmpty {
                    SectionHeader(title: "护照上的印章", trailing: "\(borderStamps.filter { $0.kind == .entry }.count) 次入境")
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
                    .clipShape(.rect(cornerRadius: 14, style: .continuous))
                }

                if !cityStamps.isEmpty {
                    SectionHeader(title: "城市", trailing: "\(cityStamps.count) 枚城市章")
                    CityStampGrid(stamps: cityStamps) { stamp in
                        cities.first { $0.name == stamp.city }.map { String(localized: "\($0.days) 天", bundle: .appLanguage) }
                    }
                }

                if !landmarks.isEmpty {
                    SectionHeader(title: "景点")
                    VStack(spacing: 0) {
                        ForEach(landmarks) { stay in
                            Button { selected = stay } label: { PlaceRow(stay: stay) }.buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                    .background(.background.secondary, in: .rect(cornerRadius: 14, style: .continuous))
                }

                // Every visit, as runs of days in one city, year by year.
                StintsByYear(stints: stints)
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .navigationTitle("\(country.flag) \(country.name)")
        .navigationBarTitleDisplayMode(.large)
        .sheet(item: $selected) { StayDetailView(stay: $0) }
    }
}

enum PlacesList: Hashable { case frequent, landmarks }

/// Full lists behind the "全部" buttons, searchable.
struct PlacesListView: View {
    let list: PlacesList
    private var summaries = PlaceSummaries.shared
    @State private var search = ""
    @State private var selected: Stay?

    var body: some View {
        let insights = summaries.world
        Group {
            switch list {
            case .frequent:
                CardForm {
                    CardSection(inset: 16 + 44) {
                        ForEach(insights.frequentPlaces.filter { matches($0.representative) }) { place in
                            CardValueLink(value: PlaceAround(place.representative)) {
                                HStack(spacing: 14) {
                                    PlaceIcon(category: place.representative.category)
                                    VStack(alignment: .leading) {
                                        Text(place.representative.displayName).font(.body.weight(.semibold))
                                        Text("\(place.visits) 次 · 共 \(Format.duration(place.totalTime))")
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            case .landmarks:
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(insights.landmarks.filter(matches)) { stay in
                            NavigationLink(value: PlaceAround(stay)) { SightCard(stay: stay, width: nil) }
                                .buttonStyle(PressableStyle())
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 24)
                }
            }
        }
        .overlay {
            if !search.isEmpty && (list == .frequent ? insights.frequentPlaces.filter({ matches($0.representative) }).isEmpty
                                                     : insights.landmarks.filter(matches).isEmpty) {
                ContentUnavailableView.search(text: search)
            }
        }
        .searchable(text: $search, prompt: "搜索地点")
        .navigationTitle(list == .frequent ? "常去的地方" : "去过的景点")
        .sheet(item: $selected) { StayDetailView(stay: $0) }
    }

    private func matches(_ stay: Stay) -> Bool {
        search.isEmpty || stay.displayName.localizedStandardContains(search)
            || (stay.city?.localizedStandardContains(search) ?? false)
    }
}
