import SwiftUI
import SwiftData
import CoreLocation

/// What today's places say about trips: away from home with no trip open, offer one; landed
/// in another country while one is open, offer to close it and begin the next; back home with
/// one open, offer to end it. Each waits for a tap; nothing ends or starts on its own.
struct TripSuggestionCard: View {
    let todayStays: [Stay]
    /// Where home is; looked up by the parent, since this view is often empty.
    let homes: HomeBases?

    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Trip> { $0.endDate == nil }, sort: \Trip.startDate, order: .reverse) private var openTrips: [Trip]
    @Query private var trips: [Trip]
    @AppStorage("tripSuggestion.dismissed") private var dismissedKey = ""
    @State private var addingHome = false

    enum Prompt {
        /// Away with no trip open; the trip begins on the first of these places. Already home
        /// again, `back` is the arrival there, and the trip is recorded ended.
        case start(city: String, from: Stay, latest: Stay, back: Stay?)
        /// Landed in another country; the open trip ends and the next begins as the plane lands.
        case moveOn(Trip, city: String, landed: Stay)
        /// Home again; the trip ends on arriving.
        case end(Trip, home: Stay)

        var key: String {
            switch self {
            case .start(let city, _, _, _): "\(city)|\(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)"
            case .moveOn(let trip, _, let landed): "moveOn|\(trip.id)|\(landed.arrival.timeIntervalSince1970)"
            case .end(let trip, let home): "end|\(trip.id)|\(home.arrival.timeIntervalSince1970)"
            }
        }
    }

    private var prompt: Prompt? {
        Self.prompt(stays: todayStays, homes: homes, open: openTrips.first { !$0.isRecording }, trips: trips)
    }

    var body: some View {
        Group {
            if let prompt, dismissedKey != prompt.key {
                card(prompt)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $addingHome) { AddHomeSheet(today: places) }
    }

    /// Today's places away from home, the longest stay first: one of them may be a home too.
    private var places: [HomeList.Place] {
        guard let homes else { return [] }
        return todayStays.filter { !$0.isRecalled && homes.isAway($0.location) && ![.airport, .transport].contains($0.category) }
            .sorted { $0.duration > $1.duration }
            .map { HomeList.Place(name: $0.displayName, city: $0.city, countryCode: $0.countryCode, latitude: $0.latitude, longitude: $0.longitude,
                                  nights: HomeList.nights($0)) }
    }

    @ViewBuilder private func card(_ prompt: Prompt) -> some View {
        switch prompt {
        case .start(let city, let first, let latest, let back?):
            layout(flag: String.flag(for: latest.countryCode), title: "你去了\(city)",
                   message: "要把这次出行收进一段旅程吗？这几天的路线、地点和照片会自动归入。",
                   action: "收进旅程", dismiss: "不用了", key: prompt.key) {
                start(city: city, at: first.arrival, until: back.arrival)
            }
        case .start(let city, let first, let latest, nil):
            layout(flag: String.flag(for: latest.countryCode), title: "你好像在\(city)",
                   message: "要把这次出行收进一段旅程吗？这几天的路线、地点和照片会自动归入。",
                   action: "开始旅程", dismiss: "不用了", offersHome: true, key: prompt.key) { start(city: city, at: first.arrival) }
        case .moveOn(let trip, let city, let landed):
            layout(flag: String.flag(for: landed.countryCode), title: "你到了\(city)",
                   message: "“\(trip.title)”到这里告一段落，从落地起开始新的一段？",
                   action: "开始新旅程", dismiss: "还是这一段", key: prompt.key) {
                trip.endDate = landed.arrival
                start(city: city, at: landed.arrival)
            }
        case .end(let trip, let home):
            layout(flag: "🏠", title: homes?.name(at: home.location).flatMap(Home.ownName).map { "你回到\($0)了" } ?? "你回到家了",
                   message: "要结束“\(trip.title)”吗？回来的路也算在里面。",
                   action: "结束旅程", dismiss: "还没结束", key: prompt.key) {
                withAnimation { trip.endDate = home.arrival }
                try? context.save()
            }
        }
    }

    private func layout(flag: String, title: LocalizedStringKey, message: LocalizedStringKey, action: LocalizedStringKey,
                        dismiss: LocalizedStringKey, offersHome: Bool = false, key: String, perform: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(flag)
                .font(.system(size: 30))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button(action, action: perform)
                        .cardAction()
                        .controlSize(.small)
                    Button(dismiss) {
                        withAnimation { dismissedKey = key }
                    }
                    .controlSize(.small)
                    if offersHome {
                        Button("这里是家") { addingHome = true }
                            .controlSize(.small)
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.background.secondary, in: .tile)
    }

    private func start(city: String, at date: Date, until end: Date? = nil) {
        let trip = Trip(title: String(localized: "\(city)之旅", bundle: .appLanguage), startDate: date)
        trip.endDate = end
        trip.coverEmoji = "🧳"
        withAnimation { context.insert(trip) }
        try? context.save()
    }

    /// Two places further apart than this, one after the other, were a flight (or near enough).
    static let hopDistance: CLLocationDistance = 300_000

    /// `trips` are all the trips there are: a place one of them already holds is never offered again.
    static func prompt(stays all: [Stay], homes: HomeBases?, open trip: Trip?, trips: [Trip] = []) -> Prompt? {
        guard let homes else { return nil }
        let stays = all.filter { !$0.isRecalled }.sorted { $0.arrival < $1.arrival }
        guard let latest = stays.last else { return nil }
        if let trip {
            if !homes.isAway(latest.location) {
                // Home again after time away on the trip.
                let wasAway = trip.startDate < Calendar.current.startOfDay(for: latest.arrival)
                    || stays.contains { $0.arrival >= trip.startDate && homes.isAway($0.location) }
                guard wasAway else { return nil }
                let first = homecoming(in: stays, homes: homes)
                guard stays[first].arrival > trip.startDate else { return nil }
                return .end(trip, home: stays[first])
            }
            // A flight into another country since the trip began.
            let landedAt = arrivalIndex(of: stays.count - 1, in: stays, homes: homes)
            guard landedAt > 0 else { return nil }
            let landed = stays[landedAt], before = stays[landedAt - 1]
            guard landed.arrival > trip.startDate, homes.isAway(before.location),
                  let here = landed.countryCode, let there = before.countryCode, here != there,
                  landed.location.distance(from: before.location) > hopDistance,
                  let city = CityName.readable(latest.city ?? landed.city, at: latest.location) else { return nil }
            return .moveOn(trip, city: city, landed: landed)
        }
        let held = { (stay: Stay) in
            trips.contains { !$0.isRecording && $0.startDate <= stay.arrival && ($0.endDate.map { stay.arrival < $0 } ?? true) }
        }
        guard let index = stays.lastIndex(where: { $0.city != nil && homes.isAway($0.location) }), !held(stays[index]),
              let city = CityName.readable(stays[index].city, at: stays[index].location) else { return nil }
        // Back home since: the trip is offered whole, ending on arrival there.
        let back = homes.isAway(latest.location) ? nil : stays[homecoming(in: stays, homes: homes)]
        if let back, isPassing(before: back, in: stays, homes: homes) { return nil }
        // From landing here: the morning in another country, or the city before a flight, isn't part of it.
        return .start(city: city, from: stays[arrivalIndex(of: index, in: stays, homes: homes)], latest: stays[index], back: back)
    }

    /// The first of the places at home the day ends on: where the user got back.
    static func homecoming(in stays: [Stay], homes: HomeBases) -> Int {
        var first = stays.count - 1
        while first > 0, !homes.isAway(stays[first - 1].location) { first -= 1 }
        return first
    }

    /// Whether the places before getting back were only on the way from one home to another: a
    /// change of trains on the way to the parents' is no trip to that city.
    static func isPassing(before back: Stay, in stays: [Stay], homes: HomeBases) -> Bool {
        guard let arrived = stays.firstIndex(where: { $0 === back }), arrived > 0 else { return false }
        var first = arrived
        while first > 0, homes.isAway(stays[first - 1].location) { first -= 1 }
        guard first < arrived, back.arrival.timeIntervalSince(stays[first].arrival) < 18 * 3600,
              let left = first > 0 ? stays[first - 1].location : homes.before else { return false }
        return homes.areDifferentHomes(left, back.location)
    }

    /// The first of the places away from home leading up to `index` with no flight or border
    /// between them: where the user arrived.
    static func arrivalIndex(of index: Int, in stays: [Stay], homes: HomeBases) -> Int {
        var first = index
        while first > 0 {
            let previous = stays[first - 1], next = stays[first]
            guard homes.isAway(previous.location),
                  previous.location.distance(from: next.location) <= hopDistance,
                  previous.countryCode == nil || next.countryCode == nil || previous.countryCode == next.countryCode else { break }
            first -= 1
        }
        return first
    }

    /// Where the user spends most days, as a point: where a trip sets out from.
    nonisolated static func homeBase(in context: ModelContext) -> CLLocation? {
        let since = Date().addingTimeInterval(-60 * 86_400)
        return HomeBases.usual(among: (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival >= since }))) ?? [])
    }
}
