import Foundation
import SwiftData
import CoreLocation
import Observation
import UIKit

/// Everything the Places and Stats tabs say about all places — countries, cities, sights,
/// frequent places, the light-up map, milestones and map dots — worked out once per change
/// and shared. After a photo import there are thousands of places and naming them saves
/// hundreds of times a minute; computing this in each view on every save made the whole app
/// stall. Saves now collapse into at most one refresh every couple of seconds.
@MainActor
@Observable
final class PlaceSummaries {
    static let shared = PlaceSummaries()

    /// Every stay, newest first.
    private(set) var stays: [Stay] = []
    /// The same stays as plain values, in the same order. Reading one field of a stored place
    /// costs far more than comparing it, so whatever looks through all of them looks here.
    @ObservationIgnored private(set) var marks: [PlaceDigest] = []
    private(set) var world = WorldInsights()
    private(set) var lightUp = LightUpInsights()
    /// Passport stamps, province seals and city stamps.
    private(set) var stamps = StampBook()
    private(set) var milestones = MilestoneProgress()
    /// One dot per ~500 m area, for the maps.
    private(set) var dots: [MapDot] = []
    /// The long ways travelled between cities, the most travelled first.
    private(set) var legs: [LongLeg] = []
    /// Trips found in the history, newest first.
    private(set) var foundTrips: [TripFinder.Found] = []
    private(set) var home: HomeBase?
    /// Life's firsts, oldest first, and the furthest places in each direction.
    private(set) var firsts: [LifeFirst] = []
    private(set) var extremes = LifeExtremes()
    private(set) var portrait = TravellerPortrait()
    private(set) var echoes: [Echo] = []
    /// Places still waiting for a name: until they have one they're in no country or city.
    private(set) var unnamed = 0
    /// Goes up every time the summaries are worked out again, for screens that derive from them.
    private(set) var revision = 0

    /// False for the first moment after opening, while there's nothing here yet to show, which is not the same as nothing recorded.
    var isTold: Bool { revision > 0 }

    /// The figures at the head of the statistics page.
    struct Lifetime: Codable, Equatable, Sendable {
        var firstDay: Date?
        var countries = 0, cities = 0, days = 0, visits = 0
    }

    /// As they were last time, until the places have been read: a row of noughts for a moment says it's all gone.
    var lifetime: Lifetime {
        isTold ? Lifetime(firstDay: world.firstDay, countries: world.countries.count, cities: world.cityCount, days: world.trackedDays, visits: stays.count)
            : lifetimeKept.value
    }
    @ObservationIgnored private let lifetimeKept = KeptFile<Lifetime>("lifetime.json", empty: Lifetime())

    /// Returns once there is something here: for work at launch that can wait, and would only take the store from the places.
    func untilTold() async {
        while !isTold, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
    }

    /// Told whenever the stamps have been worked out again, to notice new ones.
    @ObservationIgnored var onStamps: ((StampBook) -> Void)?
    /// The same for the milestones, which take in the tracks as well.
    @ObservationIgnored var onMilestones: ((MilestoneProgress) -> Void)?
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var activeObserver: NSObjectProtocol?
    @ObservationIgnored private var lastRefresh = Date.distantPast
    /// How long the last one worked, in seconds.
    @ObservationIgnored private var lastTook: TimeInterval = 0
    /// With nobody looking, the summaries only feed notifications (a new city, a milestone),
    /// which can wait a few minutes. Recording saves every few minutes all day, and working
    /// out every place and every track each time was most of what the app did in the background.
    private static let backgroundInterval: TimeInterval = 5 * 60

    private init() {}

    func attach(_ context: ModelContext) {
        self.context = context
        observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] note in
            let deleted = note.userInfo?[ModelContext.NotificationKey.deletedIdentifiers.rawValue] as? [PersistentIdentifier] ?? []
            MainActor.assumeIsolated {
                self?.dropDeleted(Set(deleted))
                self?.setNeedsRefresh()
            }
        }
        // Back in front: whatever was put off is worked out now.
        activeObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.pending != nil else { return }
                self.pending?.cancel()
                self.pending = nil
                self.refresh(onlyIfChanged: true)
            }
        }
        refresh()
    }

    /// Places just deleted leave what's kept here at once, not at the next refresh: reading
    /// one after its data is gone stops the app, and recording deletes a stop that turned
    /// out too short while the summaries wait minutes in the background.
    private func dropDeleted(_ deleted: Set<PersistentIdentifier>) {
        guard !deleted.isEmpty, stays.contains(where: { deleted.contains($0.persistentModelID) }) else { return }
        shown = nil
        stays.removeAll { deleted.contains($0.persistentModelID) }
        marks.removeAll { deleted.contains($0.id) }
        world.landmarks.removeAll { deleted.contains($0.persistentModelID) }
        world.frequentPlaces.removeAll { deleted.contains($0.representative.persistentModelID) }
    }

    /// Asks for a refresh soon; asking again before it runs changes nothing.
    func setNeedsRefresh() {
        guard pending == nil else { return }
        let wait = Self.delay(active: UIApplication.shared.applicationState == .active, sinceLast: Date().timeIntervalSince(lastRefresh), took: lastTook)
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.pending = nil
            self?.refresh(onlyIfChanged: true)
        }
    }

    /// The app has come to the front, where anything may have changed while it was away. At launch that's a moment after
    /// everything has been asked for already, and asking again only had it all worked out twice.
    func cameToFront() {
        if Date().timeIntervalSince(lastRefresh) > 10 { setNeedsRefresh() }
    }

    /// iCloud has brought something in: places from another device are taken in as they come, not at the next opening.
    func cloudBroughtSomething() {
        guard isTold, let there = try? context?.fetchCount(FetchDescriptor<Stay>()), there != stays.count else { return }
        setNeedsRefresh()
    }

    /// How long a refresh waits: a moment while the app is in front, longer when the last one was hard work and only just
    /// done (a photo import being named saves every few seconds), and in the background long enough that there's at most
    /// one every few minutes.
    nonisolated static func delay(active: Bool, sinceLast: TimeInterval, took: TimeInterval = 0) -> TimeInterval {
        active ? max(1.5, min(20, took * 4) - sinceLast) : max(1.5, backgroundInterval - sinceLast)
    }

    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var needsAnother = false
    /// What the places shown were worked out from, and the tracks; nil to take the next
    /// results whatever they are.
    @ObservationIgnored private var shown: UInt64?
    @ObservationIgnored private var travelled: UInt64?
    /// A full refresh was asked for while one was running.
    @ObservationIgnored private var mustSwap = false

    /// Works everything out on a background context, then swaps the results in. Places in
    /// the results are looked up again in the main context by id, which costs nothing until
    /// a view reads them.
    ///
    /// With `onlyIfChanged`, places that are as they were are left alone. Every save asks for
    /// a refresh, and most (a stretch of track, a photo's name) change no place; swapping the
    /// same results in again made every open page draw itself anew.
    func refresh(onlyIfChanged: Bool = false) {
        guard let context else { return }
        guard !isRefreshing else {
            needsAnother = true
            if !onlyIfChanged { mustSwap = true }
            return
        }
        isRefreshing = true
        lastRefresh = Date()
        if !onlyIfChanged { shown = nil }
        let container = context.container, shown = shown, travelled = travelled
        Task {
            let started = Date()
            // The pages wait for the places alone. What takes in the tracks as well comes after them.
            let read = await Task.detached(priority: .userInitiated) { Reading(container: container, shown: shown) }.value
            show(read, started: started)
            let made = await Task.detached(priority: travelled == nil ? .userInitiated : .utility) { read.travelled(known: travelled) }.value
            if let told = made.told {
                milestones = told.milestones
                portrait = told.portrait
                onMilestones?(told.milestones)
            }
            self.travelled = made.print
            isRefreshing = false
            lastTook = Date().timeIntervalSince(started)
            // Thousands of places are let go of away from the main thread too.
            Task.detached(priority: .utility) { withExtendedLifetime(read) {} }
            if needsAnother {
                needsAnother = false
                setNeedsRefresh()
            }
        }
    }

    /// Swaps in what was worked out from the places, if anything.
    private func show(_ read: Reading, started: Date) {
        guard let context else { return }
        // Something left the page meanwhile (a place deleted): what's shown isn't what
        // was compared against any more, and the next refresh, already asked for, sees to it.
        guard let places = read.places else {
            if mustSwap { (shown, mustSwap) = (nil, false) }
            return
        }
        let mainStarted = Date()
        // A place deleted while this was worked out still gets an object from `model(for:)`,
        // one with nothing behind it; only places that are still there are kept.
        let alive = (try? context.fetchIdentifiers(FetchDescriptor<Stay>())).map(Set.init)
        func isThere(_ id: PersistentIdentifier) -> Bool { alive?.contains(id) ?? true }
        let there = places.marks.compactMap { mark in
            isThere(mark.id) ? (context.model(for: mark.id) as? Stay).map { (stay: $0, mark: mark) } : nil
        }
        stays = there.map(\.stay)
        marks = there.map(\.mark)
        var rehomed = places.world.rehomed(in: context)
        rehomed.landmarks.removeAll { !isThere($0.persistentModelID) }
        rehomed.frequentPlaces.removeAll { !isThere($0.representative.persistentModelID) }
        world = rehomed
        lightUp = places.lightUp
        stamps = places.stamps
        onStamps?(places.stamps)
        dots = places.dots
        legs = places.legs
        foundTrips = places.foundTrips
        home = places.home
        firsts = places.firsts
        extremes = places.extremes
        echoes = places.echoes
        unnamed = places.unnamed
        shown = mustSwap ? nil : read.print
        mustSwap = false
        revision += 1
        lifetimeKept.value = lifetime
        #if DEBUG
        Diagnostics.record("summaries background=\(Int(mainStarted.timeIntervalSince(started) * 1000))ms main=\(Int(Date().timeIntervalSince(mainStarted) * 1000))ms")
        #endif
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        if ms > 1500 { Diagnostics.record("summaries stays=\(places.marks.count) took=\(ms)ms") }
    }

    /// The stays whose marks pass, newest first.
    func stays(where passes: (PlaceDigest) -> Bool) -> [Stay] {
        zip(marks, stays).compactMap { passes($0) ? $1 : nil }
    }

    /// Works something out from every place on a background context. The places handed over
    /// belong to it: only plain values may come back.
    func compute<Value>(_ work: @escaping @Sendable ([Stay]) -> Value) async -> Value? {
        guard let container = context?.container else { return nil }
        return await Task.detached(priority: .userInitiated) {
            let all = (try? ModelContext(container).fetch(FetchDescriptor<Stay>(sortBy: [SortDescriptor(\.arrival, order: .reverse)]))) ?? []
            return UncheckedBox(value: work(all))
        }.value.value
    }

    /// The same for some of the places alone, in the order given.
    func compute<Value>(among some: [Stay], _ work: @escaping @Sendable ([Stay]) -> Value) async -> Value? {
        guard let container = context?.container else { return nil }
        let ids = some.map(\.persistentModelID)
        return await Task.detached(priority: .userInitiated) {
            let wanted = Set(ids), order = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            let found = (try? ModelContext(container).fetch(FetchDescriptor<Stay>(predicate: #Predicate { wanted.contains($0.persistentModelID) }))) ?? []
            return UncheckedBox(value: work(found.sorted { order[$0.persistentModelID, default: 0] < order[$1.persistentModelID, default: 0] }))
        }.value.value
    }

    /// Some places told as a page about somewhere tells them: runs of days, and each place
    /// with its visits. Grouped in the background, holding the app's own copies.
    func grouped(_ some: [Stay]) async -> (stints: [CityStint], places: [PlaceVisits]) {
        typealias Run = (city: String, code: String?, stays: [PersistentIdentifier], start: Date, end: Date)
        typealias Place = (name: String, visits: [PersistentIdentifier])
        let told = await compute(among: some) { stays -> (runs: [Run], places: [Place]) in
            (CityStint.group(stays).map { ($0.city, $0.countryCode, $0.stays.map(\.persistentModelID), $0.start, $0.end) },
             PlaceVisits.group(stays).map { ($0.name, $0.visits.map(\.persistentModelID)) })
        }
        guard let told else { return ([], []) }
        let own = Dictionary(some.map { ($0.persistentModelID, $0) }, uniquingKeysWith: { first, _ in first })
        return (told.runs.compactMap { run in
            let stays = run.stays.compactMap { own[$0] }
            return stays.isEmpty ? nil : CityStint(city: run.city, countryCode: run.code, stays: stays, start: run.start, end: run.end)
        }, told.places.compactMap { place in
            let visits = place.visits.compactMap { own[$0] }
            return visits.isEmpty ? nil : PlaceVisits(name: place.name, visits: visits)
        })
    }

    /// Insights worked out in the background, pointing at the app's own copies of the places.
    func rehomed(_ world: WorldInsights) -> WorldInsights { context.map { world.rehomed(in: $0) } ?? world }

    private struct UncheckedBox<Value>: @unchecked Sendable { let value: Value }

    func stay(_ id: PersistentIdentifier) -> Stay? { context?.model(for: id) as? Stay }

    /// Drops places about to be deleted, so no screen touches them before the next refresh.
    func forget(_ ids: Set<PersistentIdentifier>) {
        shown = nil
        stays.removeAll { ids.contains($0.persistentModelID) }
        marks.removeAll { ids.contains($0.id) }
        world.landmarks.removeAll { ids.contains($0.persistentModelID) }
        world.frequentPlaces.removeAll { ids.contains($0.representative.persistentModelID) }
        dots.removeAll { ids.contains($0.id) }
        if stays.isEmpty { lifetimeKept.remove() }
        setNeedsRefresh()
    }

    /// The background half: its own context, its own copies of the places. One step at a time, never two at once.
    private final class Reading: @unchecked Sendable {
        /// Everything told from the places alone.
        struct Places {
            var marks: [PlaceDigest]
            var world: WorldInsights
            var lightUp: LightUpInsights
            var stamps: StampBook
            var dots: [MapDot]
            var legs: [LongLeg]
            var foundTrips: [TripFinder.Found]
            var home: HomeBase?
            var firsts: [LifeFirst]
            var extremes: LifeExtremes
            var echoes: [Echo]
            var unnamed: Int
        }

        /// What the places were worked out from.
        let print: UInt64
        /// Nil when the places are as they were.
        private(set) var places: Places?
        private let context: ModelContext
        private let stays: [Stay]
        private lazy var basics = PlaceBasics(stays)
        private lazy var home = HomeBase.find(in: stays)

        init(container: ModelContainer, shown: UInt64?) {
            context = ModelContext(container)
            stays = (try? context.fetch(FetchDescriptor<Stay>(sortBy: [SortDescriptor(\.arrival, order: .reverse)]))) ?? []
            print = PlaceSummaries.print(of: stays)
            if print != shown { places = told() }
        }

        private func told() -> Places {
            let homes = Homes.stored
            let stamps = StampBook(stays: stays, basics: basics)
            let life = LifeFirsts.find(stays: stays, home: home, country: stamps.home, homes: homes, basics: basics)
            let pending = TagState.pending.rawValue
            let marks = stays.map { PlaceDigest($0, cityNames: basics.cityNames) }
            let visits = zip(stays, marks).map { stay, mark in
                TripFinder.Visit(arrival: mark.arrival, departure: mark.departure ?? mark.arrival, latitude: mark.latitude,
                                 longitude: mark.longitude, city: mark.city ?? stay.city, countryCode: mark.countryCode)
            }
            return Places(
                marks: marks,
                world: WorldInsights(stays: stays, basics: basics),
                lightUp: LightUpInsights(stays: stays, basics: basics),
                stamps: stamps,
                dots: MapDot.dots(for: stays),
                legs: LongLeg.find(zip(marks, visits).filter { !basics.passingThrough.contains($0.0.id) }.map(\.1)),
                foundTrips: TripFinder.find(visits, homes: HomeArea.all(marked: stays, set: homes)),
                home: home, firsts: life.0, extremes: life.1,
                echoes: Echoes.find(stays: stays, home: home, cityNames: basics.cityNames),
                unnamed: stays.count { $0.tagStateRaw == pending })
        }

        /// What takes in the tracks as well; `told` is nil when neither they nor the places have changed.
        func travelled(known: UInt64?) -> (print: UInt64, told: (milestones: MilestoneProgress, portrait: TravellerPortrait)?) {
            var tracks = FetchDescriptor<TrackChunk>()
            tracks.propertiesToFetch = [\.startDate, \.endDate, \.distance, \.pointCount, \.modeRaw]
            let chunks = (try? context.fetch(tracks)) ?? []
            var seen = RouteAtlas.Seen()
            for chunk in chunks { seen.add(chunk) }
            let now = print ^ (seen.sum &* 31)
            guard now != known else { return (now, nil) }
            return (now, (MilestoneProgress(stays: stays, movements: chunks.filter { $0.mode != .flying }.map { ($0.startDate, $0.distance) }, basics: basics),
                          TravellerPortrait(stays: stays, chunks: chunks, home: home, basics: basics)))
        }
    }

    /// Changes with anything the summaries are told from: the places themselves, the day it is,
    /// the language names are in, the passport held and the homes set.
    nonisolated static func print(of stays: [Stay], now: Date = Date()) -> UInt64 {
        var hash = StableHash()
        hash.mix(Calendar.current.startOfDay(for: now))
        hash.mix(TimeZone.current.identifier)
        hash.mix(appLocale.identifier)
        hash.mix(Nationality.code)
        for home in Homes.stored {
            hash.mix(home.id.uuidString)
            hash.mix(home.name)
            hash.mix(home.latitude)
            hash.mix(home.longitude)
        }
        for stay in stays {
            hash.mix(stay.id.uuidString)
            hash.mix(stay.arrival)
            hash.mix(stay.departure)
            // Still there: the time spent goes on growing, told every few minutes.
            if stay.departure == nil { hash.mix(UInt64(max(0, now.timeIntervalSinceReferenceDate) / 300)) }
            hash.mix(stay.latitude)
            hash.mix(stay.longitude)
            hash.mix(stay.placeName)
            hash.mix(stay.customName)
            hash.mix(stay.categoryRaw)
            hash.mix(stay.street)
            hash.mix(stay.city)
            hash.mix(stay.region)
            hash.mix(stay.country)
            hash.mix(stay.countryCode)
            hash.mix(stay.isLandmark)
            hash.mix(UInt64(bitPattern: Int64(stay.tagStateRaw)))
            hash.mix(stay.sourceRaw)
        }
        return hash.value
    }
}

/// A place on a map, reduced to what drawing it needs.
struct MapDot: Identifiable {
    let id: PersistentIdentifier
    let coordinate: CLLocationCoordinate2D
    let countryCode: String?
    let isLandmark: Bool
    /// How many visits the dot stands for.
    var visits = 1

    /// One dot per ~500 m area, a sight winning over an ordinary place.
    static func dots(for stays: [Stay]) -> [MapDot] {
        var byCell: [Int64: MapDot] = [:]
        for stay in stays {
            let key = cellKey(stay.latitude, stay.longitude, size: 0.005)
            var dot = MapDot(id: stay.persistentModelID, coordinate: stay.coordinate.onMap,
                             countryCode: stay.countryCode, isLandmark: stay.isLandmark)
            if let existing = byCell[key] {
                dot = existing.isLandmark || !stay.isLandmark ? existing : dot
                dot.visits = existing.visits + 1
            }
            byCell[key] = dot
        }
        return Array(byCell.values)
    }

    /// At most `limit` dots spread over the map: the grid coarsens until they fit.
    static func thinned(_ dots: [MapDot], cell: Double, limit: Int) -> [MapDot] {
        var size = cell
        while true {
            var byCell: [Int64: MapDot] = [:]
            for dot in dots {
                let key = cellKey(dot.coordinate.latitude, dot.coordinate.longitude, size: size)
                if let existing = byCell[key], existing.isLandmark || !dot.isLandmark { continue }
                byCell[key] = dot
            }
            if byCell.count <= limit || size > 20 { return Array(byCell.values) }
            size *= 2
        }
    }

    private static func cellKey(_ lat: Double, _ lon: Double, size: Double) -> Int64 {
        Int64((lat / size).rounded(.down)) &* 1_000_003 &+ Int64((lon / size).rounded(.down))
    }
}
