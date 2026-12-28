import SwiftUI

struct VolumeTargets: DynamicProperty {
    @AppStorage("weeklyVolumeTargets") private var encodedBands = Data()

    var bands: [String: ClosedRange<Int>] {
        let decoded = try? JSONDecoder().decode([String: ClosedRange<Int>].self, from: encodedBands)
        return decoded?.filter { $0.value.lowerBound >= 0 } ?? [:]
    }

    func set(_ band: ClosedRange<Int>, for muscle: MuscleGroup) {
        var updated = bands
        updated[muscle.rawValue] = band == VolumeCalculator.defaultTarget ? nil : band
        if let data = try? JSONEncoder().encode(updated) { encodedBands = data }
    }

    static func label(for band: ClosedRange<Int>) -> String {
        "\(band.lowerBound.formatted())–\(band.upperBound.formatted())"
    }
}

struct VolumeTargetsView: View {
    private var targets = VolumeTargets()

    var body: some View {
        let bands = targets.bands
        List {
            Section("Sets per week") {
                ForEach(VolumeCalculator.muscles) { muscle in
                    let band = bands[muscle.rawValue] ?? VolumeCalculator.defaultTarget
                    NavigationLink {
                        VolumeTargetEditor(muscle: muscle)
                    } label: {
                        LabeledContent(muscle.displayName, value: VolumeTargets.label(for: band))
                    }
                }
            }
            .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle("Volume targets")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct VolumeTargetEditor: View {
    let muscle: MuscleGroup
    private var targets = VolumeTargets()

    var body: some View {
        let band = targets.bands[muscle.rawValue] ?? VolumeCalculator.defaultTarget
        Form {
            Section("Sets per week") {
                Stepper(value: Binding(
                    get: { band.lowerBound }, set: { targets.set($0...band.upperBound, for: muscle) }
                ), in: 0...band.upperBound) {
                    LabeledContent("Minimum", value: band.lowerBound.formatted())
                }
                Stepper(value: Binding(
                    get: { band.upperBound }, set: { targets.set(band.lowerBound...$0, for: muscle) }
                ), in: band.lowerBound...Int.max) {
                    LabeledContent("Maximum", value: band.upperBound.formatted())
                }
                Button("Reset to \(VolumeTargets.label(for: VolumeCalculator.defaultTarget))") {
                    targets.set(VolumeCalculator.defaultTarget, for: muscle)
                }
                .disabled(band == VolumeCalculator.defaultTarget)
            }
            .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle(muscle.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }
}
