import Foundation

/// Decides which day is "up next". There is deliberately no concept of a *missed* workout:
/// gaps between sessions are rest/unscheduled days and never penalised or shifted.
enum SplitScheduler {

    struct Suggestion {
        enum Source { case plan, weekday, rotation }
        let template: WorkoutTemplate
        let source: Source
    }

    static func suggestion(for program: WorkoutProgram, on date: Date, plan: PlannedWorkout?,
                           after last: @autoclosure () -> WorkoutSession?,
                           calendar: Calendar = .current) -> Suggestion? {
        let templates = program.orderedTemplates
        let latest = last()
        // A day already logged on this date is done, so move on to what follows it.
        let doneID = latest.flatMap { calendar.isDate($0.startedAt, inSameDayAs: date) ? $0.template?.id : nil }
        if let plan, plan.programID == program.id, plan.day == PlanDay.key(for: date, calendar: calendar),
           let template = templates.first(where: { $0.id == plan.templateID }), template.id != doneID {
            return Suggestion(template: template, source: .plan)
        }
        if program.scheduleMode == .weekdays {
            let weekday = calendar.component(.weekday, from: date)
            if let template = templates.first(where: { $0.assignedWeekdays.contains(weekday) && $0.id != doneID }) {
                return Suggestion(template: template, source: .weekday)
            }
        }
        guard let template = nextTemplate(after: latest?.template, in: templates) else { return nil }
        return Suggestion(template: template, source: .rotation)
    }

    struct Status {
        /// Next day in the sequential rotation (after the last completed day).
        let nextInRotation: WorkoutTemplate?
        /// Days explicitly assigned to today's weekday (only if the user has assigned weekdays).
        let scheduledToday: [WorkoutTemplate]
        /// True when weekdays are in use and nothing is assigned to today.
        let isRestDay: Bool
        let lastCompletedSession: WorkoutSession?
    }

    static func status(for program: WorkoutProgram, sessions: [WorkoutSession],
                       today: Date = Date(), calendar: Calendar = .current) -> Status {
        let templates = program.orderedTemplates
        let templateIDs = Set(templates.map(\.id))

        let last = sessions
            .filter { $0.isCompleted && $0.template.map { templateIDs.contains($0.id) } == true }
            .max { $0.startedAt < $1.startedAt }

        let next = nextTemplate(after: last?.template, in: templates)

        let weekday = calendar.component(.weekday, from: today)
        let usesWeekdays = program.scheduleMode == .weekdays && templates.contains { !$0.assignedWeekdays.isEmpty }
        let todays = usesWeekdays ? templates.filter { $0.assignedWeekdays.contains(weekday) } : []

        return Status(nextInRotation: next, scheduledToday: todays,
                      isRestDay: usesWeekdays && todays.isEmpty, lastCompletedSession: last)
    }

    static func nextTemplate(after last: WorkoutTemplate?, in ordered: [WorkoutTemplate]) -> WorkoutTemplate? {
        guard !ordered.isEmpty else { return nil }
        guard let last, let i = ordered.firstIndex(where: { $0.id == last.id }) else { return ordered.first }
        return ordered[(i + 1) % ordered.count]
    }
}
