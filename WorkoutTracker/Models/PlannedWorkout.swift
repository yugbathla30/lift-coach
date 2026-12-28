import Foundation
import SwiftData

@Model
final class PlannedWorkout {
    // A civil date stays on the same calendar day when the time zone changes.
    private(set) var day: String
    private(set) var programID: UUID
    private(set) var templateID: UUID

    init(day: String, programID: UUID, templateID: UUID) {
        self.day = day
        self.programID = programID
        self.templateID = templateID
    }

    func move(to day: String) {
        self.day = day
    }

    func completedSession(in sessions: [WorkoutSession], calendar: Calendar) -> WorkoutSession? {
        sessions.filter { session in
            session.isCompleted && session.template?.id == templateID
                && session.template?.program?.id == programID
                && PlanDay.key(for: session.startedAt, calendar: calendar) == day
        }
        .min { $0.startedAt < $1.startedAt }
    }
}

enum PlanDay {
    private static func gregorian(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func key(for date: Date, calendar: Calendar) -> String {
        let parts = gregorian(in: calendar.timeZone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(for key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4,
              let year = Int(parts[0]), year > 0,
              let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        let gregorian = gregorian(in: calendar.timeZone)
        let components = DateComponents(year: year, month: month, day: day, hour: 12)
        guard let date = gregorian.date(from: components),
              Self.key(for: date, calendar: calendar) == key else { return nil }
        return calendar.startOfDay(for: date)
    }

    static func isValid(_ key: String) -> Bool {
        date(for: key, calendar: gregorian(in: .gmt)) != nil
    }
}
