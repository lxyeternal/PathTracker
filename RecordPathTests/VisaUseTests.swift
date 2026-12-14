import Foundation
import Testing
@testable import RecordPath

struct VisaUseTests {
    private let calendar = Calendar(identifier: .gregorian)
    private func day(_ d: Int, _ hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: 2025, month: 5, day: d, hour: hour))!
    }
    private func visit(_ d: Int, _ leaves: Int, _ city: String, _ country: String = "US") -> VisaUse.Visit {
        VisaUse.Visit(arrival: day(d), departure: day(leaves, 18), city: city, country: country)
    }

    @Test func staysCloseTogetherAreOneEntry() {
        let visits = [visit(5, 6, "纽约"), visit(7, 9, "纽约"), visit(27, 28, "旧金山"), visit(29, 30, "旧金山")]
        let entries = VisaUse.entries(visits, countries: ["US"], from: day(1), to: day(31), calendar: calendar)
        #expect(entries.count == 2)
        #expect(entries.map(\.days) == [5, 4])
        #expect(entries.map(\.cities) == [["纽约"], ["旧金山"]])
    }

    @Test func otherCountriesAndStaysOutsideTheVisaAreLeftOut() {
        let visits = [visit(3, 4, "东京", "JP"), visit(10, 11, "纽约"), visit(20, 21, "波士顿")]
        let entries = VisaUse.entries(visits, countries: ["US"], from: day(8), to: day(15), calendar: calendar)
        #expect(entries.count == 1)
        #expect(entries.first?.cities == ["纽约"])
        #expect(entries.first?.days == 2)
    }

    @Test func citiesKeepTheirOrderWithoutRepeats() {
        let visits = [visit(5, 5, "纽约"), visit(6, 6, "波士顿"), visit(7, 7, "纽约")]
        let entries = VisaUse.entries(visits, countries: ["US"], from: day(1), to: day(31), calendar: calendar)
        #expect(entries.first?.cities == ["纽约", "波士顿"])
    }
}
