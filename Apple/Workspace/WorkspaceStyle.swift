import SwiftUI

enum Desk {
    static func font(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design? = nil) -> Font {
        .system(size: size, weight: weight, design: design ?? OperatorAppearance.shared.typeface.design)
    }

    static var canvas: Color { OperatorAppearance.shared.color(.canvas) }
    static var panel: Color { OperatorAppearance.shared.color(.panel) }
    static var header: Color { OperatorAppearance.shared.color(.header) }
    static var inset: Color { OperatorAppearance.shared.color(.inset) }
    static var edge: Color { OperatorAppearance.shared.color(.edge) }
    static var primary: Color { OperatorAppearance.shared.color(.primary) }
    static var secondary: Color { OperatorAppearance.shared.color(.secondary) }
    static var quiet: Color { OperatorAppearance.shared.color(.quiet) }
    static var accent: Color { OperatorAppearance.shared.color(.accent) }
    static var selected: Color { OperatorAppearance.shared.color(.selected) }
    static var live: Color { OperatorAppearance.shared.color(.live) }
    static var next: Color { OperatorAppearance.shared.color(.next) }
}

struct DeskRule: View {
    var vertical = false
    var body: some View {
        if vertical { Rectangle().fill(Desk.edge).frame(width: 1) }
        else { Rectangle().fill(Desk.edge).frame(height: 1) }
    }
}

struct SectionCaption: View {
    let label: String
    var body: some View {
        Text(label.uppercased())
            .font(Desk.font(size: 10, weight: .bold))
            .tracking(1.35)
            .foregroundStyle(Desk.quiet)
    }
}

struct ScreenMark: View {
    var width: CGFloat = 28

    var body: some View {
        let scale = width / 28
        ZStack {
            RoundedRectangle(cornerRadius: 3 * scale)
                .strokeBorder(Desk.accent.opacity(0.68), lineWidth: 1.8 * scale)
                .frame(width: 21 * scale, height: 15 * scale)
                .offset(x: -3.5 * scale, y: -3 * scale)
            RoundedRectangle(cornerRadius: 3 * scale)
                .fill(Desk.header)
                .overlay(RoundedRectangle(cornerRadius: 3 * scale).strokeBorder(Desk.accent, lineWidth: 1.8 * scale))
                .frame(width: 21 * scale, height: 15 * scale)
                .offset(x: 3.5 * scale, y: 3 * scale)
        }
        .frame(width: width, height: 22 * scale)
        .accessibilityHidden(true)
    }
}

struct DeskControl: ButtonStyle {
    var primary = false
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    private var minimumSize: CGSize {
        #if os(iOS)
        if sizeClass == .compact { return CGSize(width: 44, height: 44) }
        #endif
        return CGSize(width: 0, height: 31)
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Desk.font(size: 12, weight: .semibold))
            .padding(.horizontal, 10)
            .frame(minWidth: minimumSize.width, minHeight: minimumSize.height)
            .foregroundStyle(primary ? Desk.canvas : Desk.primary)
            .background(primary ? Desk.accent : Desk.inset, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(primary ? Color.clear : Desk.edge))
            .opacity(configuration.isPressed ? 0.72 : 1)
            .contentShape(Rectangle())
    }
}

func itemSymbol(_ kind: ItemKind) -> String {
    switch kind {
    case .song: return "music.note"
    case .scripture: return "book"
    case .announcement: return "rectangle.on.rectangle"
    case .message: return "microphone"
    }
}

func itemTint(_ kind: ItemKind) -> Color {
    switch kind {
    case .song: return Color(red: 0.68, green: 0.70, blue: 0.99)
    case .scripture: return Desk.next
    case .announcement: return Desk.accent
    case .message: return Color(red: 0.94, green: 0.72, blue: 0.46)
    }
}

extension View {
    func deskIcon(_ text: String) -> some View { self.accessibilityLabel(text).help(text) }
}

typealias DeskRun = (_ command: String, _ arguments: [String: Any]) -> Void

enum DeskSheet: Identifiable {
    case addItem, editItem(ServiceItem), renameService, newService, addSlide(ServiceItem), editSlide(StudioSlide)
    case addOutput, renameOutput(StudioOutput)
    case saveLook, renameLook(DisplayLookPreset)
    var commandFields: JSONRecord {
        switch self {
        case .addItem: ["form": "add_item"]
        case .editItem(let item): ["form": "edit_item", "item_id": item.id]
        case .renameService: ["form": "rename_service"]
        case .newService: ["form": "new_service"]
        case .addOutput: ["form": "add_output"]
        case .renameOutput(let output): ["form": "rename_output", "output_id": output.id]
        case .saveLook: ["form": "save_look_preset"]
        case .renameLook(let look): ["form": "rename_look_preset", "preset_id": look.id]
        case .addSlide(let item): ["form": "add_slide", "item_id": item.id]
        case .editSlide(let slide): ["form": "edit_slide", "slide_id": slide.id]
        }
    }

    var id: String {
        switch self {
        case .addItem: return "add-item"
        case .editItem(let item): return "edit-" + item.id
        case .renameService: return "service-title"
        case .newService: return "new-service"
        case .addSlide(let item): return "new-slide-" + item.id
        case .editSlide(let slide): return "slide-" + slide.id
        case .addOutput: return "add-output"
        case .renameOutput(let output): return "output-" + output.id
        case .saveLook: return "save-look"
        case .renameLook(let look): return "rename-look-" + look.id
        }
    }
}

typealias ShowDeskSheet = (DeskSheet) -> Void

struct DeskEmpty: View {
    let icon: String
    let title: String
    var action: String? = nil
    var tapped: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 13) {
            Image(systemName: icon).font(Desk.font(size: 27, weight: .light)).foregroundStyle(Desk.quiet)
            Text(title).font(.headline).foregroundStyle(Desk.secondary)
            if let action, let tapped {
                Button(action, action: tapped).buttonStyle(DeskControl())
            }
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
