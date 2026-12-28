import Foundation

struct ReadinessCheckIn: Equatable {
    static let sleepRange = 0.0...24.0
    static let ratingRange = 1...5
    static let defaultSleepHours = 8.0

    let sleepHours: Double
    let energy: Int
    let soreness: Int
}

struct ExerciseFeedback: Equatable {
    enum Pump: String, CaseIterable {
        case low, ok, great
    }

    enum JointPain: String, CaseIterable {
        case none, some, bad
    }

    enum Workload: String, CaseIterable {
        case easy, right, tooMuch
    }

    var pump: Pump?
    var jointPain: JointPain?
    var workload: Workload?

    var hasAnswers: Bool { pump != nil || jointPain != nil || workload != nil }
    var isComplete: Bool { pump != nil && jointPain != nil && workload != nil }
}
