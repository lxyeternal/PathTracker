import SwiftUI
import SwiftData

/// A province opened from the light-up map: where you went in it at night, how much of your
/// time it holds, its cities and sights, and every visit as runs of days, the same way a
/// country page reads.
struct ProvinceDetailView: View {
    let province: Province
    private var summaries = PlaceSummaries.shared
    @State private var stays: [Stay] = []
    @State private var stints: [CityStint] = []
    @State private var cities: [CitySummary] = []
    @State private var landmarks: [Stay] = []
    @State private var places = 0
    @State private var moved = false
    @State private var recentre = 0
    @State private var openedPlace: PlaceVisits?
    @State private var openedCity: CityRoute?
    @State private var roads: RoadsHere?

    init(province: Province) {
        self.province = province
        _roads = State(initialValue: RoadsHere.ready("province|\(province.id)"))
    }

    private var visit: LightUpInsights.Visit? { summaries.lightUp.provinces[province.id] }

    var body: some View {
        ScrollView {
            if let visit {
                VStack(alignment: .leading, spacing: 30) {
                    // No outline: the app draws no borders inside China, only where you went.
                    NightHero(title: province.name, subtitle: span, recentreLabel: "回到这个省份", moved: moved, onRecentre: { recentre += 1 }) {
                        CountryMap(code: "", stays: stays,
                                   onSelect: { openedPlace = PlaceVisits.around($0, in: stays) },
                                   onSelectCity: { openedCity = $0.city(among: cities) },
                                   moved: $moved, recentre: recentre)
                    } eyebrow: {
                        if let country {
                            Text(verbatim: country).foregroundStyle(TrackMap.light)
                        }
                    }
                    Group {
                        HStack(alignment: .top, spacing: 10) {
                            DetailFigure(text: "\(visit.days.count)", label: String(localized: "停留天数", bundle: .appLanguage))
                            DetailFigure(text: "\(visit.cities.count)", label: String(localized: "城市", bundle: .appLanguage))
                            DetailFigure(text: "\(places)", label: String(localized: "地点", bundle: .appLanguage))
                        }
                        .padding(.horizontal, 4)
                        .padding(.top, -8)

                        if let roads { RoadsRow(roads: roads) }
                        if !cities.isEmpty { NightCitiesRow(cities: cities) }
                        CitiesToGo(province: province)
                        if !landmarks.isEmpty { NightSightsRow(sights: landmarks) }
                        VStack(alignment: .leading, spacing: 14) { StintsByYear(stints: stints) }
                    }
                    .padding(.horizontal)
                }
                .padding(.bottom, 24)
            } else {
                ContentUnavailableView("还没点亮", systemImage: "lightbulb",
                                       description: Text("去过\(province.name)之后，这里会亮起来。"))
                    .padding(.top, 160)
            }
        }
        .nightDetailPage(title: province.name)
        .navigationDestination(item: $openedPlace) { PlaceVisitsView(place: $0) }
        .navigationDestination(item: $openedCity) { CityDetailView(route: $0) }
        .task(id: summaries.revision) { await load() }
    }

    private func load() async {
        let mine = summaries.stays { $0.provinceID == province.id }
        stays = mine
        // The cities as the rest of Places names them, most days first.
        let here = Set(summaries.marks.filter { $0.provinceID == province.id }.compactMap { mark in
            mark.city.map { "\(mark.countryCode ?? "")|\($0)" }
        })
        cities = summaries.world.cities.filter { here.contains("\($0.countryCode)|\($0.name)") }
        let told = await summaries.compute(among: mine) { stays -> (places: Int, sights: [PersistentIdentifier]) in
            var seen = Set<String>()
            let sights = stays.sorted { $0.arrival > $1.arrival }.filter { $0.isLandmark && seen.insert($0.displayName).inserted }
            return (Set(stays.map(\.displayName)).count, sights.map(\.persistentModelID))
        }
        guard !Task.isCancelled else { return }
        landmarks = (told?.sights ?? []).compactMap { summaries.stay($0) }
        places = told?.places ?? 0
        let runs = await summaries.grouped(mine).stints
        if !Task.isCancelled { stints = runs }
        let found = await RoadsHere.find(.province, id: "province|\(province.id)", name: province.name) { $0.provinceID == province.id }
        if !Task.isCancelled { withAnimation(roads == nil ? Theme.quick : nil) { roads = found } }
    }

    /// The country it is in, behind its flag.
    private var country: String? {
        guard let code = stays.first?.countryCode else { return nil }
        return "\(String.flag(for: code)) \(WorldInsights.countryName(code: code, fallback: stays.first?.country))"
    }

    private var span: String {
        guard let first = stays.map(\.arrival).min(), let last = stays.map({ max($0.departure ?? $0.arrival, $0.arrival) }).max() else { return "" }
        return NightSpan.text(from: first, to: last)
    }
}

/// Every visit as runs of days in one city. A short history is one list under year headings;
/// a long one is shown a year at a time, with the year's months at a glance on top (tap a
/// month to jump to it) and long months folded.
struct StintsByYear: View {
    let stints: [CityStint]
    /// Off on a city's own page: each row is then its dates.
    var showsCity = true
    @State private var year = 0
    @State private var opened: Set<String> = []

    /// Below this many, everything fits on one page without help.
    private static let short = 12
    /// Visits shown in a month before it folds.
    private static let perMonth = 4

    private var calendar: Calendar { .current }

    private var years: [(year: Int, stints: [CityStint])] {
        Dictionary(grouping: stints) { calendar.component(.year, from: $0.start) }
            .map { ($0.key, $0.value.sorted { $0.start > $1.start }) }
            .sorted { $0.year > $1.year }
    }

    var body: some View {
        let years = years
        if stints.count <= Self.short || years.count == 1 && years[0].stints.count <= Self.short {
            ForEach(years, id: \.year) { group in
                SectionHeader(title: LocalizedStringKey(String(group.year)), trailing: "\(group.stints.count) 次")
                list(group.stints)
            }
        } else {
            let current = years.first { $0.year == year } ?? years[0]
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "每一次到访", trailing: "\(stints.count) 次")
                FilterChips(options: years.map { .init(value: $0.year, title: String($0.year), count: $0.stints.count) },
                            selection: $year)
                ScrollViewReader { proxy in
                    VStack(alignment: .leading, spacing: 14) {
                        MonthStrip(year: current.year, stints: current.stints) { month in
                            withAnimation(Theme.quick) { proxy.scrollTo(anchor(current.year, month), anchor: .top) }
                        }
                        ForEach(months(current.stints), id: \.month) { group in
                            monthBlock(year: current.year, month: group.month, stints: group.stints)
                                .id(anchor(current.year, group.month))
                        }
                    }
                    .id(current.year)
                    .transition(.opacity)
                }
            }
            .animation(Theme.quick, value: year)
            .onAppear { if year == 0 { year = years[0].year } }
        }
    }

    private func anchor(_ year: Int, _ month: Int) -> String { "\(year)-\(month)" }

    private func months(_ stints: [CityStint]) -> [(month: Int, stints: [CityStint])] {
        Dictionary(grouping: stints) { calendar.component(.month, from: $0.start) }
            .map { ($0.key, $0.value) }
            .sorted { $0.month > $1.month }
    }

    private func monthBlock(year: Int, month: Int, stints: [CityStint]) -> some View {
        let key = anchor(year, month)
        let open = opened.contains(key) || stints.count <= Self.perMonth + 1
        let days = stints.reduce(0) { $0 + $1.days }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(monthTitle(year: year, month: month)).font(.headline)
                Spacer()
                Text("\(stints.count) 次 · \(days) 天").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 4)
            list(open ? stints : Array(stints.prefix(Self.perMonth)), more: open ? 0 : stints.count - Self.perMonth) {
                withAnimation(Theme.quick) { _ = opened.insert(key) }
            }
        }
    }

    private func monthTitle(year: Int, month: Int) -> String {
        let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? Date()
        return date.formatted(.dateTime.month(.wide).locale(appLocale))
    }

    private func list(_ stints: [CityStint], more: Int = 0, showMore: @escaping () -> Void = {}) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(stints) { stint in
                NavigationLink(value: stint) { CityStintRow(stint: stint, showsCity: showsCity) }.buttonStyle(.plain)
            }
            if more > 0 {
                Divider().padding(.leading, 84)
                Button(action: showMore) {
                    HStack {
                        Text("展开其余 \(more) 次").font(.subheadline.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Theme.brand)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
        .background(.background.secondary, in: .card)
    }
}

/// A year's twelve months as bars, taller for more days away; tap one to go to it.
private struct MonthStrip: View {
    let year: Int
    let stints: [CityStint]
    let select: (Int) -> Void
    @State private var grown = false

    var body: some View {
        let calendar = Calendar.current
        var days = [Int](repeating: 0, count: 12)
        for stint in stints { days[calendar.component(.month, from: stint.start) - 1] += stint.days }
        let most = max(days.max() ?? 1, 1)
        return HStack(alignment: .bottom, spacing: 5) {
            ForEach(0..<12, id: \.self) { index in
                Button { if days[index] > 0 { select(index + 1) } } label: {
                    VStack(spacing: 5) {
                        Capsule()
                            .fill(days[index] > 0 ? AnyShapeStyle(Theme.brand.gradient) : AnyShapeStyle(Color.secondary.opacity(0.15)))
                            .frame(height: days[index] > 0 ? max(8, 54 * CGFloat(days[index]) / CGFloat(most) * (grown ? 1 : 0.1)) : 4)
                        Text(verbatim: "\(index + 1)")
                            .font(.caption2.weight(days[index] > 0 ? .semibold : .regular))
                            .foregroundStyle(days[index] > 0 ? .primary : .tertiary)
                            .monospacedDigit()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(days[index] == 0)
                .accessibilityLabel(Text(verbatim: "\(index + 1)"))
                .accessibilityValue(Text("\(days[index]) 天"))
            }
        }
        .frame(height: 76)
        .padding(14)
        .background(.background.secondary, in: .tile)
        .onAppear { withAnimation(.spring(response: 0.6, dampingFraction: 0.8).delay(0.1)) { grown = true } }
        .onChange(of: year) {
            grown = false
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { grown = true }
        }
    }
}
