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

    /// Told whenever the stamps have been worked out again, to notice new ones.
    @ObservationIgnored var onStamps: ((StampBook) -> Void)?
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var activeObserver: NSObjectProtocol?
    @ObservationIgnored private var lastRefresh = Date.distantPast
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
        let wait = Self.delay(active: UIApplication.shared.applicationState == .active, sinceLast: Date().timeIntervalSince(lastRefresh))
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.pending = nil
            self?.refresh(onlyIfChanged: true)
        }
    }

    /// How long a refresh waits: a moment while the app is in front, and in the background
    /// long enough that there's at most one every few minutes.
    nonisolated static func delay(active: Bool, sinceLast: TimeInterval) -> TimeInterval {
        active ? 1.5 : max(1.5, backgroundInterval - sinceLast)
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
            let result = await Task.detached(priority: .userInitiated) { Computed(container: container, shown: shown, travelled: travelled) }.value
            defer {
                isRefreshing = false
                if needsAnother {
                    needsAnother = false
                    setNeedsRefresh()
                }
            }
            if let made = result.travelled {
                milestones = made.milestones
                portrait = made.portrait
            }
            self.travelled = result.travelledPrint
            // Something left the page meanwhile (a place deleted): what's shown isn't what
            // was compared against any more, and the next refresh, already asked for, sees to it.
            guard let places = result.places else {
                if mustSwap { (self.shown, mustSwap) = (nil, false) }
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
            self.shown = mustSwap ? nil : result.placesPrint
            mustSwap = false
            revision += 1
            #if DEBUG
            Diagnostics.record("summaries background=\(Int(mainStarted.timeIntervalSince(started) * 1000))ms main=\(Int(Date().timeIntervalSince(mainStarted) * 1000))ms")
            #endif
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            if ms > 1500 { Diagnostics.record("summaries stays=\(places.marks.count) took=\(ms)ms") }
        }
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
        setNeedsRefresh()
    }

    /// The background half: its own context, its own copies of the places.
    private struct Computed: @unchecked Sendable {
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

        let placesPrint: UInt64
        let travelledPrint: UInt64
        /// Nil when the places are as they were.
        var places: Places?
        /// What takes in the tracks as well; nil when neither has changed.
        var travelled: (milestones: MilestoneProgress, portrait: TravellerPortrait)?

        init(container: ModelContainer, shown: UInt64?, travelled known: UInt64?) {
            let context = ModelContext(container)
            let all = (try? context.fetch(FetchDescriptor<Stay>(sortBy: [SortDescriptor(\.arrival, order: .reverse)]))) ?? []
            var tracks = FetchDescriptor<TrackChunk>()
            tracks.propertiesToFetch = [\.startDate, \.endDate, \.distance, \.pointCount, \.modeRaw]
            let chunks = (try? context.fetch(tracks)) ?? []

            let print = PlaceSummaries.print(of: all)
            placesPrint = print
            var seen = RouteAtlas.Seen()
            for chunk in chunks { seen.add(chunk) }
            travelledPrint = print ^ (seen.sum &* 31)
            guard print != shown || travelledPrint != known else { return }

            let home = HomeBase.find(in: all)
            travelled = (MilestoneProgress(stays: all, movements: chunks.filter { $0.mode != .flying }.map { ($0.startDate, $0.distance) }),
                         TravellerPortrait(stays: all, chunks: chunks, home: home))
            guard print != shown else { return }

            let cityNames = CityNames.canonical(for: all)
            let stamps = StampBook(stays: all)
            let life = LifeFirsts.find(stays: all, home: home, country: stamps.home)
            let pending = TagState.pending.rawValue
            let visits = all.map {
                TripFinder.Visit(arrival: $0.arrival, departure: $0.departure ?? $0.arrival, latitude: $0.latitude,
                                 longitude: $0.longitude, city: CityNames.key($0).flatMap { cityNames[$0] } ?? $0.city,
                                 countryCode: $0.countryCode)
            }
            let passingThrough = StampBook.passingThrough(all)
            places = Places(
                marks: all.map { PlaceDigest($0, cityNames: cityNames) },
                world: WorldInsights(stays: all),
                lightUp: LightUpInsights(stays: all),
                stamps: stamps,
                dots: MapDot.dots(for: all),
                legs: LongLeg.find(zip(all, visits).filter { !passingThrough.contains($0.0.persistentModelID) }.map(\.1)),
                foundTrips: TripFinder.find(visits),
                home: home, firsts: life.0, extremes: life.1,
                echoes: Echoes.find(stays: all, home: home),
                unnamed: all.count { $0.tagStateRaw == pending })
        }
    }

    /// Changes with anything the summaries are told from: the places themselves, the day it is,
    /// the language names are in and the passport held.
    nonisolated static func print(of stays: [Stay], now: Date = Date()) -> UInt64 {
        var hash = StableHash()
        hash.mix(Calendar.current.startOfDay(for: now))
        hash.mix(TimeZone.current.identifier)
        hash.mix(appLocale.identifier)
        hash.mix(Nationality.code)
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
    /// How many visits the dot stands for, and when the latest was.
    var visits = 1
    var last: Date = .distantPast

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
                dot.last = max(existing.last, stay.arrival)
            } else {
                dot.last = stay.arrival
            }
            byCell[key] = dot
        }
        return Array(byCell.values)
    }

    /// The part of the world the person lives in lately: the busiest stretch of the past year's
    /// places and the busy ones near it. Places spread over several continents framed together
    /// leave a map of the ocean and the continents between them.
    static func focus(_ dots: [MapDot]) -> [MapDot] {
        guard let newest = dots.map(\.last).max() else { return [] }
        let recent = dots.filter { $0.last > newest.addingTimeInterval(-365 * 86_400) }
        let pool = recent.reduce(0) { $0 + $1.visits } >= 20 ? recent : dots
        let size = 20.0
        var weight: [Int64: Int] = [:]
        for dot in pool { weight[cellKey(dot.coordinate.latitude, dot.coordinate.longitude, size: size), default: 0] += dot.visits }
        guard let busiest = weight.max(by: { $0.value < $1.value }) else { return dots }
        let centre = pool.first { cellKey($0.coordinate.latitude, $0.coordinate.longitude, size: size) == busiest.key }!.coordinate
        return pool.filter { dot in
            let key = cellKey(dot.coordinate.latitude, dot.coordinate.longitude, size: size)
            let near = abs(dot.coordinate.latitude - centre.latitude) <= 45
                && abs((dot.coordinate.longitude - centre.longitude).remainder(dividingBy: 360)) <= 45
            return key == busiest.key || (near && weight[key, default: 0] * 10 >= busiest.value)
        }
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
