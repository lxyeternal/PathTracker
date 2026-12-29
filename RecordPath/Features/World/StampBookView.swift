import SwiftUI

struct StampBookRoute: Hashable {
    /// The page it opens on: the passport, or the provinces when opened from China's seals.
    var opening = StampBookView.Scope.passport
}

/// The passport and the stamp book: border stamps for countries, seals for China's provinces
/// and a stamp for every city, each pressed the first time it's seen.
struct StampBookView: View {
    private var summaries = PlaceSummaries.shared
    private var celebrations = Celebrations.shared
    /// The waiting ceremonies being watched, as they stood when the row was tapped.
    @State private var watching: Watching?

    struct Watching: Identifiable {
        let id = UUID()
        let items: [Celebrations.Item]
    }
    private var insights: LightUpInsights { summaries.lightUp }
    private var book: StampBook { summaries.stamps }
    @State private var scope: Scope

    init(opening: Scope = .passport) {
        _scope = State(initialValue: opening)
    }
    @State private var openProvince: Province?
    @State private var showProvince: Province?
    @State private var openCountry: CountrySummary?
    @State private var openStamp: Stamp?
    /// A stamp opened onto the day it was pressed.
    @State private var memory: Stamp?
    @State private var showCity: CityRoute?
    @State private var showDay: DayRoute?

    enum Scope: Hashable { case passport, provinces, cities, keepsakes }

    /// Ceremonies closed before they were reached: a quiet line offering to play them.
    private var waitingRow: some View {
        Button {
            watching = Watching(items: celebrations.waiting)
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(Self.gold)
                    .frame(width: 7, height: 7)
                    .shadow(color: .orange.opacity(0.6), radius: 3)
                Text("有 \(celebrations.waiting.count) 个第一次在等你")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 8)
                Text("观看")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Self.gold)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(.white.opacity(0.06), in: .rect(cornerRadius: 14, style: .continuous))
            .contentShape(.rect(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private static let gold = LinearGradient(colors: [Color(red: 1, green: 0.86, blue: 0.5), .orange], startPoint: .top, endPoint: .bottom)

    /// The province seals are China's: only people from there get the page for them.
    private var showsProvinces: Bool { ExploreProgress.showsChina(home: summaries.stamps.home) }
    private var shownScope: Scope { scope == .provinces && !showsProvinces ? .passport : scope }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !celebrations.waiting.isEmpty { waitingRow }
                Picker("范围", selection: Binding(get: { shownScope }, set: { scope = $0 }).animation(.snappy)) {
                    Text("护照").tag(Scope.passport)
                    if showsProvinces { Text("省份").tag(Scope.provinces) }
                    Text("城市").tag(Scope.cities)
                    Text("纪念").tag(Scope.keepsakes)
                }
                .pickerStyle(.segmented)

                switch shownScope {
                case .passport: world
                case .provinces: china
                case .cities: cities
                case .keepsakes: CommemorativeView(book: book) { openStamp = $0 }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .navigationTitle("护照与印章")
        .solidBarWhenScrolled()
        .navigationBarTitleDisplayMode(.inline)
        .animation(.smooth, value: celebrations.waiting.count)
        .fullScreenCover(item: $watching) { CeremonyView(items: $0.items) }
        .navigationDestination(item: $openCountry) { CountryDetailView(country: $0) }
        .toolbar {
            if shownScope == .provinces {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareImageButton(card: { renderShareImage().map { ShareImage(id: "provinces", title: String(localized: "我的省份印", bundle: .appLanguage), image: $0) } }) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        // A seal on the map opens as a card: pressed again if it's been earned, waiting if not.
        .sheet(item: $openProvince) { province in
            SealCard(province: province, visit: insights.provinces[province.id]) {
                openProvince = nil
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    showProvince = province
                }
            } onClose: {
                openProvince = nil
            }
            .presentationDetents([.height(insights.provinces[province.id] == nil ? 296 : 384)])
        }
        .navigationDestination(item: $showProvince) { ProvinceDetailView(province: $0) }
        .sheet(item: $openStamp) { stamp in
            let city = stamp.kind == .city ? citySummary(for: stamp) : nil
            StampCard(stamp: stamp, days: city?.days) {
                openStamp = nil
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    // A city's page if its stays are known; otherwise the day the stamp was pressed.
                    if let city { showCity = CityRoute(key: city.key, name: city.name) } else { showDay = DayRoute(day: stamp.date) }
                }
            } onClose: {
                openStamp = nil
            }
            .presentationDetents([.height(388)])
        }
        .navigationDestination(item: $showCity) { CityDetailView(route: $0) }
        .navigationDestination(item: $memory) { StampMemoryPage(stamp: $0, passport: book.passport) }
        .navigationDestination(item: $showDay) { DayPage(day: $0.day) }
    }

    // MARK: Cities

    @ViewBuilder
    private var cities: some View {
        if book.cities.isEmpty {
            ContentUnavailableView("还没有城市章", systemImage: "seal",
                                   description: Text("每到一座新城市，就会得到一枚它的纪念章，中间印着你那天走过的路。"))
        } else {
            StampTally(count: book.cities.count, title: "收集的城市章",
                       detail: String(localized: "\(Set(book.cities.compactMap(\.countryCode)).count) 个国家和地区", bundle: .appLanguage))
            CityStampWall(book: book) { memory = $0 }
                .padding(.top, 6)
        }
    }

    /// The city a stamp was pressed for, matched by country and name ("杭州" or "杭州市").
    private func citySummary(for stamp: Stamp) -> CitySummary? {
        guard let name = stamp.city else { return nil }
        let bare = name.hasSuffix("市") ? String(name.dropLast()) : name
        let names: Set<String> = [name, bare, bare + "市"]
        return summaries.world.cities.first { city in
            city.countryCode == stamp.countryCode
                && (names.contains(city.name) || names.contains(String(city.key.split(separator: "|").last ?? "")))
        }
    }

    // MARK: China

    private var china: some View {
        VStack(alignment: .leading, spacing: 18) {
            ProvinceSealHeader(count: insights.provinces.count, total: Province.all.count,
                               cities: Set(insights.provinces.values.flatMap { $0.cities.keys }).count)
            // A pressed seal opens its day; one still waiting says what it's waiting for.
            ProvinceTileMap(insights: insights, animates: true, night: true) { province in
                if let visit = insights.provinces[province.id] {
                    memory = book.provinces.first { $0.provinceID == province.id }
                        ?? Stamp(id: "province.\(province.id)", kind: .province, date: visit.firstVisit, countryCode: "CN", provinceID: province.id)
                } else {
                    openProvince = province
                }
            }
                .padding(16)
                .background(.background.secondary, in: .rect(cornerRadius: 16, style: .continuous))
            if !litProvinces.isEmpty {
                ProvinceTimeline(items: litProvinces.reversed())
                    .padding(.top, 6)
            }
        }
    }

    private var litProvinces: [(province: Province, visit: LightUpInsights.Visit)] {
        Province.all.compactMap { p in insights.provinces[p.id].map { (p, $0) } }
            .sorted { $0.visit.firstVisit < $1.visit.firstVisit }
    }

    // MARK: World

    private var world: some View {
        VStack(alignment: .leading, spacing: 18) {
            PassportBook(book: book) { stamp in
                memory = StampMemory.opening(stamp, passport: book.passport)
            }
            WorldStampMap(visited: insights.countries, countries: summaries.world.countries,
                          cities: book.cities, continentsVisited: insights.continentsVisited) { openCountry = $0 }
                .padding(.top, 6)
        }
    }

    // MARK: Sharing

    @MainActor
    private func renderShareImage() -> UIImage? {
        let card = LightUpShareCard(insights: insights)
            .frame(width: 390)
            .environment(\.locale, appLocale)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        return renderer.uiImage
    }
}

/// The 34 divisions as seals placed roughly where they are: pressed in red where you've been,
/// a faint outline waiting where you haven't. Drawn on its own paper.
struct ProvinceTileMap: View {
    let insights: LightUpInsights
    /// Off for the small preview, where the outlines would be too small to read.
    var showsLabels = true
    /// Lit tiles open the province page; the rest call `onSelect`.
    var linksLitTiles = false
    /// Seals not seen before are pressed in one by one. Off where the map is rendered to an image.
    var animates = false
    /// On the dark: pressed seals glow, the rest are faint, and the country shows as a soft light.
    var night = false
    var onSelect: (Province) -> Void = { _ in }

    var body: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = showsLabels ? 6 : 3
            let side = (proxy.size.width - spacing * CGFloat(Province.columns - 1)) / CGFloat(Province.columns)
            ZStack(alignment: .topLeading) {
                if night {
                    // Drawn past the edges so the blur fades out instead of stopping at a line.
                    Canvas { context, _ in
                        context.addFilter(.blur(radius: side * 0.45))
                        for province in Province.all {
                            let center = CGPoint(x: CGFloat(province.column) * (side + spacing) + side * 1.5,
                                                 y: CGFloat(province.row) * (side + spacing) + side * 1.5)
                            let r = side * 0.78
                            context.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)),
                                         with: .color(.white.opacity(0.045)))
                        }
                    }
                    .padding(-side)
                    .allowsHitTesting(false)
                }
                ForEach(Province.all) { province in
                    let visit = insights.provinces[province.id]
                    Group {
                        if linksLitTiles && visit != nil {
                            NavigationLink(value: province) { tile(province, visit: visit, side: side) }
                        } else {
                            Button { onSelect(province) } label: { tile(province, visit: visit, side: side) }
                        }
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel(province.name)
                    .accessibilityValue(visit.map { String(localized: "去过 \($0.days.count) 天", bundle: .appLanguage) }
                                        ?? String(localized: "还没去过", bundle: .appLanguage))
                    .offset(x: CGFloat(province.column) * (side + spacing), y: CGFloat(province.row) * (side + spacing))
                }
            }
        }
        .aspectRatio(CGFloat(Province.columns) / CGFloat(Province.rows), contentMode: .fit)
    }

    @ViewBuilder
    private func tile(_ province: Province, visit: LightUpInsights.Visit?, side: CGFloat) -> some View {
        if let visit {
            let stamp = Stamp(id: "province.\(province.id)", kind: .province, date: visit.firstVisit, provinceID: province.id)
            let seal = StampArt(stamp: stamp).frame(width: side, height: side)
                .shadow(color: night ? SealGlow.light.opacity(0.5) : .clear, radius: side * 0.22)
            if animates {
                seal.stampIn(stamp, delay: 0.25 + Double(province.row + province.column) * 0.07, tilt: stamp.tilt * 0.35)
            } else {
                seal.rotationEffect(.degrees(stamp.tilt * 0.35))
            }
        } else {
            // Not yet pressed: only the character, faint, waiting for the ink.
            Group {
                if night {
                    Text(ProvinceSeal.character(for: province.id))
                        .font(.system(size: side * 0.4, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.2))
                } else {
                    RoundedRectangle(cornerRadius: side * 0.16, style: .continuous)
                        .stroke(StampPaper.line, style: StrokeStyle(lineWidth: 1, dash: [3, 2.5]))
                        .overlay {
                            if showsLabels {
                                Text(ProvinceSeal.character(for: province.id))
                                    .font(.system(size: side * 0.5, weight: .heavy))
                                    .foregroundStyle(StampPaper.line)
                            }
                        }
                }
            }
            .frame(width: side, height: side)
            .contentShape(.rect)
        }
    }
}

/// The picture shared from the light-up page.
private struct LightUpShareCard: View {
    let insights: LightUpInsights

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("我的省份印").font(.title2.bold())
                Spacer()
                Text(AppInfo.name).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
            HStack(spacing: 24) {
                stat("\(insights.provinces.count)", String(localized: "个省级行政区", bundle: .appLanguage))
                stat("\(insights.countries.count)", String(localized: "个国家和地区", bundle: .appLanguage))
            }
            ProvinceTileMap(insights: insights)
                .padding(12)
                .background { StampPaper(style: .seals) }
                .clipShape(.rect(cornerRadius: 12))
        }
        .padding(24)
        .background(Color(.systemBackground))
    }

    private func stat(_ value: String, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value).font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(.orange)
            Text(label).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}
