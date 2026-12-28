import SwiftData
import SwiftUI

struct VolumeView: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.scenePhase) private var scenePhase
    @State private var referenceDate = Date.now

    var body: some View {
        let weeks = VolumeCalculator.Weeks(containing: referenceDate, calendar: calendar)
        List {
            Section {
                NavigationLink {
                    VolumeReviewView(weeks: weeks)
                        .id(weeks)
                } label: {
                    Label("Review next week’s sets", systemImage: "calendar.badge.clock")
                }
            }
            .listRowBackground(Theme.card)
            WeeklyVolumeSection(weeks: weeks)
                .id(weeks)
        }
        .themedList()
        .navigationTitle("Volume")
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { referenceDate = .now }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            referenceDate = .now
        }
    }
}

struct WeeklyVolumeSection: View {
    @Query private var sessions: [WorkoutSession]
    private var targets = VolumeTargets()
    private let weeks: VolumeCalculator.Weeks
    private let compact: Bool

    init(weeks: VolumeCalculator.Weeks, compact: Bool = false) {
        self.weeks = weeks
        self.compact = compact
        let start = compact ? weeks.thisWeek.start : weeks.lastWeek.start
        let end = weeks.thisWeek.end
        _sessions = Query(filter: #Predicate<WorkoutSession> {
            $0.completedAt != nil && $0.startedAt >= start && $0.startedAt < end
        }, sort: \WorkoutSession.startedAt, order: .reverse)
    }

    var body: some View {
        let logs = sessions.map(\.volumeInput)
        let thisWeek = VolumeCalculator.summarize(sessions: logs, in: weeks.thisWeek)
        let bands = targets.bands
        if compact {
            preview(thisWeek, bands: bands)
        } else {
            let lastWeek = VolumeCalculator.summarize(sessions: logs, in: weeks.lastWeek)
            details(thisWeek, lastWeek: lastWeek, bands: bands)
        }
    }

    private func preview(_ thisWeek: VolumeCalculator.WeekVolume, bands: [String: ClosedRange<Int>]) -> some View {
        let muscles = VolumeCalculator.muscles.filter { thisWeek.sets(for: $0) > 0 }
            .sorted { thisWeek.sets(for: $0) > thisWeek.sets(for: $1) }
            .prefix(3)
        let scale = max(1, muscles.map { muscle in
            let band = bands[muscle.rawValue] ?? VolumeCalculator.defaultTarget
            return max(Double(band.upperBound), thisWeek.sets(for: muscle))
        }.max() ?? 0) * 1.1

        return Section {
            NavigationLink {
                VolumeView()
            } label: {
                VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
                    Label("Weekly muscle volume", systemImage: "chart.bar.xaxis").font(.headline)
                    Text("This week · fractional sets").font(.caption).foregroundStyle(Theme.secondaryText)
                    if muscles.isEmpty {
                        Text("Finish a workout with working sets to see your volume here.")
                            .font(.subheadline).foregroundStyle(Theme.secondaryText)
                    }
                    ForEach(muscles) { muscle in
                        let count = thisWeek.sets(for: muscle)
                        let band = bands[muscle.rawValue] ?? VolumeCalculator.defaultTarget
                        VStack(spacing: Theme.Spacing.xSmall) {
                            HStack {
                                Text(muscle.displayName)
                                Spacer()
                                Text(volumeCount(count)).monospacedDigit()
                            }
                            .font(.subheadline)
                            VolumeBars(thisWeek: count, target: band, scale: scale)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(muscle.displayName), \(volumeCount(count)) sets, target \(VolumeTargets.label(for: band))")
                    }
                }
                .padding(.vertical, Theme.Spacing.xSmall)
            }
        }
        .listRowBackground(Theme.card)
    }

    @ViewBuilder
    private func details(_ thisWeek: VolumeCalculator.WeekVolume, lastWeek: VolumeCalculator.WeekVolume,
                         bands: [String: ClosedRange<Int>]) -> some View {
        let scale = max(1, VolumeCalculator.muscles.map { muscle in
            let band = bands[muscle.rawValue] ?? VolumeCalculator.defaultTarget
            return max(Double(band.upperBound), thisWeek.sets(for: muscle), lastWeek.sets(for: muscle))
        }.max() ?? 0) * 1.1
        let sessionsOverLimit = thisWeek.sessions.filter { !$0.aboveSessionLimit.isEmpty }
        let musclesOverSessionLimit = Set(sessionsOverLimit.flatMap { $0.aboveSessionLimit.keys })
        let musclesWithoutStretchWork = thisWeek.musclesWithoutStretchWork

        Section {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Spacing.large) { legend }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: Theme.Spacing.small) { legend }
            }
        } header: {
            Text("Fractional sets")
        } footer: {
            Text("Primary muscles receive 1 set and secondary muscles receive 0.5. Completed working sets count at 4 RIR or less, or when RIR is blank.")
        }
        .listRowBackground(Theme.card)

        if !sessionsOverLimit.isEmpty {
            Section {
                ForEach(sessionsOverLimit) { result in
                    if let session = sessions.first(where: { $0.id == result.id }) {
                        let counts = result.aboveSessionLimit
                        let muscles = VolumeCalculator.muscles.compactMap { muscle in
                            counts[muscle].map { "\(muscle.displayName) \(volumeCount($0))" }
                        }
                        VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                            Text(session.templateNameSnapshot).font(.subheadline.bold())
                            Text(session.startedAt.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption).foregroundStyle(Theme.secondaryText)
                            Text(muscles.joined(separator: " · ")).font(.caption).foregroundStyle(Theme.warning)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            } header: {
                Text("High-volume sessions this week")
            } footer: {
                Text("More than 11 fractional sets for a muscle in one workout can have diminishing returns.")
            }
            .listRowBackground(Theme.card)
        }

        Section("Muscles") {
            if VolumeCalculator.muscles.contains(where: { thisWeek.sets(for: $0) > 0 || lastWeek.sets(for: $0) > 0 }) {
                ForEach(VolumeCalculator.muscles) { muscle in
                    let band = bands[muscle.rawValue] ?? VolumeCalculator.defaultTarget
                    VolumeMuscleRow(muscle: muscle, thisWeek: thisWeek.sets(for: muscle), lastWeek: lastWeek.sets(for: muscle),
                                    target: band, scale: scale, status: thisWeek.targetStatus(for: muscle, target: band),
                                    highSession: musclesOverSessionLimit.contains(muscle),
                                    missingStretch: musclesWithoutStretchWork.contains(muscle))
                }
            } else {
                Text("No qualifying sets this week or last week.").foregroundStyle(Theme.secondaryText)
            }
        }
        .listRowBackground(Theme.card)
    }

    private var legend: some View {
        Group {
            legendItem("This week", color: Theme.accent)
            legendItem("Last week", color: Theme.chartSecondary)
            legendItem("Target band", color: VolumeBars.bandColor)
        }
    }

    private func legendItem(_ title: String, color: Color) -> some View {
        HStack(spacing: Theme.Spacing.small) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 12, height: 8).accessibilityHidden(true)
            Text(title).font(.caption)
        }
    }
}

private struct VolumeMuscleRow: View {
    let muscle: MuscleGroup
    let thisWeek: Double
    let lastWeek: Double
    let target: ClosedRange<Int>
    let scale: Double
    let status: VolumeCalculator.TargetStatus
    let highSession: Bool
    let missingStretch: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.medium) {
            Text(muscle.displayName).font(.subheadline.weight(.semibold))
            VolumeBars(thisWeek: thisWeek, lastWeek: lastWeek, target: target, scale: scale)
            Text("This week \(volumeCount(thisWeek)) · Last week \(volumeCount(lastWeek)) · Target \(VolumeTargets.label(for: target))")
                .font(Theme.Typography.digits(.caption)).foregroundStyle(Theme.secondaryText)
            if status != .within || highSession || missingStretch {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.Spacing.small) { warnings }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: Theme.Spacing.small) { warnings }
                }
            }
        }
        .padding(.vertical, Theme.Spacing.xSmall)
        .accessibilityElement(children: .combine)
    }

    private var warnings: some View {
        Group {
            if status == .below { chip("Below target") }
            if status == .above { chip("Above target", color: Theme.danger) }
            if highSession { chip("Session over 11") }
            if missingStretch { chip("No stretch work") }
        }
    }

    private func chip(_ title: String, color: Color = Theme.warning) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, Theme.Spacing.medium)
            .padding(.vertical, Theme.Spacing.xSmall)
            .background(color.opacity(0.12), in: Capsule())
    }
}

private struct VolumeBars: View {
    static let bandColor = Theme.secondaryText.opacity(0.3)
    let thisWeek: Double
    var lastWeek: Double?
    let target: ClosedRange<Int>
    let scale: Double

    var body: some View {
        GeometryReader { geometry in
            let unit = geometry.size.width / CGFloat(scale)
            ZStack(alignment: .leading) {
                Theme.control
                Self.bandColor
                    .frame(width: max(1, CGFloat(target.upperBound - target.lowerBound) * unit))
                    .offset(x: CGFloat(target.lowerBound) * unit)
                VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                    bar(width: CGFloat(thisWeek) * unit, color: Theme.accent)
                    if let lastWeek { bar(width: CGFloat(lastWeek) * unit, color: Theme.chartSecondary) }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
        }
        .frame(height: lastWeek == nil ? 10 : 20)
        .accessibilityHidden(true)
    }

    private func bar(width: CGFloat, color: Color) -> some View {
        Capsule().fill(color).frame(width: width, height: 5)
    }
}

private func volumeCount(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...1)))
}
