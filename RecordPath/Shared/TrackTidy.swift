import Foundation
import SwiftData
import CoreLocation

/// Places an imported track stood still at, kept as visits so they stamp the passport and
/// light up their city, province and country. They are named in bulk like photo visits: a
/// file can hold years of them.
enum ImportedPlaces {
    static let source = "tracks"

    /// Adds a visit for every dwell that no recorded or imported visit already covers: nobody
    /// is in two places at once. Returns how many were added.
    @MainActor
    @discardableResult
    static func add(_ dwells: [DwellFinder.Dwell], to context: ModelContext) -> Int {
        guard !dwells.isEmpty else { return 0 }
        // A photo or a place added by hand says where you were, not how long the visit lasted: it doesn't stand in for one.
        let existing = ((try? context.fetch(FetchDescriptor<Stay>(sortBy: [SortDescriptor(\.arrival)]))) ?? [])
            .filter { !$0.isRecalled }
            .map { DateInterval(start: $0.arrival, end: max($0.departure ?? Date(), $0.arrival)) }
        let longest = existing.map(\.duration).max() ?? 0
        let named = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.customName != nil }))) ?? []
        let homes = Homes.stored

        var added = 0
        for dwell in dwells {
            // Only a visit that began within the longest one's length before this can reach it.
            let from = dwell.start.addingTimeInterval(-longest)
            var low = 0, high = existing.count
            while low < high {
                let mid = (low + high) / 2
                if existing[mid].start < from { low = mid + 1 } else { high = mid }
            }
            var covered = false
            while low < existing.count, existing[low].start < dwell.end {
                if existing[low].end > dwell.start { covered = true; break }
                low += 1
            }
            if covered { continue }

            let stay = Stay(arrival: dwell.start, coordinate: CLLocationCoordinate2D(latitude: dwell.latitude, longitude: dwell.longitude))
            stay.departure = dwell.end
            stay.sampleCount = dwell.samples
            stay.sourceRaw = source
            // Home is still home in a track from another app.
            let here = stay.location
            if let match = named.min(by: { $0.location.distance(from: here) < $1.location.distance(from: here) }),
               match.location.distance(from: here) <= KnownPlaces.radius {
                stay.customName = match.customName
                if let raw = match.categoryRaw, PlaceCategory.chosenRawValues.contains(raw) { stay.categoryRaw = raw }
            } else if let home = homes.first(where: { $0.holds(here) }) {
                stay.customName = home.name
                stay.categoryRaw = "home"
            }
            context.insert(stay)
            added += 1
            if added.isMultiple(of: 250) { try? context.save() }
        }
        try? context.save()
        return added
    }

    /// Takes out the visits read off imported tracks that are shorter than a visit has to be
    /// now that the time was raised in Settings. One that was written about or given photos
    /// is the user's own by now and stays. Returns how many went.
    @MainActor
    @discardableResult
    static func removeShort(in context: ModelContext, minimum: TimeInterval = VisitRule.imported) -> Int {
        let source: String? = source
        let imported = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.sourceRaw == source }))) ?? []
        var removed = 0
        for stay in imported {
            guard let departure = stay.departure, departure.timeIntervalSince(stay.arrival) < minimum,
                  stay.note == nil, (stay.photos ?? []).isEmpty else { continue }
            context.delete(stay)
            removed += 1
        }
        if removed > 0 { try? context.save() }
        return removed
    }
}

/// Goes over the tracks already kept: takes out drift, cuts the straight lines that joined one
/// day to the next, and finds the places in tracks that were imported before places were
/// looked for. Running it again changes nothing more.
enum TrackTidy {
    struct Result: Equatable {
        var removedPoints = 0
        /// Lines cut where the recording had stopped.
        var cuts = 0
        var places = 0
        /// Visits read off imported tracks that are shorter than a visit now has to be.
        var removedPlaces = 0

        var isEmpty: Bool { removedPoints == 0 && cuts == 0 && places == 0 && removedPlaces == 0 }
    }

    /// A GPX file has no speed or accuracy to give, so its points were all saved with the same
    /// two values: that is how a track imported by an earlier version is told from a recorded one.
    static func cameFromGPX(_ points: [TrackPoint]) -> Bool {
        !points.isEmpty && points.allSatisfy { $0.speed == 0 && $0.accuracy == 10 }
    }

    /// Coarse fixes (battery saver, a bridged gap, a flight's arc) are sparse and rough on
    /// purpose; what reads as drift in a fine track is all there is of these.
    static func isFine(_ points: [TrackPoint]) -> Bool {
        guard points.count > 2 else { return false }
        return points.map(\.accuracy).sorted()[points.count / 2] <= 65
    }

    /// Whether one chunk picks up at the very point the last one ended on. Times are stored
    /// as offsets from each chunk's own start, so the same moment can differ by a rounding.
    static func continues(_ end: TrackPoint, _ start: TrackPoint) -> Bool {
        end.latitude == start.latitude && end.longitude == start.longitude
            && abs(end.timestamp.timeIntervalSince(start.timestamp)) <= 60
    }

    @MainActor
    static func run(in context: ModelContext, progress: @MainActor (Int, Int) -> Void = { _, _ in }) async -> Result {
        let flying = MovementMode.flying.rawValue
        let chunks = (try? context.fetch(FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.modeRaw != flying },
                                                                     sortBy: [SortDescriptor(\.startDate)]))) ?? []
        var result = Result()
        var finder = DwellFinder()

        // Chunks of one stretch share their end point with the next one's start; a needle or a
        // break can sit right on that seam, so a stretch is read as a whole.
        var run: [(chunk: TrackChunk, points: [TrackPoint])] = []
        func flush() {
            defer { run = [] }
            guard !run.isEmpty else { return }
            var points = run[0].points
            for piece in run.dropFirst() { points += piece.points.dropFirst() }
            let imported = cameFromGPX(points)
            guard isFine(points) else {
                if imported { finder.add(points) }
                return
            }
            let cleaned = TrackCleaner.clean(points)
            if imported { finder.add(cleaned.kept) }
            guard cleaned.removed > 0 || cleaned.segments.count != 1 || cleaned.kept.count != points.count else { return }

            result.removedPoints += cleaned.removed
            result.cuts += max(0, cleaned.segments.count - 1)
            let tripID = run[0].chunk.tripID
            let modes = run.map { ($0.chunk.startDate, $0.chunk.mode) }
            for piece in run { context.delete(piece.chunk) }
            for segment in cleaned.segments {
                for start in stride(from: 0, to: segment.count, by: 400) {
                    let slice = Array(segment[max(0, start - 1)..<min(start + 400, segment.count)])
                    guard slice.count > 1 else { continue }
                    // Travelled the way the chunk it came out of was.
                    let mode = modes.last { $0.0 <= slice[0].timestamp }?.1 ?? modes[0].1
                    context.insert(TrackChunk(points: slice, mode: mode, tripID: tripID))
                }
            }
        }

        for (index, chunk) in chunks.enumerated() {
            if Task.isCancelled { break }
            let points = chunk.points
            if let last = run.last, last.chunk.tripID == chunk.tripID, let end = last.points.last, let start = points.first,
               continues(end, start) {
                run.append((chunk, points))
            } else {
                flush()
                run = [(chunk, points)]
            }
            if index % 50 == 49 {
                progress(index + 1, chunks.count)
                try? context.save()
                await Task.yield()
            }
        }
        flush()
        try? context.save()
        progress(chunks.count, chunks.count)

        result.removedPlaces = ImportedPlaces.removeShort(in: context)
        result.places = ImportedPlaces.add(finder.finish(), to: context)
        if result.removedPoints > 0 || result.cuts > 0 { RouteAtlas.shared.reset() }
        Diagnostics.record("tidy chunks=\(chunks.count) removed=\(result.removedPoints) cuts=\(result.cuts) places=\(result.places) short=\(result.removedPlaces)")
        return result
    }
}
