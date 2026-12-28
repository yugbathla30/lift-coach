import Foundation
import SwiftData

extension WorkoutSessionService {
    static func canSwap(_ log: ExerciseLog) -> Bool {
        log.session?.isCompleted == false && (log.sets.isEmpty || log.sets.contains { !$0.isCompleted && !$0.isWarmup })
    }

    static func estimatedStartingLoad(for log: ExerciseLog, to replacement: ExerciseLibrary.Entry) -> Double? {
        guard let source = log.libraryEntry else { return nil }
        return ExerciseSubstitution.carryLoad(sourceLoad(for: log), from: source, to: replacement,
                                              sourceMode: log.trackingMode)
    }

    @MainActor
    static func swap(_ log: ExerciseLog, to replacement: ExerciseLibrary.Entry, startingLoad: Double?,
                     replaceInPlan: Bool, in context: ModelContext) throws -> ExerciseLog {
        guard log.modelContext === context, !log.isDeleted, let session = log.session, canSwap(log) else {
            throw SwapError.exerciseUnavailable
        }
        guard let source = log.libraryEntry,
              ExerciseSubstitution.isCandidate(replacement, for: source, primaryMuscle: log.loggedPrimaryMuscle) else {
            throw SwapError.incompatibleExercise
        }
        if let startingLoad, !startingLoad.isFinite || startingLoad < 0 { throw SwapError.invalidLoad }

        let planExercise = log.templateExercise
        let changesPlan = replaceInPlan && (planExercise?.libraryEntry?.id != replacement.id ||
                                            planExercise?.trackingMode != replacement.trackingMode)
        if replaceInPlan, planExercise?.modelContext !== context || planExercise?.isDeleted != false {
            throw SwapError.exerciseUnavailable
        }
        if changesPlan, replacement.trackingMode == .weightReps, startingLoad == nil { throw SwapError.missingLoad }

        // Commit earlier logging and edits before this transaction so they survive a rollback.
        if context.hasChanges { try context.save() }
        let mode = log.trackingMode
        let sourceName = log.exerciseNameSnapshot
        let useEstimate = startingLoad == estimatedStartingLoad(for: log, to: replacement)
        let increment = ExerciseSubstitution.carryLoad(log.weightIncrement, from: source, to: replacement, sourceMode: mode)
        let existingTargets = log.orderedSets.filter { !$0.isCompleted && !$0.isWarmup }
        let targets = existingTargets.isEmpty ? [nextSet(after: nil)] : existingTargets
        let firstTarget = targets.first { $0.isPending } ?? targets[0]
        let updated = replacementLog(for: log, in: session, context: context)

        if changesPlan, let planExercise {
            applyReplacement(replacement, startingLoad: startingLoad, to: planExercise)
        }
        removeSets(log.sets.filter { !$0.isCompleted && $0.isWarmup }, from: log, in: context)

        updated.libraryExerciseID = replacement.id
        updated.exerciseNameSnapshot = replacement.name
        updated.trackingModeRaw = replacement.trackingMode.rawValue
        updated.primaryMuscleSnapshotRaw = replacement.primaryMuscle.rawValue
        updated.secondaryMusclesSnapshotRaw = replacement.secondaryMuscles.map(\.rawValue)
        updated.isStretchBiasedSnapshot = replacement.stretchBiased
        updated.setupNote = updated.matchingPlanExercise?.setupNote
        updated.substitutionWeightIncrement = updated.matchingPlanExercise == nil ? increment : nil
        updated.lastSummary = ""
        updated.coachNote = "Swapped from \(sourceName)."
        updated.skipped = false

        for set in targets {
            let carried = ExerciseSubstitution.carryLoad(set.recordedWeight, from: source, to: replacement, sourceMode: mode)
            let load = useEstimate && set.id != firstTarget.id ? carried ?? startingLoad : startingLoad
            set.weight = replacement.trackingMode.usesLoad ? load : nil
            set.reps = replacement.trackingMode.usesReps ? set.reps ?? planExercise?.minReps : nil
            set.durationSeconds = replacement.trackingMode.usesReps ? nil : set.durationSeconds ?? planExercise?.targetDurationSeconds
            set.distance = replacement.trackingMode == .cardio ? set.distance : nil
            set.level = nil
            set.calories = nil
            set.rir = nil
            set.overridesCoachTarget = nil
            if set.modelContext == nil { context.insert(set) }
            if set.exerciseLog?.id != updated.id { set.exerciseLog = updated }
        }
        if targets.allSatisfy(\.isSkipped) { targets.forEach { $0.isSkipped = false } }

        do {
            try context.save()
            return updated
        } catch {
            context.rollback()
            throw error
        }
    }

    private static func sourceLoad(for log: ExerciseLog) -> Double? {
        let remaining = log.orderedSets.filter { !$0.isCompleted && !$0.isWarmup }
        guard let set = remaining.first(where: \.isPending) ?? remaining.first else {
            return log.matchingPlanExercise?.startingWeight
        }
        let suggestion = nextSetSuggestion(for: set, in: log, using: PlateSettings().calculator,
                                           kilogramsPerUnit: PlateSettings.kilogramsPerUnit(WeightFormat.unit))
        return suggestion?.weight ?? set.recordedWeight
    }

    @MainActor
    private static func replacementLog(for log: ExerciseLog, in session: WorkoutSession, context: ModelContext) -> ExerciseLog {
        guard log.sets.contains(where: \.isCompleted) else { return log }
        for other in session.exerciseLogs where other.order > log.order { other.order += 1 }
        let added = ExerciseLog(name: log.exerciseNameSnapshot, trackingModeRaw: log.trackingModeRaw,
                                order: log.order + 1, date: log.date)
        context.insert(added)
        added.templateExercise = log.templateExercise
        added.session = session
        added.supersetGroup = log.supersetGroup
        added.isDeload = log.isDeload
        added.isReadinessAdjusted = log.isReadinessAdjusted
        return added
    }

    private static func applyReplacement(_ replacement: ExerciseLibrary.Entry, startingLoad: Double?,
                                         to exercise: TemplateExercise) {
        // Assign legacy logs their movement before changing the slot they refer to.
        let previous = exercise.libraryEntry
        exercise.preserveVolumeMetadataInLogs()
        for log in exercise.logs where log.libraryExerciseID == nil {
            log.libraryExerciseID = log.libraryEntry?.id ?? previous?.id
        }
        if let setup = exercise.setupNote, !setup.isEmpty {
            if !exercise.notes.isEmpty { exercise.notes += "\n" }
            exercise.notes += "\(exercise.name) setup — \(setup)"
        }
        exercise.setupNote = nil
        exercise.weightIncrement = previous.flatMap {
            ExerciseSubstitution.carryLoad(exercise.weightIncrement, from: $0, to: replacement,
                                           sourceMode: exercise.trackingMode)
        }
        exercise.libraryExerciseID = replacement.id
        exercise.name = replacement.name
        exercise.trackingMode = replacement.trackingMode
        exercise.primaryMuscle = replacement.primaryMuscle
        exercise.secondaryMuscles = replacement.secondaryMuscles
        exercise.isStretchBiasedOverride = nil
        if previous?.equipment != replacement.equipment { exercise.usesBarbellOverride = nil }
        exercise.startingWeight = replacement.trackingMode.usesLoad ? startingLoad : nil
    }

    private enum SwapError: LocalizedError {
        case exerciseUnavailable, incompatibleExercise, invalidLoad, missingLoad

        var errorDescription: String? {
            switch self {
            case .exerciseUnavailable: return "This exercise is no longer available to swap."
            case .incompatibleExercise: return "Choose an exercise that trains the same primary muscle and movement pattern."
            case .invalidLoad: return "Enter a finite load of zero or more."
            case .missingLoad: return "Enter a starting load to use this exercise in future workouts."
            }
        }
    }
}
