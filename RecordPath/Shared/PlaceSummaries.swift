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
    private(set) var world = WorldInsights()
    private(set) var lightUp = LightUpInsights()
    /// Passport stamps, province seals and city stamps.
    private(set) var stamps = StampBook()
    private(set) var milestones = MilestoneProgress()
    /// One dot per ~500 m area, for the maps.
    private(set) var dots: [MapDot] = []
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
                self.refresh()
            }
        }
        refresh()
    }

    /// Places just deleted leave what's kept here at once, not at the next refresh: reading
    /// one after its data is gone stops the app, and recording deletes a stop that turned
    /// out too short while the summaries wait minutes in the background.
    private func dropDeleted(_ deleted: Set<PersistentIdentifier>) {
        guard !deleted.isEmpty, stays.contains(where: { deleted.contains($0.persistentModelID) }) else { return }
        stays.removeAll { deleted.contains($0.persistentModelID) }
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
            self?.refresh()
        }
    }

    /// How long a refresh waits: a moment while the app is in front, and in the background
    /// long enough that there's at most one every few minutes.
    nonisolated static func delay(active: Bool, sinceLast: TimeInterval) -> TimeInterval {
        active ? 1.5 : max(1.5, backgroundInterval - sinceLast)
    }

    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var needsAnother = false

    /// Works everything out on a background context, then swaps the results in. Places in
    /// the results are looked up again in the main context by id, which costs nothing until
    /// a view reads them.
    func refresh() {
        guard let context else { return }
        guard !isRefreshing else { needsAnother = true; return }
        isRefreshing = true
        lastRefresh = Date()
        let container = context.container
        Task {
            let started = Date()
            let result = await Task.detached(priority: .userInitiated) { Computed(container: container) }.value
            let mainStarted = Date()
            // A place deleted while this was worked out still gets an object from `model(for:)`,
            // one with nothing behind it; only places that are still there are kept.
            let alive = (try? context.fetchIdentifiers(FetchDescriptor<Stay>())).map(Set.init)
            func isThere(_ id: PersistentIdentifier) -> Bool { alive?.contains(id) ?? true }
            stays = result.ids.filter(isThere).compactMap { context.model(for: $0) as? Stay }
            var rehomed = result.world.rehomed(in: context)
            rehomed.landmarks.removeAll { !isThere($0.persistentModelID) }
            rehomed.frequentPlaces.removeAll { !isThere($0.representative.persistentModelID) }
            world = rehomed
            lightUp = result.lightUp
            stamps = result.stamps
            onStamps?(result.stamps)
            milestones = result.milestones
            dots = result.dots
            foundTrips = result.foundTrips
            home = result.home
            firsts = result.firsts
            extremes = result.extremes
            portrait = result.portrait
            echoes = result.echoes
            unnamed = result.unnamed
            revision += 1
            #if DEBUG
            Diagnostics.record("summaries background=\(Int(mainStarted.timeIntervalSince(started) * 1000))ms main=\(Int(Date().timeIntervalSince(mainStarted) * 1000))ms")
            #endif
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            if ms > 1500 { Diagnostics.record("summaries stays=\(result.ids.count) took=\(ms)ms") }
            isRefreshing = false
            if needsAnother {
                needsAnother = false
                setNeedsRefresh()
            }
        }
    }

    func stay(_ id: PersistentIdentifier) -> Stay? { context?.model(for: id) as? Stay }

    /// Drops places about to be deleted, so no screen touches them before the next refresh.
    func forget(_ ids: Set<PersistentIdentifier>) {
        stays.removeAll { ids.contains($0.persistentModelID) }
        world.landmarks.removeAll { ids.contains($0.persistentModelID) }
        world.frequentPlaces.removeAll { ids.contains($0.representative.persistentModelID) }
        dots.removeAll { ids.contains($0.id) }
        setNeedsRefresh()
    }

    /// The background half: its own context, its own copies of the places.
    private struct Computed: @unchecked Sendable {
        var ids: [PersistentIdentifier] = []
        var world = WorldInsights()
        var lightUp = LightUpInsights()
        var stamps = StampBook()
        var milestones = MilestoneProgress()
        var dots: [MapDot] = []
        var foundTrips: [TripFinder.Found] = []
        var home: HomeBase?
        var firsts: [LifeFirst] = []
        var extremes = LifeExtremes()
        var portrait = TravellerPortrait()
        var echoes: [Echo] = []
        var unnamed = 0

        init(container: ModelContainer) {
            let context = ModelContext(container)
            let all = (try? context.fetch(FetchDescriptor<Stay>(sortBy: [SortDescriptor(\.arrival, order: .reverse)]))) ?? []
            let chunks = (try? context.fetch(FetchDescriptor<TrackChunk>())) ?? []
            ids = all.map(\.persistentModelID)
            let pending = TagState.pending.rawValue
            unnamed = all.count { $0.tagStateRaw == pending }
            world = WorldInsights(stays: all)
            lightUp = LightUpInsights(stays: all)
            stamps = StampBook(stays: all)
            milestones = MilestoneProgress(stays: all, movements: chunks.filter { $0.mode != .flying }.map { ($0.startDate, $0.distance) })
            dots = MapDot.dots(for: all)
            let cityNames = CityNames.canonical(for: all)
            foundTrips = TripFinder.find(all.map {
                TripFinder.Visit(arrival: $0.arrival, departure: $0.departure ?? $0.arrival, latitude: $0.latitude,
                                 longitude: $0.longitude, city: CityNames.key($0).flatMap { cityNames[$0] } ?? $0.city,
                                 countryCode: $0.countryCode)
            })
            home = HomeBase.find(in: all)
            (firsts, extremes) = LifeFirsts.find(stays: all, home: home, country: stamps.home)
            portrait = TravellerPortrait(stays: all, chunks: chunks, home: home)
            echoes = Echoes.find(stays: all, home: home)
        }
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
