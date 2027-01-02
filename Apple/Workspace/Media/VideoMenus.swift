import SwiftUI

/// The Sound menu of a video in the Media bin: when its own sound plays, and how loud.
struct VideoSoundMenu: View {
    let asset: MediaAsset
    let run: (String, JSONRecord) -> Void

    private var settings: MediaAdjustments { asset.adjustments ?? MediaAdjustments() }
    /// The usual levels, with the video's own when a command set it to something between.
    private var levels: [Int] { Array(Set([100, 75, 50, 25, percent])).filter { $0 > 0 }.sorted(by: >) }
    private var percent: Int { Int((settings.soundVolume * 100).rounded()) }

    var body: some View {
        Menu("Sound") {
            ForEach(VideoSoundChoice.allCases, id: \.self) { choice in
                Toggle(choice.title, isOn: Binding(get: { settings.soundChoice == choice }, set: { _ in
                    run("set_media_adjustments", ["media_id": asset.id, "sound": choice.rawValue])
                }))
            }
            Section("Volume") {
                ForEach(levels, id: \.self) { level in
                    Toggle("\(level)%", isOn: Binding(get: { percent == level }, set: { _ in
                        run("set_media_adjustments", ["media_id": asset.id, "volume": Double(level) / 100])
                    }))
                }
            }.disabled(settings.soundChoice == .off)
        }
    }
}

/// Loop for a video: a button on its card in the Media bin, and a switch in the right-click menus of its card and its slide.
/// The button is see-through, so the picture shows behind it. Off, the video plays once and stops when it is by itself,
/// and still loops behind words.
struct VideoLoopControl: View {
    enum Place { case card, menu, slideMenu }
    let asset: MediaAsset
    let place: Place
    var large = false
    let run: (String, JSONRecord) -> Void

    private var loops: Bool { (asset.adjustments ?? MediaAdjustments()).endingChoice == .loop }

    var body: some View {
        switch place {
        case .menu:
            Toggle("Loop", isOn: Binding(get: { loops }, set: { _ in toggle() }))
        case .slideMenu:
            // The items around it in the slide's menu have icons.
            MenuCheckChoice(title: "Loop", picture: Image(systemName: "repeat"), checked: loops) { toggle() }
        case .card:
            Button { toggle() } label: {
                Image(systemName: "repeat")
                    .font(.system(size: large ? 13 : 10, weight: .bold)).foregroundStyle((loops ? Desk.onAccent : Desk.primary).opacity(loops ? 0.95 : 0.75))
                    .shadow(color: .black.opacity(loops ? 0 : 0.6), radius: 1.5)
                    .padding(large ? 8 : 5)
                    .background(loops ? AnyShapeStyle(Desk.accent.opacity(0.65)) : AnyShapeStyle(.black.opacity(0.3)), in: Circle())
                    .padding(3).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(loops ? "Loop is on. Click to play this video once." : "Loop is off. This video plays once, and loops only behind words. Click to always loop it.")
            .accessibilityLabel("Loop " + asset.name)
            .accessibilityValue(loops ? "On" : "Off")
        }
    }

    private func toggle() {
        run("set_media_adjustments", ["media_id": asset.id, "ending": (loops ? VideoEndingChoice.automatic : .loop).rawValue])
    }
}
