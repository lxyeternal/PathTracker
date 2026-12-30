import SwiftUI

struct ChinaCitiesRoute: Hashable {}

/// Every province of China with its cities by name: the ones reached lit, the rest waiting.
struct ChinaCitiesView: View {
    enum Filter: CaseIterable { case all, reached, waiting }

    @State private var filter = Filter.all
    @State private var search = ""
    private var summaries = PlaceSummaries.shared

    /// Beijing, Hong Kong and the other four that are one city each stand together at the top.
    private struct Block: Identifiable {
        /// Nil for those six.
        let province: Province?
        let cities: [ChinaCity]
        let reached: Int
        let total: Int
        var id: String { province?.id ?? "" }
    }

    private var blocks: [Block] {
        let visits = summaries.lightUp.chinaCities
        let query = search.trimmingCharacters(in: .whitespaces)
        func group(_ province: Province?, _ cities: [ChinaCity]) -> Block? {
            // The name of a province finds all of its cities.
            let whole = query.isEmpty || province.map { $0.matches(search: query) } ?? false
            let shown = cities.filter { city in
                (filter == .all || (visits[city.id] != nil) == (filter == .reached)) && (whole || city.matches(search: query))
            }
            guard !shown.isEmpty else { return nil }
            return Block(province: province, cities: shown, reached: cities.count { visits[$0.id] != nil }, total: cities.count)
        }
        let single = group(nil, ChinaCities.all.filter(\.isWholeProvince))
        return [single].compactMap { $0 } + ChinaCities.provinces.filter { !ChinaCities.whole.contains($0.id) }
            .compactMap { group($0, ChinaCities.cities(of: $0.id)) }
    }

    var body: some View {
        let blocks = blocks, light = summaries.lightUp
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26, pinnedViews: .sectionHeaders) {
                if search.isEmpty {
                    HStack(alignment: .top, spacing: 10) {
                        DetailFigure(text: "\(light.provinces.count) / \(ExploreProgress.chinaProvinces)", label: String(localized: "省份", bundle: .appLanguage))
                        DetailFigure(text: "\(light.chinaCities.count) / \(ExploreProgress.chinaCities)", label: String(localized: "城市", bundle: .appLanguage))
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 8)
                    .padding(.bottom, -14)
                }
                Section {
                    if blocks.isEmpty { nothing }
                    ForEach(blocks) { block in
                        VStack(alignment: .leading, spacing: 12) {
                            heading(block)
                            CityNamesFlow(cities: block.cities)
                        }
                    }
                } header: {
                    FilterChips(options: [.init(value: Filter.all, title: RouteSpan.all.title, count: nil),
                                          .init(value: .reached, title: String(localized: "去过", bundle: .appLanguage), count: nil),
                                          .init(value: .waiting, title: String(localized: "还没去过", bundle: .appLanguage), count: nil)],
                                selection: $filter)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.black)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .navigationTitle("省份和城市")
        .solidBarWhenScrolled()
        .navigationBarTitleDisplayMode(.inline)
        .background { FootprintNight.background }
        .environment(\.colorScheme, .dark)
        .searchable(text: $search, prompt: "搜索省份或城市")
    }

    @ViewBuilder private var nothing: some View {
        if search.isEmpty {
            ContentUnavailableView("还没点亮", systemImage: "lightbulb").padding(.top, 40)
        } else {
            ContentUnavailableView.search(text: search).padding(.top, 40)
        }
    }

    /// The province and how many of its cities have been reached; opens its page once somewhere in it has been.
    @ViewBuilder
    private func heading(_ block: Block) -> some View {
        let label = HStack(alignment: .firstTextBaseline, spacing: 6) {
            Group {
                if let province = block.province { Text(verbatim: province.name) } else { Text("直辖市和港澳") }
            }
            .font(.title3.bold())
            .foregroundStyle(block.reached > 0 ? .white : FootprintNight.secondary)
            Spacer(minLength: 8)
            Text(verbatim: "\(block.reached) / \(block.total)")
                .font(.subheadline).monospacedDigit()
                .foregroundStyle(FootprintNight.secondary)
            if block.province != nil, block.reached > 0 {
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(FootprintNight.tertiary)
            }
        }
        .padding(.horizontal, 4)
        .contentShape(.rect)
        if let province = block.province, block.reached > 0 {
            NavigationLink(value: province) { label }.buttonStyle(.plain)
        } else {
            label
        }
    }
}

extension ChinaCity {
    func matches(search query: String) -> Bool {
        [name, chineseName, englishName].contains { $0.localizedStandardContains(query) }
    }
}

extension Province {
    func matches(search query: String) -> Bool {
        [name, chineseName, englishName].contains { $0.localizedStandardContains(query) }
    }
}

/// Cities by name, one after another as in a sentence: lit ones open their page, a waiting one can be put in by hand
/// when it was reached before the app was there to see it.
struct CityNamesFlow: View {
    let cities: [ChinaCity]
    @State private var adding: ChinaCity?
    private var summaries = PlaceSummaries.shared

    init(cities: [ChinaCity]) { self.cities = cities }

    var body: some View {
        let visits = summaries.lightUp.chinaCities
        WrappingLayout(spacing: 18, lineSpacing: 0) {
            ForEach(cities) { city in
                if let visit = visits[city.id] {
                    link(to: city, visit) {
                        name(city).foregroundStyle(FootprintNight.glow)
                            .shadow(color: FootprintNight.glow.opacity(0.45), radius: 6)
                    }
                    .accessibilityHint(Text("去过"))
                } else {
                    Button { adding = city } label: { name(city).foregroundStyle(.white.opacity(0.42)) }
                        .accessibilityHint(Text("还没去过"))
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .sheet(item: $adding) { AddVisitSheet(query: $0.name) }
    }

    private func name(_ city: ChinaCity) -> some View {
        Text(verbatim: city.name)
            .font(.body.weight(.medium))
            .lineLimit(1)
            // Room for a fingertip above and below, without a gap to see between the lines.
            .padding(.vertical, 8)
            .contentShape(.rect)
    }

    /// The page of the city itself; for one known only by the towns in it, of the town most gone to.
    @ViewBuilder
    private func link(to city: ChinaCity, _ visit: LightUpInsights.Visit, @ViewBuilder label: () -> some View) -> some View {
        let province = Province.all.first { $0.id == city.provinceID }
        if !city.isWholeProvince, let name = visit.cities[city.name] == nil ? visit.topCities.first : city.name {
            NavigationLink(value: CityRoute(key: "\(province?.regionCode ?? "CN")|\(name)", name: name), label: label)
        } else if let province {
            NavigationLink(value: province, label: label)
        }
    }
}

/// On a province's page: the cities of it still to go to.
struct CitiesToGo: View {
    let province: Province
    private var summaries = PlaceSummaries.shared

    init(province: Province) { self.province = province }

    var body: some View {
        let visits = summaries.lightUp.chinaCities
        let left = ChinaCities.cities(of: province.id).filter { visits[$0.id] == nil }
        if !left.isEmpty, !ChinaCities.whole.contains(province.id) {
            VStack(alignment: .leading, spacing: 6) {
                NightHeader(title: "还没去过") { Text(verbatim: "\(left.count)") }
                CityNamesFlow(cities: left)
            }
        }
    }
}
