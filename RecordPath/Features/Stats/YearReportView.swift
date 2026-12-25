import SwiftUI
import SwiftData
import CoreLocation
import MapKit
import Photos

/// The year in footprints as a story: full-screen pages on moving colour, numbers that count
/// up, the year's routes drawn as art, ending with a poster to share.
struct YearReportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(ActivityProvider.self) private var activityProvider
    /// The years with something in them, newest first, read in the background.
    @State private var years: [Int] = []

    @State private var year = Calendar.current.component(.year, from: Date())
    /// Whether `year` has been moved to the latest one with something in it.
    @State private var choseYear = false
    @State private var data: StoryData?
    @State private var page = 0
    @State private var shareCards: [ShareImage] = []
    /// How far the story has come: 1 once it can be read, 2 with its pictures in.
    @State private var stage = 0
    /// The stage the share cards were drawn at.
    @State private var cardsStage = 0

    struct StoryData {
        var report: YearReport
        var routes: [RouteImage.Line]
        var longestDayRoutes: [RouteImage.Line]
        var photos: [TripPhoto]
        var lightUp: LightUpInsights
        /// The year's places on a dark map, drawn once the rest has loaded.
        var cover: UIImage?
        /// The year on a map of the world, for the page of places and the cards.
        var world: YearWorld
        /// Whether a map of where most of the year was spent would leave some of its cities out.
        var isWide = false
        /// For the share card of a year's roads in one country: them on a map.
        var routesMap: MapBackdrop?
        /// Every way gone where home is, and the country of one's passport.
        var home: YearHome?
        var homeMap: UIImage?
        var homeCard: UIImage?
        var country: YearCountry?
        var countryMap: UIImage?
        var countryCard: UIImage?
        var dayMap: MapBackdrop?
        /// Photos from the library this year: the ones to show, and how many there were.
        var libraryPhotos: [PHAsset] = []
        var libraryCount = 0
        /// Good photos taken at the favourite place, the best first; the page lets you pick another.
        var favoritePhotos: [PHAsset] = []
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let data {
                if data.report.isEmpty {
                    emptyYear
                } else {
                    let pages = storyPages(data)
                    TabView(selection: $page) {
                        ForEach(pages.indices, id: \.self) { index in
                            pages[index].page(isActive: page == index).tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .ignoresSafeArea()
                    .overlay(alignment: .top) { storyBar(count: pages.count) }
                }
            } else {
                VStack(spacing: 12) {
                    ProgressView().tint(.white)
                    Text("正在整理这一年…").font(.subheadline).foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .preferredColorScheme(.dark)
        .task(id: year) {
            if !choseYear {
                choseYear = true
                let container = context.container
                years = await Task.detached(priority: .userInitiated) {
                    var arrivals = FetchDescriptor<Stay>()
                    arrivals.propertiesToFetch = [\.arrival]
                    return YearReport.years(in: (try? ModelContext(container).fetch(arrivals)) ?? [])
                }.value
                let initial = Self.defaultYear(among: years)
                // Changing the year starts this task again for it.
                if initial != year { year = initial; return }
            }
            await load()
        }
        .task(id: [page, stage]) { await drawShareCards() }
        .sensoryFeedback(.selection, trigger: page)
    }

    // MARK: Chrome

    private func storyBar(count: Int) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(0..<count, id: \.self) { index in
                    Capsule()
                        .fill(.white.opacity(index <= page ? 0.95 : 0.25))
                        .frame(height: 3)
                        .animation(.easeOut(duration: 0.25), value: page)
                }
            }
            HStack {
                yearPicker
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 34, height: 34)
                        .background(.white.opacity(0.15), in: .circle)
                }
                .tint(.white)
                .accessibilityLabel("关闭")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    /// The years with something in them, and the one showing.
    private var pickableYears: [Int] {
        Array(Set(years + [year])).sorted(by: >)
    }

    @ViewBuilder private var yearPicker: some View {
        if pickableYears.count > 1 {
            Menu {
                Picker("年份", selection: $year) {
                    ForEach(pickableYears, id: \.self) { Text(verbatim: String($0)).tag($0) }
                }
            } label: {
                Label(String(year), systemImage: "chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.white.opacity(0.15), in: .capsule)
            }
            .tint(.white)
        }
    }

    /// The latest year with something recorded; in early January, last year, which has only
    /// just ended, if there's anything in it.
    static func defaultYear(among years: [Int], now: Date = Date(), calendar: Calendar = .current) -> Int {
        let current = calendar.component(.year, from: now)
        if calendar.component(.month, from: now) == 1, calendar.component(.day, from: now) <= 14, years.contains(current - 1) {
            return current - 1
        }
        return years.contains(current) ? current : years.filter { $0 < current }.max() ?? years.max() ?? current
    }

    private var emptyYear: some View {
        VStack(spacing: 14) {
            Text(verbatim: String(year)).font(.system(size: 72, weight: .heavy, design: .rounded)).foregroundStyle(.white.opacity(0.3))
            Text("\(String(year)) 年还没有记录").font(.title3.bold())
            Text("记录一段时间之后，这里会整理出你的年度足迹。").foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topLeading) { yearPicker.padding() }
        .overlay(alignment: .topTrailing) {
            Button("关闭", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).padding()
        }
    }

    // MARK: Loading

    private func load() async {
        data = nil
        page = 0
        shareCards = []
        stage = 0
        cardsStage = 0
        let calendar = Calendar.current
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(byAdding: .year, value: 1, to: start) else { return }
        let days = min(calendar.dateComponents([.day], from: start, to: min(end, Date())).day ?? 0, 366) + 1
        let steps = await activityProvider.activity(from: start, days: days)
        // The outlines are unpacked away from the main thread, before the page that shows them.
        let borders = await CountryBorders.load()
        let provinces = await ProvinceBorders.load()
        var work = await gather(year: year, start: start, end: end, steps: steps, borders: borders, provinces: provinces)
        guard !Task.isCancelled else { return }
        let photos = ((try? context.fetch(FetchDescriptor<TripPhoto>(predicate: #Predicate { $0.takenAt >= start && $0.takenAt < end },
                                                                     sortBy: [SortDescriptor(\.takenAt)]))) ?? [])
        let report = work.report
        let story = StoryData(report: report, routes: work.routes, longestDayRoutes: work.longest, photos: photos, lightUp: work.lightUp, world: work.world,
                              isWide: report.countries.count > 1 || report.provinces.count > 1 || YearCover.leavesOut(work.cities), home: work.home, country: work.country)
        withAnimation(.smooth) { data = story }
        stage = 1

        // The words are up; the pictures follow, the cover's first.
        let size = UIScreen.main.bounds.size
        if !story.isWide, let cover = await YearCover.render(cities: work.cities, routes: work.routes, size: size), data?.report.year == year {
            withAnimation(.easeOut(duration: 0.8)) { data?.cover = cover }
        }
        await loadPictures(interval: DateInterval(start: start, end: min(end, Date())),
                           longest: work.longest, report: report, size: size)
        if !work.world.hasWays { await loadShareMaps(report: report, routes: work.routes) }
        if let country = work.country {
            // Between the buttons at the top and the words; on the card, under its heading.
            let page = CGRect(x: 10, y: size.height * 0.13, width: size.width - 20, height: size.height * 0.44)
            if let map = await country.render(size: size, room: page, provinces: provinces), data?.report.year == year {
                withAnimation(.easeOut(duration: 0.8)) { data?.countryMap = map }
            }
            if let map = await country.render(size: CGSize(width: 390, height: 640), room: CGRect(x: 8, y: 96, width: 374, height: 376), provinces: provinces),
               data?.report.year == year { data?.countryCard = map }
        }
        if let home = work.home {
            // On the page its words lie over the lower part; on the card there's less of them.
            if let map = await home.render(size: size, lift: 0.13), data?.report.year == year { data?.homeMap = map }
            if let map = await home.render(size: CGSize(width: 390, height: 640), lift: 0.03), data?.report.year == year { data?.homeCard = map }
        }
        if data?.report.year == year, !Task.isCancelled { stage = 2 }
    }

    /// The cards to share are full-size pictures only the last page shows, and drawing them
    /// holds up the screen: they are drawn one at a time as that page comes near.
    private func drawShareCards() async {
        guard let data, stage > cardsStage else { return }
        let last = storyPages(data).count - 1
        guard page >= last - 2 else { return }
        if page < last {
            // Not while the page is still turning, and not before the pictures are in.
            guard stage == 2 else { return }
            try? await Task.sleep(for: .seconds(1.2))
        }
        let drawing = stage
        var cards: [ShareImage] = []
        for draw in cardDrawings(data) {
            guard !Task.isCancelled else { return }
            if let card = draw() { cards.append(card) }
            try? await Task.sleep(for: .milliseconds(40))
        }
        guard !Task.isCancelled else { return }
        shareCards = cards
        cardsStage = drawing
    }

    /// What a year's story is told from.
    private struct Gathered: @unchecked Sendable {
        var report: YearReport
        var routes: [RouteImage.Line] = []
        var longest: [RouteImage.Line] = []
        var lightUp = LightUpInsights()
        var cities: [CityGlow] = []
        var world: YearWorld
        var home: YearHome?
        var country: YearCountry?
    }

    /// Reads the year and works the report out on a background context, so years with thousands
    /// of places don't hold up the screen; the two places it picks are looked up again here by id.
    private func gather(year: Int, start: Date, end: Date, steps: [DailyActivity], borders: [String: [[CLLocationCoordinate2D]]],
                        provinces: [String: ProvinceBorders.Rings]) async -> Gathered {
        struct Box: @unchecked Sendable { var work: Gathered; var favorite: PersistentIdentifier?; var farthest: PersistentIdentifier? }
        struct Input: @unchecked Sendable { let steps: [DailyActivity]; let stamps: StampBook; let passport: String?; let borders: [String: [[CLLocationCoordinate2D]]]; let provinces: [String: ProvinceBorders.Rings] }
        let container = context.container
        let input = Input(steps: steps, stamps: PlaceSummaries.shared.stamps, passport: Nationality.code ?? PlaceSummaries.shared.stamps.home, borders: borders, provinces: provinces)
        let box = await Task.detached(priority: .userInitiated) { () -> Box in
            let calendar = Calendar.current
            let background = ModelContext(container)
            let chunks = (try? background.fetch(FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.startDate >= start && $0.startDate < end },
                                                                             sortBy: [SortDescriptor(\.startDate)]))) ?? []
            let stays = (try? background.fetch(FetchDescriptor<Stay>(sortBy: [SortDescriptor(\.arrival)]))) ?? []
            let trips = (try? background.fetch(FetchDescriptor<Trip>())) ?? []
            let movements = chunks.map { YearReport.Movement(start: $0.startDate, distance: $0.distance, mode: $0.mode) }
            var report = YearReport.make(year: year, stays: stays, movements: movements, steps: input.steps, trips: trips)
            let favorite = report.favoritePlace?.stay?.persistentModelID, farthest = report.farthestPlace?.stay?.persistentModelID
            report.favoritePlace?.stay = nil
            report.farthestPlace?.stay = nil

            let ground = chunks.filter { $0.mode != .flying }
            let ways = input.stamps.year(year, countries: Set(report.countries)).routes
            var work = Gathered(report: report, world: YearWorld(report: report, routes: ways, borders: input.borders, provinces: input.provinces))
            work.world.roads = YearWorld.roads(ground, report: report)
            work.routes = Self.homeArea(ground).map { RouteImage.Line(coordinates: $0.points.simplified(tolerance: 40).map(\.coordinate), color: $0.mode.color) }
            if let day = report.longestDay?.date {
                work.longest = ground.filter { calendar.isDate($0.startDate, inSameDayAs: day) }
                    .map { RouteImage.Line(coordinates: $0.points.simplified(tolerance: 15).map(\.coordinate), color: $0.mode.color) }
            }
            let yearStays = stays.filter { $0.arrival >= start && $0.arrival < end }
            work.lightUp = LightUpInsights(stays: yearStays)
            work.cities = CityGlow.glows(for: yearStays)
            work.home = YearHome(stays: yearStays, ground: ground)
            work.country = input.passport.flatMap { YearCountry(code: $0, report: report, borders: input.borders) }
            return Box(work: work, favorite: favorite, farthest: farthest)
        }.value
        var work = box.work
        work.report.favoritePlace?.stay = box.favorite.flatMap { context.model(for: $0) as? Stay }
        work.report.farthestPlace?.stay = box.farthest.flatMap { context.model(for: $0) as? Stay }
        return work
    }

    /// The pictures behind the later pages: the longest day's route on its streets, and the
    /// year's photos from the library.
    private func loadPictures(interval: DateInterval, longest: [RouteImage.Line], report: YearReport, size: CGSize) async {
        let year = self.year
        let dayLines = longest.map(\.coordinates).filter { $0.count > 1 }
        if let region = MapBackdrop.region(around: dayLines.flatMap { $0 }, size: size, minimumSpan: 0.02),
           let map = await MapBackdrop.render(region: region, size: size, lines: dayLines), data?.report.year == year {
            data?.dayMap = map
        }
        guard DayPhotos.canRead else { return }
        let all = await Task.detached(priority: .userInitiated) { DayPhotos.assets(in: interval) }.value
        // The nine best of the year, in the order they were taken.
        let picked = await PhotoCurator.rank(all, limit: 60).prefix(9)
            .sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
        var favoritePhotos: [PHAsset] = []
        if let stay = report.favoritePlace?.stay {
            let near = all.filter { ($0.location?.distance(from: stay.location) ?? .infinity) < 500 }
            favoritePhotos = Array(await PhotoCurator.rank(near, limit: 24).prefix(8))
        }
        guard data?.report.year == year else { return }
        data?.libraryPhotos = picked
        data?.libraryCount = all.count
        data?.favoritePhotos = favoritePhotos
    }

    /// The map behind the share card of the year's roads, drawn at the size it's shared at.
    private func loadShareMaps(report: YearReport, routes: [RouteImage.Line]) async {
        let year = report.year
        let lines = routes.map(\.coordinates).filter { $0.count > 1 }
        let size = CGSize(width: 390, height: 640)
        if let region = MapBackdrop.region(around: lines.flatMap { $0 }, size: size, minimumSpan: 0.03, lift: 0.04),
           let map = await MapBackdrop.render(region: region, size: size, lines: lines), data?.report.year == year {
            data?.routesMap = map
        }
    }

    /// The routes around where most of the year was spent, so the cover shows a web of
    /// streets rather than a few specks spread over a continent.
    nonisolated private static func homeArea(_ chunks: [TrackChunk]) -> [TrackChunk] {
        guard chunks.count > 2 else { return chunks }
        let lats = chunks.map { ($0.minLatitude + $0.maxLatitude) / 2 }.sorted()
        let lons = chunks.map { ($0.minLongitude + $0.maxLongitude) / 2 }.sorted()
        let center = CLLocation(latitude: lats[lats.count / 2], longitude: lons[lons.count / 2])
        let near = chunks.filter {
            CLLocation(latitude: ($0.minLatitude + $0.maxLatitude) / 2, longitude: ($0.minLongitude + $0.maxLongitude) / 2)
                .distance(from: center) < 40_000
        }
        return near.isEmpty ? chunks : near
    }

    /// The cards the last page offers, each drawn at the size it's shared at when called.
    @MainActor
    private func cardDrawings(_ data: StoryData) -> [() -> ShareImage?] {
        func card(_ id: String, _ title: String, _ content: some View) -> ShareImage? {
            let renderer = ImageRenderer(content: content.frame(width: 390, height: 640).environment(\.locale, appLocale))
            renderer.scale = 3
            return renderer.uiImage.map { ShareImage(id: id, title: title, image: $0) }
        }
        let r = data.report
        var cards: [() -> ShareImage?] = [{ card("poster", String(localized: "年度海报", bundle: .appLanguage), YearPoster(data: data)) }]
        let stamps = StoryPassportPage(year: r.year, isActive: false).stamps
        if !stamps.isEmpty {
            // The year's own passport: its countries on the atlas, its stamps on the page. City
            // stamps carry the first day's walk, which has to be loaded before drawing.
            let book = PlaceSummaries.shared.stamps.year(r.year, countries: Set(r.countries))
            let pressed = Array(stamps.prefix(PassportBook.perPage))
            for stamp in pressed { cards.append { _ = StampRoute.load(stamp, context: context); return nil } }
            cards.append { card("passport", String(localized: "护照", bundle: .appLanguage),
                                YearPassportCard(year: r.year, book: book, stamps: pressed, theme: PassportStyle.shared.theme)) }
        }
        if !data.world.hasWays {
            if data.routes.flatMap(\.coordinates).count > 40 {
                cards.append { card("routes", String(localized: "路线", bundle: .appLanguage), YearStreetsCard(report: r, routes: data.routes, map: data.routesMap)) }
            }
        } else {
            cards.append { card("routes", String(localized: "路线", bundle: .appLanguage), YearRoutesCard(report: r, world: data.world)) }
        }
        if !r.cities.isEmpty {
            cards.append { card("places", String(localized: "地点", bundle: .appLanguage), YearPlacesCard(report: r, world: data.world)) }
        }
        if let country = data.country, let map = data.countryCard {
            cards.append { card("country", country.name, YearCountryCard(year: r.year, country: country, map: map)) }
        }
        // In a year in one place, the roads at home are the card of roads above.
        if data.world.hasWays, let home = data.home, let map = data.homeCard {
            cards.append { card("home", String(localized: "常住地", bundle: .appLanguage), YearHomeCard(year: r.year, home: home, map: map)) }
        }
        return cards
    }

    // MARK: Pages

    private struct StoryPage {
        let page: (Bool) -> AnyView
        func page(isActive: Bool) -> AnyView { page(isActive) }
    }

    private func storyPages(_ data: StoryData) -> [StoryPage] {
        let r = data.report
        var pages: [StoryPage] = [
            StoryPage { AnyView(CoverPage(data: data, isActive: $0)) },
            StoryPage { AnyView(StoryDistancePage(report: r, isActive: $0)) },
        ]
        if r.steps > 0 { pages.append(StoryPage { AnyView(StoryStepsPage(report: r, isActive: $0)) }) }
        // A year spent wholly in one's own country is told on that country's page alone.
        if !r.countries.isEmpty, data.country?.isWholeYear != true {
            pages.append(StoryPage { AnyView(StoryPlacesPage(report: r, world: data.world, isActive: $0)) })
        }
        if let country = data.country { pages.append(StoryPage { AnyView(StoryCountryPage(country: country, map: data.countryMap, isActive: $0)) }) }
        if let home = data.home { pages.append(StoryPage { AnyView(StoryHomePage(home: home, map: data.homeMap, isActive: $0)) }) }
        if StoryPassportPage.hasStamps(year: r.year) {
            pages.append(StoryPage { AnyView(StoryPassportPage(year: r.year, isActive: $0)) })
        }
        if r.longestDay != nil, !data.longestDayRoutes.isEmpty {
            pages.append(StoryPage { AnyView(StoryLongestDayPage(report: r, backdrop: data.dayMap, isActive: $0)) })
        }
        if r.favoritePlace != nil || r.farthestPlace != nil {
            pages.append(StoryPage { AnyView(StoryFavoritePage(report: r, photos: data.favoritePhotos, isActive: $0)) })
        }
        if data.libraryPhotos.count >= 3 {
            pages.append(StoryPage { AnyView(StoryPhotosPage(assets: data.libraryPhotos, total: data.libraryCount, isActive: $0)) })
        }
        let cards = shareCards
        pages.append(StoryPage { _ in AnyView(SharePage(data: data, cards: cards)) })
        return pages
    }
}

// MARK: - Building blocks

/// Slowly moving colour behind each page.
private struct StoryBackground: View {
    let colors: [Color]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let wobble = { (phase: Double) -> Float in Float(0.5 + 0.18 * sin(t * 0.35 + phase)) }
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [wobble(0), 0], [1, 0],
                [0, wobble(1.3)], [wobble(2.1), wobble(0.7)], [1, wobble(2.7)],
                [0, 1], [wobble(3.4), 1], [1, 1],
            ], colors: colors)
        }
        .ignoresSafeArea()
    }
}

private struct Reveal: ViewModifier {
    let isActive: Bool
    let delay: Double

    func body(content: Content) -> some View {
        content
            .opacity(isActive ? 1 : 0)
            .offset(y: isActive ? 0 : 24)
            .blur(radius: isActive ? 0 : 6)
            .animation(.spring(response: 0.7, dampingFraction: 0.85).delay(isActive ? delay : 0), value: isActive)
    }
}

private extension View {
    func reveal(_ isActive: Bool, after delay: Double = 0) -> some View { modifier(Reveal(isActive: isActive, delay: delay)) }
}

/// Routes as glowing lines on their own, for the cover and the longest day.
private struct RouteArt: View {
    let lines: [RouteImage.Line]
    var color: Color = .white
    var lineWidth: CGFloat = 1.6
    var progress: CGFloat = 1
    var inset: CGFloat = 24
    var glowRadius: CGFloat = 6

    var body: some View {
        Canvas { context, size in
            let all = lines.flatMap(\.coordinates)
            guard all.count > 1 else { return }
            let origin = all[0]
            let k = cos(origin.latitude * .pi / 180)
            func local(_ c: CLLocationCoordinate2D) -> CGPoint {
                CGPoint(x: (c.longitude - origin.longitude) * k, y: -(c.latitude - origin.latitude))
            }
            let points = all.map(local)
            let minX = points.map(\.x).min()!, maxX = points.map(\.x).max()!
            let minY = points.map(\.y).min()!, maxY = points.map(\.y).max()!
            let scale = min((size.width - inset * 2) / max(maxX - minX, 1e-6), (size.height - inset * 2) / max(maxY - minY, 1e-6))
            let offset = CGPoint(x: (size.width - (maxX - minX) * scale) / 2, y: (size.height - (maxY - minY) * scale) / 2)
            var path = Path()
            for line in lines where line.coordinates.count > 1 {
                path.addLines(line.coordinates.map {
                    let p = local($0)
                    return CGPoint(x: offset.x + (p.x - minX) * scale, y: offset.y + (p.y - minY) * scale)
                })
            }
            let trimmed = path.trimmedPath(from: 0, to: progress)
            var glow = context
            glow.addFilter(.blur(radius: glowRadius))
            glow.stroke(trimmed, with: .color(color.opacity(0.6)), style: StrokeStyle(lineWidth: lineWidth * 3, lineCap: .round, lineJoin: .round))
            context.stroke(trimmed, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
    }
}

private enum Palette {
    static let night: [Color] = [.init(red: 0.05, green: 0.06, blue: 0.2), .init(red: 0.2, green: 0.1, blue: 0.4), .init(red: 0.05, green: 0.1, blue: 0.3),
                                 .init(red: 0.35, green: 0.12, blue: 0.5), .init(red: 0.95, green: 0.45, blue: 0.3), .init(red: 0.15, green: 0.1, blue: 0.4),
                                 .init(red: 0.05, green: 0.05, blue: 0.15), .init(red: 0.3, green: 0.1, blue: 0.35), .init(red: 0.08, green: 0.05, blue: 0.2)]
}

// MARK: - Pages

private struct CoverPage: View {
    let data: YearReportView.StoryData
    let isActive: Bool
    @State private var drawn: CGFloat = 0

    var body: some View {
        ZStack {
            StoryBackground(colors: Palette.night)
            if data.isWide {
                // Every city of the year and the ways between them, across the world.
                YearInk.night.ignoresSafeArea()
                YearWorldMap(world: data.world, showsFlags: false, showsWays: true, isActive: isActive)
                    .padding(.top, 170)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else if let cover = data.cover {
                // The year's map, drifting slowly closer, darkened where the words sit.
                Color.clear
                    .overlay {
                        Image(uiImage: cover)
                            .resizable()
                            .scaledToFill()
                            .scaleEffect(isActive ? 1.08 : 1.0)
                            .animation(.easeInOut(duration: 14), value: isActive)
                    }
                    .clipped()
                    .ignoresSafeArea()
                    .transition(.opacity)
                LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.25),
                                       .init(color: .black.opacity(0.2), location: 0.5), .init(color: .black.opacity(0.85), location: 0.85)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            } else if data.routes.flatMap(\.coordinates).count > 200 {
                RouteArt(lines: data.routes, color: .white.opacity(0.85), lineWidth: 1.2, progress: drawn)
                    .padding(.top, 110)
                    .padding(.bottom, 370)
                    .opacity(0.9)
            }
            VStack(alignment: .leading, spacing: 6) {
                Spacer()
                Text(verbatim: String(data.report.year))
                    .font(.system(size: 96, weight: .black, design: .rounded))
                    .reveal(isActive, after: 0.2)
                Text("我的年度足迹").font(.system(size: 30, weight: .bold)).reveal(isActive, after: 0.35)
                Text("这一年去了 \(data.report.cities.count) 座城市，记录了 \(data.report.daysRecorded) 天。")
                    .font(.title3).foregroundStyle(.white.opacity(0.75)).reveal(isActive, after: 0.5)
                Label("向左滑动", systemImage: "hand.draw.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                    .padding(.top, 18).reveal(isActive, after: 0.9)
                    .padding(.bottom, 70)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: isActive, initial: true) { _, active in
            drawn = 0
            if active { withAnimation(.easeInOut(duration: 2.4)) { drawn = 1 } }
        }
    }
}

private struct SharePage: View {
    let data: YearReportView.StoryData
    let cards: [ShareImage]

    var body: some View {
        ZStack {
            StoryBackground(colors: Palette.night)
            if let cover = data.cover {
                Color.clear.overlay { Image(uiImage: cover).resizable().scaledToFill() }.clipped().blur(radius: 24).opacity(0.6).ignoresSafeArea()
            }
            VStack(spacing: 0) {
                Spacer(minLength: 84)
                if cards.isEmpty {
                    ProgressView().tint(.white)
                } else {
                    ShareCardsPicker(cards: cards, height: 470)
                }
                Spacer(minLength: 36)
            }
            .foregroundStyle(.white)
        }
    }
}

/// The picture that gets shared: the year's countries and cities on the world, over the numbers.
private struct YearPoster: View {
    let data: YearReportView.StoryData

    var body: some View {
        let r = data.report
        ZStack(alignment: .topLeading) {
            if !data.isWide, let cover = data.cover {
                // Filling the card without setting its size.
                Color.clear.overlay { Image(uiImage: cover).resizable().scaledToFill() }.clipped()
                LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.3),
                                       .init(color: .black.opacity(0.85), location: 0.75)], startPoint: .top, endPoint: .bottom)
            } else {
                YearInk.night
                YearWorldMap(world: data.world).padding(.top, 150)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: String(r.year)).font(.system(size: 52, weight: .black, design: .rounded))
                    Spacer()
                    Text(AppInfo.name).font(.subheadline.weight(.bold)).opacity(0.8)
                }
                Text("年度足迹").font(.title3.weight(.bold)).opacity(0.85)
                Spacer()
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                    GridRow {
                        stat(Format.distance(r.groundDistance), String(localized: "移动距离", bundle: .appLanguage))
                        stat("\(r.daysRecorded)", String(localized: "记录天数", bundle: .appLanguage))
                    }
                    GridRow {
                        stat("\(r.countries.count)", String(localized: "国家和地区", bundle: .appLanguage))
                        stat("\(r.cities.count)", String(localized: "城市", bundle: .appLanguage))
                    }
                    if StoryPassportPage.hasStamps(year: r.year) {
                        GridRow {
                            stat("\(r.provinces.count)", String(localized: "省份", bundle: .appLanguage))
                            stat("\(YearStamps.count(year: r.year))", String(localized: "枚印章", bundle: .appLanguage))
                        }
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(24)
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(.title2, design: .rounded, weight: .heavy)).monospacedDigit()
            Text(label).font(.caption.weight(.semibold)).opacity(0.75)
        }
    }
}

/// The top of every year card: the year large, the card's name under it, the app's name.
struct YearCardHeader: View {
    let year: Int
    let title: LocalizedStringKey
    var tint: Color = .white

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: String(year)).font(.system(size: 52, weight: .black, design: .rounded))
                Spacer()
                Text(AppInfo.name).font(.subheadline.weight(.bold)).opacity(0.8)
            }
            Text(title).font(.title3.weight(.bold)).foregroundStyle(tint).opacity(0.9)
        }
    }
}

/// The year's passport, as the passport itself looks: lying open on its leather, the year's
/// countries lit on the atlas inside the cover, the year's stamps on the page below.
struct YearPassportCard: View {
    let year: Int
    let book: StampBook
    let stamps: [Stamp]
    let theme: PassportTheme

    private static let foil = Color(red: 0.95, green: 0.82, blue: 0.55)
    private static let width: CGFloat = 342

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [theme.leather.mix(with: .black, by: 0.35), Color(red: 0.04, green: 0.03, blue: 0.05)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [.white.opacity(0.1), .clear], center: .top, startRadius: 0, endRadius: 360)
            VStack(alignment: .leading, spacing: 0) {
                YearCardHeader(year: year, title: "今年的护照", tint: Self.foil)
                Spacer(minLength: 12)
                PassportSpread(book: book, stamps: stamps, theme: theme)
                    .frame(width: Self.width, height: PassportSpread.height(width: Self.width))
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
                Spacer(minLength: 12)
            }
            .foregroundStyle(.white)
            .padding(24)
        }
    }
}

/// The year's journeys across the world in gold, the flights with them, and under the map the
/// roads of each place on a tile of their own.
private struct YearRoutesCard: View {
    let report: YearReport
    let world: YearWorld

    private var columns: Int { world.roads.count > 4 ? 3 : world.roads.count == 4 ? 2 : max(world.roads.count, 1) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            YearInk.night
            YearWorldMap(world: world, showsFlags: false, showsWays: true).padding(.top, 112)
            VStack(alignment: .leading, spacing: 0) {
                YearCardHeader(year: report.year, title: "走过的路", tint: YearInk.gold)
                Spacer()
                if !world.roads.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                        ForEach(world.roads.indices, id: \.self) { tile(world.roads[$0]) }
                    }
                    .padding(.bottom, 18)
                }
                HStack(alignment: .firstTextBaseline, spacing: 22) {
                    YearFigure(value: Format.distance(report.groundDistance), label: String(localized: "移动距离", bundle: .appLanguage))
                    if report.flightDistance > 0 {
                        YearFigure(value: Format.distance(report.flightDistance), label: String(localized: "飞行", bundle: .appLanguage))
                    }
                    YearFigure(value: "\(report.daysRecorded)", label: String(localized: "记录天数", bundle: .appLanguage))
                }
            }
            .foregroundStyle(.white)
            .padding(24)
        }
    }

    private func tile(_ roads: YearWorld.Roads) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            RouteArt(lines: roads.lines.map { RouteImage.Line(coordinates: $0, color: YearInk.gold) }, color: YearInk.gold,
                     lineWidth: 1, inset: 5, glowRadius: 2.5)
                .frame(height: world.roads.count > 3 ? 44 : 100)
            Text(verbatim: roads.name.isEmpty ? " " : roads.name).font(.caption2.weight(.bold)).lineLimit(1).padding(.top, 3)
            Text(verbatim: Format.distance(roads.distance)).font(.caption2.weight(.semibold)).monospacedDigit().opacity(0.6).lineLimit(1)
        }
        .padding(8)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 12))
    }
}

/// The roads of a year spent in one country, on the map they were travelled on, in gold, the
/// distance under them.
private struct YearStreetsCard: View {
    let report: YearReport
    let routes: [RouteImage.Line]
    let map: MapBackdrop?

    private static let gold = Color(red: 1, green: 0.8, blue: 0.45)

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.03, green: 0.04, blue: 0.1), Color(red: 0.02, green: 0.02, blue: 0.05)], startPoint: .top, endPoint: .bottom)
            if let map {
                Image(uiImage: map.image).resizable()
                // A little darker, so the gold reads first.
                Color.black.opacity(0.28)
                Canvas { context, size in
                    var path = Path()
                    for line in map.lines where line.count > 1 {
                        path.addLines(line.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
                    }
                    var glow = context
                    glow.addFilter(.blur(radius: 5))
                    glow.stroke(path, with: .color(Self.gold.opacity(0.6)), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    context.stroke(path, with: .color(Self.gold), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                }
            } else {
                RouteArt(lines: routes, color: Self.gold, lineWidth: 1.1)
                    .padding(.top, 120).padding(.bottom, 130).padding(.horizontal, 8)
            }
            LinearGradient(stops: [.init(color: .black.opacity(0.6), location: 0), .init(color: .clear, location: 0.22),
                                   .init(color: .clear, location: 0.68), .init(color: .black.opacity(0.85), location: 0.92)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                YearCardHeader(year: report.year, title: "走过的路", tint: Self.gold)
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 22) {
                    figure(Format.distance(report.groundDistance), String(localized: "移动距离", bundle: .appLanguage))
                    figure("\(report.daysRecorded)", String(localized: "记录天数", bundle: .appLanguage))
                    if report.trips > 0 { figure("\(report.trips)", String(localized: "段旅程", bundle: .appLanguage)) }
                }
            }
            .foregroundStyle(.white)
            .padding(24)
            // Clear of the map's maker mark in the corner.
            .padding(.bottom, 18)
        }
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(.title2, design: .rounded, weight: .heavy)).monospacedDigit()
            Text(label).font(.caption.weight(.semibold)).opacity(0.7)
        }
    }
}

/// Where the year went: every country under its flag on the world, and every city by name.
private struct YearPlacesCard: View {
    let report: YearReport
    let world: YearWorld

    var body: some View {
        ZStack(alignment: .topLeading) {
            YearInk.night
            YearWorldMap(world: world).padding(.top, 112)
            VStack(alignment: .leading, spacing: 12) {
                YearCardHeader(year: report.year, title: "去过的地方")
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 22) {
                    if !report.countries.isEmpty {
                        YearFigure(value: "\(report.countries.count)", label: String(localized: "国家和地区", bundle: .appLanguage))
                    }
                    YearFigure(value: "\(report.cities.count)", label: String(localized: "城市", bundle: .appLanguage))
                    if !report.newCities.isEmpty {
                        YearFigure(value: "\(report.newCities.count)", label: String(localized: "第一次去", bundle: .appLanguage))
                    }
                }
                YearPlacesList(countries: report.countries.map { code in
                    .init(code: code, cities: report.citySpots.filter { $0.code == code }.map(\.name))
                })
            }
            .foregroundStyle(.white)
            .padding(24)
        }
    }
}

/// Each country on a line of its own, the most visited first: the flags in one column, the
/// cities in another. A name is never broken across two lines.
struct YearPlacesList: View {
    struct Country: Identifiable {
        let code: String
        let cities: [String]
        var id: String { code }
    }

    let countries: [Country]
    static let width: CGFloat = 342

    /// How the list is set: roomy while there are few countries, tighter as they add up.
    private struct Setting {
        var columns = 1
        var size: CGFloat
        var lines: Int
        var gap: CGFloat
    }

    private static let settings = [Setting(size: 14, lines: 3, gap: 8), Setting(size: 13, lines: 2, gap: 5), Setting(size: 12, lines: 2, gap: 3.5), Setting(size: 12, lines: 1, gap: 3),
                                   Setting(columns: 2, size: 12, lines: 1, gap: 4), Setting(columns: 2, size: 10, lines: 1, gap: 2)]
    /// What a card has room for under its map.
    private static let room: CGFloat = 226

    var body: some View {
        if let setting = Self.settings.first(where: { height($0) <= Self.room }) {
            list(setting)
        } else {
            // More countries than a card can name: their flags.
            Text(verbatim: countries.map { String.flag(for: $0.code) }.joined(separator: " ")).font(.system(size: 16)).lineSpacing(4)
        }
    }

    private func rows(_ setting: Setting) -> Int { (countries.count + setting.columns - 1) / setting.columns }

    private func names(_ country: Country, _ setting: Setting) -> [String] {
        let column = (Self.width - CGFloat(setting.columns - 1) * 14) / CGFloat(setting.columns)
        return Self.lines(country.cities, width: column - setting.size * 1.9, size: setting.size, limit: setting.lines)
    }

    private func height(_ setting: Setting) -> CGFloat {
        let rows = rows(setting)
        return (0..<setting.columns).map { index in
            let part = countries.dropFirst(index * rows).prefix(rows)
            let lines = part.reduce(0) { $0 + names($1, setting).count }
            return CGFloat(lines) * (setting.size * 1.2 + 2) + CGFloat(max(0, part.count - 1)) * setting.gap
        }.max() ?? 0
    }

    private func list(_ setting: Setting) -> some View {
        let column = (Self.width - CGFloat(setting.columns - 1) * 14) / CGFloat(setting.columns)
        let flag = setting.size * 1.9
        // Down the first column, then down the second.
        let rows = rows(setting)
        return HStack(alignment: .top, spacing: 14) {
            ForEach(0..<setting.columns, id: \.self) { index in
                VStack(alignment: .leading, spacing: setting.gap) {
                    ForEach(countries.dropFirst(index * rows).prefix(rows)) { country in
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text(String.flag(for: country.code)).frame(width: flag, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(names(country, setting).enumerated()), id: \.offset) { _, line in
                                    Text(verbatim: line).lineLimit(1).minimumScaleFactor(0.7)
                                }
                            }
                        }
                    }
                }
                .frame(width: column, alignment: .topLeading)
            }
        }
        .font(.system(size: setting.size, weight: .medium))
    }

    /// The names set into lines of whole names; those that don't fit are counted at the end.
    static func lines(_ cities: [String], width: CGFloat, size: CGFloat, limit: Int) -> [String] {
        let font = UIFont.systemFont(ofSize: size, weight: .medium)
        func wide(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }
        var lines: [[String]] = [[]]
        for (index, city) in cities.enumerated() {
            let left = cities.count - index - 1
            let last = lines.count == limit
            // On the last line, room is kept for the count of those still to come.
            let ending = last && left > 0 ? "  +\(left)" : ""
            if lines[lines.count - 1].isEmpty || wide((lines[lines.count - 1] + [city]).joined(separator: " · ") + ending) <= width {
                lines[lines.count - 1].append(city)
            } else if !last {
                lines.append([city])
            } else {
                return lines.dropLast().map { $0.joined(separator: " · ") } + [lines[lines.count - 1].joined(separator: " · ") + "  +\(left + 1)"]
            }
        }
        return lines.map { $0.joined(separator: " · ") }
    }
}

struct YearFigure: View {
    let value: String
    let label: String
    /// The colour it's shown in on the map.
    var mark: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(.title2, design: .rounded, weight: .heavy)).monospacedDigit()
            HStack(spacing: 5) {
                if let mark { RoundedRectangle(cornerRadius: 2.5).fill(mark).frame(width: 9, height: 9) }
                Text(label).font(.caption.weight(.semibold)).opacity(0.7)
            }
        }
    }
}

/// The year-report cover: a dark map of the year's places, each city a warm light, the
/// recorded routes as fine bright lines.
enum YearCover {
    /// The part of the world where most of the year was spent: the cities within reach of the
    /// one with the most days, weighed by their days.
    private static func framed(_ cities: [CityGlow]) -> [CityGlow] {
        func near(_ c: CityGlow) -> [CityGlow] {
            let here = CLLocation(latitude: c.center.latitude, longitude: c.center.longitude)
            return cities.filter { CLLocation(latitude: $0.center.latitude, longitude: $0.center.longitude).distance(from: here) < 2_500_000 }
        }
        let groups = cities.map(near)
        return groups.max { a, b in a.reduce(0) { $0 + $1.days } < b.reduce(0) { $0 + $1.days } } ?? []
    }

    /// Whether some of the cities lie outside that part.
    static func leavesOut(_ cities: [CityGlow]) -> Bool { framed(cities).count < cities.count }

    @MainActor
    static func render(cities: [CityGlow], routes: [RouteImage.Line], size: CGSize) async -> UIImage? {
        guard !cities.isEmpty, size.width > 0 else { return nil }
        let framed = framed(cities)
        let lats = framed.map(\.center.latitude), lons = framed.map(\.center.longitude)
        let minLat = lats.min()!, maxLat = lats.max()!, minLon = lons.min()!, maxLon = lons.max()!
        // Room around the cities, the lower part kept for the words.
        let latSpan = max((maxLat - minLat) * 1.6, 0.6)
        let lonSpan = max((maxLon - minLon) * 1.5, latSpan * size.width / size.height)
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2 - latSpan * 0.18, longitude: (minLon + maxLon) / 2)

        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(center: center, span: MKCoordinateSpan(latitudeDelta: min(latSpan * 1.5, 170), longitudeDelta: min(lonSpan, 360)))
        options.size = size
        options.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
        let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        configuration.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = configuration
        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else { return nil }

        // A year of glowing roads takes a while to paint: not on the main thread.
        struct Scene: @unchecked Sendable { let snapshot: MKMapSnapshotter.Snapshot; let cities: [CityGlow]; let routes: [RouteImage.Line] }
        let scene = Scene(snapshot: snapshot, cities: cities, routes: routes)
        return await Task.detached(priority: .userInitiated) { paint(scene.cities, scene.routes, on: scene.snapshot, size: size) }.value
    }

    private static func paint(_ cities: [CityGlow], _ routes: [RouteImage.Line], on snapshot: MKMapSnapshotter.Snapshot, size: CGSize) -> UIImage {
        let maxDays = Double(cities.map(\.days).max() ?? 1)
        return UIGraphicsImageRenderer(size: size).image { renderer in
            snapshot.image.draw(at: .zero)
            let context = renderer.cgContext

            // Routes: a soft glow under a fine line.
            for line in routes where line.coordinates.count > 1 {
                let path = UIBezierPath()
                for (index, coordinate) in line.coordinates.enumerated() {
                    let point = snapshot.point(for: coordinate.onMap)
                    index == 0 ? path.move(to: point) : path.addLine(to: point)
                }
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                context.saveGState()
                context.setShadow(offset: .zero, blur: 6, color: UIColor.white.withAlphaComponent(0.6).cgColor)
                UIColor.white.withAlphaComponent(0.85).setStroke()
                path.lineWidth = 1.4
                path.stroke()
                context.restoreGState()
            }

            // Cities: brighter and larger with more days there.
            let colors = [UIColor(red: 1, green: 0.62, blue: 0.25, alpha: 0.85).cgColor,
                          UIColor(red: 1, green: 0.45, blue: 0.2, alpha: 0).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            for city in cities.reversed() {
                let point = snapshot.point(for: city.center)
                let weight = sqrt(Double(city.days) / maxDays)
                let radius = CGFloat(14 + 34 * weight)
                context.drawRadialGradient(gradient, startCenter: point, startRadius: 0, endCenter: point, endRadius: radius, options: [])
                let core = CGFloat(3 + 3 * weight)
                UIColor(red: 1, green: 0.93, blue: 0.8, alpha: 1).setFill()
                UIBezierPath(ovalIn: CGRect(x: point.x - core, y: point.y - core, width: core * 2, height: core * 2)).fill()
            }
        }
    }
}
