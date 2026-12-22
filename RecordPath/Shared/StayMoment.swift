import Foundation

/// What made a stay more than another stop: coming back after a year or more away, or a first
/// (a new country, a new city, a place worth a lifetime). The arrival ceremony plays it once;
/// this keeps it on the stay's row in the timeline, for that day and every time it's looked at
/// again. Worked out from the footprints, so days from before it existed have theirs too.
enum StayMoment: Equatable {
    case reunion(Reunion)
    case first(LifeFirst.Kind, title: String)

    static func == (lhs: StayMoment, rhs: StayMoment) -> Bool {
        switch (lhs, rhs) {
        case (.reunion(let a), .reunion(let b)): a == b
        case (.first(let a, let x), .first(let b, let y)): a == b && x == y
        default: false
        }
    }

    /// The biggest news first, as the ceremonies order them.
    private static let order: [LifeFirst.Kind] = [.abroad, .country, .mustSee, .city, .beginning]

    static func of(_ stay: Stay, stays: [Stay], firsts: [LifeFirst]) -> StayMoment? {
        guard !stay.isRecalled else { return nil }
        // A first happened at the moment of arriving here.
        let here = firsts.filter { abs($0.date.timeIntervalSince(stay.arrival)) < 1 }
        if let first = here.min(by: { (order.firstIndex(of: $0.kind) ?? 9) < (order.firstIndex(of: $1.kind) ?? 9) }) {
            return .first(first.kind, title: first.title)
        }
        let others = stays.filter { $0.id != stay.id && $0.tagState == .tagged }
        return Reunion.find(stay, after: others).map(StayMoment.reunion)
    }

    /// The same, told from the summaries' marks: a timeline asks it of every row.
    static func of(_ stay: Stay, marks: [PlaceDigest], firsts: [LifeFirst]) -> StayMoment? {
        if let first = of(stay, stays: [], firsts: firsts) { return first }
        return Reunion.find(stay, among: marks).map(StayMoment.reunion)
    }

    var symbol: String {
        switch self {
        case .reunion: "clock.arrow.circlepath"
        case .first(let kind, _): kind.symbol
        }
    }

    /// "重逢 · 隔了 2 年 7 个月，第 3 次来" or "第一次到杭州".
    func text(arrival: Date) -> String {
        switch self {
        case .reunion(let reunion):
            String(localized: "重逢 · 隔了 \(Reunion.away(since: reunion.lastVisit, now: arrival))，第 \(reunion.visits) 次来",
                   bundle: .appLanguage)
        case .first(_, let title):
            title
        }
    }

    /// The 重逢 page again, as it played on arriving.
    func ceremony(for stay: Stay) -> Celebrations.Item? {
        guard case .reunion(let reunion) = self else { return nil }
        return Celebrations.Item(id: "reunion.\(stay.id.uuidString)", kind: .reunion, title: stay.displayName, subtitle: stay.city ?? "",
                                 countryCode: stay.countryCode, latitude: stay.latitude, longitude: stay.longitude,
                                 date: stay.arrival, lastVisit: reunion.lastVisit, firstVisit: reunion.firstVisit, visits: reunion.visits)
    }
}
