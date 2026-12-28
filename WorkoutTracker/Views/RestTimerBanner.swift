import SwiftUI

struct RestTimerBanner: View {
    @State private var isExpired = false

    let period: RestPeriod
    let nextTarget: String?
    let onAdjust: (TimeInterval) -> Void
    let onSkip: () -> Void

    var body: some View {
        if !isExpired {
            TimelineView(.periodic(from: period.startsAt, by: 1)) { _ in
                let now = Date.now
                let remaining = period.remaining(at: now)
                Group {
                    if remaining > 0 {
                        content(remaining: remaining, fraction: period.fractionRemaining(at: now))
                    } else {
                        Color.clear.frame(height: 0).accessibilityHidden(true)
                    }
                }
                .onChange(of: remaining == 0, initial: true) { _, ended in
                    if ended { isExpired = true }
                }
            }
        }
    }

    private func content(remaining: TimeInterval, fraction: Double) -> some View {
        let seconds = Int(exactly: remaining.rounded(.up)) ?? Int.max
        return VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Spacing.medium) {
                    clock(seconds: seconds, fraction: fraction)
                    Spacer(minLength: 0)
                    controls.fixedSize()
                }
                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                    clock(seconds: seconds, fraction: fraction)
                    ViewThatFits(in: .horizontal) {
                        controls.fixedSize()
                        VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) { buttons }
                            .buttonStyle(.secondaryAction)
                    }
                }
            }
            if let nextTarget {
                Text("Next: \(nextTarget)")
                    .font(Theme.Typography.digits(.subheadline))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .padding(.horizontal, Theme.Spacing.xLarge)
    }

    private func clock(seconds: Int, fraction: Double) -> some View {
        let time = "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
        return HStack(spacing: Theme.Spacing.medium) {
            ZStack {
                Circle().strokeBorder(Theme.control, lineWidth: 3)
                Circle().inset(by: 1.5)
                    .trim(from: 0, to: fraction)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)
            Text("Rest \(time)")
                .font(Theme.Typography.metric)
                .accessibilityLabel("Rest remaining")
                .accessibilityValue(DurationFormat.string(seconds))
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var controls: some View {
        HStack(spacing: Theme.Spacing.xSmall) { buttons }
            .buttonStyle(.secondaryAction)
    }

    @ViewBuilder private var buttons: some View {
        Button("−15 s") { onAdjust(-15) }.accessibilityLabel("Subtract 15 seconds")
        Button("+15 s") { onAdjust(15) }.accessibilityLabel("Add 15 seconds")
        Button("Skip", action: onSkip).accessibilityLabel("Skip rest")
    }
}
