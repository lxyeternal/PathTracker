import Foundation
import CoreLocation
import SwiftData
import Observation

/// A place the person calls home besides the one worked out for them, or in its stead: where
/// they grew up, their parents' flat, one of their own in another city. Going back to any of
/// them is going home, not a trip.
struct Home: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    /// "家", "老家", or whatever the person wrote.
    var name: String
    var latitude: Double
    var longitude: Double
    /// What stands there, as the map or the person's own visits call it.
    var place: String?
    var city: String?
    var countryCode: String?
    /// A whole town chosen by its name rather than one building. It tells how far from home
    /// somewhere is, but being in the middle of it isn't being in the flat.
    var isArea = false

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }

    /// The names offered for one, in the app's language.
    static var names: [String] {
        [String(localized: "家", bundle: .appLanguage), String(localized: "老家", bundle: .appLanguage),
         String(localized: "父母家", bundle: .appLanguage)]
    }

    /// A name that says which home it is; nil for plain "home" in any of the app's languages.
    static func ownName(_ name: String) -> String? { ["家", "Home", "自宅"].contains(name) ? nil : name }

    /// Whether somewhere is this very home, not only the town it's in.
    func holds(_ location: CLLocation) -> Bool { !isArea && self.location.distance(from: location) <= KnownPlaces.radius }
}

/// The homes set in Settings, kept in iCloud so every device agrees. A place marked as home on
/// its own page counts as well (`HomeArea`), and needs no entry here.
@MainActor
@Observable
final class Homes {
    static let shared = Homes()

    private(set) var all: [Home]
    private let key: String
    nonisolated private static let key = "places.homes"

    /// `key` is only for tests, which keep their own.
    init(key: String = key) {
        self.key = key
        all = Self.kept(under: key)
    }

    /// The homes as they are kept, for work done in the background.
    nonisolated static var stored: [Home] { kept(under: key) }

    nonisolated private static func kept(under key: String) -> [Home] {
        // iCloud first, so a change made on another device wins.
        let data = NSUbiquitousKeyValueStore.default.data(forKey: key) ?? UserDefaults.standard.data(forKey: key)
        return data.flatMap { try? JSONDecoder().decode([Home].self, from: $0) } ?? []
    }

    /// Puts a home down, with its name on every visit there. One already set at the same spot
    /// takes the new name.
    func add(_ home: Home, in context: ModelContext) {
        if let index = all.firstIndex(where: { $0.isArea == home.isArea && $0.location.distance(from: home.location) <= KnownPlaces.radius }) {
            all[index].name = home.name
        } else {
            all.append(home)
        }
        if !home.isArea { KnownPlaces.markHome(around: home.location, as: home.name, in: context) }
        save()
    }

    /// Calls a home something else, whether it was set in Settings or marked on its own page.
    func rename(_ entry: HomeEntry, to name: String, in context: ModelContext) {
        for index in all.indices where entry.covers(all[index]) { all[index].name = name }
        if !entry.isArea { KnownPlaces.markHome(around: entry.location, from: entry.name, as: name, in: context) }
        save()
    }

    /// Home no longer: going there is a trip again, and its visits go back to the names the map
    /// has for them.
    func remove(_ entry: HomeEntry, in context: ModelContext) {
        all.removeAll(where: entry.covers)
        if !entry.isArea { KnownPlaces.unmarkHome(around: entry.location, named: entry.name, in: context) }
        save()
    }

    /// Keeps step with a place's own page, where its name and kind were changed.
    func placeChanged(at location: CLLocation, isHome: Bool, name: String) {
        guard let index = all.firstIndex(where: { $0.holds(location) }) else { return }
        if isHome { all[index].name = name } else { all.remove(at: index) }
        save()
    }

    /// Homes out of a backup, where there is none yet.
    func restore(_ kept: [Home]) {
        let new = kept.filter { home in !all.contains { $0.id == home.id || $0.holds(home.location) } }
        guard !new.isEmpty else { return }
        all += new
        save()
    }

    func removeAll() {
        guard !all.isEmpty else { return }
        all = []
        save()
    }

    /// Takes in what another device changed.
    func observeOtherDevices() {
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: NSUbiquitousKeyValueStore.default, queue: .main) { note in
            let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
            guard keys.contains(Self.key) else { return }
            MainActor.assumeIsolated {
                Homes.shared.all = Homes.stored
                PlaceSummaries.shared.refresh()
            }
        }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(all) else { return }
        NSUbiquitousKeyValueStore.default.set(data, forKey: key)
        UserDefaults.standard.set(data, forKey: key)
        NSUbiquitousKeyValueStore.default.synchronize()
        // What counts as a trip, and where is home, follows at once.
        PlaceSummaries.shared.refresh()
    }
}

/// Somewhere that counts as home when a trip is told from going home, and when it did.
struct HomeArea: Sendable {
    let location: CLLocation
    let name: String?
    /// Nil for always, as for a home set in Settings.
    let spans: [DateInterval]?

    /// A place marked as home counts this long around each time the person was there. It takes
    /// in a hometown seen once a year, though the lunar new year moves by weeks, and leaves out
    /// a flat given up long ago: a weekend back in that city is a trip.
    static let reach: TimeInterval = 400 * 86_400

    func counts(at date: Date) -> Bool { spans?.contains { $0.contains(date) } ?? true }

    /// Every home: the ones set in Settings and the places marked as one.
    static func all(marked stays: [Stay], set homes: [Home] = Homes.stored) -> [HomeArea] {
        var visits: [Int64: [Stay]] = [:]
        for stay in stays where stay.categoryRaw == "home" {
            // Squares of about two kilometres: near enough for telling one town from another.
            visits[Int64((stay.latitude * 50).rounded()) &* 1_000_003 &+ Int64((stay.longitude * 50).rounded()), default: []].append(stay)
        }
        let marked = visits.values.map { visits in
            var spans: [DateInterval] = []
            for visit in visits.sorted(by: { $0.arrival < $1.arrival }) {
                let span = DateInterval(start: visit.arrival.addingTimeInterval(-reach),
                                        end: max(visit.arrival, visit.departure ?? visit.arrival).addingTimeInterval(reach))
                if let last = spans.last, span.start <= last.end {
                    spans[spans.count - 1].end = max(last.end, span.end)
                } else {
                    spans.append(span)
                }
            }
            return HomeArea(location: visits[0].location, name: visits.lazy.compactMap(\.customName).first, spans: spans)
        }
        return homes.map { HomeArea(location: $0.location, name: $0.name, spans: nil) } + marked
    }
}

/// Areas of about twenty kilometres with the days spent in each: the one with the most is where
/// someone lives. Compared by distance rather than by the name of the city, which changes with
/// the system language ("上海", "Shanghai").
struct DayAreas {
    private var areas: [Int64: (days: Set<Date>, latitude: Double, longitude: Double, count: Int)] = [:]

    mutating func add(latitude: Double, longitude: Double, on day: Date) {
        let key = Int64((latitude * 5).rounded()) &* 1_000_003 &+ Int64((longitude * 5).rounded())
        var area = areas[key] ?? ([], 0, 0, 0)
        area.days.insert(day)
        area.latitude += latitude
        area.longitude += longitude
        area.count += 1
        areas[key] = area
    }

    /// Nil under five days, which say nothing yet. Of two with as many days, the one with more
    /// visits and then the one further north, so the same history always gives the same home.
    var home: CLLocation? {
        guard let best = areas.values.max(by: { ($0.days.count, $0.count, $0.latitude) < ($1.days.count, $1.count, $1.latitude) }),
              best.days.count >= 5 else { return nil }
        return CLLocation(latitude: best.latitude / Double(best.count), longitude: best.longitude / Double(best.count))
    }
}

/// Where home is today: the area most of the last two months' days were spent in, and every
/// place called home.
struct HomeBases: Sendable {
    /// Closer than this to one of them is being at home.
    static let awayDistance: CLLocationDistance = 50_000

    let usual: CLLocation
    var called: [HomeArea] = []
    /// The last place before today, to tell a stop on the way home from somewhere visited.
    var before: CLLocation?

    /// How far somewhere is from the nearest home, and where that home is.
    func nearest(to place: CLLocation) -> (distance: CLLocationDistance, home: CLLocation) {
        ([usual] + called.map(\.location)).map { (place.distance(from: $0), $0) }.min { $0.0 < $1.0 } ?? (place.distance(from: usual), usual)
    }

    func isAway(_ place: CLLocation) -> Bool { nearest(to: place).distance > Self.awayDistance }

    /// Whether two places are both home, and not the same one.
    func areDifferentHomes(_ one: CLLocation, _ other: CLLocation) -> Bool {
        let one = nearest(to: one), other = nearest(to: other)
        return one.distance <= Self.awayDistance && other.distance <= Self.awayDistance && one.home.distance(from: other.home) > Self.awayDistance
    }

    /// What the home at a place is called, if it has a name.
    func name(at place: CLLocation) -> String? {
        called.filter { $0.name != nil && $0.location.distance(from: place) <= Self.awayDistance }
            .min { $0.location.distance(from: place) < $1.location.distance(from: place) }?.name
    }

    static func find(in context: ModelContext, now: Date = Date()) -> HomeBases? {
        let since = now.addingTimeInterval(-60 * 86_400), lately = now.addingTimeInterval(-HomeArea.reach)
        let stays = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival >= since }))) ?? []
        guard let usual = usual(among: stays) else { return nil }
        let marked = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.categoryRaw == "home" && $0.arrival >= lately }))) ?? []
        let today = Calendar.current.startOfDay(for: now)
        let before = stays.filter { !$0.isRecalled && ($0.departure ?? .distantFuture) <= today }.max { $0.arrival < $1.arrival }
        return HomeBases(usual: usual, called: HomeArea.all(marked: marked), before: before?.location)
    }

    /// The same, looked for in the background while a page opens.
    static func find(in container: ModelContainer) async -> HomeBases? {
        await Task.detached(priority: .userInitiated) { find(in: ModelContext(container)) }.value
    }

    /// The area most of these visits' days were spent in.
    static func usual(among stays: [Stay], calendar: Calendar = .current) -> CLLocation? {
        var areas = DayAreas()
        for stay in stays { areas.add(latitude: stay.latitude, longitude: stay.longitude, on: calendar.startOfDay(for: stay.arrival)) }
        return areas.home
    }
}
