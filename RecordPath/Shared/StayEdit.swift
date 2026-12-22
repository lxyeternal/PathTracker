import Foundation
import CoreLocation
import SwiftData

/// Putting a visit right by hand: when it began and ended, and joining it with the visit
/// before or after when one time at a place was recorded as two.
struct StayNeighbours {
    /// The times the visit can be moved between without running over what was recorded either side.
    var earliest: Date
    var latest: Date
    /// The visits either side that are the same place, with no journey away in between.
    var before: Stay?
    var after: Stay?

    /// How far to look for what comes before and after, and so how far a time can be moved.
    static let reach: TimeInterval = 2 * 86_400
    /// The longest nothing can have been recorded between two visits that are really one: a night.
    static let mergeGap: TimeInterval = 12 * 3600
    static let shortest: TimeInterval = 60

    init(of stay: Stay, stays: [Stay], chunks: [TrackChunk], now: Date = Date()) {
        let end = stay.departure ?? now
        var earliest = stay.arrival.addingTimeInterval(-Self.reach)
        var latest = min(now, end.addingTimeInterval(Self.reach))
        // A place found in a photo or put in by hand has no times that others must keep to.
        let recorded = stays.filter { !$0.isRecalled || $0 === stay }
        let line: [TimelineEntry] = Timeline.entries(stays: recorded, chunks: chunks).flatMap { entry -> [TimelineEntry] in
            guard case .stay(let first, let rest) = entry else { return [entry] }
            return ([first] + rest).map { .stay($0, rest: []) }
        }
        if let index = line.firstIndex(where: { if case .stay(let other, _) = $0 { other === stay } else { false } }) {
            search: for entry in line[..<index].reversed() {
                switch entry {
                case .move(let move):
                    // Steps around the door are part of being there; a journey must have set off first.
                    if Timeline.stays(move, near: stay) { continue }
                    earliest = max(earliest, move.start.addingTimeInterval(Self.shortest))
                    break search
                case .stay(let other, _):
                    earliest = max(earliest, other.departure ?? other.arrival)
                    if Self.canMerge(other, stay) { before = other }
                    break search
                }
            }
            search: for entry in line[(index + 1)...] {
                switch entry {
                case .move(let move):
                    if Timeline.stays(move, near: stay) { continue }
                    latest = min(latest, move.end.addingTimeInterval(-Self.shortest))
                    break search
                case .stay(let other, _):
                    latest = min(latest, other.arrival)
                    if Self.canMerge(stay, other) { after = other }
                    break search
                }
            }
        }
        // Where it already runs over its neighbours, it can stay as it is.
        self.earliest = min(earliest, stay.arrival)
        self.latest = max(latest, end)
    }

    @MainActor
    init(of stay: Stay, in context: ModelContext) {
        let arrival = stay.arrival
        let from = arrival.addingTimeInterval(-Self.reach), to = (stay.departure ?? Date()).addingTimeInterval(Self.reach)
        var earlier = FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival < arrival },
                                            sortBy: [SortDescriptor(\.arrival, order: .reverse)])
        // Enough to reach past a day's worth of places found in photos.
        earlier.fetchLimit = 60
        let later = FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival >= arrival && $0.arrival <= to })
        let chunks = FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.endDate >= from && $0.startDate <= to })
        var stays = ((try? context.fetch(earlier)) ?? []) + ((try? context.fetch(later)) ?? [])
        if !stays.contains(where: { $0 === stay }) { stays.append(stay) }
        self.init(of: stay, stays: stays, chunks: (try? context.fetch(chunks)) ?? [])
    }

    /// One place recorded as two visits: close together, or given one name, and not a day apart.
    private static func canMerge(_ first: Stay, _ second: Stay) -> Bool {
        guard !first.isRecalled, !second.isRecalled, let left = first.departure,
              second.arrival.timeIntervalSince(left) <= mergeGap else { return false }
        let apart = first.location.distance(from: second.location)
        if apart <= KnownPlaces.radius { return true }
        return first.customName != nil && first.customName == second.customName && apart <= Timeline.sameVisitDistance
    }
}

enum StayEdit {
    /// Moves the visit's times, kept between its neighbours and at least a minute long. A visit
    /// still going on has only its arrival to move.
    static func setTimes(of stay: Stay, arrival: Date, departure: Date?, within limits: StayNeighbours) {
        if stay.departure != nil, let departure {
            let start = min(max(arrival, limits.earliest), limits.latest.addingTimeInterval(-StayNeighbours.shortest))
            stay.arrival = start
            stay.departure = min(max(departure, start.addingTimeInterval(StayNeighbours.shortest)), limits.latest)
        } else if stay.departure == nil {
            stay.arrival = min(max(arrival, limits.earliest), limits.latest)
        }
    }

    /// Takes everything `other` has into `stay`: its time, words, photos, and its name where
    /// `stay` has none. `other` is left empty, to be deleted.
    static func absorb(_ other: Stay, into stay: Stay) {
        let (first, second) = stay.arrival <= other.arrival ? (stay, other) : (other, stay)
        let departure: Date? = if let a = first.departure, let b = second.departure { max(a, b) } else { nil }
        let notes = [first.note, second.note].compactMap { $0 }.filter { !$0.isEmpty }
        stay.arrival = first.arrival
        stay.departure = departure
        stay.note = notes.isEmpty ? nil : notes.joined(separator: "\n")
        stay.sampleCount += other.sampleCount
        if stay.customName == nil, let name = other.customName {
            stay.customName = name
            stay.categoryRaw = other.categoryRaw ?? stay.categoryRaw
        }
        if stay.tagState != .tagged, other.tagState == .tagged {
            stay.placeName = other.placeName
            stay.categoryRaw = stay.categoryRaw ?? other.categoryRaw
            stay.street = other.street
            stay.city = other.city
            stay.region = other.region
            stay.country = other.country
            stay.countryCode = other.countryCode
            stay.timeZoneID = other.timeZoneID
            stay.isLandmark = other.isLandmark
            stay.tagState = .tagged
        }
        for photo in Array(other.photos ?? []) { photo.stay = stay }
    }
}
