import Testing
import Foundation
import CoreLocation
import SwiftData
@testable import RecordPath

/// Someone who lives in 上海 and grew up in 成都, some 1,700 km away; 武汉 is on the way.
private enum Town {
    static let shanghai = (31.23, 121.47), chengdu = (30.66, 104.06), wuhan = (30.60, 114.42)
    static let xian = (34.34, 108.94), lhasa = (29.65, 91.13), emei = (29.60, 103.48), beijing = (39.90, 116.40)
}

private func date(_ month: Int, _ day: Int, _ hour: Double = 0, year: Int = 2020) -> Date {
    Calendar.current.date(from: DateComponents(year: year, month: month, day: day))!.addingTimeInterval(hour * 3600)
}

private func home(_ town: (Double, Double), _ name: String = "老家", isArea: Bool = false) -> Home {
    Home(name: name, latitude: town.0, longitude: town.1, isArea: isArea)
}

private func area(_ town: (Double, Double)) -> HomeArea {
    HomeArea(location: CLLocation(latitude: town.0, longitude: town.1), name: "老家", spans: nil)
}

struct SeveralHomesTripTests {
    private func visit(_ town: (Double, Double), _ month: Int, _ day: Int, _ hour: Double = 10, for hours: Double = 2, city: String = "", year: Int = 2020) -> TripFinder.Visit {
        let arrival = date(month, day, hour, year: year)
        return TripFinder.Visit(arrival: arrival, departure: arrival.addingTimeInterval(hours * 3600), latitude: town.0, longitude: town.1, city: city, countryCode: "CN")
    }

    private var life: [TripFinder.Visit] {
        (1...31).map { visit(Town.shanghai, 7, $0, 20, for: 11, city: "上海") } + (12...20).map { visit(Town.shanghai, 8, $0, 20, for: 11, city: "上海") }
    }

    @Test func goingBackToAHomeIsNoTrip() {
        let back = (5...9).map { visit(Town.chengdu, 8, $0, 18, for: 14, city: "成都") }
        #expect(TripFinder.find(life + back).map(\.title).count == 1)
        #expect(TripFinder.find(life + back, homes: [area(Town.chengdu)]).isEmpty)
    }

    @Test func aTripFromTheOtherHomeIsStillOne() {
        let back = [5, 6, 10].map { visit(Town.chengdu, 8, $0, 18, for: 14, city: "成都") }
        let lhasa = [7, 8, 9].map { visit(Town.lhasa, 8, $0, 12, city: "拉萨") }
        let found = TripFinder.find(life + back + lhasa, homes: [area(Town.chengdu)])
        #expect(found.count == 1)
        #expect(found.first?.cities == ["拉萨"])
        #expect(found.first?.days == 3)
    }

    @Test func changingTrainsBetweenTwoHomesIsNoTrip() {
        let there = visit(Town.wuhan, 8, 1, 14, city: "武汉"), again = visit(Town.wuhan, 8, 11, 22, for: 5, city: "武汉")
        let back = (1...10).map { visit(Town.chengdu, 8, $0, 22, for: 14, city: "成都") }
        #expect(TripFinder.find(life + [there] + back + [again], homes: [area(Town.chengdu)]).isEmpty)
        // Without a home at the other end the same stop is part of the trip.
        #expect(TripFinder.find(life + [there] + back + [again]).count == 1)
        // There and back to the same home in a day, that far away, is a trip as it always was.
        #expect(TripFinder.find(life + [visit(Town.wuhan, 7, 15, 12, city: "武汉")], homes: [area(Town.chengdu)]).count == 1)
    }

    @Test func daysSpentHalfwayAreATrip() {
        let halfway = [1, 2, 3].map { visit(Town.xian, 8, $0, 11, for: 8, city: "西安") }
        let back = (4...10).map { visit(Town.chengdu, 8, $0, 18, for: 14, city: "成都") }
        let found = TripFinder.find(life + halfway + back, homes: [area(Town.chengdu)])
        #expect(found.map(\.cities) == [["西安"]])
    }

    @Test func aHomeSaysNothingBeforeItIsKnownWhereSomeoneLives() {
        // Three days recorded in all: 上海 may well be home, whatever was set as the other one.
        let few = (1...3).map { visit(Town.shanghai, 7, $0, city: "上海") }
        #expect(TripFinder.find(few, homes: [area(Town.chengdu)]).isEmpty)
    }

    @Test func aKeptTripThatWasOnlyGoingHomeIsKnown() {
        let there = visit(Town.wuhan, 8, 2, 14, city: "武汉"), back = (2...8).map { visit(Town.chengdu, 8, $0, 22, for: 14, city: "成都") }
        let survey = TripFinder.Survey(life + [there] + back, homes: [area(Town.chengdu)])
        let days = DateInterval(start: date(8, 2), end: date(8, 9))
        #expect(survey.wasOnlyHome(days))
        // A day in 峨眉山, 130 km from there, was more than going home.
        #expect(!TripFinder.Survey(life + [there, visit(Town.emei, 8, 5, city: "乐山")] + back, homes: [area(Town.chengdu)]).wasOnlyHome(days))
        // Days in the town they live in were never a visit home.
        #expect(!survey.wasOnlyHome(DateInterval(start: date(7, 4), end: date(7, 6))))
        #expect(!TripFinder.Survey(life + [there] + back, homes: []).wasOnlyHome(days))
    }
}

@MainActor
struct HomeAreaTests {
    private func stay(_ town: (Double, Double), _ at: Date, hours: Double = 12, home: String? = nil) -> Stay {
        let stay = Stay(arrival: at, coordinate: CLLocationCoordinate2D(latitude: town.0, longitude: town.1))
        stay.departure = at.addingTimeInterval(hours * 3600)
        stay.customName = home
        if home != nil { stay.categoryRaw = "home" }
        return stay
    }

    @Test func aMarkedPlaceCountsAroundTheTimesSomeoneWasThere() throws {
        // A flat in 北京 given up in 2018, and a hometown gone back to every new year.
        let marked = [stay(Town.beijing, date(3, 1, year: 2017), home: "家"), stay(Town.beijing, date(1, 5, year: 2018), home: "家"),
                      stay(Town.chengdu, date(1, 28, year: 2025), home: "老家"), stay(Town.chengdu, date(2, 17, year: 2026), home: "老家")]
        let areas = HomeArea.all(marked: marked, set: [home(Town.xian, "父母家")])
        #expect(areas.count == 3)
        let beijing = try #require(areas.first { $0.name == "家" }), chengdu = try #require(areas.first { $0.name == "老家" })
        #expect(beijing.spans?.count == 1)
        #expect(beijing.counts(at: date(12, 20, year: 2018)) && !beijing.counts(at: date(6, 1, year: 2020)))
        // The new year moved from January to the middle of February: still home on the way there.
        #expect(chengdu.spans?.count == 1 && chengdu.counts(at: date(2, 16, year: 2026)))
        // One set in Settings always counts.
        #expect(areas.first { $0.name == "父母家" }?.counts(at: date(1, 1, year: 1999)) == true)
    }

    @Test func homesTodayAreWhereTheDaysAreAndWhateverIsCalledHome() throws {
        let context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let now = date(12, 20, 15, year: 2026)
        for day in 1...20 { context.insert(stay(Town.shanghai, now.addingTimeInterval(-Double(day) * 86_400), hours: 10)) }
        context.insert(stay(Town.chengdu, now.addingTimeInterval(-300 * 86_400), home: "老家"))
        context.insert(stay(Town.beijing, now.addingTimeInterval(-900 * 86_400), home: "家"))
        let last = stay(Town.xian, now.addingTimeInterval(-20 * 3600), hours: 2)
        context.insert(last)
        try context.save()

        let homes = try #require(HomeBases.find(in: context, now: now))
        #expect(homes.usual.distance(from: CLLocation(latitude: Town.shanghai.0, longitude: Town.shanghai.1)) < 1_000)
        #expect(!homes.isAway(CLLocation(latitude: 30.60, longitude: 104.10)))
        #expect(homes.name(at: CLLocation(latitude: 30.60, longitude: 104.10)) == "老家")
        #expect(homes.isAway(CLLocation(latitude: Town.beijing.0, longitude: Town.beijing.1)))
        #expect(homes.name(at: homes.usual) == nil)
        #expect(homes.before?.coordinate.latitude == Town.xian.0)
        // With too little recorded to know where someone lives, nothing is said.
        #expect(HomeBases.find(in: ModelContext(PersistenceController.makeContainer(inMemory: true)), now: now) == nil)
    }

    @Test func aHometownMarkedAloneIsNotWhereSomeoneLives() {
        let now = date(12, 20, year: 2026)
        let work = (1...300).map { stay(Town.shanghai, now.addingTimeInterval(-Double($0) * 86_400), hours: 12) }
        let newYear = (0..<7).map { stay(Town.chengdu, now.addingTimeInterval(-Double($0 * 24 + 1) * 3600), hours: 20, home: "老家") }
        func latitude(_ stays: [Stay]) -> Double? { HomeBase.find(in: stays, now: now)?.latitude }
        #expect(latitude(newYear + work) == Town.shanghai.0)
        // With both marked, the one mostly lived in, not the one been to last.
        for stay in work { stay.categoryRaw = "home"; stay.customName = "家" }
        #expect(latitude(newYear + work) == Town.shanghai.0)
        // A summer of two months back there, and that is where home is.
        let summer = (0..<50).map { stay(Town.chengdu, now.addingTimeInterval(-Double($0) * 86_400 - 3600), hours: 20, home: "老家") }
        #expect(latitude(summer + work.filter { $0.arrival < now.addingTimeInterval(-50 * 86_400) }) == Town.chengdu.0)
        // Nothing recorded lately: the one marked, as before.
        #expect(latitude([stay(Town.chengdu, date(1, 1, year: 2024), home: "老家"), stay(Town.shanghai, date(1, 9, year: 2024))]) == Town.chengdu.0)
    }

    @Test func noHometownIsACityComeToForTheFirstTime() {
        let stays = [("上海", Town.shanghai, 1), ("成都", Town.chengdu, 40), ("西安", Town.xian, 60)].map { city, town, day in
            let stay = stay(town, date(1, 1, year: 2026).addingTimeInterval(Double(day) * 86_400))
            stay.city = city
            stay.countryCode = "CN"
            return stay
        }
        let main = HomeBase(latitude: Town.shanghai.0, longitude: Town.shanghai.1, countryCode: "CN", city: "上海")
        func cities(_ homes: [Home]) -> [String?] {
            LifeFirsts.find(stays: stays, home: main, country: "CN", homes: homes).firsts.filter { $0.kind == .city }.map(\.title)
        }
        #expect(cities([]).count == 2)
        var chengdu = home(Town.chengdu)
        (chengdu.city, chengdu.countryCode) = ("成都", "CN")
        #expect(cities([chengdu]).count == 1)
        stays[1].categoryRaw = "home"
        #expect(cities([]).count == 1)
    }
}

struct SeveralHomesPromptTests {
    private let base = Date(timeIntervalSince1970: 1_796_000_000)
    private var homes: HomeBases {
        HomeBases(usual: CLLocation(latitude: Town.shanghai.0, longitude: Town.shanghai.1), called: [area(Town.chengdu)])
    }

    private func stay(_ town: (Double, Double), _ city: String, hour: Double, minutes: Double = 60) -> Stay {
        let stay = Stay(arrival: base.addingTimeInterval(hour * 3600), coordinate: .init(latitude: town.0, longitude: town.1))
        stay.departure = stay.arrival.addingTimeInterval(minutes * 60)
        (stay.city, stay.countryCode) = (city, "CN")
        return stay
    }

    @Test func atTheOtherHomeNoTripIsOffered() {
        let there = stay(Town.chengdu, "成都", hour: 12)
        #expect(TripSuggestionCard.prompt(stays: [there], homes: homes, open: nil) == nil)
        guard case .start? = TripSuggestionCard.prompt(stays: [there], homes: HomeBases(usual: homes.usual), open: nil) else {
            Issue.record("a town that is no home is somewhere to go"); return
        }
    }

    @Test func aStopOnTheWayFromOneHomeToTheOtherIsNotOffered() {
        let left = stay(Town.shanghai, "上海", hour: 7), change = stay(Town.wuhan, "武汉", hour: 12), there = stay(Town.chengdu, "成都", hour: 21)
        #expect(TripSuggestionCard.prompt(stays: [left, change, there], homes: homes, open: nil) == nil)
        // The night train set out yesterday.
        var overnight = homes
        overnight.before = homes.usual
        #expect(TripSuggestionCard.prompt(stays: [change, there], homes: overnight, open: nil) == nil)
        // Back at the same home in the evening, it was a day in 武汉.
        guard case .start(let city, _, _, let back)? = TripSuggestionCard.prompt(stays: [left, change, stay(Town.shanghai, "上海", hour: 21)], homes: homes, open: nil) else {
            Issue.record("no prompt"); return
        }
        #expect(city == "武汉" && back != nil)
    }

    @Test func reachingAnyHomeOffersToEndTheTrip() {
        let trip = Trip(title: "西安之旅", startDate: base.addingTimeInterval(-3 * 86_400))
        let there = stay(Town.chengdu, "成都", hour: 14)
        guard case .end(_, let arrived)? = TripSuggestionCard.prompt(stays: [stay(Town.xian, "西安", hour: 8), there], homes: homes, open: trip) else {
            Issue.record("no prompt"); return
        }
        #expect(arrived === there)
        #expect(homes.name(at: there.location).flatMap(Home.ownName) == "老家")
        #expect(Home.ownName("家") == nil && Home.ownName("Home") == nil)
    }
}

@MainActor
struct HomesStoreTests {
    private func makeStore() -> (homes: Homes, context: ModelContext) {
        (Homes(key: "tests.homes.\(UUID().uuidString)"), ModelContext(PersistenceController.makeContainer(inMemory: true)))
    }

    private func stay(_ latitude: Double, _ longitude: Double, day: Double, hours: Double = 10, in context: ModelContext) -> Stay {
        let stay = Stay(arrival: Date(timeIntervalSince1970: 1_780_000_000 + day * 86_400), coordinate: .init(latitude: latitude, longitude: longitude))
        stay.departure = stay.arrival.addingTimeInterval(hours * 3600)
        context.insert(stay)
        return stay
    }

    @Test func aHomeNamesTheVisitsThereAndGivesThemBack() throws {
        let (homes, context) = makeStore()
        defer { homes.removeAll() }
        let bed = stay(30.6600, 104.0600, day: 0, in: context), door = stay(30.6608, 104.0605, day: 1, in: context), shop = stay(30.6640, 104.0640, day: 1, in: context)
        homes.add(Home(name: "老家", latitude: 30.6600, longitude: 104.0600), in: context)
        #expect(bed.customName == "老家" && door.category == .home && shop.customName == nil)

        // A later visit takes the name from the ones before it, and one 250 m off from that.
        let drifted = stay(30.6618, 104.0610, day: 5, in: context)
        KnownPlaces.applyName(to: drifted, in: context, homes: [])
        #expect(drifted.customName == "老家")
        let entry = try #require(HomeList(stays: [bed, door, shop, drifted], homes: homes.all).homes.first)
        homes.rename(entry, to: "外婆家", in: context)
        #expect(homes.all.map(\.name) == ["外婆家"])
        #expect([bed, door, drifted].allSatisfy { $0.customName == "外婆家" })

        let renamed = try #require(HomeList(stays: [bed, door, shop, drifted], homes: homes.all).homes.first)
        homes.remove(renamed, in: context)
        #expect(homes.all.isEmpty)
        for stay in [bed, door, drifted] {
            #expect(stay.customName == nil && stay.categoryRaw == nil)
            #expect(stay.tagState == .pending)
        }
    }

    @Test func theFirstVisitToAHomeSetByAddressIsHome() {
        let (_, context) = makeStore()
        let first = stay(30.6605, 104.0603, day: 0, in: context), nearby = stay(30.6700, 104.0700, day: 0, in: context)
        let set = [Home(name: "老家", latitude: 30.6600, longitude: 104.0600)]
        KnownPlaces.applyName(to: first, in: context, homes: set)
        KnownPlaces.applyName(to: nearby, in: context, homes: set)
        #expect(first.customName == "老家" && first.category == .home && nearby.customName == nil)
        // A whole town is no address: being in the middle of it isn't being home.
        let square = stay(30.6601, 104.0600, day: 1, in: context)
        KnownPlaces.applyName(to: square, in: ModelContext(PersistenceController.makeContainer(inMemory: true)),
                              homes: [Home(name: "老家", latitude: 30.6600, longitude: 104.0600, isArea: true)])
        #expect(square.customName == nil)
    }

    @Test func theSamePlaceIsSetOnceAndKept() {
        let key = "tests.homes.\(UUID().uuidString)", context = ModelContext(PersistenceController.makeContainer(inMemory: true))
        let homes = Homes(key: key)
        defer { homes.removeAll() }
        homes.add(Home(name: "家", latitude: 31.23, longitude: 121.47), in: context)
        homes.add(Home(name: "上海的家", latitude: 31.2302, longitude: 121.4701), in: context)
        homes.add(Home(name: "老家", latitude: 30.66, longitude: 104.06, isArea: true), in: context)
        #expect(homes.all.map(\.name) == ["上海的家", "老家"])
        #expect(Homes(key: key).all == homes.all)
        // On its own page the place stopped being home.
        homes.placeChanged(at: CLLocation(latitude: 31.23, longitude: 121.47), isHome: false, name: "")
        #expect(homes.all.map(\.name) == ["老家"])
        // Out of a backup comes only what isn't here.
        homes.restore([homes.all[0], Home(name: "家", latitude: 31.23, longitude: 121.47)])
        #expect(homes.all.map(\.name) == ["老家", "家"])
    }
}

@MainActor
struct HomeListTests {
    private let now = date(12, 20, 12, year: 2026)

    private func stay(_ latitude: Double, _ longitude: Double, city: String, daysAgo: Double, hours: Double = 11, home: String? = nil, kind: String? = nil) -> Stay {
        // From nine in the evening.
        let stay = Stay(arrival: now.addingTimeInterval(-daysAgo * 86_400 + 9 * 3600), coordinate: .init(latitude: latitude, longitude: longitude))
        stay.departure = stay.arrival.addingTimeInterval(hours * 3600)
        (stay.city, stay.countryCode, stay.customName, stay.categoryRaw) = (city, "CN", home, home == nil ? kind : "home")
        return stay
    }

    @Test func oneLineForEachHome() throws {
        var stays = (1...30).map { stay(31.2300, 121.4700, city: "上海", daysAgo: Double($0), home: "家") }
        // The parents' flat, two buildings down from their own: another home, by its name.
        stays += (40...42).map { stay(31.2326, 121.4700, city: "上海", daysAgo: Double($0), home: "父母家") }
        stays += (100...105).map { stay(30.6600, 104.0600, city: "成都", daysAgo: Double($0), home: "老家") }
        let set = [Home(name: "老家", latitude: 30.6603, longitude: 104.0602, city: "成都"), Home(name: "老家", latitude: 30.57, longitude: 104.07, city: "成都", isArea: true),
                   Home(name: "南京的家", latitude: 32.06, longitude: 118.80, city: "南京")]
        let list = HomeList(stays: stays, homes: set, now: now)
        #expect(list.homes.map(\.name) == ["家", "老家", "父母家", "南京的家"])
        #expect(list.homes.map(\.nights) == [30, 6, 3, 0])
        // The town put down before the building was: one line, and both go together.
        let chengdu = try #require(list.homes.first { $0.name == "老家" })
        #expect(chengdu.homeID == set[0].id && !chengdu.isArea && chengdu.covers(set[1]) && !chengdu.covers(set[2]))
        #expect(list.usual == nil && list.places.isEmpty)
    }

    @Test func whereSomeoneLivesIsToldUntilAHomeIsSetThere() {
        var stays = (1...30).map { stay(31.2300, 121.4700, city: "上海", daysAgo: Double($0)) }
        stays += (100...105).map { stay(30.6600, 104.0600, city: "成都", daysAgo: Double($0)) }
        stays += (200...202).map { stay(34.3400, 108.9400, city: "西安", daysAgo: Double($0), kind: "hotel") }
        stays.append(stay(29.6000, 103.4800, city: "乐山", daysAgo: 300))
        let bare = HomeList(stays: stays, homes: [], now: now)
        #expect(bare.homes.isEmpty && bare.usual?.city == "上海" && bare.usual?.nights == 30)
        // Three nights in a hotel make no home, and one night anywhere is too little to go by.
        #expect(bare.suggestions.map(\.city) == ["上海", "成都"])
        // The compound's pin on the map stands 300 m from the building they slept in.
        #expect(bare.bed(near: CLLocation(latitude: 30.6627, longitude: 104.0600))?.nights == 6)
        #expect(bare.bed(near: CLLocation(latitude: 30.6700, longitude: 104.0600)) == nil)
        // Only the town they grew up in is set: they still live in 上海.
        let one = HomeList(stays: stays, homes: [home(Town.chengdu)], now: now)
        #expect(one.usual?.city == "上海" && one.suggestions.map(\.city) == ["上海"])
        #expect(HomeList(stays: stays, homes: [home(Town.shanghai, "家", isArea: true)], now: now).usual == nil)
    }

    @Test func nightsAreCountedByTheClockThere() {
        func nights(_ arrival: Date, _ hours: Double, zone: String? = nil) -> Int {
            let stay = Stay(arrival: arrival, coordinate: .init(latitude: 0, longitude: 0))
            stay.departure = arrival.addingTimeInterval(hours * 3600)
            stay.timeZoneID = zone ?? TimeZone.current.identifier
            return HomeList.nights(stay)
        }
        #expect(nights(date(3, 1, 22), 10) == 1)
        #expect(nights(date(3, 1, 1), 8) == 1)
        #expect(nights(date(3, 1, 13), 5) == 0)
        #expect(nights(date(3, 1, 18), 24 * 3 - 6) == 3)
        // Midday here is the middle of the night in New York.
        let noon = Date(timeIntervalSince1970: 1_780_027_200)
        #expect(nights(noon, 6, zone: "Asia/Shanghai") == 0 && nights(noon, 6, zone: "America/New_York") == 1)
    }

    @Test func tripsThatWereOnlyGoingHomeAreFound() {
        var stays = ((1...19).map { $0 } + (26...60).map { $0 }).map { stay(31.2300, 121.4700, city: "上海", daysAgo: Double($0)) }
        stays += (20...25).map { stay(30.6600, 104.0600, city: "成都", daysAgo: Double($0)) }
        let back = UUID(), work = UUID()
        let trips = [(id: back, interval: DateInterval(start: now.addingTimeInterval(-25.2 * 86_400), end: now.addingTimeInterval(-19.5 * 86_400))),
                     (id: work, interval: DateInterval(start: now.addingTimeInterval(-10 * 86_400), end: now.addingTimeInterval(-8 * 86_400)))]
        #expect(HomeList(stays: stays, homes: [home(Town.chengdu)], trips: trips, now: now).visits == [back])
        #expect(HomeList(stays: stays, homes: [], trips: trips, now: now).visits.isEmpty)
    }

    @Test func aHomeSetInSettingsIsNeverShared() throws {
        let container = PersistenceController.makeContainer(inMemory: true), context = ModelContext(container)
        for day in 1...8 { context.insert(stay(31.2300, 121.4700, city: "上海", daysAgo: Double(day))) }
        context.insert(stay(30.6600, 104.0600, city: "成都", daysAgo: 20))
        try context.save()
        func cells(_ homes: [Home]) -> Int { ParallelSharing.myDays(in: container, hiddenZones: [], homes: homes).values.flatMap(\.slots).count }
        #expect(cells([]) > 0)
        #expect(cells([home(Town.chengdu)]) == 0)
        // Of a town chosen by its name, the place slept at is kept back, and a day out there isn't.
        #expect(cells([home(Town.chengdu, isArea: true)]) == 0)
        let park = Stay(arrival: now.addingTimeInterval(-20 * 86_400 + 2 * 3600), coordinate: .init(latitude: 30.7400, longitude: 104.1400))
        park.departure = park.arrival.addingTimeInterval(3 * 3600)
        context.insert(park)
        try context.save()
        #expect(cells([home(Town.chengdu, isArea: true)]) > 0)
    }
}
