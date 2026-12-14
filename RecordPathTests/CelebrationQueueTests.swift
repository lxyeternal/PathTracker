import Testing
import Foundation
@testable import RecordPath

/// The ceremony queue: what a part-way close marks as seen, what waits in the passport, and
/// that both survive a relaunch.
@MainActor
struct CelebrationQueueTests {
    private let suite = "CelebrationQueueTests.\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    private func item(_ id: String, _ kind: Celebrations.Item.Kind, minutesAgo: Double = 0) -> Celebrations.Item {
        var item = Celebrations.Item(id: id, kind: kind, title: id, subtitle: "")
        item.date = Date(timeIntervalSince1970: 1_800_000_000 - minutesAgo * 60)
        return item
    }

    private func batch(_ queue: Celebrations) {
        queue.add(item("city.suzhou", .city))
        queue.add(item("arrival.JP", .country))
        queue.add(item("arrival.zhejiang", .province))
        queue.add(item("milestone.cities.25", .milestone))
        queue.add(item("sight.garden", .sight))
    }

    @Test func newFirstsPlayBiggestFirst() {
        let queue = Celebrations(defaults: defaults)
        batch(queue)
        #expect(queue.ceremonies.map(\.id) == ["arrival.JP", "arrival.zhejiang", "milestone.cities.25", "city.suzhou"])
        #expect(queue.waiting.isEmpty)
        #expect(queue.nextSight?.id == "sight.garden")
    }

    @Test func closingPartWayKeepsTheUnseen() {
        let queue = Celebrations(defaults: defaults)
        batch(queue)
        let shown = queue.ceremonies
        // Closed on the second, the province: the country and the province were seen.
        queue.close(shown, shownThrough: 1)
        #expect(queue.ceremonies.isEmpty)
        #expect(queue.waiting.map(\.id) == ["milestone.cities.25", "city.suzhou"])
        #expect(!queue.pending.contains { $0.id == "arrival.JP" || $0.id == "arrival.zhejiang" })
        // The sight wasn't part of the ceremony and is left alone.
        #expect(queue.nextSight?.id == "sight.garden")
    }

    @Test func closingOnTheFirstKeepsTheRestWaiting() {
        let queue = Celebrations(defaults: defaults)
        batch(queue)
        queue.close(queue.ceremonies, shownThrough: 0)
        #expect(queue.waiting.map(\.id) == ["arrival.zhejiang", "milestone.cities.25", "city.suzhou"])
    }

    @Test func closingOnTheLastLeavesNothing() {
        let queue = Celebrations(defaults: defaults)
        batch(queue)
        let shown = queue.ceremonies
        queue.close(shown, shownThrough: shown.count - 1)
        #expect(queue.ceremonies.isEmpty)
        #expect(queue.waiting.isEmpty)
    }

    @Test func aNewFirstStillPlaysWhileOthersWait() {
        let queue = Celebrations(defaults: defaults)
        batch(queue)
        queue.close(queue.ceremonies, shownThrough: 0)
        queue.add(item("arrival.KR", .country))
        #expect(queue.ceremonies.map(\.id) == ["arrival.KR"])
        #expect(queue.waiting.count == 3)
        // Adding one already waiting doesn't bring it back as new.
        queue.add(item("city.suzhou", .city))
        #expect(queue.ceremonies.map(\.id) == ["arrival.KR"])
    }

    @Test func watchingFromThePassportClearsWhatWasWatched() {
        let queue = Celebrations(defaults: defaults)
        batch(queue)
        queue.close(queue.ceremonies, shownThrough: 0)
        let watching = queue.waiting
        // Watched one by one to the second, then closed there.
        queue.finish(watching[0])
        queue.close(watching, shownThrough: 1)
        #expect(queue.waiting.map(\.id) == ["city.suzhou"])
        #expect(queue.ceremonies.isEmpty)
    }

    @Test func waitingSurvivesARelaunch() {
        let queue = Celebrations(defaults: defaults)
        batch(queue)
        queue.close(queue.ceremonies, shownThrough: 0)
        let relaunched = Celebrations(defaults: defaults)
        #expect(relaunched.ceremonies.isEmpty)
        #expect(relaunched.waiting.map(\.id) == ["arrival.zhejiang", "milestone.cities.25", "city.suzhou"])
    }

    @Test func itemsSavedBeforeWaitingExistedStillLoad() throws {
        // Stored by an earlier version, without the waiting field.
        let old = #"[{"id":"arrival.JP","kind":"country","title":"Japan","subtitle":"","date":0}]"#
        defaults.set(Data(old.utf8), forKey: "celebrations.pending")
        let queue = Celebrations(defaults: defaults)
        #expect(queue.ceremonies.map(\.id) == ["arrival.JP"])
        #expect(queue.waiting.isEmpty)
    }

    @Test func aFullQueueDropsSmallNewsBeforeACountry() {
        let queue = Celebrations(defaults: defaults)
        queue.add(item("arrival.JP", .country, minutesAgo: 100))
        for index in 0..<Celebrations.limit { queue.add(item("city.\(index)", .city, minutesAgo: Double(50 - index))) }
        #expect(queue.pending.count == Celebrations.limit)
        #expect(queue.pending.contains { $0.id == "arrival.JP" })
        // The oldest city went.
        #expect(!queue.pending.contains { $0.id == "city.0" })
        #expect(queue.pending.contains { $0.id == "city.\(Celebrations.limit - 1)" })
    }
}
