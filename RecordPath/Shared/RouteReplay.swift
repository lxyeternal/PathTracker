import Foundation
import Observation

/// Plays a day's or a trip's route back in the order it was travelled. The hours spent
/// standing still are skipped: the clock runs over the time on the move alone, so a day with
/// a morning walk and an evening one doesn't sit on an empty map for most of the replay.
@MainActor
@Observable
final class RouteReplay {
    /// How far through the moving time, 0…1.
    private(set) var progress = 0.0 {
        didSet { if isShown != (progress > 0) { isShown = progress > 0 } }
    }
    /// Begun, so its bar shows. Kept apart from the progress, which changes thirty times a second.
    private(set) var isShown = false
    private(set) var isPlaying = false

    @ObservationIgnored private var spans: [DateInterval] = []
    /// Seconds on the move in all. Observed: the play button appears once there is a route to play.
    private var moving: TimeInterval = 0
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Under way or paused part of the way through; at either end the whole route shows.
    var isActive: Bool { isPlaying || (progress > 0 && progress < 1) }

    /// The moment the replay has reached, while there is one to show.
    var clock: Date? { isActive ? date(at: progress) : nil }

    var hasRoute: Bool { moving > 0 }

    /// A short walk is over in a few seconds; a long day or a trip takes longer, but never so
    /// long that watching it is a wait.
    var duration: TimeInterval { min(24, max(7, 6 + Double(spans.count) * 0.3)) }

    func load(_ chunks: [TrackChunk]) {
        spans = Self.spans(chunks.map { DateInterval(start: $0.startDate, end: max($0.endDate, $0.startDate)) })
        moving = spans.reduce(0) { $0 + $1.duration }
        if !hasRoute { stop() }
    }

    func toggle() {
        guard hasRoute else { return }
        if isPlaying { pause(); return }
        if progress >= 1 { progress = 0 }
        isPlaying = true
        let from = progress, started = Date(), length = duration
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard let self, !Task.isCancelled else { return }
                let reached = min(1, from + Date().timeIntervalSince(started) / length)
                self.progress = reached
                if reached >= 1 { self.isPlaying = false; return }
            }
        }
    }

    func pause() {
        task?.cancel()
        task = nil
        isPlaying = false
    }

    /// Dragging the bar: the replay waits wherever it is let go.
    func seek(to value: Double) {
        pause()
        progress = min(1, max(0, value))
    }

    func stop() {
        pause()
        progress = 0
    }

    func date(at progress: Double) -> Date {
        var left = min(1, max(0, progress)) * moving
        for span in spans {
            if left <= span.duration { return span.start.addingTimeInterval(left) }
            left -= span.duration
        }
        return spans.last?.end ?? .now
    }

    /// The stretches on the move in order, with those that touch or overlap joined.
    nonisolated static func spans(_ intervals: [DateInterval]) -> [DateInterval] {
        var joined: [DateInterval] = []
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            if let last = joined.last, interval.start <= last.end {
                joined[joined.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
            } else {
                joined.append(interval)
            }
        }
        return joined
    }
}
