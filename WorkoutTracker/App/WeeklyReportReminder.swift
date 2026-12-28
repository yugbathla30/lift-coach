import Foundation
import Observation
import UserNotifications

enum WeeklyReportNotification {
    static let preferenceKey = "weeklyReportReminderEnabled"
    static let identifier = "weekly-report-reminder"

    static var schedule: DateComponents {
        DateComponents(calendar: TrainingWeek.calendar, timeZone: TrainingWeek.calendar.timeZone,
                       hour: 20, minute: 0, weekday: Weekday.sunday.rawValue)
    }

    static func reportDate(forDelivery date: Date) -> Date {
        TrainingWeek.calendar.nextDate(after: date.addingTimeInterval(1), matching: schedule,
                                      matchingPolicy: .nextTime, direction: .backward) ?? date
    }
}

@MainActor
@Observable
final class WeeklyReportReminder {
    enum Status { case off, scheduled, permissionNeeded, failed }

    static let shared = WeeklyReportReminder()
    private let center = UNUserNotificationCenter.current()
    @ObservationIgnored private var enabled = false
    @ObservationIgnored private var needsSync = false
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    private(set) var status: Status = .off
    var openedReportDate: Date?

    func update(enabled: Bool) {
        self.enabled = enabled
        if !enabled { removeReminder() }
        needsSync = true
        guard syncTask == nil else { return }
        syncTask = Task {
            while needsSync {
                needsSync = false
                if self.enabled { await scheduleReminder() }
            }
            syncTask = nil
        }
    }

    private func scheduleReminder() async {
        let authorization = await center.notificationSettings().authorizationStatus
        guard enabled else { return }
        let allowed: Bool
        if authorization == .notDetermined {
            do {
                allowed = try await center.requestAuthorization(options: [.alert, .sound])
                if allowed { await InstallExpiry.scheduleReminder() }
            } catch {
                if enabled { status = .failed }
                return
            }
        } else {
            allowed = authorization.allowsLocalReminders
        }
        guard enabled else { return }
        guard allowed else {
            removeReminder()
            status = .permissionNeeded
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "Your weekly workout report"
        content.body = "Review your sessions, personal records, and next week’s training."
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: WeeklyReportNotification.schedule, repeats: true)
        let request = UNNotificationRequest(identifier: WeeklyReportNotification.identifier, content: content,
                                            trigger: trigger)
        do {
            try await center.add(request)
            if enabled { status = .scheduled } else { removeReminder() }
        } catch {
            if enabled { status = .failed }
        }
    }

    private func removeReminder() {
        let identifiers = [WeeklyReportNotification.identifier]
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        status = .off
    }
}
