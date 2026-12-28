import SwiftData
import SwiftUI

struct ExerciseSwapSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var availableEquipment = ExerciseSubstitution.allEquipment
    let log: ExerciseLog
    let unit: String
    let onSwap: (ExerciseLog) -> Void

    var body: some View {
        NavigationStack {
            List {
                if let source = log.libraryEntry {
                    let matches = ExerciseSubstitution.candidates(for: source, primaryMuscle: log.loggedPrimaryMuscle,
                                                                  availableEquipment: availableEquipment)
                    let equipment = Set(matches.map(\.equipment))
                    Section {
                        LabeledContent("Current exercise", value: log.exerciseNameSnapshot)
                        LabeledContent("Primary muscle", value: (log.loggedPrimaryMuscle ?? source.primaryMuscle).displayName)
                        LabeledContent("Movement pattern", value: source.pattern.displayName)
                    }
                    .listRowBackground(Theme.card)

                    if matches.isEmpty {
                        ContentUnavailableView("No alternatives", systemImage: "arrow.left.arrow.right",
                                               description: Text("The library has no other exercise with this muscle and pattern."))
                            .listRowBackground(Theme.card)
                    } else {
                        Section {
                            DisclosureGroup("Available equipment") {
                                ForEach(ExerciseEquipment.allCases.filter { equipment.contains($0) }) { item in
                                    Toggle(item.displayName, isOn: Binding(
                                        get: { availableEquipment.contains(item) },
                                        set: { available in
                                            if available { availableEquipment.insert(item) }
                                            else { availableEquipment.remove(item) }
                                        }
                                    ))
                                }
                            }
                        }
                        .listRowBackground(Theme.card)

                        let available = matches.filter { availableEquipment.contains($0.equipment) }
                        if available.isEmpty {
                            Text("No alternatives with the selected equipment.")
                                .foregroundStyle(Theme.secondaryText)
                                .listRowBackground(Theme.card)
                        } else {
                            alternatives("Available alternatives", entries: available)
                        }
                        alternatives("Other equipment", entries: matches.filter { !availableEquipment.contains($0.equipment) })
                    }
                } else {
                    ContentUnavailableView("No library link", systemImage: "link",
                                           description: Text("Open this exercise in Workouts and tap Link to library to find alternatives here."))
                        .listRowBackground(Theme.card)
                }
            }
            .themedList()
            .navigationTitle("Swap Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    @ViewBuilder private func alternatives(_ title: String, entries: [ExerciseLibrary.Entry]) -> some View {
        if !entries.isEmpty {
            Section(title) {
                ForEach(entries) { entry in
                    NavigationLink {
                        ConfirmExerciseSwap(log: log, replacement: entry, unit: unit) { updated in
                            onSwap(updated)
                            dismiss()
                        }
                    } label: {
                        LibraryExerciseRow(entry: entry)
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
    }
}

private struct ConfirmExerciseSwap: View {
    @Environment(\.modelContext) private var context
    @State private var startingLoad: Double?
    @State private var errorMessage: String?
    let log: ExerciseLog
    let replacement: ExerciseLibrary.Entry
    let unit: String
    let estimate: Double?
    let onSwap: (ExerciseLog) -> Void

    init(log: ExerciseLog, replacement: ExerciseLibrary.Entry, unit: String, onSwap: @escaping (ExerciseLog) -> Void) {
        self.log = log
        self.replacement = replacement
        self.unit = unit
        self.onSwap = onSwap
        let estimate = WorkoutSessionService.estimatedStartingLoad(for: log, to: replacement)
        self.estimate = estimate
        _startingLoad = State(initialValue: estimate)
    }

    var body: some View {
        Form {
            if replacement.trackingMode.usesLoad {
                Section {
                    DoubleField(loadLabel, value: $startingLoad)
                } footer: {
                    if estimate != nil {
                        Text("This estimate uses your current target. Adjust it to suit this exercise.")
                    } else if replacement.trackingMode == .weightReps {
                        Text("Enter a starting load here or on the first set.")
                    }
                }
                .listRowBackground(Theme.card)
            }

            Section {
                Button("Swap for this workout") { apply(replaceInPlan: false) }
                    .buttonStyle(.primaryAction)
                if let exercise = log.templateExercise {
                    Button("Replace in plan") { apply(replaceInPlan: true) }
                        .disabled(replacement.trackingMode == .weightReps && startingLoad == nil &&
                                  (exercise.libraryEntry?.id != replacement.id || exercise.trackingMode != replacement.trackingMode))
                }
            }
            .listRowBackground(Theme.card)

            LibraryExerciseDetails(entry: replacement)
        }
        .themedList()
        .navigationTitle(replacement.name)
        .navigationBarTitleDisplayMode(.inline)
        .numberPadDoneButton()
        .alert("Couldn’t swap exercise", isPresented: Binding(get: { errorMessage != nil }, set: {
            if !$0 { errorMessage = nil }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var loadLabel: String {
        if replacement.trackingMode == .bodyweightReps { return "Added load (\(unit))" }
        switch replacement.equipment {
        case .dumbbell: return "Load per dumbbell (\(unit))"
        case .kettlebell: return "Load per kettlebell (\(unit))"
        default: return "Starting load (\(unit))"
        }
    }

    private func apply(replaceInPlan: Bool) {
        do {
            onSwap(try WorkoutSessionService.swap(log, to: replacement, startingLoad: startingLoad,
                                                 replaceInPlan: replaceInPlan, in: context))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
