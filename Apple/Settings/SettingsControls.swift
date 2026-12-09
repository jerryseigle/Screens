import SwiftUI

/// A text row in a Settings form: the name on the left and the text on the right, as System Settings lays them out.
/// It saves when Return is pressed or it loses focus, so typing is one undo step.
struct FormTextField: View {
    let title: String
    let prompt: String
    let value: String
    let commit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(title, text: $text, prompt: Text(prompt))
            .focused($focused)
            .onAppear { text = value }
            .onChange(of: value) { _, next in if !focused { text = next } }
            .onChange(of: focused) { _, isFocused in if !isFocused { save() } }
            .onSubmit(save)
    }

    private func save() {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed != value { commit(trimmed) }
    }
}

/// A number with its unit and up and down arrows, such as an audio delay of 40 ms. Typing saves on Return or leaving
/// the field; each arrow click saves one step.
struct StepperField: View {
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    var width: CGFloat = 52
    let commit: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            TextField("", text: $text)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .frame(width: width)
                .focused($focused)
                .onSubmit(save)
                .onChange(of: focused) { _, isFocused in if !isFocused { save() } }
            Text(unit).foregroundStyle(.secondary)
            Stepper("", onIncrement: { change(value + step) }, onDecrement: { change(value - step) })
                .labelsHidden()
        }
        .onAppear { text = Self.format(value) }
        .onChange(of: value) { _, next in if !focused { text = Self.format(next) } }
    }

    private static func format(_ number: Double) -> String {
        number == number.rounded() ? String(Int(number)) : String(format: "%.1f", number)
    }

    private func change(_ next: Double) {
        let clamped = min(range.upperBound, max(range.lowerBound, next))
        if clamped != value { commit(clamped) }
    }

    private func save() {
        guard let typed = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) else {
            text = Self.format(value)
            return
        }
        change(typed)
        text = Self.format(min(range.upperBound, max(range.lowerBound, typed)))
    }
}

/// A row that opens another Settings page, with its icon tile and a chevron, as System Settings shows one.
struct SettingsLinkRow: View {
    let page: SettingsPage
    let run: (String, JSONRecord) -> Void

    var body: some View {
        Button { run("open_settings", ["page": page.rawValue]) } label: {
            HStack(spacing: 12) {
                Image(systemName: page.symbol)
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(page.tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(page.title)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(page.title)
        .accessibilityHint("Opens its page")
    }
}

/// A list in a well, with Add and Remove under it as in a System Settings list, such as the inputs in Settings › Inputs
/// and the saved sections in Settings › Sections & Labels.
struct SettingsListBox<Rows: View, Add: View>: View {
    let empty: String
    let removeTitle: String
    let canRemove: Bool
    let remove: () -> Void
    @ViewBuilder let rows: Rows
    @ViewBuilder let add: Add

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    rows
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 104, maxHeight: 168)
            .overlay {
                if !canRemove {
                    Text(empty).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                }
            }
            .background(Color.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            HStack(spacing: 14) {
                add
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.visible)
                    .fixedSize()
                Button(action: remove) { Label(removeTitle, systemImage: "minus") }
                    .buttonStyle(.borderless)
                    .disabled(!canRemove)
                Spacer()
            }
            .labelStyle(.titleAndIcon)
            .font(.callout)
            .padding(.top, 8)
        }
    }
}
