import Foundation
import SwiftData

@MainActor
enum DeloadService {
    static func assess(_ program: WorkoutProgram, on date: Date, calendar: Calendar,
                       intervalWeeks: Int) -> FatigueMonitor.Assessment {
        let start = calendar.date(byAdding: .day, value: 1 - FatigueMonitor.readinessDays,
                                  to: calendar.startOfDay(for: date)) ?? date
        var firstTraining: Date?
        var readiness: [FatigueMonitor.ReadinessSample] = []
        for session in program.templates.lazy.flatMap(\.sessions)
            where session.isCompleted && session.isDeload != true && session.startedAt <= date {
            firstTraining = min(firstTraining ?? session.startedAt, session.startedAt)
            if session.startedAt >= start, let checkIn = session.readiness {
                readiness.append(.init(date: session.startedAt, checkIn: checkIn))
            }
        }
        let lifts = program.templates.flatMap(\.exercises).compactMap { exercise -> FatigueMonitor.Lift? in
            let history = exercise.liftPerformances(before: date, limit: FatigueMonitor.referenceExposureCount + 1)
            return history.isEmpty ? nil : .init(name: exercise.name, history: history)
        }
        let lastDeloadEnd = program.deloadWeeks.lazy.map(\.end).filter { $0 <= date }.max()
        return FatigueMonitor.assess(readiness: readiness, lifts: lifts, lastDeloadEnd: lastDeloadEnd,
                                     firstTraining: firstTraining, on: date, calendar: calendar,
                                     intervalWeeks: intervalWeeks)
    }

    static func setWeekActive(_ active: Bool, for program: WorkoutProgram, at date: Date, calendar: Calendar,
                              in context: ModelContext) throws {
        guard program.modelContext === context, !program.isDeleted else { throw UpdateError.programUnavailable }
        var weeks = program.deloadWeeks
        let activeIndex = weeks.lastIndex { $0.contains(date) }
        if active {
            guard activeIndex == nil else { return }
            guard let week = DeloadWeekGenerator.week(startingAt: date, calendar: calendar) else {
                throw UpdateError.dateUnavailable
            }
            weeks.append(week)
        } else {
            guard let index = activeIndex else { return }
            let week = weeks[index]
            // Only a week with logged deload work counts as recovery; one started by mistake is removed.
            let wasUsed = program.templates.flatMap(\.sessions).contains {
                $0.isDeload == true && $0.startedAt >= week.start && $0.startedAt < date
                    && ($0.isCompleted || $0.exerciseLogs.contains { $0.sets.contains(where: \.isCompleted) })
            }
            if wasUsed {
                weeks[index] = .init(start: week.start, end: date)
            } else {
                weeks.remove(at: index)
            }
        }
        if context.hasChanges { try context.save() }
        program.deloadWeeks = weeks
        try saveChange(in: context)
    }

    static func hasAvailableMicroDeload(for exercise: TemplateExercise, on date: Date) -> Bool {
        guard let requestedAt = exercise.microDeloadRequestedAt, requestedAt <= date else { return false }
        return !exercise.logs.contains { log in
            guard log.isDeload == true, let session = log.session, !session.isDeleted else { return false }
            return session.isDeload != true && !session.isCompleted && session.startedAt >= requestedAt
        }
    }

    static func setMicroDeloadQueued(_ queued: Bool, for exercise: TemplateExercise, at date: Date,
                                     in context: ModelContext) throws {
        guard exercise.modelContext === context, !exercise.isDeleted else { throw UpdateError.exerciseUnavailable }
        guard queued != (exercise.microDeloadRequestedAt != nil) else { return }
        if context.hasChanges { try context.save() }
        exercise.microDeloadRequestedAt = queued ? date : nil
        try saveChange(in: context)
    }

    private static func saveChange(in context: ModelContext) throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    private enum UpdateError: LocalizedError {
        case programUnavailable, exerciseUnavailable, dateUnavailable

        var errorDescription: String? {
            switch self {
            case .programUnavailable: return "This program is no longer available."
            case .exerciseUnavailable: return "This exercise is no longer available."
            case .dateUnavailable: return "Couldn’t calculate the end of the deload week."
            }
        }
    }
}
