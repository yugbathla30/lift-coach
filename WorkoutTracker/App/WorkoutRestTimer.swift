import Foundation
import Observation
import UIKit
import UserNotifications

@MainActor
@Observable
final class WorkoutRestTimer {
    nonisolated static let notificationPrefix = "workout-rest-"
    private static let storageKey = "workoutRestPeriod"
    private static let requestedPermissionKey = "workoutRestNotificationPermissionRequested"

    private let center = UNUserNotificationCenter.current()
    private var period: RestPeriod?
    @ObservationIgnored private var authorizationTask: Task<Bool, Never>?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey) {
            period = try? JSONDecoder().decode(RestPeriod.self, from: data)
        }
    }

    func current(for sessionID: UUID) -> RestPeriod? {
        guard let period, period.sessionID == sessionID, period.endsAt > .now else { return nil }
        return period
    }

    func start(for sessionID: UUID, seconds: Int) {
        guard seconds > 0 else { cancel(for: sessionID); return }
        let now = Date.now
        replace(with: RestPeriod(sessionID: sessionID, startsAt: now,
                                 endsAt: now.addingTimeInterval(TimeInterval(seconds))))
    }

    func adjust(by seconds: TimeInterval, for sessionID: UUID) {
        guard let period = current(for: sessionID) else { return }
        replace(with: period.adjusted(by: seconds, at: .now))
    }

    func cancel(for sessionID: UUID) {
        guard period?.sessionID == sessionID else { return }
        replace(with: nil)
    }

    private func replace(with newPeriod: RestPeriod?) {
        if let period { removeNotification(for: period) }
        period = newPeriod
        let data = newPeriod.flatMap { try? JSONEncoder().encode($0) }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
        if let newPeriod { Task { await scheduleNotification(for: newPeriod) } }
    }

    private func scheduleNotification(for rest: RestPeriod) async {
        guard period?.id == rest.id, await canSendNotification(), period?.id == rest.id else { return }
        let delay = rest.remaining(at: .now)
        guard delay > 0 else { return }

        let content = UNMutableNotificationContent()
        content.title = "Rest complete"
        content.sound = .default
        let request = UNNotificationRequest(identifier: notificationID(for: rest), content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false))
        try? await center.add(request)

        // Skip or adjustment may have happened while the request was being registered.
        if period?.id != rest.id { removeNotification(for: rest) }
    }

    private func canSendNotification() async -> Bool {
        if let authorizationTask { return await authorizationTask.value }
        let task = Task {
            let status = await center.notificationSettings().authorizationStatus
            guard status == .notDetermined else { return status.allowsLocalReminders }
            guard !UserDefaults.standard.bool(forKey: Self.requestedPermissionKey) else { return false }
            UserDefaults.standard.set(true, forKey: Self.requestedPermissionKey)
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) == true
            if granted { Task { await InstallExpiry.scheduleReminder() } }
            return granted
        }
        authorizationTask = task
        let granted = await task.value
        authorizationTask = nil
        return granted
    }

    private func removeNotification(for rest: RestPeriod) {
        let ids = [notificationID(for: rest)]
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    private func notificationID(for rest: RestPeriod) -> String {
        Self.notificationPrefix + rest.id.uuidString
    }
}

extension UNAuthorizationStatus {
    var allowsLocalReminders: Bool {
        self == .authorized || self == .provisional || self == .ephemeral
    }
}

final class WorkoutNotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let id = notification.request.identifier
        return id.hasPrefix(WorkoutRestTimer.notificationPrefix) || id == WeeklyReportNotification.identifier
            ? [.banner, .sound] : []
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.notification.request.identifier == WeeklyReportNotification.identifier,
              response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let date = WeeklyReportNotification.reportDate(forDelivery: response.notification.date)
        await MainActor.run { WeeklyReportReminder.shared.openedReportDate = date }
    }
}
