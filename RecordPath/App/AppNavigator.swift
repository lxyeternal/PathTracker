import SwiftUI

/// App-wide navigation state, so any screen can say "show me that day".
@MainActor
@Observable
final class AppNavigator {
    enum Section: Hashable { case today, world, trips, stats }

    var section: Section = .today {
        // Going elsewhere by hand forgets where a day was opened from.
        didSet { if section != .today, section != oldValue { origin = nil } }
    }
    /// The tab a day was opened from (a trip, a place, a story), so the day can lead back to it.
    private(set) var origin: Section?
    /// The day Today showed before that, put back on the way back.
    private var dayBeforeJump: Date?
    var day: Date = Calendar.current.startOfDay(for: Date())
    /// Bumped to ask open sheets to close after a jump.
    private(set) var jumpCount = 0
    /// The "today" the page was last showing, so it can follow the clock past midnight.
    private var today = Calendar.current.startOfDay(for: Date())

    init() {
        #if DEBUG
        // With -ceremonyWaiting, straight to Footprints, where the passport shows its dot.
        if ProcessInfo.processInfo.arguments.contains("-ceremonyWaiting") { section = .world }
        #endif
        for name in [Notification.Name.NSCalendarDayChanged, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.followTheClock() }
            }
        }
    }

    /// The app stays alive for days while it records; if the page was on today when the date
    /// changed, move it on to the new today rather than leaving it on "yesterday".
    func followTheClock() {
        let now = Calendar.current.startOfDay(for: Date())
        guard now != today else { return }
        if day == today { day = now }
        today = now
    }

    /// Set by `waytrace://year` (the Year in Footprints event on the App Store); Stats opens
    /// the year's story and clears it.
    var wantsYearReport = false

    func showYearReport() {
        section = .stats
        jumpCount += 1
        wantsYearReport = true
    }

    /// Set by tapping the weekly notification: Stats opens that week and clears it.
    var wantsWeek: Date?

    func showWeek(starting start: Date) {
        section = .stats
        jumpCount += 1
        wantsWeek = start
    }

    /// `waytrace://year`.
    nonisolated static func isYearReportLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "waytrace" && url.host()?.lowercased() == "year"
    }

    /// `waytrace://today` or `waytrace://footprints`, from a tap on a widget.
    nonisolated static func widgetSection(_ url: URL) -> Section? {
        guard url.scheme?.lowercased() == "waytrace" else { return nil }
        switch url.host()?.lowercased() {
        case "today": return .today
        case "footprints": return .world
        default: return nil
        }
    }

    func show(day date: Date) {
        if section != .today {
            origin = section
            dayBeforeJump = day
        }
        withAnimation(Theme.quick) {
            day = Calendar.current.startOfDay(for: min(date, Date()))
            section = .today
        }
        jumpCount += 1
    }

    /// Today, from a widget: a fresh start, with no page to go back to.
    func showToday() {
        origin = nil
        dayBeforeJump = nil
        day = Calendar.current.startOfDay(for: Date())
        section = .today
        jumpCount += 1
    }

    /// Back to the page the day was opened from, leaving Today on the day it showed before.
    func goBack() {
        guard let origin else { return }
        withAnimation(Theme.quick) { section = origin }
        day = dayBeforeJump ?? Calendar.current.startOfDay(for: Date())
        dayBeforeJump = nil
    }
}
