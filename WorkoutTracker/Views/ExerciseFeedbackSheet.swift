import SwiftUI

struct ExerciseFeedbackSheet: View {
    @Environment(\.dismiss) private var dismiss
    let log: ExerciseLog

    var body: some View {
        let feedback = log.feedback
        NavigationStack {
            Form {
                Section {
                    QuickRatingRow(title: "Pump", options: ExerciseFeedback.Pump.allCases, selected: feedback.pump,
                                   label: { $0 == .ok ? "OK" : $0.rawValue.capitalized },
                                   onSelect: { record($0, at: \.pump) })
                    QuickRatingRow(title: "Joint pain", options: ExerciseFeedback.JointPain.allCases, selected: feedback.jointPain,
                                   label: { $0.rawValue.capitalized },
                                   onSelect: { record($0, at: \.jointPain) })
                    QuickRatingRow(title: "Workload", options: ExerciseFeedback.Workload.allCases, selected: feedback.workload,
                                   label: { $0 == .tooMuch ? "Too much" : $0.rawValue.capitalized },
                                   onSelect: { record($0, at: \.workload) })
                } header: {
                    Text(log.exerciseNameSnapshot).textCase(nil)
                }
                .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Exercise feedback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(feedback.hasAnswers ? "Done" : "Skip") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func record<Rating>(_ value: Rating, at rating: WritableKeyPath<ExerciseFeedback, Rating?>) {
        var feedback = log.feedback
        let wasComplete = feedback.isComplete
        feedback[keyPath: rating] = value
        log.feedback = feedback
        if !wasComplete && feedback.isComplete { dismiss() }
    }
}
