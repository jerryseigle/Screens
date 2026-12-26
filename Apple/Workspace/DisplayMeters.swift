import SwiftUI

/// The sound meters over the selected display's picture: whether this computer shows them, which sound they show, and
/// their commands. They are drawn over the preview only, so an audience screen, a stream and a recording never have them.
@MainActor
final class DisplayMeters: ObservableObject {
    static let shared = DisplayMeters()

    /// The sound the meters show.
    enum Source: String, CaseIterable {
        case everything, room, stream

        var title: String {
            switch self {
            case .everything: "Everything playing"
            case .room: "Room only"
            case .stream: "Stream and recording only"
            }
        }
    }

    private static let shownKey = "studio.workspace.display_meters", sourceKey = "studio.workspace.display_meters_source"

    @Published private(set) var shown = ScreensPreferences.current.object(forKey: shownKey) as? Bool ?? true
    @Published private(set) var source = Source(rawValue: ScreensPreferences.current.string(forKey: sourceKey) ?? "") ?? .everything

    /// What one Screens channel (from 1) reads now. An audio input can play in the stream without playing in the room,
    /// so everything is the louder of the two mixes.
    func reading(_ channel: Int) -> MeterReading {
        let sound = ScreensAudio.shared
        return switch source {
        case .everything: sound.meter(channel).louder(sound.streamMeter(channel))
        case .room: sound.meter(channel)
        case .stream: sound.streamMeter(channel)
        }
    }

    func register(in store: StudioStore) {
        let sources = Source.allCases.map(\.rawValue)
        let numbers: JSONRecord = ["type": "number"]
        let input = CommandField.structure([
            CommandField("input_id", "string", "A video_input_id or audio_input_id from get_inputs."),
            CommandField("name", "string", "The input's name."),
            CommandField("on", "boolean", "It should be heard now."),
            CommandField("level", "number", "Its level in dBFS as Screens plays it."),
            CommandField("clipping", "boolean", "It reached 0 dBFS in the last moment and distorted.")
        ])
        let state = CommandField.structure([
            CommandField("visible", "boolean", "The meters are turned on."),
            CommandField("source", "string", "The sound the meters show: everything playing, only what plays in the room, or only what goes to streams and recordings.", choices: sources),
            CommandField("output_id", "string", "The display whose picture has the meters, which is the selected one. Missing while they are off or another Mac is being run.", required: false),
            CommandField("levels", "array", "Each Screens channel's level now in dBFS for the chosen source, as the meters show it: 0 is the loudest a sample can be, -120 is silence.", items: numbers),
            CommandField("held_peaks", "array", "Each channel's loudest recent peak in dBFS, which the meter holds for a moment.", items: numbers),
            CommandField("clipping", "array", "For each channel, whether its red clip light is on.", items: ["type": "boolean"]),
            CommandField("audible", "boolean", "Any channel is above -70 dBFS, where the meters start to light."),
            CommandField("room_levels", "array", "Each channel of the main output, before Mute and Solo.", items: numbers),
            CommandField("stream_levels", "array", "Each channel of the sound that goes to streams, recordings, NDI and SDI, with every input that is on.", items: numbers),
            CommandField("music_level", "number", "The music's level in dBFS."),
            CommandField("inputs", "array", "Each audio input, and each video input with sound.", items: input)
        ])
        store.registerNativeTool(name: "get_audio_meters", description: "Read the sound levels now: the meters over the selected display's picture in the Display panel, the main output, the stream, the music and each input. They are this computer's own sound, even while another Mac is being run. Call it again to follow a level, which falls back 20 dB a second after a peak.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { [self, weak store] _ in snapshot(store) }
        store.registerNativeTool(name: "set_audio_meters", description: "Show or hide the sound meters over the selected display's picture in the Display panel, or choose the sound they show, as Sound Meters in the display's menu does. Audience screens never show them, and the sound doesn't change.",
                                 inputs: CommandField.structure([
                                    CommandField("visible", "boolean", "Whether to show them.", required: false),
                                    CommandField("source", "string", "everything for all that is playing, room for the main output, or stream for streams and recordings.", required: false, choices: sources)
                                 ]), outputSchema: state) { [self, weak store] args in
            let visible = args["visible"] as? Bool
            let next = (args["source"] as? String).flatMap(Source.init)
            guard visible != nil || next != nil else { throw StudioError("Choose whether to show the meters, or which sound they show.") }
            if let visible {
                shown = visible
                ScreensPreferences.current.set(visible, forKey: Self.shownKey)
            }
            if let next {
                source = next
                ScreensPreferences.current.set(next.rawValue, forKey: Self.sourceKey)
            }
            return snapshot(store)
        }
    }

    private func snapshot(_ store: StudioStore?) -> JSONRecord {
        let sound = ScreensAudio.shared
        let channels = Array(1...max(1, sound.channelCount))
        let readings = channels.map(reading)
        let inputs = (InputAudio.shared.statusRecord["inputs"] as? [JSONRecord] ?? []).map { input -> JSONRecord in
            ["input_id": input["input_id"] ?? "", "name": input["name"] ?? "", "on": input["on"] ?? false,
             "level": input["level"] ?? -120, "clipping": input["level_clipping"] ?? false]
        }
        var result: JSONRecord = [
            "visible": shown, "source": source.rawValue, "levels": readings.map(\.decibels),
            "held_peaks": readings.map { (Double($0.hold) * 10).rounded() / 10 }, "clipping": readings.map(\.clipped),
            "audible": readings.contains { $0.level > -70 }, "room_levels": channels.map { sound.meter($0).decibels },
            "stream_levels": channels.map { sound.streamMeter($0).decibels }, "music_level": MusicPlayer.shared.meter.decibels, "inputs": inputs
        ]
        if shown, OtherMac.shared.mac == nil, let output = store?.selectedOutput { result["output_id"] = output.id }
        return result
    }
}

/// A meter for each Screens channel, with its number, up the left side of a display's picture. While another Mac is
/// being run they are hidden, because the sound there is not this computer's.
struct DisplayMeterOverlay: View {
    @ObservedObject private var meters = DisplayMeters.shared
    @ObservedObject private var sound = ScreensAudio.shared
    @ObservedObject private var other = OtherMac.shared

    var body: some View {
        if meters.shown, other.mac == nil {
            GeometryReader { area in
                let many = sound.channelCount > 8
                // Slim at every size: a little wider over a large picture, such as an iPhone's.
                let width = many ? 2.5 : min(6, max(3.5, area.size.width * 0.014))
                HStack(spacing: many ? 1 : 2) {
                    ForEach(1...max(1, sound.channelCount), id: \.self) { channel in
                        SoundMeter(read: { DisplayMeters.shared.reading(channel) }, vertical: true, thickness: width, smooth: true)
                            // The picture behind shows through, so it is clear the meters only sit over it.
                            .opacity(0.65)
                            .overlay(alignment: .bottom) {
                                if !many {
                                    Text("\(channel)").font(Desk.font(size: 7, weight: .medium)).foregroundStyle(Desk.secondary.opacity(0.7))
                                        .shadow(color: .black.opacity(0.4), radius: 1).fixedSize().offset(y: 10)
                                }
                            }
                            .accessibilityElement(children: .combine).accessibilityLabel("Sound level, channel \(channel)")
                    }
                }
                .frame(height: area.size.height * 0.65)
                .padding(.leading, max(5, area.size.width * 0.014)).padding(.top, area.size.height * 0.17)
            }
            .allowsHitTesting(false)
            .accessibilityIdentifier("display-meters")
        }
    }
}

/// Sound Meters in a display's menu: on or off, then which sound they show.
struct DisplayMetersMenu: View {
    let run: DeskRun
    @ObservedObject private var meters = DisplayMeters.shared

    var body: some View {
        Menu {
            Toggle("Show sound meters", isOn: Binding(get: { meters.shown }, set: { run("set_audio_meters", ["visible": $0]) }))
            Divider()
            ForEach(DisplayMeters.Source.allCases, id: \.self) { source in
                MenuCheckChoice(title: source.title, checked: meters.source == source) { run("set_audio_meters", ["source": source.rawValue]) }
            }
            .disabled(!meters.shown)
        } label: { MenuPictureLabel("Sound meters", systemImage: "chart.bar.fill") }
    }
}
