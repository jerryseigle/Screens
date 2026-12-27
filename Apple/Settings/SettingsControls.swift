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
    /// What is chosen there now, for a page that holds one main choice.
    var value: String? = nil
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
                if let value { Text(value).foregroundStyle(.secondary).lineLimit(1) }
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
struct SettingsListBox<Rows: View, Add: View, More: View>: View {
    let empty: String
    let removeTitle: String
    let canRemove: Bool
    let remove: () -> Void
    @ViewBuilder let rows: Rows
    @ViewBuilder let add: Add
    /// Anything else the chosen row offers, after Remove.
    @ViewBuilder let more: More
    /// Clicking a row gives the list the keyboard, so the Delete key does what Remove does.
    @FocusState private var focused: Bool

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
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .simultaneousGesture(TapGesture().onEnded { focused = true })
            .onKeyPress(keys: [.delete, .deleteForward]) { _ in
                guard canRemove else { return .ignored }
                remove()
                return .handled
            }
            .overlay {
                if !canRemove {
                    Text(empty).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                }
            }
            .background(Color.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            HStack(spacing: PhoneLayout.isPhone ? 10 : 14) {
                add
                    .macMenuStyle()
                    .menuIndicator(.visible)
                    .fixedSize()
                Button(action: remove) { Label(removeTitle, systemImage: "minus") }
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .disabled(!canRemove)
                more.macMenuStyle().fixedSize()
                Spacer()
            }
            .labelStyle(.titleAndIcon)
            .font(PhoneLayout.isPhone ? .footnote : .callout)
            .padding(.top, 8)
        }
    }
}

extension SettingsListBox where More == EmptyView {
    init(empty: String, removeTitle: String, canRemove: Bool, remove: @escaping () -> Void, @ViewBuilder rows: () -> Rows, @ViewBuilder add: () -> Add) {
        self.init(empty: empty, removeTitle: removeTitle, canRemove: canRemove, remove: remove, rows: rows, add: add) { EmptyView() }
    }
}

/// One row of a settings list: its icon and name, with a short status on the right.
struct SettingsListRow: View {
    let symbol: String
    let name: String
    let selected: Bool
    let status: String?
    let statusIsLive: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 20).foregroundStyle(selected ? .primary : .secondary)
                Text(name).lineLimit(1)
                Spacer(minLength: 8)
                if let status {
                    HStack(spacing: 5) {
                        if statusIsLive { Circle().fill(Color.red).frame(width: 7, height: 7) }
                        Text(status).lineLimit(1)
                    }
                    .font(.callout)
                    .foregroundStyle(statusIsLive ? Color.primary : Color.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(selected ? Color.primary.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(status ?? "")
    }
}

/// A System Settings row: the name, with its help underneath in secondary text, on the left and the control
/// centered against both on the right. Grouped forms otherwise line the control up with the name's first line.
struct SettingsRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        if PhoneLayout.isPhone {
            PhoneRowLayout { name(configuration); HStack(spacing: 8) { configuration.content } }
        } else {
            HStack(alignment: .center, spacing: 12) {
                name(configuration).frame(maxWidth: .infinity, alignment: .leading)
                configuration.content
            }
        }
    }

#if os(macOS)
    private static let help = HierarchicalShapeStyle.secondary
#else
    private static let help = Color(uiColor: .secondaryLabel)
#endif

    private func name(_ configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if #available(macOS 15, iOS 18, *) {
                // The first line is the name; any lines after it are help, in smaller secondary text.
                Group(subviews: configuration.label) { lines in
                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        if index == 0 { line } else { line.font(.callout).foregroundStyle(Self.help) }
                    }
                }
            } else {
                configuration.label
            }
        }
    }
}

extension View {
    /// The one main button of a Settings page, in the system's accent color. On iPhone and iPad the page gives its buttons
    /// white words, which a filled button would take as its fill.
    @ViewBuilder func settingsMainButton() -> some View {
#if os(macOS)
        buttonStyle(.borderedProminent)
#else
        buttonStyle(.borderedProminent).tint(Color(uiColor: .systemBlue)).foregroundStyle(.white)
#endif
    }
}
