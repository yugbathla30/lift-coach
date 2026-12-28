import Foundation
import SwiftData

// MARK: - App state (seed bookkeeping lives in the database, next to the data it protects)

@Model
final class AppState {
    /// Version of the default plan that has been seeded. 0 = never seeded.
    var seededPlanVersion: Int = 0
    var seededAt: Date?

    init(seededPlanVersion: Int = 0, seededAt: Date? = nil) {
        self.seededPlanVersion = seededPlanVersion
        self.seededAt = seededAt
    }
}

// MARK: - Program

@Model
final class WorkoutProgram {
    var id: UUID = UUID()
    var name: String = ""
    var isActive: Bool = false
    var createdAt: Date = Date()
    /// True for the plan created on first launch. Informational only – never used to re-seed or overwrite.
    var isDefaultSeed: Bool = false
    var scheduleModeRaw: String = ScheduleMode.sequential.rawValue
    private var weeklySetTargetsData: Data?
    private var deloadWeeksData: Data?

    @Relationship(deleteRule: .cascade, inverse: \WorkoutTemplate.program)
    var templates: [WorkoutTemplate] = []

    init(name: String, isActive: Bool = false, isDefaultSeed: Bool = false,
         scheduleMode: ScheduleMode = .sequential) {
        self.name = name
        self.isActive = isActive
        self.isDefaultSeed = isDefaultSeed
        self.scheduleModeRaw = scheduleMode.rawValue
    }

    var scheduleMode: ScheduleMode {
        get { ScheduleMode(rawValue: scheduleModeRaw) ?? .sequential }
        set { scheduleModeRaw = newValue.rawValue }
    }

    /// Accepted set counts by Monday civil date and template exercise ID.
    var weeklySetTargets: [String: [String: Int]] {
        get {
            guard let weeklySetTargetsData else { return [:] }
            return (try? JSONDecoder().decode([String: [String: Int]].self, from: weeklySetTargetsData)) ?? [:]
        }
        set {
            weeklySetTargetsData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue)
        }
    }

    var deloadWeeks: [DeloadWeekGenerator.Week] {
        get {
            guard let deloadWeeksData else { return [] }
            return (try? JSONDecoder().decode([DeloadWeekGenerator.Week].self, from: deloadWeeksData)) ?? []
        }
        set {
            deloadWeeksData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue)
        }
    }

    func deloadWeek(at date: Date) -> DeloadWeekGenerator.Week? {
        deloadWeeks.last { $0.contains(date) }
    }

    /// SwiftData to-many relationships are unordered; always read through this.
    var orderedTemplates: [WorkoutTemplate] {
        templates.sorted { $0.order < $1.order }
    }

    func normalizeTemplateOrder() {
        for (i, t) in orderedTemplates.enumerated() { t.order = i }
    }
}

// MARK: - Workout day template

@Model
final class WorkoutTemplate {
    var id: UUID = UUID()
    var name: String = ""
    /// e.g. "Back / Biceps"
    var category: String = ""
    /// Position in the sequential split (0-based).
    var order: Int = 0
    /// Optional weekday assignment (Calendar weekday numbers). Empty = unscheduled.
    var assignedWeekdays: [Int] = []
    var notes: String = ""
    var createdAt: Date = Date()

    var program: WorkoutProgram?

    @Relationship(deleteRule: .cascade, inverse: \TemplateExercise.template)
    var exercises: [TemplateExercise] = []

    /// Past sessions keep their history (and name snapshot) if this day is deleted.
    @Relationship(deleteRule: .nullify, inverse: \WorkoutSession.template)
    var sessions: [WorkoutSession] = []

    init(name: String, category: String, order: Int) {
        self.name = name
        self.category = category
        self.order = order
    }

    var orderedExercises: [TemplateExercise] {
        exercises.sorted { $0.order < $1.order }
    }

    var weekdays: [Weekday] {
        get { assignedWeekdays.compactMap(Weekday.init(rawValue:)) }
        set { assignedWeekdays = newValue.map(\.rawValue).sorted() }
    }

    /// Exercises that must be configured before logging (optional ones are skipped).
    var exercisesNeedingSetup: [TemplateExercise] {
        orderedExercises.filter { !$0.isOptional && !$0.isConfigured }
    }

    var isReadyToLog: Bool { exercisesNeedingSetup.isEmpty && !exercises.isEmpty }

    func normalizeExerciseOrder() {
        setExerciseOrder(orderedExercises)
    }

    private func setExerciseOrder(_ ordered: [TemplateExercise]) {
        for (i, exercise) in ordered.enumerated() { exercise.order = i }
        normalizeSupersetGroups(in: ordered)
    }

    private func normalizeSupersetGroups(in ordered: [TemplateExercise]) {
        var used: Set<UUID> = []
        for block in SupersetGroups.blocks(in: ordered, by: \.supersetGroup) {
            guard let id = block.first?.supersetGroup else { continue }
            if block.count == 1 {
                block[0].supersetGroup = nil
            } else if !used.insert(id).inserted {
                let newID = UUID()
                for exercise in block { exercise.supersetGroup = newID }
            }
        }
    }

    // MARK: Editing helpers

    @discardableResult
    func addExercise(named name: String, mode: TrackingMode = .weightReps,
                     primary: MuscleGroup? = nil, context: ModelContext) -> TemplateExercise {
        let ex = TemplateExercise(name: name, order: (exercises.map(\.order).max() ?? -1) + 1,
                                  trackingMode: mode, primaryMuscle: primary)
        ex.linkLibraryNameMatch()
        context.insert(ex)
        ex.template = self
        return ex
    }

    @discardableResult
    func addExercise(from entry: ExerciseLibrary.Entry, context: ModelContext) -> TemplateExercise {
        let exercise = addExercise(named: entry.name, mode: entry.trackingMode,
                                   primary: entry.primaryMuscle, context: context)
        exercise.libraryExerciseID = entry.id
        exercise.secondaryMuscles = entry.secondaryMuscles
        return exercise
    }

    /// Inserts a copy directly after `source`. History is not copied (it belongs to the original slot).
    @discardableResult
    func duplicate(_ source: TemplateExercise, context: ModelContext) -> TemplateExercise {
        let copy = source.makeCopy()
        var ordered = orderedExercises
        let insertAt = (ordered.firstIndex { $0.id == source.id } ?? ordered.count - 1) + 1
        ordered.insert(copy, at: insertAt)
        context.insert(copy)
        copy.template = self
        setExerciseOrder(ordered)
        return copy
    }

    func toggleSupersetLink(after exercise: TemplateExercise) {
        let ordered = orderedExercises
        guard let index = ordered.firstIndex(where: { $0.id == exercise.id }),
              index + 1 < ordered.count else { return }

        let remaining = ordered[(index + 1)...]
        let nextGroup = ordered[index + 1].supersetGroup
        let neighbors = nextGroup == nil ? remaining.prefix(1) : remaining.prefix { $0.supersetGroup == nextGroup }
        let linked = exercise.supersetGroup != nil && exercise.supersetGroup == nextGroup
        let group = linked ? UUID() : (exercise.supersetGroup ?? UUID())
        if !linked { exercise.supersetGroup = group }
        for neighbor in neighbors { neighbor.supersetGroup = group }
        normalizeSupersetGroups(in: ordered)
    }

    func moveExercises(from offsets: IndexSet, to destination: Int) {
        var ordered = orderedExercises
        let moving = offsets.map { ordered[$0] }
        // Manual implementation of Array.move(fromOffsets:toOffset:) to keep Foundation-only.
        let remainingBefore = offsets.filter { $0 < destination }.count
        for i in offsets.sorted(by: >) { ordered.remove(at: i) }
        ordered.insert(contentsOf: moving, at: destination - remainingBefore)
        setExerciseOrder(ordered)
    }

    func removeExercise(_ ex: TemplateExercise, context: ModelContext) {
        let id = ex.id
        ex.preserveVolumeMetadataInLogs()
        exercises.removeAll { $0.id == id }   // detach first, then delete
        context.delete(ex)                    // logs keep a name snapshot; their link is nullified
        normalizeExerciseOrder()
    }
}

// MARK: - Exercise slot inside a template (carries the prescription)

@Model
final class TemplateExercise {
    var id: UUID = UUID()
    var name: String = ""
    var order: Int = 0
    var trackingModeRaw: String = TrackingMode.weightReps.rawValue
    var libraryExerciseID: String?

    // Muscles
    var primaryMuscleRaw: String?
    var secondaryMusclesRaw: [String] = []
    var isCompoundOverride: Bool?
    var isStretchBiasedOverride: Bool?

    // --- User prescription. nil = not configured yet. Never invented by the app. ---
    var prescribedSets: Int?
    var minReps: Int?
    var maxReps: Int?
    var minRIR: Int?
    var maxRIR: Int?
    /// Starting load (weight modes) – user supplied only.
    var startingWeight: Double?
    var restSeconds: Int?
    /// Load step for progressive overload (e.g. 2.5).
    var weightIncrement: Double?
    var usesBarbellOverride: Bool?
    /// Timed / cardio targets
    var targetDurationSeconds: Int?
    var durationIncrementSeconds: Int?
    var targetDistance: Double?

    // --- Optional suggestions shown in the editor; never used for logging until accepted. ---
    var suggestedSets: Int?
    var suggestedMinReps: Int?
    var suggestedMaxReps: Int?

    var notes: String = ""
    var setupNote: String?
    var supersetGroup: UUID?
    var isOptional: Bool = false
    var createdAt: Date = Date()
    var microDeloadRequestedAt: Date?
    var isStarredForProgress: Bool?

    var template: WorkoutTemplate?

    /// Logged history for this slot. Logs survive deletion of the slot (nullify).
    @Relationship(deleteRule: .nullify, inverse: \ExerciseLog.templateExercise)
    var logs: [ExerciseLog] = []

    init(name: String, order: Int, trackingMode: TrackingMode,
         primaryMuscle: MuscleGroup? = nil, secondaryMuscles: [MuscleGroup] = [],
         suggestedSets: Int? = nil, suggestedMinReps: Int? = nil, suggestedMaxReps: Int? = nil) {
        self.name = name
        self.order = order
        self.trackingModeRaw = trackingMode.rawValue
        self.primaryMuscleRaw = primaryMuscle?.rawValue
        self.secondaryMusclesRaw = secondaryMuscles.map(\.rawValue)
        self.suggestedSets = suggestedSets
        self.suggestedMinReps = suggestedMinReps
        self.suggestedMaxReps = suggestedMaxReps
    }

    // MARK: Typed accessors

    var trackingMode: TrackingMode {
        get { TrackingMode(rawValue: trackingModeRaw) ?? .weightReps }
        set { trackingModeRaw = newValue.rawValue }
    }

    var libraryEntry: ExerciseLibrary.Entry? {
        ExerciseLibrary.entry(id: libraryExerciseID) ?? ExerciseLibrary.match(name: name, mode: trackingMode)
    }

    func linkLibraryNameMatch() {
        if libraryExerciseID == nil, let libraryEntry { libraryExerciseID = libraryEntry.id }
    }

    func linkLibraryEntry(_ entry: ExerciseLibrary.Entry) {
        for log in logs where log.matchesMovement(of: self) { log.libraryExerciseID = entry.id }
        libraryExerciseID = entry.id
    }

    var primaryMuscle: MuscleGroup? {
        get { primaryMuscleRaw.flatMap(MuscleGroup.init(rawValue:)) }
        set { primaryMuscleRaw = newValue?.rawValue }
    }

    var secondaryMuscles: [MuscleGroup] {
        get { secondaryMusclesRaw.compactMap(MuscleGroup.init(rawValue:)) }
        set { secondaryMusclesRaw = newValue.map(\.rawValue) }
    }

    var isStretchBiased: Bool {
        get {
            if let isStretchBiasedOverride { return isStretchBiasedOverride }
            if let libraryEntry { return libraryEntry.stretchBiased }
            let words = Set(name.lowercased().split { !$0.isLetter })
            return !words.isDisjoint(with: ["rdl", "rdls", "fly", "flys", "flyes", "flies"])
                || (words.contains("romanian") && !words.isDisjoint(with: ["deadlift", "deadlifts"]))
                || (words.contains("incline") && !words.isDisjoint(with: ["curl", "curls"]))
                || (words.contains("overhead") && !words.isDisjoint(with: ["extension", "extensions"]))
                || (words.contains("deep") && !words.isDisjoint(with: ["squat", "squats"]))
        }
        set { isStretchBiasedOverride = newValue }
    }

    var defaultsToCompound: Bool { libraryEntry?.pattern.isCompound ?? WarmupRamp.isCompoundMovement(name) }
    var isCompound: Bool { isCompoundOverride ?? defaultsToCompound }

    var targetRIRRange: ClosedRange<Int> {
        let defaults = Prescription.defaultRIRRange(isCompound: isCompound)
        let lower = minRIR ?? defaults.lowerBound
        let upper = maxRIR ?? defaults.upperBound
        guard Prescription.selectableRIR.contains(lower), Prescription.selectableRIR.contains(upper),
              lower <= upper else { return defaults }
        return lower...upper
    }

    var usesBarbell: Bool {
        trackingMode == .weightReps && (usesBarbellOverride ?? defaultsToBarbell)
    }

    var defaultsToBarbell: Bool {
        if let libraryEntry { return libraryEntry.equipment == .barbell }
        let words = Set(name.lowercased().split { !$0.isLetter })
        if !words.isDisjoint(with: ["dumbbell", "dumbbells", "db", "cable", "machine", "smith",
                                  "kettlebell", "goblet", "hack", "belt"]) { return false }
        return !words.isDisjoint(with: ["barbell", "deadlift", "deadlifts", "squat", "squats"])
            || words.isSuperset(of: ["bench", "press"])
    }

    var hasSuggestion: Bool { suggestedSets != nil || suggestedMinReps != nil }

    /// Minimum prescription needed before the exercise can be logged.
    var isConfigured: Bool { prescription.isConfigured }

    /// Value snapshot fed to the progression engine.
    var prescription: Prescription {
        Prescription(mode: trackingMode, sets: prescribedSets, minReps: minReps, maxReps: maxReps,
                     startingWeight: startingWeight, weightIncrement: weightIncrement,
                     targetDurationSeconds: targetDurationSeconds,
                     durationIncrementSeconds: durationIncrementSeconds, targetDistance: targetDistance,
                     targetRIRRange: trackingMode.usesReps ? targetRIRRange : nil)
    }

    func prescription(on date: Date, calendar: Calendar) -> Prescription {
        var target = prescription
        guard target.isConfigured, trackingMode != .cardio, let program = template?.program,
              let sets = program.weeklySetTargets[PlanDay.key(
                for: VolumeCalculator.Weeks(containing: date, calendar: calendar).thisWeek.start, calendar: calendar
              )]?[id.uuidString], sets > 0 else { return target }
        target.sets = sets
        return target
    }

    /// Copies the optional suggestion into the real prescription (sets & reps only).
    func acceptSuggestion() {
        if let s = suggestedSets { prescribedSets = s }
        if let lo = suggestedMinReps { minReps = lo }
        if let hi = suggestedMaxReps { maxReps = hi }
    }

    func preserveVolumeMetadataInLogs() {
        for log in logs where log.isStretchBiasedSnapshot == nil {
            log.snapshotVolumeMetadata(from: self)
        }
    }

    var prescriptionSummary: String {
        guard isConfigured else { return "Needs setup" }
        let sets = prescribedSets ?? 0
        switch trackingMode {
        case .weightReps:
            return "\(sets) × \(minReps ?? 0)–\(maxReps ?? 0) @ \(WeightFormat.string(startingWeight))"
        case .bodyweightReps:
            return "\(sets) × \(minReps ?? 0)–\(maxReps ?? 0)"
        case .duration:
            return "\(sets) × \(DurationFormat.string(targetDurationSeconds))"
        case .cardio:
            var s = DurationFormat.string(targetDurationSeconds)
            if let d = targetDistance { s += " · \(d.formatted()) km" }
            return s
        }
    }

    func makeCopy() -> TemplateExercise {
        let c = TemplateExercise(name: name, order: order, trackingMode: trackingMode,
                                 primaryMuscle: primaryMuscle, secondaryMuscles: secondaryMuscles,
                                 suggestedSets: suggestedSets, suggestedMinReps: suggestedMinReps,
                                 suggestedMaxReps: suggestedMaxReps)
        c.libraryExerciseID = libraryEntry?.id
        c.prescribedSets = prescribedSets
        c.minReps = minReps
        c.maxReps = maxReps
        c.minRIR = minRIR
        c.maxRIR = maxRIR
        c.startingWeight = startingWeight
        c.restSeconds = restSeconds
        c.weightIncrement = weightIncrement
        c.usesBarbellOverride = usesBarbellOverride
        c.targetDurationSeconds = targetDurationSeconds
        c.durationIncrementSeconds = durationIncrementSeconds
        c.targetDistance = targetDistance
        c.isCompoundOverride = isCompoundOverride
        c.isStretchBiasedOverride = isStretchBiasedOverride
        c.notes = notes
        c.setupNote = setupNote
        c.supersetGroup = supersetGroup
        c.isOptional = isOptional
        return c
    }
}

extension ExerciseLibrary {
    @MainActor
    static func linkExistingExercises(in context: ModelContext) throws {
        let unlinked = FetchDescriptor<TemplateExercise>(predicate: #Predicate { $0.libraryExerciseID == nil })
        for exercise in try context.fetch(unlinked) { exercise.linkLibraryNameMatch() }
        if context.hasChanges { try context.save() }
    }
}

// MARK: - Formatting helpers

enum WeightFormat {
    static var unit: String { UserDefaults.standard.string(forKey: "weightUnit") ?? "kg" }
    static func string(_ w: Double?) -> String {
        guard let w else { return "—" }
        return "\(w.formatted(.number.precision(.fractionLength(0...2)))) \(unit)"
    }
}

enum DurationFormat {
    static func string(_ seconds: Int?) -> String {
        guard let s = seconds, s > 0 else { return "—" }
        let m = s / 60, r = s % 60
        if m == 0 { return "\(r)s" }
        return r == 0 ? "\(m) min" : "\(m)m \(r)s"
    }
}
