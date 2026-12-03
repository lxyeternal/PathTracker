import Foundation
import UserNotifications

/// Tells the person when recording has stopped behind their back. An app that iOS has killed
/// can't say so itself, so it is said ahead of time: while GPS is running the engine keeps
/// pushing one pending notification a quarter of an hour into the future, and if the app dies
/// or is frozen nothing pushes it any further and it is delivered.
enum RecordingWatch {
    static let settingKey = "notify.interruptions"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: settingKey) }

    /// How long recording may be silent before the notification, and how often it is pushed back.
    static let delay: TimeInterval = debugDelay ?? 15 * 60
    static let beat: TimeInterval = debugDelay.map { $0 / 4 } ?? 5 * 60
    /// Launched with -watchDelay 20: seconds instead of a quarter of an hour, to try it out.
    private static var debugDelay: TimeInterval? {
        #if DEBUG
        let seconds = UserDefaults.standard.double(forKey: "watchDelay")
        return seconds > 0 ? seconds : nil
        #else
        return nil
        #endif
    }
    /// An open-ended pause is brought up again after this long.
    static let pauseReminder: TimeInterval = 2 * 3600

    private static let interrupted = "recording.interrupted"
    private static let stillPaused = "pause.stillPaused"

    /// Recording is alive: the notification moves to `delay` from now.
    static func arm(after delay: TimeInterval = delay) {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "记录中断了", bundle: .appLanguage)
        content.body = String(localized: "漫迹有一阵没在记录了，可能被系统关掉了。点一下打开，接着记录。", bundle: .appLanguage)
        content.sound = .default
        // Adding a request with the same identifier replaces the pending one.
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: interrupted, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)))
    }

    static func clearDelivered() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [interrupted])
    }

    /// Recording stopped on purpose (paused, turned off, settled at a place): nothing to report.
    static func disarm() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [interrupted])
        clearDelivered()
    }

    /// A pause with no end is easy to forget; one reminder, a couple of hours in.
    static func remindOfPause(_ paused: Bool) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [stillPaused])
        guard paused, isOn else {
            center.removeDeliveredNotifications(withIdentifiers: [stillPaused])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "记录还在暂停", bundle: .appLanguage)
        content.body = String(localized: "漫迹已经暂停了两个小时。打开它恢复记录；想继续暂停就不用管。", bundle: .appLanguage)
        content.sound = .default
        center.add(UNNotificationRequest(identifier: stillPaused, content: content,
                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: pauseReminder, repeats: false)))
    }
}
