import Foundation
import SwiftData
import CoreLocation

// MARK: - Day timeline

/// A chunk's first and last points, read once: its points are stored packed, and the timeline
/// asks for its ends every time the page is drawn. Kept until the chunk's points change.
extension TrackChunk {
    var firstPoint: TrackPoint? { ChunkEnds.shared.ends(of: self)?.first }
    var lastPoint: TrackPoint? { ChunkEnds.shared.ends(of: self)?.last }
}

final class ChunkEnds: @unchecked Sendable {
    static let shared = ChunkEnds()

    struct Ends {
        var count: Int
        var start: Date
        var end: Date
        var first: TrackPoint
        var last: TrackPoint
    }

    private let lock = NSLock()
    private var cache: [ObjectIdentifier: Ends] = [:]
    /// Reads of the packed points, for the tests.
    private(set) var decodes = 0

    func ends(of chunk: TrackChunk) -> Ends? {
        let id = ObjectIdentifier(chunk)
        let count = chunk.pointCount, start = chunk.startDate, end = chunk.endDate
        lock.lock()
        // The same object with the same span and count holds the same points.
        if let ends = cache[id], ends.count == count, ends.start == start, ends.end == end {
            lock.unlock()
            return ends
        }
        lock.unlock()
        let points = chunk.points
        guard let first = points.first, let last = points.last else { return nil }
        let ends = Ends(count: count, start: start, end: end, first: first, last: last)
        lock.lock()
        if cache.count > 20_000 { cache.removeAll() }
        cache[id] = ends
        decodes += 1
        lock.unlock()
        return ends
    }
}

struct Move: Identifiable {
    let chunks: [TrackChunk]
    /// Two moves can begin at the same instant (a gap drawn from a place's departure beside a
    /// ride recorded from it), so the first chunk tells them apart, not the start alone.
    var id: String {
        let first = chunks.first.map { "\(ObjectIdentifier($0).hashValue)" } ?? ""
        return "\(start.timeIntervalSince1970)-\(first)"
    }
    var start: Date { chunks.first?.startDate ?? .distantPast }
    var end: Date { chunks.last?.endDate ?? .distantPast }
    var distance: Double { chunks.reduce(0) { $0 + $1.distance } }
    /// Time spent moving: a pause between two parts of one walk isn't part of it.
    var duration: TimeInterval { chunks.reduce(0) { $0 + max(0, $1.endDate.timeIntervalSince($1.startDate)) } }
    /// Put in by hand, not recorded.
    var isDrawn: Bool { !chunks.isEmpty && chunks.allSatisfy(DrawnRoute.isDrawn) }

    var mode: MovementMode {
        Dictionary(grouping: chunks, by: \.mode)
            .max { $0.value.reduce(0) { $0 + $1.distance } < $1.value.reduce(0) { $0 + $1.distance } }?.key ?? .unknown
    }
}

enum TimelineEntry: Identifiable {
    /// A visit: the stay it began with and, when the person only moved about within the same
    /// place (one building of a campus to another), the stays that carried it on.
    case stay(Stay, rest: [Stay])
    case move(Move)

    var id: String {
        switch self {
        case .stay(let stay, _): "stay-\(stay.id)"
        case .move(let move): "move-\(move.id)"
        }
    }

    var start: Date {
        switch self {
        case .stay(let stay, _): stay.arrival
        case .move(let move): move.start
        }
    }
}

/// Where the record of a day stops and picks up again some way off: the way between is to be
/// put in by hand. Either end may be open, when the way is put in from nothing.
struct RouteGap: Identifiable {
    struct End {
        var coordinate: CLLocationCoordinate2D
        /// The place's name; none at the end of a journey, which is named from the map.
        var name: String?
        var at: Date
        /// The place this end is, whose stay gives way to the journey if it needs the time.
        var stay: Stay?
    }

    var id: String
    var from: End?
    var to: End?
    /// How the journeys either side were travelled, when the break is on the way.
    var modeBefore: MovementMode?
    var modeAfter: MovementMode?

    static var open: RouteGap { RouteGap(id: UUID().uuidString) }

    /// What the break is, as it was recorded: when and where it starts and ends. Unlike `id`, it
    /// stays the same when the journeys either side are split again or travelled another way,
    /// and from one launch to the next, so a break let be stays let be.
    var key: String {
        func spot(_ end: End?) -> String {
            guard let end else { return "-" }
            let lat = (end.coordinate.latitude * 10_000).rounded(), lon = (end.coordinate.longitude * 10_000).rounded()
            return "\(Int(end.at.timeIntervalSince1970))@\(Int(lat)),\(Int(lon))"
        }
        return "\(spot(from))>\(spot(to))"
    }

    /// The way the journeys either side suggest: the same on both, or the only one there is.
    var suggestedMode: MovementMode? {
        switch (modeBefore, modeAfter) {
        case let (before?, after?): before == after ? before : nil
        case let (before?, nil): before
        case let (nil, after?): after
        default: nil
        }
    }
}

/// Breaks the person let be: nothing to put in there. Kept on this phone; the newest few hundred.
enum DismissedGaps {
    static let key = "timeline.dismissedGaps"

    static func ids(in stored: String) -> Set<String> {
        Set(stored.split(separator: "\n").map(String.init))
    }

    static func adding(_ id: String, to stored: String) -> String {
        let kept = stored.split(separator: "\n").map(String.init).filter { $0 != id }
        return (kept.suffix(299) + [id]).joined(separator: "\n")
    }

    static func removing(_ id: String, from stored: String) -> String {
        stored.split(separator: "\n").map(String.init).filter { $0 != id }.joined(separator: "\n")
    }
}

enum Timeline {
    /// Interleaves stays with the movement between them, newest last.
    static func entries(stays: [Stay], chunks: [TrackChunk]) -> [TimelineEntry] {
        let stays = stays.sorted { $0.arrival < $1.arrival }
        let chunks = chunks.sorted { $0.startDate < $1.startDate }
        var visits: [[Stay]] = []
        for stay in stays {
            if let last = visits.last?.last, continues(last, stay) {
                visits[visits.count - 1].append(stay)
            } else {
                visits.append([stay])
            }
        }
        var entries: [TimelineEntry] = visits.map { .stay($0[0], rest: Array($0.dropFirst())) }

        // A journey is everything recorded between two visits. Recording can stop for a few
        // minutes inside one (waiting at a crossing, the phone losing its fix): the parts
        // either side are still one walk, not two.
        var journey: [TrackChunk] = []
        func closeJourney() {
            // Where recording broke off on the way, the journey shows as two, with the break
            // between them to be filled in.
            for piece in pieces(of: journey) {
                for leg in legs(of: piece) where leg.reduce(0, { $0 + $1.distance }) > 50 {
                    entries.append(.move(Move(chunks: leg)))
                }
            }
            journey = []
        }
        for chunk in chunks {
            if let last = journey.last {
                let gap = chunk.startDate.timeIntervalSince(last.endDate)
                let stayBetween = stays.contains { $0.arrival >= last.endDate.addingTimeInterval(-60) && $0.arrival <= chunk.startDate }
                if gap > journeyGap || stayBetween { closeJourney() }
            }
            journey.append(chunk)
        }
        closeJourney()
        // Walking from one part of a place to another is part of being there, not a journey.
        let within = visits.compactMap { visit in visit.count > 1 ? visit[0].arrival..<visit[visit.count - 1].arrival : nil }
        entries.removeAll { entry in
            guard case .move(let move) = entry else { return false }
            return within.contains { $0.contains(move.start) }
                || stays.contains { !$0.isRecalled && $0.arrival <= move.start && ($0.departure ?? .distantFuture) >= move.end && Self.stays(move, near: $0) }
        }
        return entries.sorted { $0.start < $1.start }
    }

    /// One day's page: the visits that touch it, a night at home on both days, and the journeys
    /// that set off on it, whole, even when they arrive after midnight; with the tracks those
    /// journeys and the day's other bits of movement were drawn from. Pass what was recorded
    /// for some hours either side, so a journey over midnight can be seen whole and placed.
    /// `before` is what came just before the day's first entry, for a break across midnight.
    static func day(_ interval: DateInterval, stays: [Stay], chunks: [TrackChunk], now: Date = Date())
        -> (entries: [TimelineEntry], chunks: [TrackChunk], before: TimelineEntry?) {
        let all = entries(stays: stays, chunks: chunks)
        var inMoves = Set<ObjectIdentifier>(), kept = Set<ObjectIdentifier>()
        var shown = all.filter { entry in
            switch entry {
            case .stay(let first, let rest):
                return first.arrival < interval.end && ((rest.last ?? first).departure ?? now) > interval.start
            case .move(let move):
                let ids = move.chunks.map(ObjectIdentifier.init)
                inMoves.formUnion(ids)
                guard interval.contains(move.start), move.start < interval.end else { return false }
                kept.formUnion(ids)
                return true
            }
        }
        // A journey that ran on past midnight ends the day where it arrived, home or a hotel:
        // the day closes on a place, and the next opens from the same one.
        if case .move(let last)? = shown.last, last.end >= interval.end,
           let index = all.firstIndex(where: { $0.id == shown.last?.id }), index + 1 < all.count,
           case .stay = all[index + 1] {
            shown.append(all[index + 1])
        }
        // Bits too short to be a journey are drawn on the day they were recorded.
        let tracks = chunks.filter { chunk in
            let id = ObjectIdentifier(chunk)
            return kept.contains(id) || (!inMoves.contains(id) && chunk.startDate >= interval.start && chunk.startDate < interval.end)
        }
        let before = shown.first.flatMap { first in all.firstIndex { $0.id == first.id } }.flatMap { $0 > 0 ? all[$0 - 1] : nil }
        return (shown, tracks, before)
    }

    /// How far either side of a day to look for a journey over midnight.
    static let dayReach: TimeInterval = 12 * 3600

    /// How long recording can stop between two visits and still be one journey. Longer than
    /// this with no visit in between and recording was off, not paused at a kerb.
    static let journeyGap: TimeInterval = 45 * 60

    /// How long someone can be out between two parts of one place and still be on one visit.
    static let sameVisitGap: TimeInterval = 20 * 60
    /// How far apart two parts of one place can be: a campus, not two offices across town.
    static let sameVisitDistance: CLLocationDistance = 1_000

    /// Whether `next` carries on the visit `stay` began: the person gave both the same name and
    /// type, and went from one to the other within minutes.
    static func continues(_ stay: Stay, _ next: Stay) -> Bool {
        guard let name = stay.customName, name == next.customName,
              let type = stay.categoryRaw, type == next.categoryRaw, PlaceCategory.chosenRawValues.contains(type),
              !stay.isRecalled, !next.isRecalled,
              let left = stay.departure else { return false }
        let away = next.arrival.timeIntervalSince(left)
        return away > -60 && away < sameVisitGap && stay.location.distance(from: next.location) <= sameVisitDistance
    }

    /// Whether a journey never left the surroundings of a place: a weak fix indoors, or a few
    /// steps around the door. One put in by hand is always a journey.
    static func stays(_ move: Move, near stay: Stay) -> Bool {
        !move.isDrawn && move.chunks.allSatisfy { chunk in
            [chunk.minLatitude, chunk.maxLatitude].allSatisfy { latitude in
                [chunk.minLongitude, chunk.maxLongitude].allSatisfy { longitude in
                    stay.location.distance(from: CLLocation(latitude: latitude, longitude: longitude)) <= breakDistance
                }
            }
        }
    }

    /// How far apart two places must be for the way between them to be worth putting in.
    static let placeGap: CLLocationDistance = 150
    /// How far a journey must stop short of a place, or of its own next part, to be a break
    /// in the recording rather than the few steps around a door or a weak fix.
    static let breakDistance: CLLocationDistance = 300

    /// A journey cut where the record jumps: one part ends and the next picks up somewhere
    /// else, with nothing recorded between. Parts recorded straight on share their join, so
    /// only parts with time between them are looked at.
    static func pieces(of chunks: [TrackChunk]) -> [[TrackChunk]] {
        var pieces: [[TrackChunk]] = []
        for chunk in chunks {
            if let last = pieces.last?.last, chunk.startDate > last.endDate,
               let end = last.lastPoint, let start = chunk.firstPoint,
               end.location.distance(from: start.location) > breakDistance {
                pieces.append([chunk])
            } else if pieces.isEmpty {
                pieces.append([chunk])
            } else {
                pieces[pieces.count - 1].append(chunk)
            }
        }
        return pieces
    }

    /// The break between two entries in the order they happened, if the record stops at one
    /// spot and picks up again some way off.
    static func gap(after earlier: TimelineEntry, before later: TimelineEntry) -> RouteGap? {
        let from: RouteGap.End, to: RouteGap.End
        var modeBefore: MovementMode?, modeAfter: MovementMode?
        switch earlier {
        case .stay(let first, let rest):
            let last = rest.last ?? first
            guard let left = last.departure else { return nil }
            from = RouteGap.End(coordinate: last.coordinate, name: last.displayName, at: left, stay: last)
        case .move(let move):
            guard let point = move.chunks.last?.lastPoint else { return nil }
            from = RouteGap.End(coordinate: point.coordinate, name: nil, at: move.end, stay: nil)
            modeBefore = move.mode
        }
        switch later {
        case .stay(let first, _):
            to = RouteGap.End(coordinate: first.coordinate, name: first.displayName, at: first.arrival, stay: first)
        case .move(let move):
            guard let point = move.chunks.first?.firstPoint else { return nil }
            to = RouteGap.End(coordinate: point.coordinate, name: nil, at: move.start, stay: nil)
            modeAfter = move.mode
        }
        let bothPlaces = from.stay != nil && to.stay != nil
        // A place found in a photo has no time of leaving to meet a journey at.
        if !bothPlaces, from.stay?.isRecalled == true || to.stay?.isRecalled == true { return nil }
        let apart = CLLocation(latitude: from.coordinate.latitude, longitude: from.coordinate.longitude)
            .distance(from: CLLocation(latitude: to.coordinate.latitude, longitude: to.coordinate.longitude))
        guard apart > (bothPlaces ? placeGap : breakDistance) else { return nil }
        return RouteGap(id: gapID(after: earlier, before: later), from: from, to: to, modeBefore: modeBefore, modeAfter: modeAfter)
    }

    /// Every break in a day's entries, earliest first; with `before`, the one from the day
    /// before into its first entry too.
    static func gaps(in entries: [TimelineEntry], after before: TimelineEntry? = nil) -> [RouteGap] {
        let all = (before.map { [$0] } ?? []) + entries
        return zip(all, all.dropFirst()).compactMap { gap(after: $0, before: $1) }
    }

    /// The id a break between these two would have, to look it up.
    static func gapID(after earlier: TimelineEntry, before later: TimelineEntry) -> String {
        "\(earlier.id)>\(later.id)"
    }

    /// A journey split where the way of travelling changes (walk, bus, walk), each a move of
    /// its own. A bit too short to count (crossing a car park) stays with its neighbour.
    static func legs(of chunks: [TrackChunk]) -> [[TrackChunk]] {
        var legs: [[TrackChunk]] = []
        for chunk in chunks {
            if let last = legs.last?.last, last.mode == chunk.mode {
                legs[legs.count - 1].append(chunk)
            } else {
                legs.append([chunk])
            }
        }
        func minor(_ leg: [TrackChunk]) -> Bool {
            let distance = leg.reduce(0) { $0 + $1.distance }
            let duration = (leg.last?.endDate ?? .distantPast).timeIntervalSince(leg.first?.startDate ?? .distantPast)
            // A way put in by hand has the way the person chose: it is never folded into another.
            return leg.first?.mode != .flying && !leg.allSatisfy(DrawnRoute.isDrawn) && (distance < 300 || duration < 120)
        }
        while legs.count > 1, let index = legs.indices.filter({ minor(legs[$0]) })
            .min(by: { legs[$0].reduce(0) { $0 + $1.distance } < legs[$1].reduce(0) { $0 + $1.distance } }) {
            let target = index == 0 ? 1 : index - 1
            if target < index { legs[target] += legs[index] } else { legs[target] = legs[index] + legs[target] }
            legs.remove(at: index)
            // Neighbours that now share a way of travelling join up.
            var joined: [[TrackChunk]] = []
            for leg in legs {
                if let last = joined.last, Move(chunks: last).mode == Move(chunks: leg).mode {
                    joined[joined.count - 1] += leg
                } else {
                    joined.append(leg)
                }
            }
            legs = joined
        }
        return legs
    }
}

// MARK: - World

struct CountrySummary: Identifiable, Hashable {
    let code: String
    let name: String
    var days: Set<Date> = []
    var cities: [String: Int] = [:]
    var landmarks: [String] = []
    var firstVisit: Date = .distantFuture
    var lastVisit: Date = .distantPast

    var id: String { code }
    var flag: String { .flag(for: code) }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.code == rhs.code && lhs.days == rhs.days }
    func hash(into hasher: inout Hasher) { hasher.combine(code) }
}

struct FrequentPlace: Identifiable {
    let representative: Stay
    let visits: Int
    let totalTime: TimeInterval
    var id: UUID { representative.id }
}

/// A city visited, for the city cards: where it is and how much time was spent there.
struct CitySummary: Identifiable, Hashable {
    /// `CityNames.key` of its stays: "JP|东京".
    let key: String
    let name: String
    let countryCode: String
    var days: Int
    var center: CLLocationCoordinate2D
    var lastVisit: Date

    var id: String { key }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key && lhs.days == rhs.days }
    func hash(into hasher: inout Hasher) { hasher.combine(key) }
}

struct WorldInsights {
    var countries: [CountrySummary] = []
    var cityCount = 0
    /// Most days first.
    var cities: [CitySummary] = []
    var landmarks: [Stay] = []
    var frequentPlaces: [FrequentPlace] = []
    var trackedDays = 0
    var firstDay: Date?

    init() {}

    /// With `end`, the insights as they stood then: only what had begun before it, each stay cut
    /// off there, and without the frequent places, which a look back has no use for.
    init(stays: [Stay], until end: Date? = nil, basics: PlaceBasics? = nil) {
        let calendar = Calendar.current
        let stays = end.map { end in stays.filter { $0.arrival < end } } ?? stays
        var byCountry: [String: CountrySummary] = [:]
        var cities = Set<String>()
        var days = Set<Date>()
        var landmarkNames = Set<String>()
        var cityTally: [String: (name: String, code: String, days: Set<Date>, lat: Double, lon: Double, count: Int, last: Date)] = [:]
        let basics = (end == nil ? basics : nil) ?? PlaceBasics(stays)
        // Blips and window-seat photos count as days recorded, not as countries or cities visited.
        let cityNames = basics.cityNames, passingThrough = basics.passingThrough

        for stay in stays {
            let leaving = min(stay.departure ?? Date(), end?.addingTimeInterval(-1) ?? .distantFuture)
            let interval = DateInterval(start: stay.arrival, end: max(leaving, stay.arrival))
            let stayDays = calendar.days(in: interval)
            days.formUnion(stayDays)
            guard let code = stay.countryCode, !passingThrough.contains(stay.persistentModelID) else { continue }
            var summary = byCountry[code] ?? CountrySummary(code: code, name: Self.countryName(code: code, fallback: stay.country))
            summary.days.formUnion(stayDays)
            summary.firstVisit = min(summary.firstVisit, stay.arrival)
            summary.lastVisit = max(summary.lastVisit, stay.departure ?? Date())
            if let key = CityNames.key(stay), let city = cityNames[key] {
                summary.cities[city, default: 0] += 1
                cities.insert("\(code)|\(city)")
                let cityKey = "\(code)|\(city)"
                var entry = cityTally[cityKey] ?? (city, code, [], 0, 0, 0, .distantPast)
                entry.days.formUnion(stayDays)
                entry.lat += stay.latitude
                entry.lon += stay.longitude
                entry.count += 1
                entry.last = max(entry.last, stay.departure ?? Date())
                cityTally[cityKey] = entry
            }
            // By name within a city: another town's "Old Town" is another place.
            if stay.isLandmark, let name = stay.placeName, landmarkNames.insert("\(name)|\(stay.city ?? "")").inserted {
                summary.landmarks.append(name)
                landmarks.append(stay)
            }
            byCountry[code] = summary
        }

        countries = byCountry.values.sorted { $0.days.count > $1.days.count }
        cityCount = cities.count
        self.cities = cityTally.map { key, entry in
            CitySummary(key: key, name: entry.name, countryCode: entry.code, days: entry.days.count,
                        center: CLLocationCoordinate2D(latitude: entry.lat / Double(entry.count), longitude: entry.lon / Double(entry.count)),
                        lastVisit: entry.last)
        }
        .sorted { ($0.days, $0.lastVisit) > ($1.days, $1.lastVisit) }
        trackedDays = days.count
        firstDay = days.min()
        landmarks.sort { $0.arrival > $1.arrival }
        if end == nil { frequentPlaces = Self.clusters(of: stays) }
    }

    /// The same insights pointing at another context's copies of the places.
    func rehomed(in context: ModelContext) -> WorldInsights {
        var copy = self
        copy.landmarks = landmarks.compactMap { context.model(for: $0.persistentModelID) as? Stay }
        copy.frequentPlaces = frequentPlaces.compactMap { place in
            (context.model(for: place.representative.persistentModelID) as? Stay).map {
                FrequentPlace(representative: $0, visits: place.visits, totalTime: place.totalTime)
            }
        }
        return copy
    }

    static func countryName(code: String, fallback: String?) -> String {
        appLocale.regionName(code) ?? fallback ?? code
    }

    /// Groups stays within 150 m of each other; places visited at least three times. Cluster
    /// centres sit in a grid of 150 m cells, so each stay only looks at the cells around it.
    private static func clusters(of stays: [Stay]) -> [FrequentPlace] {
        var clusters: [(center: Stay, location: CLLocation, members: [Stay])] = []
        var grid: [Int64: [Int]] = [:]
        let cell = KnownPlaces.radius
        func coordinates(_ stay: Stay) -> (Int64, Int64) {
            // Metres east and north, near enough for picking neighbouring cells.
            let y = stay.latitude * 111_320
            let x = stay.longitude * 111_320 * cos(stay.latitude * .pi / 180)
            return (Int64((x / cell).rounded(.down)), Int64((y / cell).rounded(.down)))
        }
        func key(_ x: Int64, _ y: Int64) -> Int64 { x &* 1_000_003 &+ y }
        let durations = stays.map(\.duration)
        for index in stays.indices.sorted(by: { durations[$0] > durations[$1] }) {
            let stay = stays[index]
            let location = stay.location
            let (x, y) = coordinates(stay)
            var found: Int?
            search: for dx in -1...1 {
                for dy in -1...1 {
                    for candidate in grid[key(x + Int64(dx), y + Int64(dy))] ?? []
                    where clusters[candidate].location.distance(from: location) <= KnownPlaces.radius {
                        found = candidate
                        break search
                    }
                }
            }
            if let found {
                clusters[found].members.append(stay)
            } else {
                grid[key(x, y), default: []].append(clusters.count)
                clusters.append((stay, location, [stay]))
            }
        }
        return clusters
            .filter { $0.members.count >= 3 }
            .map { cluster in
                let named = cluster.members.first { $0.customName != nil } ?? cluster.center
                return FrequentPlace(representative: named, visits: cluster.members.count,
                                     totalTime: cluster.members.reduce(0) { $0 + $1.duration })
            }
            .sorted { $0.totalTime > $1.totalTime }
            .prefix(12)
            .map { $0 }
    }
}

// MARK: - City names

/// The same city can be stored under two names ("上海" and "Shanghai") when places were named
/// while the device used different languages. Names in one country whose places lie within
/// 25 km are one city, shown under the name that fits the app's language.
enum CityNames {
    static func key(_ stay: Stay) -> String? {
        city(of: stay).map { "\(stay.countryCode ?? "")|\($0)" }
    }

    /// The city a place is in, as its lookup named it. Where that got no further than a province of China ("四川"),
    /// the city its position is in.
    static func city(of stay: Stay) -> String? {
        guard stay.countryCode == "CN", stay.city.map(ChinaCities.isOnlyProvince) ?? true,
              let province = Province.containing(countryCode: "CN", region: stay.region, city: stay.city) else { return stay.city }
        return ChinaCities.containing(stay.coordinate, province: province, city: nil)?.name ?? stay.city
    }

    /// Maps each `key(_:)` to the city name to show.
    static func canonical(for stays: [Stay]) -> [String: String] {
        struct Name { var name: String; var country: String; var lat = 0.0; var lon = 0.0; var count = 0; var provinces: Set<Province> = []; var seat: ChinaCity? }
        var names: [String: Name] = [:]
        for stay in stays {
            guard let city = city(of: stay) else { continue }
            let key = "\(stay.countryCode ?? "")|\(city)"
            var entry = names[key] ?? Name(name: city, country: stay.countryCode ?? "")
            if stay.countryCode == "CN", let province = Province.containing(countryCode: "CN", region: stay.region, city: stay.city) {
                entry.provinces.insert(province)
                if entry.seat == nil { entry.seat = ChinaCities.containing(stay.coordinate, province: province, city: city) }
            }
            entry.lat += stay.latitude
            entry.lon += stay.longitude
            entry.count += 1
            names[key] = entry
        }
        let keys = Array(names.keys)
        let centers = keys.map { key in
            let n = names[key]!
            return (country: n.country, location: CLLocation(latitude: n.lat / Double(n.count), longitude: n.lon / Double(n.count)))
        }

        // Union names that are the same city.
        // Beijing, Tianjin, Shanghai and Chongqing are one city each, however far out its towns. What is close to
        // such a town isn't part of the city for that.
        var municipality: [String: Province] = [:], towns: Set<String> = []
        let plain = keys.map { key -> String in
            let name = names[key]!.name, provinces = names[key]!.provinces
            let bare = name.count > 2 && name.hasSuffix("市") ? String(name.dropLast()) : name
            guard provinces.count == 1, let one = provinces.first, ChinaCities.municipalities.contains(one.id) else { return bare }
            municipality[key] = one
            if ![one.chineseName, one.chineseName.traditional, one.englishName].contains(bare) { towns.insert(key) }
            return one.id
        }
        var parent = Dictionary(uniqueKeysWithValues: keys.map { ($0, $0) })
        func root(_ k: String) -> String { var k = k; while let p = parent[k], p != k { k = p }; return k }
        for i in keys.indices {
            for j in (i + 1)..<keys.count where centers[i].country == centers[j].country {
                // "上海" and "上海市" are one city however far apart the visits were: an airport
                // at the edge of a big city is more than 25 km from its middle.
                if plain[i] == plain[j] { parent[root(keys[j])] = root(keys[i]); continue }
                // Cheap check first: 25 km is well under 0.3° of latitude.
                guard abs(centers[i].location.coordinate.latitude - centers[j].location.coordinate.latitude) < 0.3,
                      !towns.contains(keys[i]), !towns.contains(keys[j]) else { continue }
                // Guangzhou and Foshan are two, however close.
                if let one = names[keys[i]]?.seat, let other = names[keys[j]]?.seat, one != other { continue }
                if centers[i].location.distance(from: centers[j].location) < 25_000 { parent[root(keys[j])] = root(keys[i]) }
            }
        }

        var result: [String: String] = [:]
        for group in Dictionary(grouping: keys, by: root).values {
            let members = group.compactMap { names[$0] }
            let fitting = members.filter { fitsAppLanguage($0.name) }
            var best = CityName.tidy((fitting.isEmpty ? members : fitting).max { $0.count < $1.count }?.name ?? members[0].name)
            // No name in the app's language (lookups from inside China often have none for
            // places abroad): the well-known city it's part of, if there is one.
            if fitting.isEmpty, let index = keys.firstIndex(of: group[0]), let city = WorldCities.near(centers[index].location) {
                best = ContentText.pick(city.chinese, city.english)
            }
            if let city = municipality[group[0]], fitting.isEmpty || group.allSatisfy({ municipality[$0] == city }) { best = city.name }
            // Names not yet rewritten in the app's script still read in it.
            if let index = keys.firstIndex(of: group[0]), let rewritten = inAppScript(best, countryCode: centers[index].country) { best = rewritten }
            // "上海", "京都", "成田": one way for every city, not "上海市" beside "东京".
            if best.count > 2, best.hasSuffix("市") { best.removeLast() }
            for key in group { result[key] = best }
        }
        return result
    }

    static func hasKana(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
    }

    /// Whether a name reads as the app's language writes names: Han characters in Chinese,
    /// Han or kana in Japanese, neither in English.
    static func fitsAppLanguage(_ text: String) -> Bool {
        switch appLocalization {
        case "zh-Hans", "zh-Hant": hasHan(text)
        case "ja": hasHan(text) || hasKana(text)
        default: !hasHan(text)
        }
    }

    /// A Chinese name in the app's own script, when it is written in the other one: "广州市"
    /// in a Traditional app, "廣州市" in a Simplified one. Nil when there is nothing to change.
    /// Only a name that one script leaves alone and the other changes counts, so a name the
    /// conversion merely disagrees with ("乾县") is never touched. Going to Simplified, only
    /// names in mainland China are rewritten: "東京" abroad is the place's own name.
    static func inAppScript(_ text: String, countryCode: String?) -> String? {
        if appLocalization == "zh-Hans", countryCode != "CN" { return nil }
        guard appLocalization.hasPrefix("zh"), hasHan(text), !hasKana(text) else { return nil }
        let simplified = text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
        let traditional = text.traditional
        if appLocalization == "zh-Hant" { return simplified == text && traditional != text ? traditional : nil }
        return traditional == text && simplified != text ? simplified : nil
    }

    static func hasHan(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) }
    }
}
