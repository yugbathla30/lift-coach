import Foundation

enum SupersetGroups {
    /// Callers supply exercises in workout order. Only adjacent members share a block.
    static func blocks<Exercise>(in exercises: [Exercise], by group: KeyPath<Exercise, UUID?>) -> [[Exercise]] {
        var blocks: [[Exercise]] = []
        for exercise in exercises {
            if let id = exercise[keyPath: group], blocks.last?.first?[keyPath: group] == id {
                blocks[blocks.count - 1].append(exercise)
            } else {
                blocks.append([exercise])
            }
        }
        return blocks
    }
}

enum WorkoutFlow {
    struct Exercise {
        let id: UUID
        let supersetGroup: UUID?
        let restsAfterSets: Bool
        var sets: [Target]
    }

    struct Target {
        enum State { case pending, completed, skipped }

        let id: UUID
        let index: Int
        let isWarmup: Bool
        var state: State
    }

    struct Step {
        let exerciseID: UUID
        let target: Target
    }

    enum Preference: Equatable {
        case exercise(UUID)
        case block(UUID)

        var exerciseID: UUID {
            switch self {
            case let .exercise(id), let .block(id): return id
            }
        }
    }

    private struct Round {
        let steps: [Step]
        let rests: Bool
    }

    /// A manual selection takes priority for one set. Continuing its block follows the round order.
    static func next(in exercises: [Exercise], preference: Preference? = nil) -> Step? {
        let pending = rounds(in: exercises, startingAt: preference?.exerciseID).lazy
            .flatMap(\.steps).filter { $0.target.state == .pending }
        if case let .exercise(id) = preference, let selected = pending.first(where: { $0.exerciseID == id }) {
            return selected
        }
        return pending.first
    }

    /// Called after resolving one or more targets. Prefer the member that just completed the round.
    /// If skips closed it, use the last completed member in workout order.
    static func restExercise(afterResolving setIDs: Set<UUID>, in exercises: [Exercise]) -> UUID? {
        for round in rounds(in: exercises) where round.rests {
            guard round.steps.contains(where: { setIDs.contains($0.target.id) }),
                  !round.steps.contains(where: { $0.target.state == .pending }) else { continue }
            let completed = round.steps.filter { $0.target.state == .completed }
            if let source = completed.last(where: { setIDs.contains($0.target.id) }) ?? completed.last {
                return source.exerciseID
            }
        }
        return nil
    }

    private static func rounds(in exercises: [Exercise], startingAt exerciseID: UUID? = nil) -> [Round] {
        let blocks = SupersetGroups.blocks(in: exercises, by: \.supersetGroup)
        let start = blocks.firstIndex { $0.contains { $0.id == exerciseID } } ?? 0
        return (blocks[start...] + blocks[..<start]).flatMap { block in
            let steps = block.flatMap { exercise in
                exercise.sets.map { Step(exerciseID: exercise.id, target: $0) }
            }
            if block.count == 1 {
                return steps.map { Round(steps: [$0], rests: block[0].restsAfterSets && !$0.target.isWarmup) }
            }

            // Stable set indices keep later rounds aligned after skips or deletions.
            let warmups = steps.filter(\.target.isWarmup).map { Round(steps: [$0], rests: false) }
            let workingSets = Dictionary(grouping: steps.filter { !$0.target.isWarmup }, by: \.target.index)
            return warmups + workingSets.sorted { $0.key < $1.key }.map { Round(steps: $0.value, rests: true) }
        }
    }
}
