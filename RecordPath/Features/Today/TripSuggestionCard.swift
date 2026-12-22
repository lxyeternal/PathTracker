import SwiftUI
import SwiftData
import CoreLocation

/// What today's places say about trips: away from home with no trip open, offer one; landed
/// in another country while one is open, offer to close it and begin the next; back home with
/// one open, offer to end it. Each waits for a tap; nothing ends or starts on its own.
struct TripSuggestionCard: View {
    let todayStays: [Stay]
    /// Where the user usually is; looked up by the parent, since this view is often empty.
    let home: CLLocation?

    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Trip> { $0.endDate == nil }, sort: \Trip.startDate, order: .reverse) private var openTrips: [Trip]
    @Query private var trips: [Trip]
    @AppStorage("tripSuggestion.dismissed") private var dismissedKey = ""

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
        Self.prompt(stays: todayStays, home: home, open: openTrips.first { !$0.isRecording }, trips: trips)
    }

    var body: some View {
        Group {
            if let prompt, dismissedKey != prompt.key {
                card(prompt)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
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
                   action: "开始旅程", dismiss: "不用了", key: prompt.key) { start(city: city, at: first.arrival) }
        case .moveOn(let trip, let city, let landed):
            layout(flag: String.flag(for: landed.countryCode), title: "你到了\(city)",
                   message: "“\(trip.title)”到这里告一段落，从落地起开始新的一段？",
                   action: "开始新旅程", dismiss: "还是这一段", key: prompt.key) {
                trip.endDate = landed.arrival
                start(city: city, at: landed.arrival)
            }
        case .end(let trip, let home):
            layout(flag: "🏠", title: "你回到家了",
                   message: "要结束“\(trip.title)”吗？回来的路也算在里面。",
                   action: "结束旅程", dismiss: "还没结束", key: prompt.key) {
                withAnimation { trip.endDate = home.arrival }
                try? context.save()
            }
        }
    }

    private func layout(flag: String, title: LocalizedStringKey, message: LocalizedStringKey, action: LocalizedStringKey,
                        dismiss: LocalizedStringKey, key: String, perform: @escaping () -> Void) -> some View {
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
    static func prompt(stays all: [Stay], home: CLLocation?, open trip: Trip?, trips: [Trip] = []) -> Prompt? {
        guard let home else { return nil }
        let stays = all.filter { !$0.isRecalled }.sorted { $0.arrival < $1.arrival }
        guard let latest = stays.last else { return nil }
        if let trip {
            if !isAway(latest, from: home) {
                // Home again after time away on the trip.
                let wasAway = trip.startDate < Calendar.current.startOfDay(for: latest.arrival)
                    || stays.contains { $0.arrival >= trip.startDate && isAway($0, from: home) }
                guard wasAway else { return nil }
                let first = homecoming(in: stays, home: home)
                guard stays[first].arrival > trip.startDate else { return nil }
                return .end(trip, home: stays[first])
            }
            // A flight into another country since the trip began.
            let landedAt = arrivalIndex(of: stays.count - 1, in: stays, home: home)
            guard landedAt > 0 else { return nil }
            let landed = stays[landedAt], before = stays[landedAt - 1]
            guard landed.arrival > trip.startDate, isAway(before, from: home),
                  let here = landed.countryCode, let there = before.countryCode, here != there,
                  landed.location.distance(from: before.location) > hopDistance,
                  let city = CityName.readable(latest.city ?? landed.city, at: latest.location) else { return nil }
            return .moveOn(trip, city: city, landed: landed)
        }
        let held = { (stay: Stay) in
            trips.contains { !$0.isRecording && $0.startDate <= stay.arrival && ($0.endDate.map { stay.arrival < $0 } ?? true) }
        }
        guard let index = stays.lastIndex(where: { $0.city != nil && isAway($0, from: home) }), !held(stays[index]),
              let city = CityName.readable(stays[index].city, at: stays[index].location) else { return nil }
        // Back home since: the trip is offered whole, ending on arrival there.
        let back = isAway(latest, from: home) ? nil : stays[homecoming(in: stays, home: home)]
        // From landing here: the morning in another country, or the city before a flight, isn't part of it.
        return .start(city: city, from: stays[arrivalIndex(of: index, in: stays, home: home)], latest: stays[index], back: back)
    }

    /// The first of the places at home the day ends on: where the user got back.
    static func homecoming(in stays: [Stay], home: CLLocation) -> Int {
        var first = stays.count - 1
        while first > 0, !isAway(stays[first - 1], from: home) { first -= 1 }
        return first
    }

    /// The first of the places away from home leading up to `index` with no flight or border
    /// between them: where the user arrived.
    static func arrivalIndex(of index: Int, in stays: [Stay], home: CLLocation) -> Int {
        var first = index
        while first > 0 {
            let previous = stays[first - 1], next = stays[first]
            guard isAway(previous, from: home),
                  previous.location.distance(from: next.location) <= hopDistance,
                  previous.countryCode == nil || next.countryCode == nil || previous.countryCode == next.countryCode else { break }
            first -= 1
        }
        return first
    }

    /// The city with the most days recorded over the last two months.
    /// Where the user spends most days, as a point. Places are compared by distance rather than
    /// by city name, because names change with the system language ("上海" vs "Shanghai").
    nonisolated static func homeBase(in context: ModelContext) -> CLLocation? {
        let since = Date().addingTimeInterval(-60 * 86_400)
        let descriptor = FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival >= since })
        let stays = (try? context.fetch(descriptor)) ?? []
        // Grid cells of about 20 km; the one with the most distinct days is home.
        var cells: [String: (days: Set<Date>, lat: Double, lon: Double, count: Int)] = [:]
        for stay in stays {
            let key = "\(Int((stay.latitude * 5).rounded()))|\(Int((stay.longitude * 5).rounded()))"
            var cell = cells[key] ?? ([], 0, 0, 0)
            cell.days.insert(Calendar.current.startOfDay(for: stay.arrival))
            cell.lat += stay.latitude
            cell.lon += stay.longitude
            cell.count += 1
            cells[key] = cell
        }
        guard let best = cells.values.max(by: { ($0.days.count, $0.count, $0.lat) < ($1.days.count, $1.count, $1.lat) }), best.days.count >= 5 else { return nil }
        return CLLocation(latitude: best.lat / Double(best.count), longitude: best.lon / Double(best.count))
    }

    /// The same, looked for in the background while the page opens.
    static func homeBase(in container: ModelContainer) async -> CLLocation? {
        await Task.detached(priority: .userInitiated) { homeBase(in: ModelContext(container)) }.value
    }

    static let awayDistance: CLLocationDistance = 50_000

    static func isAway(_ stay: Stay, from home: CLLocation) -> Bool {
        stay.location.distance(from: home) > awayDistance
    }
}
