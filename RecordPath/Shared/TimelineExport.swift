import Foundation
import SwiftData

/// A day-sized snapshot of the time intervals in the saved store, independent of
/// the UI's journey grouping. It deliberately contains no coordinates or addresses.
struct TimelineSnapshot: Encodable {
    let schemaVersion = 1
    let date: String
    let timeZone: String
    let generatedAt: Date
    let dayStart: Date
    let dayEnd: Date
    let coveredUntil: Date
    let entries: [Entry]

    struct Entry: Encodable {
        let type: String
        let start: Date
        let end: Date
        let durationSeconds: TimeInterval
        let category: String?
        let placeLabel: String?
        let movementMode: String?
        let source: String
        let isOpen: Bool?
    }

    var fileName: String { "Waytrace-Timeline-\(date).json" }

    func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

enum TimelineExport {
    /// Read the existing model context without making any changes to the store.
    @MainActor
    static func snapshot(
        day: Date,
        timeZone: TimeZone,
        generatedAt: Date,
        includePlaceLabels: Bool,
        zones: [PrivacyZone],
        context: ModelContext
    ) throws -> TimelineSnapshot {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let interval = calendar.dayInterval(for: day)
        let start = interval.start
        let end = max(start, min(interval.end, generatedAt))
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"

        var entries: [TimelineSnapshot.Entry] = []
        if end > start {
            let stays = try context.fetch(FetchDescriptor<Stay>(
                predicate: #Predicate { $0.arrival < end && ($0.departure ?? end) > start },
                sortBy: [SortDescriptor(\.arrival)]
            ))
            let chunks = try context.fetch(FetchDescriptor<TrackChunk>(
                predicate: #Predicate { $0.endDate > start && $0.startDate < end },
                sortBy: [SortDescriptor(\.startDate)]
            ))

            func clipped(_ lower: Date, _ upper: Date) -> DateInterval? {
                let a = max(lower, start), b = min(upper, end)
                return b > a ? DateInterval(start: a, end: b) : nil
            }

            for stay in stays {
                // Photo footprints and manually recalled visits do not establish
                // how long someone was there. Leave them out of time accounting.
                guard !stay.isRecalled,
                      !zones.contains(where: { $0.contains(stay.coordinate) }),
                      let span = clipped(stay.arrival, stay.departure ?? end) else { continue }
                let source = stay.sourceRaw == nil ? "recorded" :
                    (stay.sourceRaw == ImportedPlaces.source ? "importedTrack" : "unknown")
                entries.append(.init(
                    type: "stay", start: span.start, end: span.end, durationSeconds: span.duration,
                    category: stay.category.exportKey,
                    placeLabel: includePlaceLabels ? stay.customName : nil,
                    movementMode: nil, source: source, isOpen: stay.departure == nil
                ))
            }

            for chunk in chunks {
                // Match GPX's privacy-zone behavior. When a zone exists, export
                // only the time spans of visible segments, never the hidden gaps.
                let spans: [DateInterval]
                if zones.isEmpty {
                    spans = [clipped(chunk.startDate, chunk.endDate)].compactMap { $0 }
                } else {
                    spans = PrivacyZones.visibleSegments(of: chunk.points, excluding: zones).compactMap { points in
                        guard let first = points.first, let last = points.last else { return nil }
                        return clipped(first.timestamp, last.timestamp)
                    }
                }
                for span in spans {
                    // TrackChunk does not distinguish a recorded from an imported
                    // track. Do not label imported movement as directly observed.
                    entries.append(.init(
                        type: "move", start: span.start, end: span.end, durationSeconds: span.duration,
                        category: nil, placeLabel: nil, movementMode: chunk.mode.rawValue,
                        source: "track", isOpen: nil
                    ))
                }
            }
        }

        // A snapshot can replace an earlier export for the same day. It has no
        // process-local IDs and does not join gaps or sum overlapping intervals.
        entries.sort {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.end != $1.end { return $0.end < $1.end }
            if $0.type != $1.type { return $0.type < $1.type }
            if $0.category != $1.category { return ($0.category ?? "") < ($1.category ?? "") }
            if $0.placeLabel != $1.placeLabel { return ($0.placeLabel ?? "") < ($1.placeLabel ?? "") }
            if $0.movementMode != $1.movementMode { return ($0.movementMode ?? "") < ($1.movementMode ?? "") }
            if $0.source != $1.source { return $0.source < $1.source }
            return ($0.isOpen ?? false) == false && ($1.isOpen ?? false) == true
        }
        return TimelineSnapshot(
            date: formatter.string(from: start), timeZone: timeZone.identifier,
            generatedAt: generatedAt, dayStart: start, dayEnd: interval.end,
            coveredUntil: end, entries: entries
        )
    }
}

private extension PlaceCategory {
    /// Stable, language-independent category keys for external time reports.
    var exportKey: String {
        switch self {
        case .home: "home"
        case .school: "school"
        case .work: "work"
        case .food: "food"
        case .cafe: "cafe"
        case .nightlife: "nightlife"
        case .shopping: "shopping"
        case .landmark: "landmark"
        case .museum: "museum"
        case .park: "park"
        case .nature: "nature"
        case .entertainment: "entertainment"
        case .sports: "sports"
        case .transport: "transport"
        case .airport: "airport"
        case .hotel: "hotel"
        case .health: "health"
        case .other: "other"
        }
    }
}
