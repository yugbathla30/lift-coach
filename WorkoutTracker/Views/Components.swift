import SwiftUI
import UIKit

struct FirstRunHint: View {
    @AppStorage private var dismissed: Bool
    let title: String
    let message: String

    init(key: String, title: String, message: String) {
        _dismissed = AppStorage(wrappedValue: false, "dismissedHint.\(key)")
        self.title = title
        self.message = message
    }

    var body: some View {
        if !dismissed {
            HStack(alignment: .top, spacing: Theme.Spacing.small) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xSmall) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(message).font(.footnote).foregroundStyle(Theme.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)

                Button { dismissed = true } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: Theme.tapTarget, height: Theme.tapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss \(title.lowercased()) tip")
            }
            .padding(.vertical, Theme.Spacing.xSmall)
            .listRowBackground(Theme.card)
        }
    }
}

/// Number field that writes to its binding on every keystroke.
///
/// `TextField(value:format:)` only commits when the field loses focus or Return is pressed –
/// the number pad has no Return key, so tapping ✓ right after typing could save the *old* value.
struct NumberField<Value: Numeric & LosslessStringConvertible>: View {
    let placeholder: String
    @Binding var value: Value?
    var decimal: Bool = false

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .monospacedDigit()
            .keyboardType(decimal ? .decimalPad : .numberPad)
            .focused($focused)
            .onAppear { text = Self.format(value) }
            .onChange(of: text) { _, new in
                guard new != Self.format(value) else { return }   // showing the value is not an edit
                let cleaned = new.replacingOccurrences(of: ",", with: ".")
                if cleaned.isEmpty { value = nil }
                else if cleaned.count <= 9, let v = Value(cleaned) { value = v }   // no overflow from absurdly long entries
                // An in-progress entry such as "2." keeps the last valid value.
            }
            .onChange(of: value) { _, new in
                // Reflect outside changes (e.g. "Use suggestion") without fighting the user's typing.
                if !focused, Self.format(new) != text { text = Self.format(new) }
            }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { text = Self.format(value) }
            }
    }

    private static func format(_ v: Value?) -> String {
        guard let v else { return "" }
        var s = String(describing: v)
        // A calculated load such as 13 × 0.9 would otherwise show as 11.700000000000001.
        if let d = v as? Double, d.isFinite { s = String(describing: (d * 1000).rounded() / 1000) }
        if s.hasSuffix(".0") { s.removeLast(2) }   // 10.0 → 10
        return s
    }
}

extension View {
    /// Adds a "Done" button above the number pad (which has no Return key) and lets scrolling dismiss it.
    func numberPadDoneButton() -> some View {
        self
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                        to: nil, from: nil, for: nil)
                    }
                    .bold()
                }
            }
    }
}
