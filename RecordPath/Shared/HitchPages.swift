#if DEBUG
import SwiftUI
import SwiftData
import Photos

/// Launched with -hitchPages 1, 2 or 3 (or the names of pages): that third of the other pages opened one after
/// another on the biggest thing each has to show, and scrolled, for the hitch log.
@MainActor
@Observable
final class HitchPages {
    static let shared = HitchPages()
    var open: Page?
    /// The day the pages of a day show, counted back from today; launched with -replayDay and a
    /// number, that day's route is played back at once.
    var daysBack = 40

    func openReplay(from arguments: [String]) {
        guard let flag = arguments.firstIndex(of: "-replayDay"), flag + 1 < arguments.count, let back = Int(arguments[flag + 1]) else { return }
        daysBack = back
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            open = .replay
        }
    }

    enum Page: String, CaseIterable, Identifiable {
        case trip, workout, city, country, province, countries, frequent, landmarks, place, stint, search
        case passport, gallery, mustSee, mustSeePlace, blindBox, visas, explorer, fullMap, replay, calendar
        case stay, move, addRoute, day, milestones, firsts, journey, portrait, weeks, week, yearReport, atlas, postcard, settings
        case allFound, photoImport, addVisit, parallel, seals, cityStamps, keepsakes, photos, newTrip
        var id: String { rawValue }
        static func part(_ number: Int) -> [Page] {
            let size = 12
            return Array(allCases.dropFirst((number - 1) * size).prefix(size))
        }
    }
}

struct HitchPageHost: View {
    let page: HitchPages.Page
    @Environment(\.modelContext) private var context
    private var summaries: PlaceSummaries { .shared }

    var body: some View {
        switch page {
        case .stay: StayDetailView(stay: busiestPlace)
        case .move: move
        case .addRoute, .settings, .fullMap, .replay, .yearReport, .atlas, .portrait, .explorer, .postcard, .allFound, .photoImport, .addVisit, .photos, .newTrip: bare
        default: NavigationStack { pushed }
        }
    }

    @ViewBuilder private var bare: some View {
        switch page {
        case .settings: SettingsView()
        case .fullMap: DayMapScreen(title: "", chunks: day.chunks, stays: dayStays)
        case .replay: DayMapScreen(title: "", chunks: day.chunks, stays: dayStays, startsReplay: true, replayFrom: from)
        case .yearReport: YearReportView()
        case .atlas: RouteAtlasScreen(span: .all)
        case .portrait: PortraitSheet(portrait: summaries.portrait)
        case .explorer: FootprintExplorer(countries: summaries.world.countries, cities: summaries.world.cities, dots: summaries.dots,
                                          home: summaries.world.frequentPlaces.first?.representative.coordinate)
        case .postcard: PostcardSheet(trip: longestTrip, stays: tripStays, chunks: [], assets: [])
        case .addRoute: AddRouteSheet(gap: gap, day: date, places: dayStays, chunks: day.chunks)
        case .allFound: AllFoundTrips(offered: summaries.foundTrips, keep: { _ in }, dismiss: { _ in }, keepAll: { _ in })
        case .photoImport: PhotoImportSheet()
        case .addVisit: AddVisitSheet()
        case .photos: PhotoGallerySheet(title: "", subtitle: "", assets: DayPhotos.assets(in: DateInterval(start: .distantPast, end: .now)))
        case .newTrip: NewTripSheet()
        default: EmptyView()
        }
    }

    private var gap: RouteGap {
        func end(_ stay: Stay, _ at: Date) -> RouteGap.End { .init(coordinate: stay.coordinate, name: stay.displayName, at: at, stay: stay) }
        guard let a = dayStays.first, let b = dayStays.dropFirst().first else { return .open }
        return RouteGap(id: "x", from: end(a, a.departure ?? a.arrival), to: end(b, b.arrival))
    }

    @ViewBuilder private var pushed: some View {
        switch page {
        case .trip: TripDetailView(trip: longestTrip)
        case .workout: if let trip = trips.first(where: \.isRecording) { TripDetailView(trip: trip) }
        case .city: if let city = summaries.world.cities.max(by: { $0.days < $1.days }) { CityDetailView(route: CityRoute(key: city.key, name: city.name)) }
        case .country: if let country = summaries.world.countries.max(by: { $0.days.count < $1.days.count }) { CountryDetailView(country: country) }
        case .province: if let province = summaries.stamps.provinces.first.flatMap({ stamp in Province.all.first { stamp.id.contains($0.id) } }) ?? Province.all.first { ProvinceDetailView(province: province) }
        case .countries: CountriesListView(route: CountriesRoute())
        case .frequent: PlacesListView(list: .frequent)
        case .landmarks: PlacesListView(list: .landmarks)
        case .place: PlaceVisitsView(place: PlaceVisits.around(busiestPlace, in: summaries.stays))
        case .stint: if let stint = CityStint.group(summaries.stays).max(by: { $0.stays.count < $1.stays.count }) { CityStintView(stint: stint) }
        case .search: ScrollView { PlaceSearchResults(query: "上海", stays: summaries.stays, countries: summaries.world.countries).padding(.horizontal) }
        case .passport: StampBookView()
        case .seals: StampBookView(opening: .provinces)
        case .cityStamps: StampBookView(opening: .cities)
        case .keepsakes: StampBookView(opening: .keepsakes)
        case .parallel: ParallelView()
        case .gallery: GalleryView()
        case .mustSee: MustSeeView(list: .china)
        case .mustSeePlace: MustSeePlaceView(place: MustSee.china[0])
        case .blindBox: BlindBoxView()
        case .visas: VisaWalletView()
        case .calendar: RecordedDayCalendar(selection: date) { _ in }
        case .day: DayPage(day: date)
        case .milestones: MilestonesView(progress: summaries.milestones)
        case .firsts: FirstsView(firsts: summaries.firsts, extremes: summaries.extremes)
        case .journey: JourneyView(distance: 12_000_000, home: summaries.home)
        case .weeks: WeeksView()
        case .week: WeekRecapView(start: WeekRecap.lastWeek().start)
        default: EmptyView()
        }
    }

    @ViewBuilder private var move: some View {
        let entries = day.entries
        if let index = entries.firstIndex(where: { if case .move = $0 { true } else { false } }), case .move(let move) = entries[index] {
            MoveDetailView(move: move, from: dayStays.last { $0.arrival < move.start }, to: dayStays.first { $0.arrival >= move.start })
        }
    }

    /// Launched with -replayFrom and a number as well: that far through, 0…1.
    private var from: Double {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-replayFrom"), flag + 1 < arguments.count else { return 0 }
        return Double(arguments[flag + 1]) ?? 0
    }

    private var date: Date { Calendar.current.date(byAdding: .day, value: -HitchPages.shared.daysBack, to: Calendar.current.startOfDay(for: Date()))! }
    private var dayStays: [Stay] {
        let interval = Calendar.current.dayInterval(for: date)
        return summaries.stays.filter { interval.contains($0.arrival) }.sorted { $0.arrival < $1.arrival }
    }
    private var day: (entries: [TimelineEntry], chunks: [TrackChunk], before: TimelineEntry?) {
        let interval = Calendar.current.dayInterval(for: date), start = interval.start, end = interval.end
        let chunks = (try? context.fetch(FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.endDate >= start && $0.startDate < end }, sortBy: [SortDescriptor(\.startDate)]))) ?? []
        return Timeline.day(interval, stays: dayStays, chunks: chunks)
    }
    private var trips: [Trip] { (try? context.fetch(FetchDescriptor<Trip>())) ?? [] }
    private var longestTrip: Trip { trips.filter { !$0.isRecording }.max { $0.interval.duration < $1.interval.duration }! }
    private var tripStays: [Stay] { let interval = longestTrip.interval; return summaries.stays.filter { interval.contains($0.arrival) } }
    private var busiestPlace: Stay { summaries.world.frequentPlaces.first?.representative ?? summaries.stays[0] }
}
#endif
