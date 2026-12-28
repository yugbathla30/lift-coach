import Foundation

enum RestExerciseKind {
    case heavyCompound, compound, isolation

    var defaultSeconds: Int {
        switch self {
        case .heavyCompound: return 150
        case .compound: return 120
        case .isolation: return 90
        }
    }

    func seconds(overriding override: Int?) -> Int {
        override ?? defaultSeconds
    }

    static func infer(name: String, mode: TrackingMode, compoundOverride: Bool?) -> Self {
        if compoundOverride == false { return .isolation }
        if mode == .weightReps {
            let words = Set(name.lowercased().split { !$0.isLetter })
            let heavyPress = !words.isDisjoint(with: ["bench", "leg"])
                && !words.isDisjoint(with: ["press", "presses"])
            if heavyPress || !words.isDisjoint(with: ["squat", "squats", "deadlift", "deadlifts"]) {
                return .heavyCompound
            }
        }
        return (compoundOverride ?? WarmupRamp.isCompoundMovement(name)) ? .compound : .isolation
    }
}

struct RestPeriod: Codable {
    let id: UUID
    let sessionID: UUID
    let startsAt: Date
    let endsAt: Date

    init(sessionID: UUID, startsAt: Date, endsAt: Date) {
        self.id = UUID()
        self.sessionID = sessionID
        self.startsAt = startsAt
        self.endsAt = endsAt
    }

    func remaining(at now: Date) -> TimeInterval {
        max(0, endsAt.timeIntervalSince(now))
    }

    func fractionRemaining(at now: Date) -> Double {
        let duration = endsAt.timeIntervalSince(startsAt)
        return duration > 0 ? min(1, remaining(at: now) / duration) : 0
    }

    func adjusted(by seconds: TimeInterval, at now: Date) -> Self? {
        let deadline = endsAt.addingTimeInterval(seconds)
        guard endsAt > now, deadline > now else { return nil }
        return Self(sessionID: sessionID, startsAt: min(startsAt, now), endsAt: deadline)
    }
}
