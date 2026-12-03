import Foundation

/// How long somewhere has to be stayed at before it counts as a visit. Left alone, a stop
/// recorded live counts after five minutes and one read off an imported track after ten;
/// a number chosen in Settings is used for both.
enum VisitRule {
    static let key = "visit.minimumMinutes"
    /// 0 is "left alone".
    static let choices = [0, 5, 10, 15, 20, 30]

    static var minutes: Int {
        let chosen = UserDefaults.standard.integer(forKey: key)
        return choices.contains(chosen) ? chosen : 0
    }

    /// Nil when nothing was chosen: the recorder keeps its own rule.
    static var chosen: TimeInterval? { minutes > 0 ? TimeInterval(minutes * 60) : nil }

    static var imported: TimeInterval { chosen ?? 10 * 60 }
}
