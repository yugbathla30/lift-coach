import Foundation
import SwiftData

// MARK: - File format (plain JSON, readable and future-proof)

struct BackupFile: Codable {
    static let currentVersion = 2
    var formatVersion = BackupFile.currentVersion
    var exportedAt = Date()
    var programs: [ProgramDTO]
    var sessions: [SessionDTO]
    var plans: [PlanDTO]?
    var bodyweights: [BodyweightDTO]?

    struct BodyweightDTO: Codable {
        var id: UUID, day: String, kilograms: Double
    }

    struct PlanDTO: Codable {
        var day: String
        var programID: UUID
        var templateID: UUID
    }
    struct ProgramDTO: Codable {
        var id: UUID, name: String, isActive: Bool, createdAt: Date, isDefaultSeed: Bool, scheduleModeRaw: String
        var weeklySetTargets: [String: [String: Int]]?
        var deloadWeeks: [DeloadWeekGenerator.Week]?
        var templates: [TemplateDTO]
    }
    struct TemplateDTO: Codable {
        var id: UUID, name: String, category: String, order: Int, assignedWeekdays: [Int], notes: String, createdAt: Date
        var exercises: [ExerciseDTO]
    }
    struct ExerciseDTO: Codable {
        var id: UUID, name: String, order: Int, trackingModeRaw: String
        var libraryExerciseID: String?
        var primaryMuscleRaw: String?, secondaryMusclesRaw: [String]
        var isCompoundOverride: Bool?
        var isStretchBiasedOverride: Bool?
        var prescribedSets: Int?, minReps: Int?, maxReps: Int?, startingWeight: Double?, restSeconds: Int?
        var minRIR: Int?, maxRIR: Int?, usesBarbellOverride: Bool?
        var weightIncrement: Double?, targetDurationSeconds: Int?, durationIncrementSeconds: Int?, targetDistance: Double?
        var suggestedSets: Int?, suggestedMinReps: Int?, suggestedMaxReps: Int?
        var notes: String, isOptional: Bool, createdAt: Date
        var setupNote: String?, supersetGroup: UUID?
        var microDeloadRequestedAt: Date?
        var isStarredForProgress: Bool?
    }
    struct SessionDTO: Codable {
        var id: UUID, startedAt: Date, completedAt: Date?, notes: String
        var templateID: UUID?, templateNameSnapshot: String, templateOrderSnapshot: Int
        var sleepHours: Double?, energyRating: Int?, sorenessRating: Int?, readinessBannerDismissed: Bool?
        var isDeload: Bool?
        var logs: [LogDTO]
    }
    struct LogDTO: Codable {
        var id: UUID, order: Int, exerciseNameSnapshot: String, trackingModeRaw: String, skipped: Bool
        var libraryExerciseID: String?, substitutionWeightIncrement: Double?
        var notes: String, date: Date, lastSummary: String, coachNote: String, templateExerciseID: UUID?
        var setupNote: String?, supersetGroup: UUID?
        var isDeload: Bool?
        var isReadinessAdjusted: Bool?
        var primaryMuscleSnapshotRaw: String?, secondaryMusclesSnapshotRaw: [String]?, isStretchBiasedSnapshot: Bool?
        var pumpRaw: String?, jointPainRaw: String?, workloadRaw: String?
        var sets: [SetDTO]
    }
    struct SetDTO: Codable {
        var id: UUID, index: Int, isWarmup: Bool, isCompleted: Bool
        var setType: String?, isSkipped: Bool?
        var weight: Double?, reps: Int?, rir: Int?, durationSeconds: Int?, distance: Double?, level: Double?, calories: Int?
        var overridesCoachTarget: Bool?
        var completionOrder: Int?
    }
}

enum BackupError: LocalizedError {
    case newerFormat, unreadable, invalidPlans, invalidBodyweights
    var errorDescription: String? {
        switch self {
        case .newerFormat: return "This backup was made by a newer version of the app."
        case .unreadable:  return "Choose a valid workout backup file."
        case .invalidPlans: return "This backup contains invalid or conflicting calendar plans."
        case .invalidBodyweights: return "This backup contains invalid or conflicting bodyweight entries."
        }
    }
}

// MARK: - Export / restore

enum BackupService {
    fileprivate static let fileNamePrefix = "Lift Coach Backup"

    static func datedFileNameStem(on date: Date) -> String {
        "\(fileNamePrefix) \(PlanDay.key(for: date, calendar: .current))"
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    @MainActor
    static func exportData(from context: ModelContext) throws -> Data {
        let programs = try context.fetch(FetchDescriptor<WorkoutProgram>(sortBy: [SortDescriptor(\.createdAt)]))
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt)]))
        let plans = try context.fetch(FetchDescriptor<PlannedWorkout>(sortBy: [SortDescriptor(\.day)]))
        let weights = try context.fetch(FetchDescriptor<BodyweightEntry>(sortBy: [SortDescriptor(\.day)]))
        let file = BackupFile(programs: programs.map(dto(program:)), sessions: sessions.map(dto(session:)),
                              plans: plans.map { .init(day: $0.day, programID: $0.programID, templateID: $0.templateID) },
                              bodyweights: weights.map { .init(id: $0.id, day: $0.day, kilograms: $0.kilograms) })
        return try encoder.encode(file)
    }

    // Small explicit converters keep the compiler's type-checking fast.
    private static func dto(program p: WorkoutProgram) -> BackupFile.ProgramDTO {
        let targets = p.weeklySetTargets
        let deloadWeeks = p.deloadWeeks
        return BackupFile.ProgramDTO(id: p.id, name: p.name, isActive: p.isActive, createdAt: p.createdAt,
                              isDefaultSeed: p.isDefaultSeed, scheduleModeRaw: p.scheduleModeRaw,
                              weeklySetTargets: targets.isEmpty ? nil : targets,
                              deloadWeeks: deloadWeeks.isEmpty ? nil : deloadWeeks,
                              templates: p.orderedTemplates.map(dto(template:)))
    }

    private static func dto(template t: WorkoutTemplate) -> BackupFile.TemplateDTO {
        BackupFile.TemplateDTO(id: t.id, name: t.name, category: t.category, order: t.order,
                               assignedWeekdays: t.assignedWeekdays, notes: t.notes, createdAt: t.createdAt,
                               exercises: t.orderedExercises.map(dto(exercise:)))
    }

    private static func dto(exercise e: TemplateExercise) -> BackupFile.ExerciseDTO {
        BackupFile.ExerciseDTO(id: e.id, name: e.name, order: e.order, trackingModeRaw: e.trackingModeRaw,
                               libraryExerciseID: e.libraryEntry?.id,
                               primaryMuscleRaw: e.primaryMuscleRaw, secondaryMusclesRaw: e.secondaryMusclesRaw,
                               isCompoundOverride: e.isCompoundOverride,
                               isStretchBiasedOverride: e.isStretchBiasedOverride,
                               prescribedSets: e.prescribedSets, minReps: e.minReps, maxReps: e.maxReps,
                               startingWeight: e.startingWeight, restSeconds: e.restSeconds,
                               minRIR: e.minRIR, maxRIR: e.maxRIR, usesBarbellOverride: e.usesBarbellOverride,
                               weightIncrement: e.weightIncrement, targetDurationSeconds: e.targetDurationSeconds,
                               durationIncrementSeconds: e.durationIncrementSeconds, targetDistance: e.targetDistance,
                               suggestedSets: e.suggestedSets, suggestedMinReps: e.suggestedMinReps,
                               suggestedMaxReps: e.suggestedMaxReps, notes: e.notes,
                               isOptional: e.isOptional, createdAt: e.createdAt,
                               setupNote: e.setupNote, supersetGroup: e.supersetGroup,
                               microDeloadRequestedAt: e.microDeloadRequestedAt,
                               isStarredForProgress: e.isStarredForProgress)
    }

    private static func dto(session s: WorkoutSession) -> BackupFile.SessionDTO {
        BackupFile.SessionDTO(id: s.id, startedAt: s.startedAt, completedAt: s.completedAt, notes: s.notes,
                              templateID: s.template?.id, templateNameSnapshot: s.templateNameSnapshot,
                              templateOrderSnapshot: s.templateOrderSnapshot,
                              sleepHours: s.sleepHours, energyRating: s.energyRating, sorenessRating: s.sorenessRating,
                              readinessBannerDismissed: s.readinessBannerDismissed, isDeload: s.isDeload,
                              logs: s.orderedLogs.map(dto(log:)))
    }

    private static func dto(log l: ExerciseLog) -> BackupFile.LogDTO {
        BackupFile.LogDTO(id: l.id, order: l.order, exerciseNameSnapshot: l.exerciseNameSnapshot,
                          trackingModeRaw: l.trackingModeRaw, skipped: l.skipped,
                          libraryExerciseID: l.libraryExerciseID, substitutionWeightIncrement: l.substitutionWeightIncrement,
                          notes: l.notes, date: l.date, lastSummary: l.lastSummary, coachNote: l.coachNote,
                          templateExerciseID: l.templateExercise?.id,
                          setupNote: l.setupNote, supersetGroup: l.supersetGroup,
                          isDeload: l.isDeload, isReadinessAdjusted: l.isReadinessAdjusted,
                          primaryMuscleSnapshotRaw: l.primaryMuscleSnapshotRaw,
                          secondaryMusclesSnapshotRaw: l.secondaryMusclesSnapshotRaw,
                          isStretchBiasedSnapshot: l.isStretchBiasedSnapshot,
                          pumpRaw: l.pumpRaw, jointPainRaw: l.jointPainRaw, workloadRaw: l.workloadRaw,
                          sets: l.orderedSets.map(dto(set:)))
    }

    private static func dto(set st: SetLog) -> BackupFile.SetDTO {
        BackupFile.SetDTO(id: st.id, index: st.index, isWarmup: st.isWarmup, isCompleted: st.isCompleted,
                          setType: st.setType.rawValue, isSkipped: st.isSkipped ? true : nil,
                          weight: st.weight, reps: st.reps, rir: st.rir,
                          durationSeconds: st.durationSeconds, distance: st.distance,
                          level: st.level, calories: st.calories, overridesCoachTarget: st.overridesCoachTarget,
                          completionOrder: st.completionOrder)
    }

    struct RestoreSummary { let days: Int; let workouts: Int }

    /// Replaces everything in the app with the backup's contents.
    @MainActor
    static func restore(from data: Data, into context: ModelContext) throws -> RestoreSummary {
        let file: BackupFile
        do { file = try decoder.decode(BackupFile.self, from: data) } catch { throw BackupError.unreadable }
        guard file.formatVersion <= BackupFile.currentVersion else { throw BackupError.newerFormat }
        guard file.formatVersion >= 1 else { throw BackupError.unreadable }
        let plans = try validatedPlans(in: file)
        if let weights = file.bodyweights {
            guard Set(weights.map(\.day)).count == weights.count, Set(weights.map(\.id)).count == weights.count,
                  weights.allSatisfy({ PlanDay.isValid($0.day) && $0.kilograms.isFinite && $0.kilograms > 0 }) else {
                throw BackupError.invalidBodyweights
            }
        }

        if context.hasChanges { try context.save() }
        do {
            let summary = try replace(with: file, plans: plans, in: context)
            try context.save()
            return summary
        } catch {
            context.rollback()
            throw error
        }
    }

    private static func validatedPlans(in file: BackupFile) throws -> [BackupFile.PlanDTO] {
        if file.formatVersion == 1 { return [] }
        guard let plans = file.plans else { throw BackupError.invalidPlans }
        let programs = Dictionary(grouping: file.programs, by: \.id)
        let templates = Dictionary(grouping: file.programs.flatMap(\.templates), by: \.id)
        var daysByProgram: [UUID: Set<String>] = [:]
        for plan in plans {
            guard PlanDay.isValid(plan.day), let owners = programs[plan.programID], owners.count == 1,
                  templates[plan.templateID]?.count == 1,
                  owners[0].templates.contains(where: { $0.id == plan.templateID }),
                  daysByProgram[plan.programID, default: []].insert(plan.day).inserted else {
                throw BackupError.invalidPlans
            }
        }
        return plans
    }

    @MainActor
    private static func replace(with file: BackupFile, plans: [BackupFile.PlanDTO],
                                in context: ModelContext) throws -> RestoreSummary {
        // Commit the deletions and insertions together.
        try context.fetch(FetchDescriptor<PlannedWorkout>()).forEach { context.delete($0) }
        try context.fetch(FetchDescriptor<WorkoutSession>()).forEach { context.delete($0) }
        try context.fetch(FetchDescriptor<WorkoutProgram>()).forEach { context.delete($0) }
        var templatesByID: [UUID: WorkoutTemplate] = [:]
        var exercisesByID: [UUID: TemplateExercise] = [:]
        var dayCount = 0

        for p in file.programs {
            let program = WorkoutProgram(name: p.name, isActive: p.isActive, isDefaultSeed: p.isDefaultSeed)
            program.id = p.id
            program.createdAt = p.createdAt
            program.scheduleModeRaw = p.scheduleModeRaw
            program.weeklySetTargets = p.weeklySetTargets ?? [:]
            program.deloadWeeks = p.deloadWeeks ?? []
            context.insert(program)

            for t in p.templates {
                let template = WorkoutTemplate(name: t.name, category: t.category, order: t.order)
                template.id = t.id
                template.assignedWeekdays = t.assignedWeekdays
                template.notes = t.notes
                template.createdAt = t.createdAt
                context.insert(template)
                template.program = program
                templatesByID[t.id] = template
                dayCount += 1

                for e in t.exercises {
                    let ex = TemplateExercise(name: e.name, order: e.order,
                                              trackingMode: TrackingMode(rawValue: e.trackingModeRaw) ?? .weightReps)
                    ex.id = e.id
                    ex.trackingModeRaw = e.trackingModeRaw
                    ex.libraryExerciseID = e.libraryExerciseID
                    ex.linkLibraryNameMatch()
                    ex.primaryMuscleRaw = e.primaryMuscleRaw
                    ex.secondaryMusclesRaw = e.secondaryMusclesRaw
                    ex.isCompoundOverride = e.isCompoundOverride
                    ex.isStretchBiasedOverride = e.isStretchBiasedOverride
                    ex.prescribedSets = e.prescribedSets
                    ex.minReps = e.minReps
                    ex.maxReps = e.maxReps
                    ex.minRIR = e.minRIR
                    ex.maxRIR = e.maxRIR
                    ex.usesBarbellOverride = e.usesBarbellOverride
                    ex.startingWeight = e.startingWeight
                    ex.restSeconds = e.restSeconds
                    ex.weightIncrement = e.weightIncrement
                    ex.targetDurationSeconds = e.targetDurationSeconds
                    ex.durationIncrementSeconds = e.durationIncrementSeconds
                    ex.targetDistance = e.targetDistance
                    ex.suggestedSets = e.suggestedSets
                    ex.suggestedMinReps = e.suggestedMinReps
                    ex.suggestedMaxReps = e.suggestedMaxReps
                    ex.notes = e.notes
                    ex.setupNote = e.setupNote
                    ex.supersetGroup = e.supersetGroup
                    ex.isOptional = e.isOptional
                    ex.createdAt = e.createdAt
                    ex.microDeloadRequestedAt = e.microDeloadRequestedAt
                    ex.isStarredForProgress = e.isStarredForProgress
                    context.insert(ex)
                    ex.template = template
                    exercisesByID[e.id] = ex
                }
            }
            DefaultPlanSeeder.applyVolumeMetadata(to: program)
        }

        for s in file.sessions {
            let session = WorkoutSession(templateName: s.templateNameSnapshot, templateOrder: s.templateOrderSnapshot)
            session.id = s.id
            session.startedAt = s.startedAt
            session.completedAt = s.completedAt
            session.notes = s.notes
            session.sleepHours = s.sleepHours
            session.energyRating = s.energyRating
            session.sorenessRating = s.sorenessRating
            session.readinessBannerDismissed = s.readinessBannerDismissed
            session.isDeload = s.isDeload
            context.insert(session)
            session.template = s.templateID.flatMap { templatesByID[$0] }

            for l in s.logs {
                let log = ExerciseLog(name: l.exerciseNameSnapshot, trackingModeRaw: l.trackingModeRaw,
                                      order: l.order, date: l.date)
                log.id = l.id
                log.skipped = l.skipped
                log.libraryExerciseID = l.libraryExerciseID
                log.substitutionWeightIncrement = l.substitutionWeightIncrement
                log.notes = l.notes
                log.lastSummary = l.lastSummary
                log.coachNote = l.coachNote
                log.isDeload = l.isDeload
                log.isReadinessAdjusted = l.isReadinessAdjusted
                log.setupNote = l.setupNote
                log.supersetGroup = l.supersetGroup
                log.primaryMuscleSnapshotRaw = l.primaryMuscleSnapshotRaw
                log.secondaryMusclesSnapshotRaw = l.secondaryMusclesSnapshotRaw
                log.isStretchBiasedSnapshot = l.isStretchBiasedSnapshot
                log.pumpRaw = l.pumpRaw
                log.jointPainRaw = l.jointPainRaw
                log.workloadRaw = l.workloadRaw
                context.insert(log)
                log.session = session
                log.templateExercise = l.templateExerciseID.flatMap { exercisesByID[$0] }

                for st in l.sets {
                    let set = SetLog(index: st.index)
                    set.id = st.id
                    set.setType = st.isWarmup ? .warmup : (st.setType.flatMap(SetType.init(rawValue:)) ?? .working)
                    set.isCompleted = st.isCompleted
                    set.isSkipped = st.isSkipped == true && !st.isCompleted
                    set.weight = st.weight
                    set.reps = st.reps
                    set.rir = st.rir
                    set.overridesCoachTarget = st.overridesCoachTarget
                    set.completionOrder = st.completionOrder.flatMap { $0 > 0 && st.isCompleted ? $0 : nil }
                    set.durationSeconds = st.durationSeconds
                    set.distance = st.distance
                    set.level = st.level
                    set.calories = st.calories
                    context.insert(set)
                    set.exerciseLog = log
                }
            }
        }

        for plan in plans {
            context.insert(PlannedWorkout(day: plan.day, programID: plan.programID, templateID: plan.templateID))
        }
        // Backups exported before the bodyweight log leave existing entries in place.
        if let weights = file.bodyweights {
            try context.fetch(FetchDescriptor<BodyweightEntry>()).forEach { context.delete($0) }
            for weight in weights {
                let entry = BodyweightEntry(day: weight.day, kilograms: weight.kilograms)
                entry.id = weight.id
                context.insert(entry)
            }
        }
        // Make sure the default plan is never seeded on top of restored data.
        if let state = try context.fetch(FetchDescriptor<AppState>()).first {
            if state.seededPlanVersion == 0 { state.seededPlanVersion = DefaultPlan.version }
        } else {
            context.insert(AppState(seededPlanVersion: DefaultPlan.version))
        }
        return RestoreSummary(days: dayCount, workouts: file.sessions.filter { $0.completedAt != nil }.count)
    }
}

// MARK: - Automatic backup to a folder the user picks

enum AutoBackup {
    private static let bookmarkKey = "autoBackupFolderBookmark"
    private static let lastBackupKey = "lastAutoBackupAt"
    static let latestFileName = "\(BackupService.fileNamePrefix).json"

    static var lastBackupAt: Date? {
        let t = UserDefaults.standard.double(forKey: lastBackupKey)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    static var folderName: String? { resolveFolder()?.lastPathComponent }

    static func setFolder(_ url: URL) throws {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let data = try url.bookmarkData()
        try keepExistingBackups(in: url)
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    /// A fresh install must never overwrite the backup it is about to be restored from, so files already
    /// in a newly chosen folder are renamed and stay available to Restore.
    private static func keepExistingBackups(in folder: URL) throws {
        let time = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: "")
        for stem in [BackupService.fileNamePrefix, BackupService.datedFileNameStem(on: .now)] {
            let existing = folder.appendingPathComponent("\(stem).json")
            // Also true for an iCloud file that has not been downloaded to this phone yet.
            guard (try? existing.checkPromisedItemIsReachable()) == true else { continue }
            let kept = folder.appendingPathComponent("\(stem) (kept \(time)).json")
            var coordinationError: NSError?
            var moveError: Error?
            NSFileCoordinator().coordinate(writingItemAt: existing, options: .forMoving,
                                           writingItemAt: kept, options: .forReplacing,
                                           error: &coordinationError) { source, destination in
                do { try FileManager.default.moveItem(at: source, to: destination) } catch { moveError = error }
            }
            if let error = coordinationError ?? moveError { throw error }
        }
    }

    static func clearFolder() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }

    private static func resolveFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let fresh = try? url.bookmarkData() { UserDefaults.standard.set(fresh, forKey: bookmarkKey) }
        return url
    }

    /// Writes the latest backup plus one dated copy per day into the chosen folder.
    /// Returns false (and does nothing) if no folder has been chosen.
    @MainActor @discardableResult
    static func run(context: ModelContext) throws -> Bool {
        guard let folder = resolveFolder() else { return false }
        let data = try BackupService.exportData(from: context)
        let ok = folder.startAccessingSecurityScopedResource()
        defer { if ok { folder.stopAccessingSecurityScopedResource() } }

        let datedFileName = "\(BackupService.datedFileNameStem(on: .now)).json"
        let targets = [folder.appendingPathComponent(latestFileName),
                       folder.appendingPathComponent(datedFileName)]
        var coordError: NSError?
        var writeError: Error?
        for target in targets {
            NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &coordError) { url in
                do { try data.write(to: url, options: .atomic) } catch { writeError = error }
            }
            if let coordError { throw coordError }
            if let writeError { throw writeError }
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastBackupKey)
        return true
    }

    /// Fire-and-forget version for lifecycle hooks; failures are ignored (the next run retries).
    @MainActor
    static func runQuietly(context: ModelContext) {
        _ = try? run(context: context)
    }
}
