import SwiftUI

struct TransitionGallery: View {
    let store: StudioStore
    let channel: TransitionChannel
    let spec: TransitionSpec
    let apply: (TransitionSpec) -> Void
    let rename: (TransitionSpec) -> Void
    @ObservedObject private var settings = TransitionSettings.shared
    @ObservedObject private var workspace = TransitionWorkspace.shared
    private var filter: TransitionWorkspace.Filter { workspace.filter }
    private var search: String { workspace.query }

    private var choices: [TransitionSpec] { workspace.galleryChoices(for: spec) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            DeskSearchField(prompt: "Find an effect or favorite",
                            text: Binding(get: { search }, set: { workspace.apply("set_transition_browser", ["query": $0], to: store) }))
            Picker("Filter effects", selection: Binding(get: { filter }, set: { workspace.apply("set_transition_browser", ["filter": $0.rawValue], to: store) })) {
                ForEach(TransitionWorkspace.Filter.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Filter effects")
            if choices.isEmpty {
                Text(filter == .favorites && search.isEmpty ? "Star an effect to save its timing here." :
                        filter == .recent && search.isEmpty ? "Recent effects will appear here." : "No matching effects.")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 12)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 6)], spacing: 8) {
                        ForEach(choices, id: \.self) { choice in
                            let browsingEffects = filter == .all && search.isEmpty
                            let favorite = settings.favorite(for: choice)
                            let selected = spec.kind == choice.kind && (browsingEffects || spec.favoriteKey == choice.favoriteKey)
                            let title = browsingEffects ? choice.kind.title : (favorite?.name ?? choice.summary)
                            Button { apply(choice) } label: {
                                VStack(spacing: 4) {
                                    TransitionTile(spec: choice)
                                        .aspectRatio(2.1, contentMode: .fit)
                                        .overlay {
                                            Desk.rounded(6)
                                                .strokeBorder(selected ? channel.tint : Desk.edge, lineWidth: selected ? 2 : 1)
                                        }
                                    Text(title)
                                        .font(Desk.font(size: 10, weight: selected ? .semibold : .medium)).lineLimit(2)
                                        .foregroundStyle(selected ? Desk.primary : Desk.secondary)
                                        .multilineTextAlignment(.center)
                                }.contentShape(Rectangle())
                            }.buttonStyle(DeskTileButton())
                                .accessibilityLabel(title)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .contextMenu {
                                    if favorite != nil { Button("Rename favorite") { rename(choice) } }
                                }
                        }
                    }.padding(2)
                }.frame(height: choices.count > 3 ? 136 : 64)
            }
        }
    }
}

private struct TransitionTile: View {
    let spec: TransitionSpec
    var body: some View {
        HStack(spacing: 1) {
            ForEach([0.15, 0.50, 0.85], id: \.self) { phase in
                if spec.kind == .cut && phase < 0.5 {
                    frame(Color(red: 0.21, green: 0.37, blue: 0.51), symbol: "circle.fill")
                } else {
                    TransitionBlend(kind: spec.kind, progress: phase, direction: spec.direction) {
                        frame(Color(red: 0.21, green: 0.37, blue: 0.51), symbol: "circle.fill")
                    } incoming: {
                        frame(Color(red: 0.44, green: 0.32, blue: 0.53), symbol: "triangle.fill")
                    }
                }
            }
        }.background(.black).clipShape(Desk.rounded(6)).accessibilityHidden(true)
    }
    private func frame(_ color: Color, symbol: String) -> some View {
        color.overlay { Image(systemName: symbol).font(Desk.font(size: 9, weight: .semibold)).foregroundStyle(.white) }
    }
}
