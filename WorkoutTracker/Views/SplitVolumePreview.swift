import SwiftUI

struct SplitVolumePreview: View {
    let template: WorkoutTemplate

    var body: some View {
        let totals = VolumeCalculator.plannedWeeklySets(for: template)
        Section {
            DisclosureGroup("Sets per muscle per week") {
                if totals.isEmpty {
                    Text("Set a working set count and add muscle tags to see your weekly volume.")
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(VolumeCalculator.muscles.filter { totals[$0] != nil }) { muscle in
                    LabeledContent(muscle.displayName) {
                        Text(totals[muscle, default: 0].formatted(.number.precision(.fractionLength(0...1))))
                            .font(Theme.Typography.digits(.body))
                    }
                }
                Text("Count 1 set for the primary muscle and ½ for each secondary. In weekday mode, a day can repeat once per assignment.")
                    .font(.caption).foregroundStyle(Theme.secondaryText)
            }
        }
        .listRowBackground(Theme.card)
    }
}
