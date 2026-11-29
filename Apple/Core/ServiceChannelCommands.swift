import Foundation

extension PresentationCommands {
    /// Shared service sends reuse the channel's validation and update all followers in one store transaction.
    static let serviceChannelCommands: [CommandDefinition] = channelCommands.compactMap { channel in
        let name: String
        let description: String
        switch channel.name {
        case "show_output_text":
            name = "show_service_text"
            description = "Send a message, overlay or stage direction to following displays. Their Looks determine where the text appears."
        case "show_output_overlay_image":
            name = "show_service_overlay_image"
            description = "Show a logo on the Overlay layer of following displays that include overlays."
        case "show_output_slide_channel":
            name = "show_service_slide_channel"
            description = "Send an announcement slide or its assigned Media to following displays through their Looks."
        default: return nil
        }
        return CommandDefinition(name, description, channel.inputs.filter { $0.name != outputID.name }, result: ack) { state, args in
            let indices = try state.session.followingOutputIndices()
            for index in indices {
                var fields = args.raw
                fields["output_id"] = state.session.outputs[index].id
                _ = try channel.handle(&state, CommandValues(raw: fields))
            }
            return ["ok": true]
        }
    }
}
