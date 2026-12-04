import Testing
import Foundation
import SwiftData
import HealthKit
@testable import RecordPath

@MainActor
struct WorkoutRecordingTests {
    private let start = Date(timeIntervalSince1970: 1_760_000_000)

    private func chunk(from begin: TimeInterval, to end: TimeInterval) -> TrackChunk {
        let points = [begin, end].map {
            TrackPoint(latitude: 30.23 + $0 / 1_000_000, longitude: 120.14, altitude: 10, speed: 3, accuracy: 5,
                       timestamp: start.addingTimeInterval($0))
        }
        return TrackChunk(points: points, mode: .cycling, tripID: nil)
    }

    /// The container has to outlive its context, so the test holds it.
    private func container() throws -> ModelContainer {
        try ModelContainer(for: Stay.self, TrackChunk.self, Trip.self, TripPhoto.self,
                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    @Test func onlyWorkoutsWithAKindAreListed() {
        #expect(WorkoutImporter.activity(for: .hiking) == .hiking)
        #expect(WorkoutImporter.activity(for: .handCycling) == .cycling)
        #expect(WorkoutImporter.activity(for: .downhillSkiing) == nil)
    }

    @Test func aWorkoutAlreadyTrackedTakesTheTracksInsideIt() throws {
        let container = try container()
        let context = container.mainContext
        let inside = [chunk(from: 0, to: 1_800), chunk(from: 1_800, to: 3_600)]
        let later = chunk(from: 7_200, to: 9_000)
        (inside + [later]).forEach(context.insert)
        let span = DateInterval(start: start, duration: 3_600)

        let trip = try #require(WorkoutImporter.adopt(.cycling, over: span, chunks: inside + [later], recordings: [], in: context))
        #expect(trip.activity == .cycling && trip.endDate == span.end && !trip.isActive)
        #expect(inside.allSatisfy { $0.tripID == trip.id })
        #expect(later.tripID == nil)
    }

    @Test func aWorkoutAlreadyListedIsNotListedTwice() throws {
        let container = try container()
        let context = container.mainContext
        let track = chunk(from: 0, to: 3_600)
        context.insert(track)
        let span = DateInterval(start: start, duration: 3_600)
        #expect(WorkoutImporter.adopt(.running, over: span, chunks: [track], recordings: [span], in: context) == nil)
        #expect(WorkoutImporter.adopt(.running, over: DateInterval(start: start.addingTimeInterval(86_400), duration: 600),
                                      chunks: [track], recordings: [], in: context) == nil)
        #expect(track.tripID == nil)
    }

    @Test func aTitleNobodyTypedIsToldFromAName() {
        #expect(TripRow.isUnnamed("骑行 · 10月22日"))
        #expect(TripRow.isUnnamed("Hiking · Oct 25, 9:30 AM"))
        #expect(!TripRow.isUnnamed("北高峰徒步"))
        #expect(!TripRow.isUnnamed("西湖 · 夜骑"))
    }
}
