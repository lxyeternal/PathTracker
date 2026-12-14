import Testing
import Foundation
@testable import RecordPath

struct CalendarDiaryTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        calendar.firstWeekday = 1
        return calendar
    }()

    private func day(_ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    /// November 2026 starts on a Sunday: no blank cells with Sunday first.
    private var november: Date { day(11, 1) }

    // MARK: Bands

    @Test func tripWithinOneRowIsOneRoundedSegment() {
        let span = CalendarDiary.TripSpan(first: day(11, 3), last: day(11, 5), title: "")
        let segments = CalendarDiary.segments(for: span, month: november, leading: 0, calendar: calendar)
        #expect(segments == [.init(row: 0, firstColumn: 2, lastColumn: 4, roundedStart: true, roundedEnd: true)])
    }

    @Test func tripWrapsAcrossWeekRowsWithFlatEndsAtTheBreak() {
        // Thursday the 12th to Sunday the 15th: two rows.
        let span = CalendarDiary.TripSpan(first: day(11, 12), last: day(11, 15), title: "")
        let segments = CalendarDiary.segments(for: span, month: november, leading: 0, calendar: calendar)
        #expect(segments == [
            .init(row: 1, firstColumn: 4, lastColumn: 6, roundedStart: true, roundedEnd: false),
            .init(row: 2, firstColumn: 0, lastColumn: 0, roundedStart: false, roundedEnd: true),
        ])
    }

    @Test func blankCellsShiftColumns() {
        // October 2026 starts on a Thursday: four blanks.
        let span = CalendarDiary.TripSpan(first: day(10, 1), last: day(10, 4), title: "")
        let segments = CalendarDiary.segments(for: span, month: day(10, 1), leading: 4, calendar: calendar)
        #expect(segments == [
            .init(row: 0, firstColumn: 4, lastColumn: 6, roundedStart: true, roundedEnd: false),
            .init(row: 1, firstColumn: 0, lastColumn: 0, roundedStart: false, roundedEnd: true),
        ])
    }

    @Test func tripRunningIntoOtherMonthsIsCutFlat() {
        let span = CalendarDiary.TripSpan(first: day(10, 30), last: day(12, 2), title: "")
        let segments = CalendarDiary.segments(for: span, month: november, leading: 0, calendar: calendar)
        #expect(segments.count == 5)
        #expect(segments.first == .init(row: 0, firstColumn: 0, lastColumn: 6, roundedStart: false, roundedEnd: false))
        #expect(segments.last == .init(row: 4, firstColumn: 0, lastColumn: 1, roundedStart: false, roundedEnd: false))
    }

    @Test func tripOutsideTheMonthHasNoSegments() {
        let span = CalendarDiary.TripSpan(first: day(10, 3), last: day(10, 5), title: "")
        #expect(CalendarDiary.segments(for: span, month: november, leading: 0, calendar: calendar).isEmpty)
    }

    @Test func oneDayTripIsRoundedBothEnds() {
        let span = CalendarDiary.TripSpan(first: day(11, 9), last: day(11, 9), title: "")
        let pieces = CalendarDiary.pieces(for: [span], month: november, leading: 0, calendar: calendar)
        #expect(pieces == [8: .init(roundedStart: true, roundedEnd: true)])
    }

    @Test func piecesMarkOnlyTheTripsEnds() {
        let span = CalendarDiary.TripSpan(first: day(11, 12), last: day(11, 15), title: "")
        let pieces = CalendarDiary.pieces(for: [span], month: november, leading: 0, calendar: calendar)
        #expect(pieces[11] == .init(roundedStart: true, roundedEnd: false))
        #expect(pieces[12] == .init(roundedStart: false, roundedEnd: false))
        #expect(pieces[13] == .init(roundedStart: false, roundedEnd: false))
        #expect(pieces[14] == .init(roundedStart: false, roundedEnd: true))
        #expect(pieces.count == 4)
    }

    @Test func savedTripsWinOverFoundOnesTheyCover() {
        let spans = CalendarDiary.spans(saved: [(day(11, 12, hour: 8), day(11, 16), "东京 · 京都")],
                                        found: [(day(11, 13), day(11, 15), "东京"), (day(11, 20), day(11, 22), "杭州")],
                                        calendar: calendar)
        #expect(spans.map(\.title) == ["东京 · 京都", "杭州"])
        // Ending at midnight, the last day is the one before.
        #expect(spans[0].last == day(11, 15))
        #expect(CalendarDiary.trip(on: day(11, 21, hour: 15), in: spans, calendar: calendar)?.title == "杭州")
        #expect(CalendarDiary.trip(on: day(11, 18), in: spans, calendar: calendar) == nil)
    }

    // MARK: First visits

    private func stamp(_ kind: Stamp.Kind, _ date: Date, country: String, city: String? = nil) -> Stamp {
        Stamp(id: "\(kind).\(country).\(city ?? "").\(date.timeIntervalSince1970)", kind: kind, date: date, countryCode: country, city: city)
    }

    @Test func firstVisitDaysCountryOutranksCity() {
        let entries = [stamp(.entry, day(11, 12, hour: 14), country: "JP"),
                       stamp(.exit, day(11, 15, hour: 18), country: "JP"),
                       stamp(.entry, day(12, 2, hour: 9), country: "JP")]
        let cities = [stamp(.city, day(11, 12, hour: 15), country: "JP", city: "东京"),
                      stamp(.city, day(11, 14, hour: 10), country: "JP", city: "京都"),
                      stamp(.city, day(11, 14, hour: 16), country: "JP", city: "大阪")]
        let firsts = CalendarDiary.firstVisits(entries: entries, cities: cities, calendar: calendar)
        #expect(firsts[day(11, 12)] == .country(code: "JP"))
        // The day's first new city is the one marked.
        if case .city(let name, _, _, _) = firsts[day(11, 14)] { #expect(name == "京都") } else { Issue.record("no city mark") }
        // Going back is not a first visit; leaving never is.
        #expect(firsts[day(12, 2)] == nil)
        #expect(firsts[day(11, 15)] == nil)
        #expect(firsts.count == 2)
    }

    // MARK: The glance line

    private func place(_ name: String, _ hour: Int, minutes: Double) -> CalendarDiary.Place {
        CalendarDiary.Place(name: name, arrival: day(11, 13, hour: hour), duration: minutes * 60)
    }

    @Test func glanceListsPlacesInOrderThenDistance() {
        let line = CalendarDiary.glance(places: [place("外滩", 14, minutes: 90), place("复旦大学", 9, minutes: 240),
                                                 place("静安公寓", 19, minutes: 300)], distance: 12_400)
        #expect(line == "复旦大学 · 外滩 · 静安公寓 · " + Format.distance(12_400))
    }

    @Test func glanceKeepsTheLongestFewAndMergesReturns() {
        let line = CalendarDiary.glance(places: [place("家", 0, minutes: 480), place("咖啡馆", 9, minutes: 10),
                                                 place("公司", 10, minutes: 420), place("便利店", 18, minutes: 5),
                                                 place("健身房", 19, minutes: 60), place("家", 21, minutes: 180)], distance: 0)
        #expect(line == "家 · 公司 · 健身房")
    }

    @Test func glanceIsEmptyWithNothingToSay() {
        #expect(CalendarDiary.glance(places: [], distance: 0).isEmpty)
        #expect(CalendarDiary.glance(places: [], distance: 3_000) == Format.distance(3_000))
    }

    @Test func distanceShareCountsOnlyTheDaysPart() {
        let interval = calendar.dateInterval(of: .day, for: day(11, 13, hour: 12))!
        // A two-hour drive across midnight: half on each day.
        #expect(CalendarDiary.share(of: 100, from: day(11, 13, hour: 23), to: day(11, 14, hour: 1), in: interval) == 50)
        #expect(CalendarDiary.share(of: 100, from: day(11, 14, hour: 9), to: day(11, 14, hour: 10), in: interval) == 0)
    }
}
