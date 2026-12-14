import SwiftUI
import CoreLocation
import Photos
import SwiftData

/// What a stamp remembers: the first day at the place it was pressed for, its stays, one
/// photo and the way travelled. Worked out from what's recorded, nothing stored.
enum StampMemory {
    /// How far from where a city stamp was pressed a stay still counts as in that city.
    static let cityRadius: CLLocationDistance = 40_000

    /// The stamp whose day a stamp opens: an exit stamp opens the day its visit began.
    static func opening(_ stamp: Stamp, passport: [Stamp]) -> Stamp {
        guard stamp.kind == .exit else { return stamp }
        let suffix = stamp.id.dropFirst("exit.".count)
        return passport.first { $0.kind == .entry && $0.id.dropFirst("entry.".count) == suffix } ?? stamp
    }

    /// Whether the stamp marks the first time in its country: later entries are dated as entries.
    static func isFirstEntry(_ stamp: Stamp, passport: [Stamp]) -> Bool {
        guard stamp.kind == .entry else { return true }
        return passport.first { $0.kind == .entry && $0.countryCode == stamp.countryCode }?.id == stamp.id
    }

    static func day(of stamp: Stamp, calendar: Calendar = .current) -> DateInterval {
        calendar.dayInterval(for: stamp.date)
    }

    /// The stays of that day, in order.
    static func stays(_ all: [Stay], in day: DateInterval) -> [Stay] {
        all.filter { $0.arrival < day.end && ($0.departure ?? day.end) > day.start }.sorted { $0.arrival < $1.arrival }
    }

    /// Whether a stay of that day was in the place the stamp is for.
    static func belongs(_ stay: Stay, to stamp: Stamp) -> Bool {
        switch stamp.kind {
        case .city:
            return stay.countryCode == stamp.countryCode
                && stay.location.distance(from: CLLocation(latitude: stamp.latitude, longitude: stamp.longitude)) <= cityRadius
        case .province:
            return Province.containing(countryCode: stay.countryCode, region: stay.region, city: stay.city)?.id == stamp.provinceID
        default:
            return stamp.countryCode == nil || stay.countryCode == stamp.countryCode
        }
    }

    /// The day's stays in the stamp's place; the whole day's if none of them say where they were.
    static func places(_ dayStays: [Stay], for stamp: Stamp) -> [Stay] {
        let inPlace = dayStays.filter { belongs($0, to: stamp) }
        return inPlace.isEmpty ? dayStays : inPlace
    }

    /// A photo posted for one of those visits, taken that day: the person's own pick, so it
    /// comes before anything in the library. The first one taken.
    static func postedPhoto(_ stays: [Stay], in day: DateInterval) -> TripPhoto? {
        stays.flatMap { $0.photos ?? [] }
            .filter { $0.imageData != nil && day.contains($0.takenAt) }
            .min { $0.takenAt < $1.takenAt }
    }

    /// Where in time and space to look in the photo library: each visit, cut to that day.
    static func libraryWindows(_ stays: [Stay], in day: DateInterval) -> [(interval: DateInterval, place: CLLocation)] {
        stays.compactMap { stay in
            let start = max(stay.arrival, day.start), end = min(stay.departure ?? day.end, day.end)
            guard end > start else { return nil }
            return (DateInterval(start: start, end: end), stay.location)
        }
    }

    /// The way travelled that day: its tracks, each cut to the day; or, with none recorded,
    /// a line through the day's places if they were far enough apart to make one.
    static func route(chunks: [TrackChunk], stays: [Stay], in day: DateInterval) -> [RouteImage.Line] {
        let tracked: [RouteImage.Line] = chunks.compactMap { chunk in
            let points = chunk.points.filter { day.contains($0.timestamp) }
            let simplified = points.count > 400 ? points.simplified(tolerance: 10) : points
            guard simplified.count > 1 else { return nil }
            return RouteImage.Line(coordinates: simplified.map(\.coordinate), color: chunk.mode.color)
        }
        if !tracked.isEmpty { return tracked }
        var places: [CLLocationCoordinate2D] = []
        for stay in stays {
            if let last = places.last,
               CLLocation(latitude: last.latitude, longitude: last.longitude).distance(from: stay.location) < 200 { continue }
            places.append(stay.coordinate)
        }
        return places.count > 1 ? [RouteImage.Line(coordinates: places, color: .orange)] : []
    }
}

/// Where the passport's ribbons turn to: the latest stamps, the first page of each year,
/// and the page each country was first entered on.
struct PassportBookmarks: Equatable {
    struct Mark: Equatable {
        let key: String
        let page: Int
    }

    /// The page with the newest stamp.
    var recent: Int?
    /// Newest year first.
    var years: [Mark] = []
    /// In the order they were first entered.
    var countries: [Mark] = []

    /// `passport` oldest first, as the book lays it out; page 0 is the holder's page.
    init(passport: [Stamp], perPage: Int, calendar: Calendar = .current) {
        guard !passport.isEmpty else { return }
        func page(_ index: Int) -> Int { 1 + index / perPage }
        recent = page(passport.count - 1)
        var seenYears = Set<Int>(), seenCountries = Set<String>()
        for (index, stamp) in passport.enumerated() {
            let year = calendar.component(.year, from: stamp.date)
            if seenYears.insert(year).inserted { years.append(Mark(key: String(year), page: page(index))) }
            if stamp.kind == .entry, let code = stamp.countryCode, seenCountries.insert(code).inserted {
                countries.append(Mark(key: code, page: page(index)))
            }
        }
        years.reverse()
    }

    /// The page saved last time, if the book still has it.
    static func restored(_ saved: Int, last: Int) -> Int {
        min(max(saved, 0), max(last, 0))
    }
}

// MARK: - The page a stamp opens


/// A stamp opened: the stamp large, the day it was pressed, a photo from that day if there is
/// one, the way travelled, and two ways on: the day itself, and the place's own page.
struct StampMemoryPage: View {
    let stamp: Stamp
    /// The passport's stamps, to tell a first entry from a later one.
    var passport: [Stamp] = []
    @Environment(AppNavigator.self) private var navigator
    @Environment(\.modelContext) private var context
    @State private var pressed = false
    @State private var posted: TripPhoto?
    @State private var asset: PHAsset?
    @State private var assetImage: UIImage?
    @State private var route: UIImage?
    @State private var routeLines: [RouteImage.Line] = []
    @State private var showCity: CityRoute?
    @State private var showCountry: CountrySummary?
    @State private var showProvince: Province?
    private var summaries = PlaceSummaries.shared

    init(stamp: Stamp, passport: [Stamp] = []) {
        self.stamp = stamp
        self.passport = passport
    }

    private static let mapHeight: CGFloat = 176

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                pressedStamp
                    .padding(.top, 12)

                Text(verbatim: title)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .padding(.top, 18)

                HStack(spacing: 6) {
                    Text(StampMemory.isFirstEntry(stamp, passport: passport) ? "首次到访" : "入境")
                    Text(stamp.date.formatted(.dateTime.year().month().day().locale(appLocale)))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.top, 6)

                if hasPictures {
                VStack(spacing: 10) {
                    photo
                    if let route {
                        Image(uiImage: route)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: Self.mapHeight)
                            .clipShape(.rect(cornerRadius: 18, style: .continuous))
                            .transition(.opacity)
                            .accessibilityLabel(Text("轨迹"))
                    }
                }
                .padding(.top, 28)
                .animation(.smooth, value: route != nil)
                .animation(.smooth, value: assetImage != nil || posted != nil)
                }

                HStack(spacing: 10) {
                    Button { navigator.show(day: stamp.date) } label: {
                        Text("看这一天")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(StampArt.glow(for: stamp).mix(with: .black, by: 0.15))

                    if let placeTitle {
                        Button(action: openPlace) {
                            Text(placeTitle)
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.glass)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.top, 28)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $showCity) { CityDetailView(route: $0) }
        .navigationDestination(item: $showCountry) { CountryDetailView(country: $0) }
        .navigationDestination(item: $showProvince) { ProvinceDetailView(province: $0) }
        .sensoryFeedback(.impact(weight: .heavy, intensity: 0.8), trigger: pressed) { _, now in now }
        .task {
            try? await Task.sleep(for: .milliseconds(220))
            withAnimation(.spring(response: 0.28, dampingFraction: 0.62)) { pressed = true }
        }
        .task(id: stamp.id) { await remember() }
    }

    private var hasPictures: Bool { route != nil || posted != nil || assetImage != nil }

    /// Pressed again as the page opens. A border stamp lands on a slip of the passport's own
    /// paper, where its ink reads as it does in the book; seals and city stamps glow on the dark.
    @ViewBuilder
    private var pressedStamp: some View {
        let art = Group {
            if stamp.kind == .entry || stamp.kind == .exit {
                StampArt(stamp: stamp)
            } else {
                GlowingStamp(stamp: stamp, glow: pressed ? 18 : 0)
            }
        }
        .frame(width: stampSize.width, height: stampSize.height)
        .rotationEffect(.degrees(stamp.tilt * 0.3))
        .scaleEffect(pressed ? 1 : 1.25)
        .opacity(pressed ? 1 : 0)
        .blur(radius: pressed ? 0 : 2)
        if stamp.kind == .entry || stamp.kind == .exit {
            art
                .frame(maxWidth: .infinity)
                .frame(height: 220)
                .background { StampPaper(theme: PassportStyle.shared.theme) }
                .clipShape(.rect(cornerRadius: 18, style: .continuous))
        } else {
            art.frame(height: 190)
        }
    }

    /// Entry stamps are drawn wider than tall; the round ones square.
    private var stampSize: CGSize {
        let size = StampArt.size(for: stamp)
        let scale = min(220 / max(size.width, 1), 170 / max(size.height, 1))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private var title: String {
        switch stamp.kind {
        case .province: stamp.province?.name ?? ""
        case .entry, .exit: WorldInsights.countryName(code: stamp.countryCode ?? "", fallback: nil)
        default: StampCard.title(stamp)
        }
    }

    @ViewBuilder
    private var photo: some View {
        if let posted {
            Color.clear
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay { PhotoThumbnail(photo: posted, square: false, pixels: 1400) }
                .clipShape(.rect(cornerRadius: 18, style: .continuous))
                .transition(.opacity)
        } else if let assetImage {
            Color.clear
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay { Image(uiImage: assetImage).resizable().scaledToFill() }
                .clipShape(.rect(cornerRadius: 18, style: .continuous))
                .transition(.opacity)
                .accessibilityLabel(Text("照片"))
        }
    }

    // MARK: The place's page

    private var placeTitle: String? {
        switch stamp.kind {
        case .city: citySummary == nil ? nil : String(localized: "城市足迹", bundle: .appLanguage)
        case .province: stamp.province == nil ? nil : String(localized: "省份足迹", bundle: .appLanguage)
        case .entry, .exit: country == nil ? nil : String(localized: "国家足迹", bundle: .appLanguage)
        default: nil
        }
    }

    private var country: CountrySummary? {
        summaries.world.countries.first { $0.code == stamp.countryCode }
    }

    /// The city a stamp was pressed for, matched by country and name ("杭州" or "杭州市").
    private var citySummary: CitySummary? {
        guard let name = stamp.city else { return nil }
        let bare = name.hasSuffix("市") ? String(name.dropLast()) : name
        let names: Set<String> = [name, bare, bare + "市"]
        return summaries.world.cities.first { city in
            city.countryCode == stamp.countryCode
                && (names.contains(city.name) || names.contains(String(city.key.split(separator: "|").last ?? "")))
        }
    }

    private func openPlace() {
        switch stamp.kind {
        case .city: if let city = citySummary { showCity = CityRoute(key: city.key, name: city.name) }
        case .province: showProvince = stamp.province
        default: showCountry = country
        }
    }

    // MARK: The day

    private func remember() async {
        let day = StampMemory.day(of: stamp)
        let start = day.start, end = day.end
        let dayStays = StampMemory.stays(summaries.stays, in: day)
        let places = StampMemory.places(dayStays, for: stamp)
        posted = StampMemory.postedPhoto(places, in: day) ?? StampMemory.postedPhoto(dayStays, in: day)
        let chunks = (try? context.fetch(FetchDescriptor<TrackChunk>(
            predicate: #Predicate { $0.endDate >= start && $0.startDate < end }, sortBy: [SortDescriptor(\.startDate)]))) ?? []
        routeLines = StampMemory.route(chunks: chunks, stays: dayStays, in: day)
        if !routeLines.isEmpty {
            route = await RouteImage.render(routeLines, size: CGSize(width: 360, height: Self.mapHeight), dark: true,
                                            key: "stamp-memory-\(stamp.id)", minimumSpan: 1_500)
        }
        guard posted == nil, DayPhotos.canRead else { return }
        let found = StampMemory.libraryWindows(places, in: day).flatMap { DayPhotos.assets(in: $0.interval, near: $0.place) }
        guard let best = await PhotoCurator.rank(found, limit: 16).first ?? found.first else { return }
        asset = best
        assetImage = await AssetLoader.image(for: best, size: CGSize(width: 1400, height: 1050), exact: false)
    }
}
