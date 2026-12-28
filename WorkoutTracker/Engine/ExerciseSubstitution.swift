import Foundation

enum ExerciseSubstitution {
    static let allEquipment = Set(ExerciseEquipment.allCases)

    static func candidates(for source: ExerciseLibrary.Entry, primaryMuscle: MuscleGroup? = nil,
                           availableEquipment: Set<ExerciseEquipment> = allEquipment) -> [ExerciseLibrary.Entry] {
        ExerciseLibrary.entries.filter { isCandidate($0, for: source, primaryMuscle: primaryMuscle) }
            .sorted { rank($0, for: source, available: availableEquipment) < rank($1, for: source, available: availableEquipment) }
    }

    static func isCandidate(_ candidate: ExerciseLibrary.Entry, for source: ExerciseLibrary.Entry,
                            primaryMuscle: MuscleGroup?) -> Bool {
        candidate.id != source.id && candidate.primaryMuscle == (primaryMuscle ?? source.primaryMuscle)
            && candidate.pattern == source.pattern
    }

    private static func rank(_ entry: ExerciseLibrary.Entry, for source: ExerciseLibrary.Entry,
                             available: Set<ExerciseEquipment>) -> (Int, Int, Int, String) {
        (available.contains(entry.equipment) ? 0 : 1,
         entry.trackingMode == source.trackingMode ? 0 : 1,
         entry.equipment == source.equipment ? 1 : 0,
         entry.name)
    }

    // Relative to total barbell load. A dumbbell or kettlebell value is for one implement.
    private static let barbellRatios: [ExerciseEquipment: Double] = [
        .barbell: 1, .ezBar: 1, .dumbbell: 0.4, .kettlebell: 0.4, .cable: 0.5, .machine: 0.8, .smithMachine: 0.9,
    ]

    static func carryLoad(_ load: Double?, from source: ExerciseLibrary.Entry, to replacement: ExerciseLibrary.Entry,
                          sourceMode: TrackingMode? = nil) -> Double? {
        let mode = sourceMode ?? source.trackingMode
        guard let load, load.isFinite, load >= 0, mode.usesLoad, mode == replacement.trackingMode else { return nil }
        if source.equipment == replacement.equipment { return load }
        guard mode == .weightReps, let from = barbellRatios[source.equipment],
              let to = barbellRatios[replacement.equipment] else { return nil }
        let converted = load * (to / from)
        guard converted.isFinite else { return nil }
        let hundredths = converted * 100
        return hundredths.isFinite ? hundredths.rounded() / 100 : converted
    }
}
