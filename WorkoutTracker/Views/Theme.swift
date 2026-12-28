import SwiftUI
import UIKit

enum Theme {
    static let background = rgb(0x0A0C12)
    static let card = rgb(0x191E2C)
    static let control = rgb(0x293042)
    // AccentColor is sampled from the lime on the app icon.
    static let accent = Color.accentColor
    static let onAccent = background
    static let text = Color.primary
    static let secondaryText = rgb(0xB2BACC)
    static let success = rgb(0x79E3A2)
    static let warning = rgb(0xFFBD73)
    static let danger = rgb(0xFF858A)
    static let record = rgb(0xFFD275)
    static let chartSecondary = rgb(0x64D9C8)
    static let duplicateAction = rgb(0x285FAA)
    static let clear = Color.clear

    static let tapTarget: CGFloat = 44

    enum Spacing {
        static let tight: CGFloat = 2
        static let xSmall: CGFloat = 4
        static let small: CGFloat = 6
        static let medium: CGFloat = 8
        static let large: CGFloat = 12
        static let xLarge: CGFloat = 16
    }

    enum Radius {
        static let small: CGFloat = 6
        static let control: CGFloat = 8
        static let card: CGFloat = 14
    }

    enum Typography {
        static let metric = digits(.title3.weight(.semibold))

        static func digits(_ font: Font) -> Font {
            font.monospacedDigit()
        }
    }

    private static let workoutDayColors: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .indigo]

    static func workoutDayColor(for order: Int) -> Color {
        let count = workoutDayColors.count
        return workoutDayColors[((order % count) + count) % count]
    }

    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255,
              green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255)
    }
}

extension View {
    func themedList() -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.background)
    }

    func card(padding: CGFloat = Theme.Spacing.large) -> some View {
        self.padding(padding)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.Radius.card))
    }
}

struct ActionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    private let foreground: Color
    private let background: Color

    init(foreground: Color, background: Color) {
        self.foreground = foreground
        self.background = background
    }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control)
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, Theme.Spacing.large)
            .padding(.vertical, Theme.Spacing.medium)
            .frame(minHeight: Theme.tapTarget)
            .background(background, in: shape)
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    static var primaryAction: Self { Self(foreground: Theme.onAccent, background: Theme.accent) }
    static var secondaryAction: Self { Self(foreground: Theme.accent, background: Theme.control) }
}

@MainActor
enum Haptics {
    static func setCompleted() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func personalRecord() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func workoutFinished() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func destructiveAction() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}
