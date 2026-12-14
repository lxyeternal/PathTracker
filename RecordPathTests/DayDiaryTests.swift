import Testing
import Foundation
import CoreLocation
@testable import RecordPath

struct DayDiaryTests {
    private let calendar = Calendar.current
    private var day: DateInterval { calendar.dateInterval(of: .day, for: date(hour: 12))! }

    private func date(hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 5, day: 9, hour: hour, minute: minute))!
    }

    private func visit(_ from: Int, _ to: Int, lat: Double, lon: Double = 121.47, home: Bool = false) -> EveningSummary.Visit {
        EveningSummary.Visit(start: date(hour: from), end: date(hour: to),
                             coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon), isHome: home)
    }

    // MARK: Card priority

    @Test func tripSuggestionComesFirst() {
        #expect(TodayCard.pick(tripSuggestion: true, onThisDay: true) == .tripSuggestion)
    }

    @Test func onThisDayBeforeEcho() {
        #expect(TodayCard.pick(tripSuggestion: false, onThisDay: true) == .onThisDay)
        #expect(TodayCard.pick(tripSuggestion: false, onThisDay: false) == .echo)
    }

    // MARK: Evening summary

    @Test func countsPlacesOtherThanHomeOnce() throws {
        let visits = [
            visit(0, 8, lat: 31.20, home: true),
            visit(9, 12, lat: 31.23),
            visit(13, 14, lat: 31.25),
            // Back to the first place after lunch: still one place.
            visit(15, 18, lat: 31.2301),
            visit(19, 24, lat: 31.20, home: true),
        ]
        let summary = try #require(EveningSummary.make(visits: visits, moves: [], day: day, now: date(hour: 23)))
        #expect(summary.places == 2)
    }

    @Test func timeOutIsTheDayLessHome() throws {
        let visits = [visit(0, 8, lat: 31.20, home: true), visit(9, 17, lat: 31.23), visit(18, 24, lat: 31.20, home: true)]
        let moves = [DateInterval(start: date(hour: 8), end: date(hour: 9)), DateInterval(start: date(hour: 17), end: date(hour: 18))]
        let summary = try #require(EveningSummary.make(visits: visits, moves: moves, day: day, now: date(hour: 23, minute: 30)))
        // 00:00 to 23:30 recorded, home 00–08 and 18–23:30.
        #expect(summary.timeOut == TimeInterval(10 * 3600))
    }

    @Test func overlappingHomeStaysCountOnce() throws {
        let visits = [visit(0, 8, lat: 31.20, home: true), visit(6, 9, lat: 31.20, home: true), visit(10, 12, lat: 31.23)]
        let summary = try #require(EveningSummary.make(visits: visits, moves: [], day: day, now: date(hour: 23)))
        #expect(summary.timeOut == TimeInterval(3 * 3600))
    }

    @Test func noHomeMeansNoTimeOut() throws {
        let summary = try #require(EveningSummary.make(visits: [visit(9, 12, lat: 31.23)], moves: [], day: day, now: date(hour: 23)))
        #expect(summary.places == 1)
        #expect(summary.timeOut == nil)
    }

    @Test func withNoHomeMarkedTheNightsPlaceIsHome() throws {
        // Slept at the hotel, out all day, back to the same hotel in the evening: it isn't counted
        // as a place gone to, and the time there isn't time out.
        let night = EveningSummary.Visit(start: date(hour: 0).addingTimeInterval(-6 * 3600), end: date(hour: 8),
                                         coordinate: CLLocationCoordinate2D(latitude: 31.20, longitude: 121.47), isHome: false)
        let visits = [night, visit(9, 12, lat: 31.23), visit(13, 17, lat: 31.25), visit(18, 23, lat: 31.2001)]
        let summary = try #require(EveningSummary.make(visits: visits, moves: [], day: day, now: date(hour: 23)))
        #expect(summary.places == 2)
        #expect(summary.timeOut == TimeInterval(10 * 3600))
    }

    @Test func aDayAtHomeHasNothingToSay() {
        #expect(EveningSummary.make(visits: [visit(0, 24, lat: 31.20, home: true)], moves: [], day: day, now: date(hour: 23)) == nil)
    }

    @Test func stayFromTheNightBeforeIsClippedToTheDay() throws {
        let night = EveningSummary.Visit(start: date(hour: 0).addingTimeInterval(-6 * 3600), end: date(hour: 7),
                                         coordinate: CLLocationCoordinate2D(latitude: 31.2, longitude: 121.47), isHome: true)
        let summary = try #require(EveningSummary.make(visits: [night, visit(8, 10, lat: 31.23)], moves: [], day: day, now: date(hour: 23)))
        #expect(summary.timeOut == TimeInterval(3 * 3600))
    }

    @Test func roundsLongDaysToTheHour() {
        #expect(EveningSummary.rounded(9 * 3600 + 20 * 60) == 9 * 3600)
        #expect(EveningSummary.rounded(100 * 60 + 4 * 60) == 100 * 60)
        #expect(EveningSummary.rounded(2 * 60) == 600)
    }

    @Test func dueOnPastDaysAndAfterNine() {
        let now = date(hour: 20, minute: 59)
        #expect(!EveningSummary.isDue(day: date(hour: 0), now: now))
        #expect(EveningSummary.isDue(day: date(hour: 0), now: date(hour: 21)))
        #expect(EveningSummary.isDue(day: date(hour: 0).addingTimeInterval(-86_400), now: now))
    }

    // MARK: Which entry the map lights

    @Test func focusIsTheEntryUnderTheLine() {
        let frames: [String: ClosedRange<CGFloat>] = ["a": 0...100, "b": 100...180, "c": 200...300]
        #expect(TimelineFocus.entry(frames: frames, probe: 150) == "b")
        // Between two entries, the nearer.
        #expect(TimelineFocus.entry(frames: frames, probe: 195) == "c")
        #expect(TimelineFocus.entry(frames: frames, probe: 900) == "c")
        #expect(TimelineFocus.entry(frames: [:], probe: 10) == nil)
    }
}
