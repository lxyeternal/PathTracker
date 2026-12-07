import Testing
import Foundation
import SwiftData
import CoreLocation
@testable import RecordPath

@MainActor
struct TimelineExportTests {
    private let utc = TimeZone(secondsFromGMT: 0)!

    private func date(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }

    private func context() -> ModelContext {
        ModelContext(PersistenceController.makeContainer(inMemory: true))
    }

    private func stay(_ start: Date, _ end: Date?, latitude: Double = 31, longitude: Double = 121) -> Stay {
        let stay = Stay(arrival: start, coordinate: .init(latitude: latitude, longitude: longitude))
        stay.departure = end
        return stay
    }

    private func point(_ timestamp: Date, _ longitude: Double = 121) -> TrackPoint {
        TrackPoint(latitude: 31, longitude: longitude, altitude: 0, speed: 2, accuracy: 5, timestamp: timestamp)
    }

    @Test func clipsMidnightAndOpenVisitsToSnapshotTime() throws {
        let context = context()
        let day = date("2026-12-07T00:00:00Z")
        let now = date("2026-12-07T10:00:00Z")
        context.insert(stay(day.addingTimeInterval(-3600), day.addingTimeInterval(3600)))
        context.insert(stay(day.addingTimeInterval(3600), nil))
        context.insert(stay(now.addingTimeInterval(3600), nil))
        context.insert(stay(day.addingTimeInterval(-7200), day))
        try context.save()

        let snapshot = try TimelineExport.snapshot(day: day, timeZone: utc, generatedAt: now,
                                                    includePlaceLabels: false, zones: [], context: context)
        #expect(snapshot.date == "2026-12-07")
        #expect(snapshot.coveredUntil == now)
        #expect(snapshot.entries.count == 2)
        #expect(snapshot.entries[0].start == day)
        #expect(snapshot.entries[0].durationSeconds == 3600)
        #expect(snapshot.entries[0].isOpen == false)
        #expect(snapshot.entries[1].end == now)
        #expect(snapshot.entries[1].isOpen == true)
        #expect(snapshot.fileName == "Waytrace-Timeline-2026-12-07.json")
    }

    @Test func movementGapsStayUnknownAndImportedVisitsAreMarked() throws {
        let context = context()
        let day = date("2026-12-07T00:00:00Z")
        let a = TrackChunk(points: [point(day.addingTimeInterval(-60)), point(day.addingTimeInterval(60))],
                           mode: .walking, tripID: nil)
        let b = TrackChunk(points: [point(day.addingTimeInterval(180)), point(day.addingTimeInterval(240))],
                           mode: .walking, tripID: nil)
        context.insert(a)
        context.insert(b)
        let imported = stay(day.addingTimeInterval(300), day.addingTimeInterval(600))
        imported.sourceRaw = ImportedPlaces.source
        context.insert(imported)
        let manual = stay(day.addingTimeInterval(700), day.addingTimeInterval(1000))
        manual.sourceRaw = ManualVisit.source
        context.insert(manual)
        let photo = stay(day.addingTimeInterval(1100), day.addingTimeInterval(1200))
        photo.sourceRaw = PhotoFootprints.source
        context.insert(photo)
        try context.save()

        let snapshot = try TimelineExport.snapshot(day: day, timeZone: utc, generatedAt: day.addingTimeInterval(86400),
                                                    includePlaceLabels: false, zones: [], context: context)
        #expect(snapshot.entries.map(\.type) == ["move", "move", "stay"])
        #expect(snapshot.entries.map(\.durationSeconds) == [60, 60, 300])
        #expect(snapshot.entries[0].source == "track")
        #expect(snapshot.entries[0].movementMode == "walking")
        #expect(snapshot.entries[2].source == "importedTrack")
    }

    @Test func privacyZonesExcludeHiddenIntervalsAndLabelsAreOptIn() throws {
        let context = context()
        let day = date("2026-12-07T00:00:00Z")
        let hidden = stay(day, day.addingTimeInterval(3600))
        hidden.customName = "Private test label"
        hidden.categoryRaw = "home"
        context.insert(hidden)
        let visible = stay(day.addingTimeInterval(3600), day.addingTimeInterval(7200), longitude: 122)
        visible.customName = "My office"
        visible.placeName = "Map-derived name"
        visible.street = "Private address"
        visible.note = "Private note"
        visible.categoryRaw = "work"
        context.insert(visible)
        let points = [point(day, 122), point(day.addingTimeInterval(60), 122),
                      point(day.addingTimeInterval(120), 121),
                      point(day.addingTimeInterval(180), 122), point(day.addingTimeInterval(240), 122)]
        context.insert(TrackChunk(points: points, mode: .automotive, tripID: nil))
        try context.save()
        let zones = [PrivacyZone(name: "Hidden", latitude: 31, longitude: 121, radius: 300)]

        let snapshot = try TimelineExport.snapshot(day: day, timeZone: utc, generatedAt: day.addingTimeInterval(86400),
                                                    includePlaceLabels: false, zones: zones, context: context)
        #expect(snapshot.entries.map(\.type) == ["move", "move", "stay"])
        #expect(snapshot.entries.map(\.durationSeconds) == [60, 60, 3600])
        #expect(snapshot.entries.last?.category == "work")
        let json = try #require(String(data: snapshot.json(), encoding: .utf8))
        for secret in ["Private test label", "My office", "Map-derived name", "Private address", "Private note", "latitude", "longitude"] {
            #expect(!json.contains(secret))
        }
        let labeled = try TimelineExport.snapshot(day: day, timeZone: utc, generatedAt: day.addingTimeInterval(86400),
                                                   includePlaceLabels: true, zones: zones, context: context)
        #expect(labeled.entries.last?.placeLabel == "My office")
        #expect(labeled.entries.count == snapshot.entries.count)
        #expect(!String(decoding: try labeled.json(), as: UTF8.self).contains("Private test label"))
    }

    @Test func usesCalendarDayAcrossDSTAndFutureDayIsEmpty() throws {
        let context = context()
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let day = date("2026-03-08T15:00:00Z")
        let snapshot = try TimelineExport.snapshot(day: day, timeZone: zone, generatedAt: date("2026-03-09T12:00:00Z"),
                                                    includePlaceLabels: false, zones: [], context: context)
        #expect(snapshot.date == "2026-03-08")
        #expect(snapshot.dayEnd.timeIntervalSince(snapshot.dayStart) == 23 * 3600)
        #expect(snapshot.timeZone == "America/Los_Angeles")
        #expect(snapshot.coveredUntil == snapshot.dayEnd)
        let future = try TimelineExport.snapshot(day: day, timeZone: zone, generatedAt: date("2026-03-07T12:00:00Z"),
                                                  includePlaceLabels: false, zones: [], context: context)
        #expect(future.entries.isEmpty)
        #expect(future.coveredUntil == future.dayStart)
    }

    @Test func reexportAfterClosingVisitReplacesDayWithoutAppending() throws {
        let context = context()
        let day = date("2026-12-07T00:00:00Z")
        let visit = stay(day, nil)
        context.insert(visit)
        try context.save()
        let first = try TimelineExport.snapshot(day: day, timeZone: utc, generatedAt: day.addingTimeInterval(3600),
                                                includePlaceLabels: false, zones: [], context: context)
        visit.departure = day.addingTimeInterval(7200)
        try context.save()
        let second = try TimelineExport.snapshot(day: day, timeZone: utc, generatedAt: day.addingTimeInterval(10800),
                                                 includePlaceLabels: false, zones: [], context: context)
        #expect(first.fileName == second.fileName)
        #expect(first.entries.count == 1)
        #expect(second.entries.count == 1)
        #expect(first.entries[0].durationSeconds == 3600)
        #expect(second.entries[0].durationSeconds == 7200)
        #expect(second.entries[0].isOpen == false)
    }
}
