import Foundation
import SwiftData

@MainActor
enum VolumeReviewService {
    static func suggest(for program: WorkoutProgram, from sessions: [WorkoutSession],
                        weeks: VolumeCalculator.Weeks, bands: [String: ClosedRange<Int>]) -> [VolumeAdjuster.Change] {
        let exercises = program.orderedTemplates.flatMap(\.orderedExercises).compactMap { exercise -> VolumeAdjuster.Exercise? in
            guard exercise.trackingMode != .cardio, exercise.isConfigured,
                  let sets = exercise.prescribedSets else { return nil }
            return .init(id: exercise.id, primary: exercise.primaryMuscle, secondary: exercise.secondaryMuscles, sets: sets)
        }
        var feedback: [MuscleGroup: [ExerciseFeedback]] = [:]
        var sore: Set<MuscleGroup> = []
        var trained: Set<MuscleGroup> = []
        for session in sessions.sorted(by: { $0.startedAt < $1.startedAt })
            where session.isCompleted && session.template?.program?.id == program.id
                && session.startedAt >= weeks.lastWeek.start && session.startedAt < weeks.thisWeek.end {
            var muscles: Set<MuscleGroup> = []
            for log in session.exerciseLogs where !log.skipped && log.trackingMode != .cardio {
                guard let muscle = log.loggedPrimaryMuscle, muscle != .cardiovascular,
                      log.sets.contains(where: { $0.isCompleted && !$0.isWarmup && !$0.isSkipped }) else { continue }
                muscles.insert(muscle)
                let answer = log.feedback
                if session.startedAt >= weeks.thisWeek.start && answer.hasAnswers {
                    feedback[muscle, default: []].append(answer)
                }
            }
            if session.startedAt >= weeks.thisWeek.start, let soreness = session.readiness?.soreness {
                for muscle in muscles.intersection(trained) {
                    if soreness >= 4 { sore.insert(muscle) } else { sore.remove(muscle) }
                }
            }
            trained.formUnion(muscles)
        }
        return VolumeAdjuster.suggest(for: exercises, feedback: feedback, soreMuscles: sore, bands: bands)
    }

    static func accept(_ changes: [VolumeAdjuster.Change], for program: WorkoutProgram,
                       week: DateInterval, calendar: Calendar, in context: ModelContext, now: Date = .now) throws {
        guard program.modelContext === context, !program.isDeleted,
              week == VolumeCalculator.Weeks(containing: now, calendar: calendar).nextWeek else {
            throw ReviewError.staleReview
        }
        let key = PlanDay.key(for: week.start, calendar: calendar)
        var targets = program.weeklySetTargets
        guard targets[key] == nil else { throw ReviewError.alreadyAccepted }
        let exercises = program.orderedTemplates.flatMap(\.orderedExercises)
        guard !changes.isEmpty, changes.allSatisfy({ change in
                  exercises.contains { $0.id == change.id && $0.prescribedSets == change.oldSets }
              }) else { throw ReviewError.staleReview }

        if context.hasChanges { try context.save() }
        targets[key] = Dictionary(changes.map { ($0.id.uuidString, $0.newSets) }, uniquingKeysWith: { first, _ in first })
        program.weeklySetTargets = targets
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    private enum ReviewError: LocalizedError {
        case staleReview, alreadyAccepted

        var errorDescription: String? {
            switch self {
            case .staleReview: return "Reopen the review to see the latest suggestions."
            case .alreadyAccepted: return "You already accepted changes for this week."
            }
        }
    }
}
