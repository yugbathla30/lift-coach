import SwiftData
import SwiftUI

enum DeloadSettings {
    static let intervalKey = "deloadIntervalWeeks"
}

struct DeloadSection: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.modelContext) private var context
    @State private var updateError: String?

    let program: WorkoutProgram
    @Binding var referenceDate: Date
    var assessment: FatigueMonitor.Assessment?

    var body: some View {
        Section("Deload") {
            if let week = program.deloadWeek(at: referenceDate) {
                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                    Label("Deload week in progress", systemImage: "arrow.down.circle.fill")
                        .font(.headline)
                    Text("Ends \(week.end.formatted(date: .abbreviated, time: .shortened))")
                        .font(.subheadline).foregroundStyle(Theme.secondaryText)
                }
                .task(id: week.end) {
                    try? await Task.sleep(for: .seconds(max(0, week.end.timeIntervalSinceNow)))
                    if !Task.isCancelled { referenceDate = .now }
                }
                Button("End deload week") { setActive(false) }
            } else if let assessment {
                Label("Deload recommended", systemImage: "arrow.down.circle.fill")
                    .font(.headline).foregroundStyle(Theme.warning)
                if let weeks = assessment.weeksSinceDeload {
                    let elapsedLabel = program.deloadWeeks.contains { $0.end <= referenceDate }
                        ? "Weeks since last deload" : "Weeks since training began"
                    LabeledContent(elapsedLabel, value: "\(weeks) / \(assessment.intervalWeeks)")
                    LabeledContent("Fatigue score", value: "\(assessment.score) / 6")
                }
                if assessment.readinessPoints > 0 {
                    Text("Readiness has been low or declining.").font(.subheadline).foregroundStyle(Theme.secondaryText)
                }
                if assessment.decliningLifts >= 2 {
                    Text("Estimated 1RM is down 5% or more on \(assessment.decliningLifts) lifts.")
                        .font(.subheadline).foregroundStyle(Theme.secondaryText)
                }
                Button("Start deload week") { setActive(true) }
            } else {
                Button("Start deload week") { setActive(true) }
                Text("Use lighter loads and fewer working sets for a week.")
                    .font(.subheadline).foregroundStyle(Theme.secondaryText)
            }
        }
        .listRowBackground(Theme.card)
        .alert("Couldn’t update deload", isPresented: Binding(
            get: { updateError != nil }, set: { if !$0 { updateError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(updateError ?? "")
        }
    }

    private func setActive(_ active: Bool) {
        let now = Date.now
        do {
            try DeloadService.setWeekActive(active, for: program, at: now, calendar: calendar, in: context)
            referenceDate = now
            AutoBackup.runQuietly(context: context)
        } catch {
            updateError = error.localizedDescription
        }
    }
}
