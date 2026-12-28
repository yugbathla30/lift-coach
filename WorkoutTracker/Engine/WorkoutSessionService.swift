import Foundation
import SwiftData

/// Holds detached set copies so cancelling an edit leaves the saved workout intact.
struct CompletedWorkoutEdit {
    let sessionID: PersistentIdentifier
    var notes: String
    private var setsByExercise: [PersistentIdentifier: [SetLog]]

    init(session: WorkoutSession) {
        sessionID = session.persistentModelID
        notes = session.notes
        setsByExercise = Dictionary(uniqueKeysWithValues: session.exerciseLogs.map { log in
            (log.persistentModelID, log.orderedSets.map { $0.detachedCopy() })
        })
    }

    subscript(log: ExerciseLog) -> [SetLog] {
        get { setsByExercise[log.persistentModelID] ?? [] }
        set { setsByExercise[log.persistentModelID] = newValue }
    }

    var hasCompletedSets: Bool {
        setsByExercise.values.contains { $0.contains(where: \.isCompleted) }
    }
}

/// Resolves pending values so the card, editor and log button use the same suggestion.
struct PendingSetTarget {
    let set: SetLog
    let suggestion: SetCoach.Suggestion?

    var activeSuggestion: SetCoach.Suggestion? {
        guard set.isPending, set.setType == .working, set.overridesCoachTarget != true else { return nil }
        return suggestion
    }

    var weight: Double? {
        get { activeSuggestion?.weight ?? set.weight }
        nonmutating set {
            guard weight != newValue else { return }
            acceptSuggestion()
            self.set.weight = newValue
            if set.isPending { set.overridesCoachTarget = true }
        }
    }

    var reps: Int? {
        get { activeSuggestion?.reps ?? set.reps }
        nonmutating set {
            guard reps != newValue else { return }
            acceptSuggestion()
            self.set.reps = newValue
            if set.isPending { set.overridesCoachTarget = true }
        }
    }

    func acceptSuggestion() {
        guard let activeSuggestion else { return }
        set.weight = activeSuggestion.weight
        set.reps = activeSuggestion.reps
    }
}

/// Creates and completes logged workouts from a template. Every exercise in the template –
/// including the seeded ones – is wired into history + progression through `ExerciseLog.templateExercise`.
enum WorkoutSessionService {

    /// Starts a session with one log per exercise, pre-filled with the engine's recommendation.
    /// Unconfigured optional exercises are included but marked skipped.
    @MainActor
    static func start(_ template: WorkoutTemplate, in context: ModelContext, now: Date = Date(),
                      readiness: ReadinessCheckIn? = nil, calendar: Calendar = .current) -> WorkoutSession {
        let session = WorkoutSession(template: template)
        session.startedAt = now
        session.readiness = readiness
        session.isDeload = template.program?.deloadWeek(at: now) == nil ? nil : true
        context.insert(session)

        for (i, ex) in template.orderedExercises.enumerated() {
            let log = ExerciseLog(templateExercise: ex, order: i, date: now)
            context.insert(log)
            log.session = session

            guard ex.isConfigured else { log.skipped = true; continue }
            if session.isDeload != true, DeloadService.hasAvailableMicroDeload(for: ex, on: now) {
                log.isDeload = true
            }

            for set in suggestedSets(for: log, recordingRecommendation: true, calendar: calendar) {
                context.insert(set)
                set.exerciseLog = log
            }
        }
        return session
    }

    @MainActor
    static func finish(_ session: WorkoutSession, in context: ModelContext, now: Date = Date()) throws {
        // Drop sets that were never ticked off so they don't pollute history.
        for log in session.exerciseLogs {
            removeSets(log.sets.filter { !$0.isCompleted }, from: log, in: context)
            log.skipped = log.sets.isEmpty
        }
        let isFirstCompletion = !session.isCompleted
        var consumedRequests: [(TemplateExercise, Date)] = []
        if isFirstCompletion {
            // Back-filled workouts are stamped on their original date. Edits retain the original completion time.
            let elapsed = now.timeIntervalSince(session.startedAt)
            session.completedAt = (elapsed >= 0 && elapsed < 12 * 3600) ? now : session.startedAt.addingTimeInterval(3600)
            if session.isDeload != true {
                for log in session.exerciseLogs where log.isDeload == true {
                    guard let exercise = log.matchingPlanExercise, let requestedAt = exercise.microDeloadRequestedAt,
                          requestedAt <= session.startedAt,
                          log.completedWorkingSets.contains(where: { !$0.isSkipped }) else { continue }
                    consumedRequests.append((exercise, requestedAt))
                    exercise.microDeloadRequestedAt = nil
                }
            }
        }
        do {
            try context.save()
        } catch {
            if isFirstCompletion { session.completedAt = nil }
            for (exercise, request) in consumedRequests { exercise.microDeloadRequestedAt = request }
            throw error
        }
    }

    @MainActor
    static func save(_ edit: CompletedWorkoutEdit, to session: WorkoutSession, in context: ModelContext) throws {
        guard session.persistentModelID == edit.sessionID, session.isCompleted,
              session.modelContext === context, !session.isDeleted else {
            throw EditError.workoutUnavailable
        }
        guard edit.hasCompletedSets else { throw EditError.emptyWorkout }

        // Save pending work before applying the draft so a failed edit can roll back on its own.
        if context.hasChanges { try context.save() }
        do {
            for log in session.exerciseLogs {
                let completed = edit[log].filter(\.isCompleted)
                let ids = Set(completed.map(\.id))
                let saved = log.sets
                for set in saved where !ids.contains(set.id) {
                    set.isCompleted = false
                    set.completionOrder = nil
                }
                for draft in completed {
                    if let original = saved.first(where: { $0.id == draft.id }) {
                        let wasCompleted = original.isCompleted
                        original.copyValues(from: draft)
                        if !wasCompleted { original.completionOrder = log.nextSetCompletionOrder }
                    } else {
                        let set = draft.detachedCopy()
                        set.completionOrder = log.nextSetCompletionOrder
                        context.insert(set)
                        set.exerciseLog = log
                    }
                }
            }
            session.notes = edit.notes
            try finish(session, in: context)
        } catch {
            context.rollback()
            throw error
        }
    }

    @MainActor
    static func discard(_ session: WorkoutSession, in context: ModelContext) throws {
        context.delete(session)
        try context.save()
    }

    @MainActor
    static func addSet(to log: ExerciseLog, in context: ModelContext) {
        let ordered = log.orderedSets
        let suggested = ordered.isEmpty ? suggestedSets(for: log, recordingRecommendation: true) : []
        for set in suggested.isEmpty ? [nextSet(after: ordered.last)] : suggested {
            context.insert(set)
            set.exerciseLog = log
        }
        log.skipped = false
    }

    static func canAddWarmups(to log: ExerciseLog, barWeight: Double) -> Bool {
        guard barWeight.isFinite, barWeight > 0, !log.skipped,
              log.trackingMode == .weightReps, log.isCompound, log.libraryEntry == nil || log.usesBarbell,
              !log.sets.contains(where: { $0.isCompleted || $0.isWarmup }),
              let weight = log.orderedSets.first(where: \.isPending)?.recordedWeight,
              weight >= barWeight else { return false }

        guard let muscle = log.loggedPrimaryMuscle, let session = log.session else { return true }
        return !session.exerciseLogs.contains { other in
            other.id != log.id && other.trackingMode == .weightReps
                && other.isCompound && other.loggedPrimaryMuscle == muscle
                && other.sets.contains { $0.isCompleted || ($0.isWarmup && $0.isPending) }
        }
    }

    @MainActor
    static func addWarmups(to log: ExerciseLog, using plates: PlateCalculator, kilogramsPerUnit: Double,
                           in context: ModelContext) {
        let barWeight = plates.barWeight / kilogramsPerUnit
        guard canAddWarmups(to: log, barWeight: barWeight),
              let target = log.orderedSets.first(where: \.isPending)?.recordedWeight else { return }
        let steps = WarmupRamp.generate(for: max(plates.barWeight, target * kilogramsPerUnit), using: plates)
        for (index, step) in steps.enumerated() {
            let set = SetLog(index: index - WarmupRamp.maximumStepCount)
            set.setType = .warmup
            set.weight = step.weight / kilogramsPerUnit
            set.reps = step.reps
            context.insert(set)
            set.exerciseLog = log
        }
    }

    @MainActor
    static func removeSets(_ sets: [SetLog], from log: ExerciseLog, in context: ModelContext) {
        guard !sets.isEmpty else { return }
        let ids = Set(sets.map(\.persistentModelID))
        log.sets.removeAll { ids.contains($0.persistentModelID) }
        sets.forEach { context.delete($0) }
    }

    static func nextSet(after last: SetLog?) -> SetLog {
        let set = SetLog(index: max(0, (last?.index ?? -1) + 1))
        set.weight = last?.weight
        set.reps = last?.reps
        set.durationSeconds = last?.durationSeconds
        return set
    }

    static func nextSetSuggestion(for set: SetLog, in log: ExerciseLog, using plates: @autoclosure () -> PlateCalculator,
                                  kilogramsPerUnit: Double) -> SetCoach.Suggestion? {
        guard log.trackingMode.usesReps, set.isPending, set.setType == .working, set.overridesCoachTarget != true,
              let repRange = log.templateExercise?.prescription.repRange,
              let previous = log.orderedSets.last(where: { $0.index < set.index && $0.isCompleted && $0.setType == .working })
        else { return nil }

        let target = SetCoach.Target(mode: log.trackingMode, weight: set.recordedWeight, repRange: repRange,
                                     rirRange: log.targetRIRRange(for: set), weightIncrement: log.weightIncrement)
        if log.isReadinessAdjusted == true && !log.isDeloading {
            return ReadinessAdvisor.nextSet(for: target, after: previous.performedSet)
        }
        let barbell = log.usesBarbell
            ? BarbellLoadRounding(plates: plates(), kilogramsPerUnit: kilogramsPerUnit) : nil
        return SetCoach.suggest(for: target, after: previous.performedSet, barbell: barbell, isDeload: log.isDeloading)
    }

    /// Rebuilds targets for an exercise that had no saved sets, using history from before this workout.
    static func suggestedSets(for log: ExerciseLog, recordingRecommendation: Bool = false,
                              calendar: Calendar = .current) -> [SetLog] {
        guard let exercise = log.matchingPlanExercise, exercise.isConfigured else { return [] }
        // Backfills use the target for that date and only the history before it.
        let date = log.session?.startedAt ?? log.date
        let prescription = exercise.prescription(on: date, calendar: calendar)
        let snapshot = exercise.snapshot(before: date, using: prescription, deload: log.deloadScope,
                                         calendar: calendar)
        let checkIn = log.session?.readiness
        let adjustment = log.isDeloading ? nil : ReadinessAdvisor.adjust(
            snapshot.recommendation, for: prescription, after: snapshot.previousPerformance,
            checkIn: checkIn, isCompound: log.isReadinessAdjusted ?? exercise.isCompound
        )
        let recommendation = adjustment ?? snapshot.recommendation
        if recordingRecommendation {
            log.lastSummary = snapshot.previous.map {
                "\($0.setsDescription) · \($0.date.formatted(.dateTime.day().month(.abbreviated)))"
            } ?? ""
            log.coachNote = recommendation.message
            log.isReadinessAdjusted = checkIn.map { _ in adjustment != nil }
        }
        return suggestedSets(for: prescription, recommendation: recommendation)
    }

    private static func suggestedSets(for prescription: Prescription, recommendation: Recommendation) -> [SetLog] {
        let mode = prescription.mode
        let count = mode == .cardio ? 1 : (recommendation.sets ?? prescription.sets ?? 1)
        return (0..<count).map { index in
            let set = SetLog(index: index)
            switch mode {
            case .weightReps, .bodyweightReps:
                set.weight = recommendation.weight
                set.reps = recommendation.targetReps
            case .duration:
                set.durationSeconds = recommendation.durationSeconds
            case .cardio:
                set.durationSeconds = recommendation.durationSeconds
                set.distance = recommendation.distance
            }
            return set
        }
    }

    private enum EditError: LocalizedError {
        case workoutUnavailable, emptyWorkout

        var errorDescription: String? {
            switch self {
            case .workoutUnavailable: return "This workout is no longer available to edit."
            case .emptyWorkout: return "Complete at least one set to save this workout."
            }
        }
    }
}

private extension SetLog {
    func detachedCopy() -> SetLog {
        let copy = SetLog(index: index)
        copy.id = id
        copy.copyValues(from: self)
        return copy
    }

    func copyValues(from set: SetLog) {
        index = set.index
        isCompleted = set.isCompleted
        isSkipped = set.isSkipped
        completionOrder = set.completionOrder
        setType = set.setType
        weight = set.weight
        reps = set.reps
        rir = set.rir
        overridesCoachTarget = set.overridesCoachTarget
        durationSeconds = set.durationSeconds
        distance = set.distance
        level = set.level
        calories = set.calories
    }
}
