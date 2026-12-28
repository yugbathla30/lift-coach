import Foundation
import SwiftData

@MainActor
enum CalendarPlanning {
    enum PlanningError: LocalizedError {
        case occupied, completed, unavailable

        var errorDescription: String? {
            switch self {
            case .occupied: return "There’s already a planned workout for this date."
            case .completed: return "This planned workout has already been logged."
            case .unavailable: return "This workout plan is no longer available."
            }
        }
    }

    @discardableResult
    static func schedule(_ template: WorkoutTemplate, on date: Date, in context: ModelContext,
                         calendar: Calendar = .current) throws -> PlannedWorkout {
        guard let program = template.program, template.modelContext === context, !template.isDeleted else {
            throw PlanningError.unavailable
        }
        let day = PlanDay.key(for: date, calendar: calendar)
        try checkAvailability(day, programID: program.id, in: context)
        let plan = PlannedWorkout(day: day, programID: program.id, templateID: template.id)
        try saveChange(in: context) { context.insert(plan) }
        return plan
    }

    static func move(_ plan: PlannedWorkout, to date: Date, in context: ModelContext,
                     calendar: Calendar = .current) throws {
        try checkUnlogged(plan, in: context, calendar: calendar)
        let day = PlanDay.key(for: date, calendar: calendar)
        guard day != plan.day else { return }
        try checkAvailability(day, programID: plan.programID, in: context)
        try saveChange(in: context) { plan.move(to: day) }
    }

    static func remove(_ plan: PlannedWorkout, in context: ModelContext, calendar: Calendar = .current) throws {
        try checkUnlogged(plan, in: context, calendar: calendar)
        try saveChange(in: context) { context.delete(plan) }
    }

    static func deleteTemplates(_ templates: [WorkoutTemplate], from program: WorkoutProgram,
                                in context: ModelContext) throws {
        let ids = Set(templates.map(\.id))
        let programID = program.id
        let descriptor = FetchDescriptor<PlannedWorkout>(predicate: #Predicate { $0.programID == programID })
        let plans = try context.fetch(descriptor).filter { ids.contains($0.templateID) }
        try saveChange(in: context) {
            templates.flatMap(\.exercises).forEach { $0.preserveVolumeMetadataInLogs() }
            plans.forEach { context.delete($0) }
            program.templates.removeAll { ids.contains($0.id) }
            templates.forEach { context.delete($0) }
            program.normalizeTemplateOrder()
        }
    }

    private static func checkAvailability(_ day: String, programID: UUID, in context: ModelContext) throws {
        guard PlanDay.isValid(day) else { throw PlanningError.unavailable }
        let descriptor = FetchDescriptor<PlannedWorkout>(predicate: #Predicate {
            $0.programID == programID && $0.day == day
        })
        if try context.fetchCount(descriptor) > 0 { throw PlanningError.occupied }
    }

    private static func checkUnlogged(_ plan: PlannedWorkout, in context: ModelContext, calendar: Calendar) throws {
        guard plan.modelContext === context, !plan.isDeleted,
              let date = PlanDay.date(for: plan.day, calendar: calendar),
              let end = calendar.date(byAdding: .day, value: 1, to: date) else {
            throw PlanningError.unavailable
        }
        let descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate {
            $0.startedAt >= date && $0.startedAt < end && $0.completedAt != nil
        })
        if plan.completedSession(in: try context.fetch(descriptor), calendar: calendar) != nil {
            throw PlanningError.completed
        }
    }

    private static func saveChange(in context: ModelContext, _ change: () -> Void) throws {
        if context.hasChanges { try context.save() }
        change()
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}
