import Foundation
import SwiftData

@Model
final class WorkoutSession {
    var id: UUID = UUID()
    var startedAt: Date = Date()
    var completedAt: Date?
    var notes: String = ""
    var sleepHours: Double?
    var energyRating: Int?
    var sorenessRating: Int?
    var readinessBannerDismissed: Bool?
    var isDeload: Bool?

    /// Link to the template that was performed. Snapshot fields keep history readable if it is renamed or deleted.
    var template: WorkoutTemplate?
    var templateNameSnapshot: String = ""
    var templateOrderSnapshot: Int = 0

    @Relationship(deleteRule: .cascade, inverse: \ExerciseLog.session)
    var exerciseLogs: [ExerciseLog] = []

    init(template: WorkoutTemplate) {
        self.template = template
        self.templateNameSnapshot = template.name
        self.templateOrderSnapshot = template.order
    }

    /// Used when restoring a backup (the day may no longer exist).
    init(templateName: String, templateOrder: Int) {
        self.templateNameSnapshot = templateName
        self.templateOrderSnapshot = templateOrder
    }

    var isCompleted: Bool { completedAt != nil }
    var orderedLogs: [ExerciseLog] { exerciseLogs.sorted { $0.order < $1.order } }
    var totalVolume: Double { exerciseLogs.reduce(0) { $0 + $1.totalVolume } }

    var readiness: ReadinessCheckIn? {
        get {
            guard let sleepHours, ReadinessCheckIn.sleepRange.contains(sleepHours),
                  let energyRating, ReadinessCheckIn.ratingRange.contains(energyRating),
                  let sorenessRating, ReadinessCheckIn.ratingRange.contains(sorenessRating) else { return nil }
            return ReadinessCheckIn(sleepHours: sleepHours, energy: energyRating, soreness: sorenessRating)
        }
        set {
            sleepHours = newValue?.sleepHours
            energyRating = newValue?.energy
            sorenessRating = newValue?.soreness
        }
    }

    var volumeInput: VolumeCalculator.Session {
        .init(id: id, startedAt: startedAt, isCompleted: isCompleted, exercises: exerciseLogs.map(\.volumeInput))
    }

    static var openWorkout: FetchDescriptor<WorkoutSession> {
        var descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.completedAt == nil },
                                                         sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        return descriptor
    }

    static func recentCompleted(before date: Date = .distantFuture, limit: Int) -> FetchDescriptor<WorkoutSession> {
        var descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.completedAt != nil && $0.startedAt < date },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return descriptor
    }
}

@Model
final class ExerciseLog {
    var id: UUID = UUID()
    var order: Int = 0
    var exerciseNameSnapshot: String = ""
    var trackingModeRaw: String = TrackingMode.weightReps.rawValue
    var libraryExerciseID: String?
    var substitutionWeightIncrement: Double?
    var skipped: Bool = false
    var notes: String = ""
    var date: Date = Date()
    /// Snapshots taken when the workout starts (shown in the logging screen without recomputing history).
    var lastSummary: String = ""
    var coachNote: String = ""
    var isDeload: Bool?
    var isReadinessAdjusted: Bool?
    var setupNote: String?
    var supersetGroup: UUID?
    var primaryMuscleSnapshotRaw: String?
    var secondaryMusclesSnapshotRaw: [String]?
    var isStretchBiasedSnapshot: Bool?
    var pumpRaw: String?
    var jointPainRaw: String?
    var workloadRaw: String?

    var session: WorkoutSession?
    var templateExercise: TemplateExercise?

    @Relationship(deleteRule: .cascade, inverse: \SetLog.exerciseLog)
    var sets: [SetLog] = []

    init(templateExercise: TemplateExercise, order: Int, date: Date = Date()) {
        self.templateExercise = templateExercise
        self.order = order
        self.exerciseNameSnapshot = templateExercise.name
        self.trackingModeRaw = templateExercise.trackingModeRaw
        self.libraryExerciseID = templateExercise.libraryEntry?.id
        self.setupNote = templateExercise.setupNote
        self.supersetGroup = templateExercise.supersetGroup
        self.date = date
        snapshotVolumeMetadata(from: templateExercise)
    }

    /// Used when restoring a backup (the exercise may no longer exist).
    init(name: String, trackingModeRaw: String, order: Int, date: Date) {
        self.exerciseNameSnapshot = name
        self.trackingModeRaw = trackingModeRaw
        self.order = order
        self.date = date
    }

    var trackingMode: TrackingMode { TrackingMode(rawValue: trackingModeRaw) ?? .weightReps }
    var libraryEntry: ExerciseLibrary.Entry? {
        if let libraryExerciseID { return ExerciseLibrary.entry(id: libraryExerciseID) }
        if let exercise = templateExercise, exercise.trackingMode == trackingMode, let entry = exercise.libraryEntry {
            return entry
        }
        return ExerciseLibrary.match(name: exerciseNameSnapshot, mode: trackingMode)
    }

    func matchesMovement(of exercise: TemplateExercise) -> Bool {
        trackingMode == exercise.trackingMode && (libraryExerciseID == nil || libraryExerciseID == exercise.libraryEntry?.id)
    }

    var matchingPlanExercise: TemplateExercise? {
        guard let templateExercise, matchesMovement(of: templateExercise) else { return nil }
        return templateExercise
    }

    var isCompound: Bool {
        matchingPlanExercise?.isCompound ?? libraryEntry?.pattern.isCompound
            ?? WarmupRamp.isCompoundMovement(exerciseNameSnapshot)
    }

    var usesBarbell: Bool {
        trackingMode == .weightReps && (matchingPlanExercise?.usesBarbell ?? (libraryEntry?.equipment == .barbell))
    }

    var weightIncrement: Double? { matchingPlanExercise?.weightIncrement ?? substitutionWeightIncrement }

    var orderedSets: [SetLog] { sets.sorted { $0.index < $1.index } }
    var completedWorkingSets: [SetLog] { orderedSets.filter { $0.isCompleted && !$0.isWarmup } }
    var totalVolume: Double { completedWorkingSets.reduce(0) { $0 + $1.volume } }

    var deloadScope: DeloadWeekGenerator.Scope? {
        if session?.isDeload == true { return .week }
        return isDeload == true ? .lift : nil
    }

    var isDeloading: Bool { deloadScope != nil }

    var feedback: ExerciseFeedback {
        get {
            ExerciseFeedback(pump: pumpRaw.flatMap(ExerciseFeedback.Pump.init(rawValue:)),
                             jointPain: jointPainRaw.flatMap(ExerciseFeedback.JointPain.init(rawValue:)),
                             workload: workloadRaw.flatMap(ExerciseFeedback.Workload.init(rawValue:)))
        }
        set {
            pumpRaw = newValue.pump?.rawValue
            jointPainRaw = newValue.jointPain?.rawValue
            workloadRaw = newValue.workload?.rawValue
        }
    }

    var loggedPrimaryMuscle: MuscleGroup? {
        let raw = isStretchBiasedSnapshot != nil ? primaryMuscleSnapshotRaw : templateExercise?.primaryMuscleRaw
        return raw.flatMap(MuscleGroup.init(rawValue:))
    }

    func snapshotVolumeMetadata(from exercise: TemplateExercise) {
        primaryMuscleSnapshotRaw = exercise.primaryMuscleRaw
        secondaryMusclesSnapshotRaw = exercise.secondaryMusclesRaw
        isStretchBiasedSnapshot = exercise.isStretchBiased
    }

    var volumeInput: VolumeCalculator.Exercise {
        let hasSnapshot = isStretchBiasedSnapshot != nil
        let secondary = hasSnapshot ? secondaryMusclesSnapshotRaw : templateExercise?.secondaryMusclesRaw
        return .init(
            primaryMuscle: loggedPrimaryMuscle,
            secondaryMuscles: (secondary ?? []).compactMap(MuscleGroup.init(rawValue:)),
            isStretchBiased: isStretchBiasedSnapshot ?? templateExercise?.isStretchBiased ?? false,
            isSkipped: skipped,
            trackingMode: trackingMode,
            sets: sets.map { .init(isCompleted: $0.isCompleted, isSkipped: $0.isSkipped, type: $0.setType, rir: $0.rir) }
        )
    }

    var machineSetup: String {
        get { setupNote ?? matchingPlanExercise?.setupNote ?? "" }
        set {
            let note = newValue.isEmpty ? nil : newValue
            setupNote = note
            matchingPlanExercise?.setupNote = note
        }
    }

    func targetRIRRange(for set: SetLog) -> ClosedRange<Int> {
        switch set.setType {
        case .warmup: return 5...5
        case .failure: return 0...0
        default:
            if isDeloading { return DeloadWeekGenerator.targetRIRRange }
            if let exercise = templateExercise, exercise.minRIR != nil || exercise.maxRIR != nil {
                return exercise.targetRIRRange
            }
            return matchingPlanExercise?.targetRIRRange ?? Prescription.defaultRIRRange(isCompound: isCompound)
        }
    }
}

@Model
final class SetLog {
    var id: UUID = UUID()
    var index: Int = 0
    var isWarmup: Bool = false
    var isCompleted: Bool = false
    var isSkipped: Bool = false
    var completionOrder: Int?
    private var setTypeRaw: String = SetType.working.rawValue

    // Strength
    var weight: Double?        // external load (added load for bodyweight moves)
    var reps: Int?
    var rir: Int?              // reps in reserve
    var overridesCoachTarget: Bool?

    // Timed / cardio
    var durationSeconds: Int?
    var distance: Double?      // km
    var level: Double?         // machine level / incline / speed – free use
    var calories: Int?

    var exerciseLog: ExerciseLog?

    init(index: Int) { self.index = index }

    /// Ramp slots use negative indices so adding them never changes a working set's position.
    var number: Int { (index < 0 ? index + WarmupRamp.maximumStepCount : index) + 1 }
    var isPending: Bool { !isCompleted && !isSkipped }

    var setType: SetType {
        get {
            // Direct writes to the original flag still control whether a set is a warm-up.
            if isWarmup { return .warmup }
            let type = SetType(rawValue: setTypeRaw) ?? .working
            return type == .warmup ? .working : type
        }
        set {
            setTypeRaw = newValue.rawValue
            isWarmup = newValue == .warmup
        }
    }

    var recordedWeight: Double? { weight.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } }
    var recordedReps: Int? { reps.flatMap { $0 >= 0 ? $0 : nil } }
    var recordedDuration: Int? { durationSeconds.flatMap { $0 >= 0 ? $0 : nil } }
    var recordedDistance: Double? { distance.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } }

    var volume: Double {
        guard !isWarmup, let r = reps else { return 0 }
        return (weight ?? 0) * Double(r)
    }
}
