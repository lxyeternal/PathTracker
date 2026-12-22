#if DEBUG
import UIKit

/// Launched with -hitchLog: every time the main thread keeps the screen waiting is written to
/// Caches/hitches.log, with how long it was, to compare a page before and after a change.
/// With -hitchTour the app also walks itself through its pages, scrolling each and turning
/// the days, so two builds are compared over exactly the same movements.
@MainActor
final class HitchLog: NSObject {
    static let shared = HitchLog()
    weak var navigator: AppNavigator?
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var file: FileHandle?
    /// The page being scrolled, from where and since when.
    private var scrolling: (view: UIScrollView, top: CGFloat, start: CFTimeInterval)?

    func start(tour: Bool) {
        guard link == nil else { return }
        let url = URL.cachesDirectory.appending(path: "hitches.log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        file = try? FileHandle(forWritingTo: url)
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        if tour { Task { await self.tour() } }
        let arguments = ProcessInfo.processInfo.arguments
        if let flag = arguments.firstIndex(of: "-hitchPages"), flag + 1 < arguments.count {
            let pick = arguments[flag + 1]
            let pages = Int(pick).map(HitchPages.Page.part) ?? pick.split(separator: ",").compactMap { HitchPages.Page(rawValue: String($0)) }
            Task { await self.visit(pages) }
        }
    }

    private func write(_ line: String) { try? file?.write(contentsOf: Data((line + "\n").utf8)) }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        if last > 0, now - last > 0.034 { write(String(format: "%.3f %.0f", Date().timeIntervalSince1970, (now - last) * 1000)) }
        last = now
        if let scrolling {
            // Down and back up twice, 1200 points each way.
            let t = (now - scrolling.start).truncatingRemainder(dividingBy: 2)
            let far = min(1200, max(0, scrolling.view.contentSize.height - scrolling.view.bounds.height))
            scrolling.view.contentOffset.y = scrolling.top + far * (t < 1 ? t : 2 - t)
        }
    }

    private func mark(_ name: String) { write("MARK \(Date().timeIntervalSince1970) \(name)") }

    private func scroll(_ name: String, for seconds: Double = 4) async {
        mark(name)
        var pages: [UIScrollView] = []
        func collect(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            if let page = view as? UIScrollView, page.contentSize.height > page.bounds.height + 100, page.bounds.height > 400,
               page.bounds.width > 300 { pages.append(page) }
            view.subviews.forEach(collect)
        }
        for scene in UIApplication.shared.connectedScenes { (scene as? UIWindowScene)?.windows.forEach(collect) }
        guard let page = pages.last else { mark("no-page"); return }
        scrolling = (page, page.contentOffset.y, CACurrentMediaTime())
        try? await Task.sleep(for: .seconds(seconds))
        if let scrolling { scrolling.view.contentOffset.y = scrolling.top }
        scrolling = nil
        try? await Task.sleep(for: .seconds(0.5))
    }

    /// Each of the other pages: opened, left to settle, scrolled, closed.
    private func visit(_ pages: [HitchPages.Page]) async {
        _ = await DayPhotos.requestAccess()
        write("PHOTOS access \(DayPhotos.canRead)")
        try? await Task.sleep(for: .seconds(7))
        for page in pages {
            mark(page.rawValue + "-open")
            HitchPages.shared.open = page
            try? await Task.sleep(for: .seconds(1.8))
            await scroll(page.rawValue + "-scroll", for: 2)
            mark("-")
            HitchPages.shared.open = nil
            try? await Task.sleep(for: .seconds(0.7))
        }
        mark("end")
    }

    private func tour() async {
        try? await Task.sleep(for: .seconds(8))
        guard let navigator else { return }
        await scroll("today-scroll")
        mark("days")
        for _ in 0..<8 {
            navigator.day = Calendar.current.date(byAdding: .day, value: -1, to: navigator.day)!
            try? await Task.sleep(for: .seconds(0.6))
        }
        // A full day of everyday recording.
        navigator.day = Calendar.current.date(byAdding: .day, value: -40, to: Calendar.current.startOfDay(for: Date()))!
        try? await Task.sleep(for: .seconds(1.5))
        await scroll("day-scroll")
        for (name, section) in [("world", AppNavigator.Section.world), ("trips", .trips), ("stats", .stats)] {
            mark(name + "-open")
            navigator.section = section
            try? await Task.sleep(for: .seconds(2.5))
            await scroll(name + "-scroll")
        }
        mark("tabs")
        for section in [AppNavigator.Section.today, .world, .trips, .stats, .today, .world, .trips, .stats] {
            navigator.section = section
            try? await Task.sleep(for: .seconds(0.7))
        }
        mark("end")
    }
}
#endif
