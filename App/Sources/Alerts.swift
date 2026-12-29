import BackgroundTasks
import ShelfKit
import UserNotifications

enum Alerts {
    static let task = "uk.co.jzmxl.appshelf.check"
    static var on: Bool { UserDefaults.standard.bool(forKey: "alerts") }

    static func allow() async -> Bool { (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false }

    /// iOS decides when this really runs, usually a few times a day at most.
    static func scheduleCheck() {
        guard on else { return }
        let r = BGAppRefreshTaskRequest(identifier: task)
        r.earliestBeginDate = .now + 4 * 3600
        try? BGTaskScheduler.shared.submit(r)
    }

    static func say(_ title: String, _ words: String, id: String, at date: Date? = nil) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = words; c.sound = .default
        let when = date.map { UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour], from: $0), repeats: false) }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: when))
    }

    /// One reminder a week before appdb PLUS runs out.
    static func remind(plusUntil: Date?) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["plus"])
        guard on, let end = plusUntil else { return }
        let when = end - 7 * 86400
        if when > .now { say("appdb PLUS runs out in a week", "It ends on \(end.formatted(date: .long, time: .omitted)).", id: "plus", at: when) }
    }
}
