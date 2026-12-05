import Foundation

/// A message with blanks the operator fills in at show time, such as
/// "{Name}, please come to the kids check-in". A blank can start filled: {Room=Room 4}.
/// {time}, {date}, {day} and {timer:Name} fill themselves in and keep changing while the message shows.
struct MessageTemplate: Identifiable, Codable, Equatable {
    enum Position: String, Codable, CaseIterable { case bottom, top, center, banner }

    var id = UUID().uuidString
    var name: String
    var template: String
    var style = MessageStyle()
    /// Take the message down by itself after this many seconds.
    var autoHideSeconds: Double?

    func validate() throws {
        try StudioValidation.name(name, "Message name")
        try StudioValidation.name(template, "Message text")
        guard template.count <= 2000 else { throw StudioError("A message can be up to 2,000 characters.") }
        try style.validate()
        if let seconds = autoHideSeconds { guard (1...3600).contains(seconds) else { throw StudioError("A message can hide itself after 1 to 3600 seconds.") } }
    }

    /// The blanks the operator fills in, in order, each with the words it starts with.
    var fields: [(name: String, start: String)] {
        var result: [(String, String)] = []
        for token in LiveTokens.tokens(in: template) where !LiveTokens.isLive(token) {
            let parts = token.split(separator: "=", maxSplits: 1).map(String.init)
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            if !result.contains(where: { $0.0 == name }) { result.append((name, parts.count > 1 ? parts[1] : "")) }
        }
        return result
    }

    /// The words with the blanks filled. Live tokens stay in braces so the display keeps them current.
    func filled(_ values: [String: String]) -> String {
        var result = template
        for token in LiveTokens.tokens(in: template) where !LiveTokens.isLive(token) {
            let parts = token.split(separator: "=", maxSplits: 1).map(String.init)
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            result = result.replacingOccurrences(of: "{" + token + "}", with: values[name] ?? (parts.count > 1 ? parts[1] : ""))
        }
        return result
    }

    var record: JSONRecord {
        var result: JSONRecord = ["id": id, "name": name, "template": template, "style": style.record,
                                  "fields": fields.map { ["name": $0.name, "default": $0.start] }]
        result["auto_hide_seconds"] = autoHideSeconds
        return result
    }
}

struct MessageStyle: Codable, Equatable {
    var position = MessageTemplate.Position.bottom
    var textColor = "#FFFFFF"
    var backgroundColor = "#000000"
    var backgroundOpacity = 0.82
    var fontSize = 54.0
    var bold = true
    /// Scroll across the screen like a ticker instead of standing still.
    var scrolls = false

    func validate() throws {
        for color in [textColor, backgroundColor] {
            guard color.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil else { throw StudioError("Use six-digit hex colors for a message.") }
        }
        guard (0...1).contains(backgroundOpacity), (16...200).contains(fontSize) else { throw StudioError("Message text size is 16 to 200 and its background opacity 0 to 1.") }
    }

    var record: JSONRecord {
        ["position": position.rawValue, "text_color": textColor, "background_color": backgroundColor,
         "background_opacity": backgroundOpacity, "font_size": fontSize, "bold": bold, "scrolls": scrolls]
    }

    static let fields: [CommandField] = [
        CommandField("position", "string", "Where the message sits: bottom, top, center, or banner (a full-width strip along the bottom).", required: false, choices: MessageTemplate.Position.allCases.map(\.rawValue)),
        CommandField("text_color", "string", "Six-digit text color.", required: false),
        CommandField("background_color", "string", "Six-digit background color.", required: false),
        CommandField("background_opacity", "number", "Background opacity, 0 to 1.", required: false, min: 0, max: 1),
        CommandField("font_size", "number", "Text size on a 1920 × 1080 display.", required: false, min: 16, max: 200),
        CommandField("bold", "boolean", "Bold text.", required: false),
        CommandField("scrolls", "boolean", "Scroll across the screen like a ticker.", required: false)
    ]

    mutating func apply(_ args: CommandValues) {
        if let value = args.optionalString("position").flatMap(MessageTemplate.Position.init(rawValue:)) { position = value }
        if let value = args.optionalString("text_color") { textColor = value.uppercased() }
        if let value = args.optionalString("background_color") { backgroundColor = value.uppercased() }
        if let value = args.optionalNumber("background_opacity") { backgroundOpacity = value }
        if let value = args.optionalNumber("font_size") { fontSize = value }
        if let value = args.optionalFlag("bold") { bold = value }
        if let value = args.optionalFlag("scrolls") { scrolls = value }
    }
}

/// Live words inside any text: {time}, {time:seconds}, {date}, {day} and {timer:Name}.
enum LiveTokens {
    static func tokens(in text: String) -> [String] {
        guard text.contains("{") else { return [] }
        var result: [String] = []
        var current: String?
        for character in text {
            if character == "{" { current = "" }
            else if character == "}", let token = current { if !token.isEmpty { result.append(token) }; current = nil }
            else if current != nil { current?.append(character) }
        }
        return result
    }

    static func isLive(_ token: String) -> Bool {
        let lower = token.lowercased()
        return ["time", "time:seconds", "time:24", "date", "date:long", "day"].contains(lower) || lower.hasPrefix("timer:")
    }

    static func hasLive(_ text: String) -> Bool { tokens(in: text).contains(where: isLive) }

    /// The words with every live token filled in for this moment.
    @MainActor static func resolve(_ text: String, at date: Date = Date(), setup: ShowSetup? = nil, live: ShowLive? = nil) -> String {
        guard hasLive(text) else { return text }
        let setup = setup ?? ScreensSessionAccess.store?.showSetup ?? ShowSetup()
        let live = live ?? ScreensSessionAccess.store?.showLive ?? ShowLive()
        var result = text
        for token in tokens(in: text) where isLive(token) {
            let lower = token.lowercased()
            let value: String
            switch lower {
            case "time": value = date.formatted(date: .omitted, time: .shortened)
            case "time:seconds": value = date.formatted(date: .omitted, time: .standard)
            case "time:24": value = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
            case "date": value = date.formatted(date: .abbreviated, time: .omitted)
            case "date:long": value = date.formatted(date: .complete, time: .omitted)
            case "day": value = date.formatted(.dateTime.weekday(.wide))
            default:
                let name = String(token.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                if let timer = setup.timers.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame || $0.id == name }) {
                    value = TimerClock.display(timer, run: live.timers[timer.id], setup: setup, at: date)
                } else { value = "--:--" }
            }
            result = result.replacingOccurrences(of: "{" + token + "}", with: value)
        }
        return result
    }
}

/// A reusable overlay design, drawn above the slides: a sermon series bug, a lower-third banner, a
/// "Welcome" card. Its design is a theme layout, so it is made in the full theme editor with every object type.
struct OverlayDesign: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var layoutID: String
    /// Takes itself down after this many seconds on screen.
    var autoClearSeconds: Double?
    /// Showing it takes down the other overlays in its groups, so only one shows at a time.
    var exclusive = false

    func validate() throws {
        try StudioValidation.name(name, "Overlay name")
        try StudioValidation.name(layoutID, "Overlay design")
        if let seconds = autoClearSeconds { guard (0.5...3600).contains(seconds) else { throw StudioError("An overlay can clear itself after 0.5 to 3600 seconds.") } }
    }

    var record: JSONRecord {
        var result: JSONRecord = ["id": id, "name": name, "layout_id": layoutID, "exclusive": exclusive]
        result["auto_clear_seconds"] = autoClearSeconds
        return result
    }
}

/// An overlay on screen. The design is copied when it goes up, so editing it later does not change what is live.
struct ActiveOverlay: Codable, Equatable {
    var overlayID: String
    var name: String
    var slide: StudioSlide
    var media: [MediaAsset]
    var shownAt: Date
    var autoClearSeconds: Double?
}

enum ShowGalleries {
    static let overlays = PresentationThemeGallery(id: "gallery-overlays", name: "Overlays")
    static let stage = PresentationThemeGallery(id: "gallery-stage", name: "Stage layouts")
    static let lowerThirds = PresentationThemeGallery(id: "gallery-lower-thirds", name: "Lower thirds")
}

extension StudioSession {
    mutating func ensureGallery(_ gallery: PresentationThemeGallery) {
        var galleries = availableThemeGalleries
        guard !galleries.contains(where: { $0.id == gallery.id }) else { return }
        galleries.append(gallery)
        themeGalleryLibrary = galleries
    }

    func messageIndex(_ id: String) throws -> Int { try showSetup.messages.index(of: id, "Message") }
    func overlayIndex(_ id: String) throws -> Int { try showSetup.overlays.index(of: id, "Overlay") }

    /// The displays a show-wide action reaches: the one named, or every display following the service.
    func targetOutputs(_ outputID: String?) throws -> [Int] {
        if let outputID, !outputID.isEmpty { return [try outputIndex(outputID)] }
        return try followingOutputIndices()
    }

    mutating func showOverlay(_ overlay: OverlayDesign, on indices: [Int]) throws {
        let layout = try presentationTheme(overlay.layoutID)
        let groups = showSetup.overlayGroups.filter { $0.itemIDs.contains(overlay.id) }
        let siblings = Set(groups.flatMap(\.itemIDs)).subtracting([overlay.id])
        let shown = ActiveOverlay(overlayID: overlay.id, name: overlay.name, slide: layout.editorSlide, media: layout.media,
                                  shownAt: Date(), autoClearSeconds: overlay.autoClearSeconds)
        for index in indices {
            var channels = outputs[index].channels ?? OutputChannels()
            var list = channels.overlays ?? []
            if overlay.exclusive { list.removeAll { siblings.contains($0.overlayID) } }
            list.removeAll { $0.overlayID == overlay.id }
            list.append(shown)
            channels.overlays = list
            outputs[index].channels = channels
        }
    }

    mutating func hideOverlay(_ id: String?, on indices: [Int]) {
        for index in indices {
            guard var channels = outputs[index].channels else { continue }
            if let id { channels.overlays?.removeAll { $0.overlayID == id } } else { channels.overlays = nil }
            if channels.overlays?.isEmpty == true { channels.overlays = nil }
            outputs[index].channels = channels
        }
    }
}

extension ShowCommands {
    static let messageID = CommandField("message_id", "string", "Message ID from list_messages.")
    static let overlayID = CommandField("overlay_id", "string", "Overlay ID from list_overlays.")
    static let anyOutput = CommandField("output_id", "string", "One display. Omit to use every display following the service.", required: false)

    static let messageCommands: [CommandDefinition] = [
        CommandDefinition("list_messages", "List message templates with their blanks, style and which displays show each message now.", [],
                          result: CommandField.structure([CommandField("messages", "array", "Message templates.", items: ["type": "object"]),
                                                          CommandField("showing", "array", "Displays showing a message now.", items: ["type": "object"])]), readOnly: true) { state, _ in
            let showing: [JSONRecord] = state.session.outputs.compactMap { output in
                guard let text = output.channels?.message else { return nil }
                var record: JSONRecord = ["output_id": output.id, "text": text]
                record["message_id"] = output.channels?.messageID
                return record
            }
            return ["messages": state.session.showSetup.messages.map(\.record), "showing": showing]
        },
        CommandDefinition("create_message", "Create a message template. Write blanks in braces, such as {Name}, and give one a starting value with {Room=Room 4}. {time}, {date}, {day} and {timer:Name} fill themselves in.",
                          [CommandField("name", "string", "Message name, such as Parent page."), CommandField("template", "string", "The words with blanks in braces."),
                           CommandField("auto_hide_seconds", "number", "Hide by itself after this many seconds.", required: false, min: 1, max: 3600)] + MessageStyle.fields,
                          result: CommandField.structure([messageID]), draftEdit: true) { state, args in
            var message = MessageTemplate(name: args.string("name"), template: args.string("template"))
            message.style.apply(args)
            message.autoHideSeconds = args.optionalNumber("auto_hide_seconds")
            state.session.showSetup.messages.append(message)
            return ["message_id": message.id]
        },
        CommandDefinition("update_message", "Change a message template's name, words, style or automatic hiding.",
                          [messageID, CommandField("name", "string", "Message name.", required: false), CommandField("template", "string", "The words with blanks in braces.", required: false),
                           CommandField("auto_hide_seconds", "number", "Hide by itself after this many seconds. 0 turns it off.", required: false, min: 0, max: 3600)] + MessageStyle.fields,
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.messageIndex(args.string("message_id"))
            var message = state.session.showSetup.messages[index]
            if let name = args.optionalString("name") { message.name = name }
            if let template = args.optionalString("template") { message.template = template }
            if let seconds = args.optionalNumber("auto_hide_seconds") { message.autoHideSeconds = seconds == 0 ? nil : seconds }
            message.style.apply(args)
            state.session.showSetup.messages[index] = message
            return ["ok": true]
        },
        CommandDefinition("delete_message", "Delete a message template. A message already showing stays until hidden.", [messageID],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            state.session.showSetup.messages.remove(at: try state.session.messageIndex(args.string("message_id")))
            return ["ok": true]
        },
        CommandDefinition("show_message", "Fill in a message's blanks and show it on the Messages layer of one display or every following display.",
                          [messageID, CommandField("values", "object", "Words for each blank, by name, such as {\"Name\": \"Ava\"}. A blank left out uses its starting value.", required: false), anyOutput],
                          result: CommandField.structure([CommandField("text", "string", "The message as shown."), CommandField("output_ids", "array", "Displays showing it.", items: ["type": "string"])])) { state, args in
            let message = state.session.showSetup.messages[try state.session.messageIndex(args.string("message_id"))]
            let values = (args.raw["values"] as? JSONRecord ?? [:]).compactMapValues { $0 as? String }
            let text = message.filled(values)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw StudioError("Fill in the message before showing it.") }
            let indices = try state.session.targetOutputs(args.optionalString("output_id"))
            for index in indices {
                var channels = state.session.outputs[index].channels ?? OutputChannels()
                channels.message = text
                channels.messageStyle = message.style
                channels.messageID = message.id
                channels.messageShownAt = Date()
                channels.messageAutoHide = message.autoHideSeconds
                state.session.outputs[index].channels = channels
            }
            return ["text": text, "output_ids": indices.map { state.session.outputs[$0].id }]
        },
        CommandDefinition("show_quick_message", "Type a message and show it right away with the standard look: white bold words on a dark box, where you choose. No template needed. Same layer as other messages, so hide_message takes it down.",
                          [CommandField("text", "string", "The words, 1 to 500 characters."),
                           CommandField("position", "string", "Where it sits: bottom (default), top, center, or banner (a full-width strip along the bottom).", required: false, choices: MessageTemplate.Position.allCases.map(\.rawValue)),
                           anyOutput],
                          result: CommandField.structure([CommandField("text", "string", "The message as shown."), CommandField("output_ids", "array", "Displays showing it.", items: ["type": "string"])])) { state, args in
            let text = args.string("text").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 500 else { throw StudioError("Type a message of 1 to 500 characters.") }
            var style = MessageStyle()
            if let position = args.optionalString("position").flatMap(MessageTemplate.Position.init(rawValue:)) { style.position = position }
            let indices = try state.session.targetOutputs(args.optionalString("output_id"))
            for index in indices {
                var channels = state.session.outputs[index].channels ?? OutputChannels()
                channels.message = text
                channels.messageStyle = style
                channels.messageID = nil
                channels.messageShownAt = Date()
                channels.messageAutoHide = nil
                state.session.outputs[index].channels = channels
            }
            return ["text": text, "output_ids": indices.map { state.session.outputs[$0].id }]
        },
        CommandDefinition("hide_message", "Take the message down from one display, or from every display showing one.", [CommandField("output_id", "string", "One display. Omit for all displays.", required: false)],
                          result: PresentationCommands.ack) { state, args in
            let indices = args.optionalString("output_id").map { [try? state.session.outputIndex($0)].compactMap { $0 } } ?? Array(state.session.outputs.indices)
            for index in indices { state.session.outputs[index].clear(.message) }
            return ["ok": true]
        },
        CommandDefinition("show_stage_message", "Show a private message to the band or speaker on stage displays only, such as \"Wrap up\" or \"Skip verse 2\".",
                          [CommandField("text", "string", "The message."), CommandField("output_id", "string", "One stage display. Omit for every display with a stage layout; without one, displays that show the Stage layer on their own, then a display named for the stage.", required: false),
                           CommandField("flash", "boolean", "Flash the message to catch the eye.", required: false)],
                          result: CommandField.structure([CommandField("output_ids", "array", "Displays showing it.", items: ["type": "string"])])) { state, args in
            let text = args.string("text").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 500 else { throw StudioError("Write a stage message of 1 to 500 characters.") }
            var indices: [Int]
            if let id = args.optionalString("output_id"), !id.isEmpty { indices = [try state.session.outputIndex(id)] }
            else {
                indices = state.session.outputs.indices.filter { state.session.outputs[$0].look?.stageLayoutID != nil }
                if indices.isEmpty { indices = state.session.outputs.indices.filter { state.session.outputs[$0].displayLook.visibleLayers.contains(.stage) && !state.session.outputs[$0].displayLook.followsService } }
                // A church that has not set up a stage layout yet usually still has a display named for the stage.
                if indices.isEmpty { indices = state.session.outputs.indices.filter { state.session.outputs[$0].name.localizedCaseInsensitiveContains("stage") && state.session.outputs[$0].displayLook.visibleLayers.contains(.stage) } }
                if indices.isEmpty { throw StudioError("No display is set up for the stage. Give one a stage layout in Display setup, or choose a display with output_id.") }
            }
            for index in indices {
                var channels = state.session.outputs[index].channels ?? OutputChannels()
                channels.stage = text
                channels.stageFlash = args.flag("flash") ? true : nil
                state.session.outputs[index].channels = channels
            }
            return ["output_ids": indices.map { state.session.outputs[$0].id }]
        },
        CommandDefinition("hide_stage_message", "Take the stage message down from one display, or from all of them.", [CommandField("output_id", "string", "One display. Omit for all.", required: false)],
                          result: PresentationCommands.ack) { state, args in
            let indices = args.optionalString("output_id").map { [try? state.session.outputIndex($0)].compactMap { $0 } } ?? Array(state.session.outputs.indices)
            for index in indices { state.session.outputs[index].clear(.stage) }
            return ["ok": true]
        }
    ]

    static let overlayCommands: [CommandDefinition] = [
        CommandDefinition("list_overlays", "List saved overlays, their groups and the overlays showing on each display.", [],
                          result: CommandField.structure([
                            CommandField("overlays", "array", "Saved overlays.", items: ["type": "object"]),
                            CommandField("groups", "array", "Overlay groups.", items: ShowGroup.schema),
                            CommandField("showing", "array", "Overlays on each display.", items: ["type": "object"])
                          ]), readOnly: true) { state, _ in
            let showing: [JSONRecord] = state.session.outputs.map { output in
                ["output_id": output.id, "overlay_ids": (output.channels?.overlays ?? []).map(\.overlayID)]
            }
            return ["overlays": state.session.showSetup.overlays.map(\.record), "groups": state.session.showSetup.overlayGroups.map(\.record), "showing": showing]
        },
        CommandDefinition("create_overlay", "Save an overlay. Without layout_id it starts from a ready-made design in the Overlays gallery; open_overlay_design opens it in the theme editor, where every object type is available.",
                          [CommandField("name", "string", "Overlay name."),
                           CommandField("layout_id", "string", "Use an existing theme layout as the design.", required: false),
                           CommandField("style", "string", "Starting design when no layout is given: blank (an empty transparent canvas to design from scratch), banner (a lower banner), corner (a small card in the top right), fullscreen (a centered title card).", required: false, choices: OverlayStarters.styles),
                           CommandField("text", "string", "Words for the starting design.", required: false),
                           CommandField("auto_clear_seconds", "number", "Take itself down after this many seconds.", required: false, min: 0.5, max: 3600),
                           CommandField("exclusive", "boolean", "Showing it takes down the other overlays in its groups.", required: false)],
                          result: CommandField.structure([overlayID, CommandField("layout_id", "string", "The design's theme layout.")]), draftEdit: true) { state, args in
            var layoutID = args.string("layout_id")
            if layoutID.isEmpty {
                state.session.ensureGallery(ShowGalleries.overlays)
                var layout = OverlayStarters.layout(args.string("style", default: "banner"), text: args.string("text", default: args.string("name")))
                layout.name = args.string("name")
                layout.galleryID = ShowGalleries.overlays.id
                try state.session.storePresentationTheme(layout)
                layoutID = layout.id
            } else { _ = try state.session.presentationTheme(layoutID) }
            let overlay = OverlayDesign(name: args.string("name"), layoutID: layoutID, autoClearSeconds: args.optionalNumber("auto_clear_seconds"), exclusive: args.flag("exclusive"))
            state.session.showSetup.overlays.append(overlay)
            return ["overlay_id": overlay.id, "layout_id": layoutID]
        },
        CommandDefinition("update_overlay", "Change an overlay's name, design, clearing time or whether it is exclusive in its groups.",
                          [overlayID, CommandField("name", "string", "Overlay name.", required: false), CommandField("layout_id", "string", "Theme layout used as the design.", required: false),
                           CommandField("auto_clear_seconds", "number", "Take itself down after this many seconds. 0 keeps it up until cleared.", required: false, min: 0, max: 3600),
                           CommandField("exclusive", "boolean", "Showing it takes down the others in its groups.", required: false)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let index = try state.session.overlayIndex(args.string("overlay_id"))
            var overlay = state.session.showSetup.overlays[index]
            if let name = args.optionalString("name") { overlay.name = name }
            if let layout = args.optionalString("layout_id") { _ = try state.session.presentationTheme(layout); overlay.layoutID = layout }
            if let seconds = args.optionalNumber("auto_clear_seconds") { overlay.autoClearSeconds = seconds == 0 ? nil : seconds }
            if let exclusive = args.optionalFlag("exclusive") { overlay.exclusive = exclusive }
            state.session.showSetup.overlays[index] = overlay
            return ["ok": true]
        },
        CommandDefinition("delete_overlay", "Delete a saved overlay. Its design stays in the theme library. Copies on screen stay until hidden.", [overlayID],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let id = state.session.showSetup.overlays.remove(at: try state.session.overlayIndex(args.string("overlay_id"))).id
            for group in state.session.showSetup.overlayGroups.indices { state.session.showSetup.overlayGroups[group].itemIDs.removeAll { $0 == id } }
            return ["ok": true]
        },
        CommandDefinition("set_overlay_groups", "Replace the named groups of overlays. An exclusive overlay takes down the others in its groups.",
                          [CommandField("groups", "array", "Every group, in order.", items: ShowGroup.schema)],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let ids = Set(state.session.showSetup.overlays.map(\.id))
            state.session.showSetup.overlayGroups = try groups(args.raw["groups"], "overlay").map { var group = $0; group.itemIDs = group.itemIDs.filter(ids.contains); return group }
            return ["ok": true]
        },
        CommandDefinition("show_overlay", "Put a saved overlay up on the Overlays layer of one display or every following display.", [overlayID, anyOutput],
                          result: CommandField.structure([CommandField("output_ids", "array", "Displays showing it.", items: ["type": "string"])])) { state, args in
            let overlay = state.session.showSetup.overlays[try state.session.overlayIndex(args.string("overlay_id"))]
            let indices = try state.session.targetOutputs(args.optionalString("output_id"))
            try state.session.showOverlay(overlay, on: indices)
            return ["output_ids": indices.map { state.session.outputs[$0].id }]
        },
        CommandDefinition("hide_overlay", "Take an overlay down. Omit overlay_id to take down every saved overlay.", [CommandField("overlay_id", "string", "Overlay to take down.", required: false),
                          CommandField("output_id", "string", "One display. Omit for every display.", required: false)], result: PresentationCommands.ack) { state, args in
            let indices = args.optionalString("output_id").map { [try? state.session.outputIndex($0)].compactMap { $0 } } ?? Array(state.session.outputs.indices)
            state.session.hideOverlay(args.optionalString("overlay_id"), on: indices)
            return ["ok": true]
        },
        CommandDefinition("toggle_overlay", "Show an overlay where it is down, or take it down where it is up.", [overlayID, anyOutput],
                          result: CommandField.structure([CommandField("showing", "boolean", "The overlay is up after the toggle.")])) { state, args in
            let overlay = state.session.showSetup.overlays[try state.session.overlayIndex(args.string("overlay_id"))]
            let indices = try state.session.targetOutputs(args.optionalString("output_id"))
            let up = indices.contains { state.session.outputs[$0].channels?.overlays?.contains { $0.overlayID == overlay.id } == true }
            if up { state.session.hideOverlay(overlay.id, on: indices) } else { try state.session.showOverlay(overlay, on: indices) }
            return ["showing": !up]
        }
    ]

    static let logoCommands: [CommandDefinition] = [
        CommandDefinition("show_text_slide", "Show words as a slide on chosen displays without adding them to the service, such as the slide ProPresenter has live. Each display styles them with its own Look and theme.",
                          [CommandField("text", "string", "The words."), CommandField("output_ids", "array", "Displays. Omit for every display following the service.", required: false, items: ["type": "string"]),
                           CommandField("title", "string", "What the words come from, shown to the operator.", required: false)],
                          result: CommandField.structure([CommandField("output_ids", "array", "Displays showing it.", items: ["type": "string"])])) { state, args in
            let text = args.string("text").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 4000 else { throw StudioError("Give 1 to 4,000 characters.") }
            let indices = try (args.strings("output_ids").map { try $0.map(state.session.outputIndex) }) ?? state.session.followingOutputIndices()
            let words = SlideObject(id: "text-slide", text: text, fontSize: 72, width: 0.87, weight: .semibold)
            let slide = StudioSlide(id: "text-slide-" + String(text.hashValue), label: args.string("title", default: "Text"), theme: .ink, objects: [words], triggersTheme: false)
            let cue = LiveCue(itemID: "text-slide", itemTitle: args.string("title", default: "Text"), slide: slide, backgroundOnly: false, itemKind: .song)
            for index in indices { state.session.outputs[index].take(cue) }
            return ["output_ids": indices.map { state.session.outputs[$0].id }]
        },
        CommandDefinition("clear_service_layers", "Clear chosen layers on every display following the service, or on one display, such as clearing the slide and messages together. Clearing every layer also takes down test patterns.",
                          [CommandField("channels", "array", "Layers to clear.", items: ["type": "string", "enum": LiveChannel.allCases.map(\.rawValue)]), anyOutput],
                          result: CommandField.structure([CommandField("output_ids", "array", "Displays cleared.", items: ["type": "string"])])) { state, args in
            let channels = (args.strings("channels") ?? []).compactMap(LiveChannel.init(rawValue:))
            guard !channels.isEmpty else { throw StudioError("Choose at least one layer.") }
            let indices = try state.session.targetOutputs(args.optionalString("output_id"))
            for index in indices {
                for channel in channels { state.session.outputs[index].clear(channel) }
                if channels.count == LiveChannel.allCases.count {
                    state.session.outputs[index].live = nil
                    state.session.live.testPatterns[state.session.outputs[index].id] = nil
                }
            }
            return ["output_ids": indices.map { state.session.outputs[$0].id }]
        },
        CommandDefinition("clear_every_display", "Clear every display at once, including displays that do not follow the service: all layers (Clear All, F1), or only the layers given, such as just the slides (F2) or just the messages (F5).",
                          [CommandField("channels", "array", "Layers to clear. Leave out to clear everything.", required: false, items: ["type": "string", "enum": LiveChannel.allCases.map(\.rawValue)])],
                          result: CommandField.structure([CommandField("output_ids", "array", "Displays cleared.", items: ["type": "string"])])) { state, args in
            let channels = (args.strings("channels") ?? []).compactMap(LiveChannel.init(rawValue:))
            for index in state.session.outputs.indices {
                if channels.isEmpty {
                    state.session.outputs[index].live = nil
                    state.session.outputs[index].channels = nil
                    state.session.outputs[index].announcementPlayback = nil
                    state.session.live.testPatterns[state.session.outputs[index].id] = nil
                } else {
                    for channel in channels { state.session.outputs[index].clear(channel) }
                }
            }
            return ["output_ids": state.session.outputs.map(\.id)]
        },
        CommandDefinition("get_logo", "Read the church logo used by Clear to logo. With none chosen, the Screens app icon is used.", [],
                          result: CommandField.structure([CommandField("media_id", "string", "Logo picture.", required: false), CommandField("name", "string", "File name.", required: false),
                                                          CommandField("is_default", "boolean", "No logo is chosen, so the Screens app icon is used.")]), readOnly: true) { state, _ in
            if let logo = state.session.showSetup.logo { return ["media_id": logo.id, "name": logo.name, "is_default": false] }
            guard let icon = ShowSetup.defaultLogo else { return ["is_default": true] }
            return ["media_id": icon.id, "name": icon.name, "is_default": true]
        },
        CommandDefinition("set_logo", "Choose the church logo from the service media. Clear to logo shows it on the Media layer after clearing everything else. An empty media_id goes back to the Screens app icon.",
                          [CommandField("media_id", "string", "Photo or video from list_media, or empty to remove.")],
                          result: PresentationCommands.ack, draftEdit: true) { state, args in
            let id = args.string("media_id")
            if id.isEmpty { state.session.showSetup.logo = nil; return ["ok": true] }
            guard let asset = state.session.service.media.first(where: { $0.id == id }) else { throw StudioError("Choose a photo or video from this service's media.") }
            state.session.showSetup.logo = asset
            return ["ok": true]
        },
        CommandDefinition("clear_to_logo", "Clear every layer, including audio, and show the church logo on the Media layer.", [anyOutput],
                          result: CommandField.structure([CommandField("output_ids", "array", "Displays cleared to the logo.", items: ["type": "string"])])) { state, args in
            guard let logo = state.session.showSetup.logo ?? ShowSetup.defaultLogo else { throw StudioError("Choose a logo first with set_logo.") }
            let indices = try state.session.targetOutputs(args.optionalString("output_id"))
            let slide = StudioSlide(label: logo.name, theme: .ink, objects: [], backgroundMediaID: logo.id)
            let cue = LiveCue(itemID: "logo", itemTitle: "Logo", slide: slide, backgroundOnly: true, backgroundMedia: logo)
            for index in indices {
                for channel in LiveChannel.allCases { state.session.outputs[index].clear(channel) }
                state.session.outputs[index].live = nil
                state.session.outputs[index].channels?.overlays = nil
                state.session.outputs[index].playMedia(cue, sourceSlideID: nil)
            }
            return ["output_ids": indices.map { state.session.outputs[$0].id }]
        }
    ]
}

/// Ready-made overlay designs, so a new overlay looks finished before anyone edits it.
enum OverlayStarters {
    /// The starting designs a new overlay can begin from, in the order the New overlay choices list them.
    static let styles = ["blank", "banner", "corner", "fullscreen"]

    static func layout(_ style: String, text: String) -> PresentationTheme {
        let id = UUID().uuidString
        func label(_ words: String, x: Double, y: Double, size: Double, width: Double, align: SlideTextAlignment = .left, weight: SlideFontWeight = .semibold) -> SlideObject {
            var object = SlideObject(id: id + "-text-" + String(Int(y * 1000)), text: words, x: x, y: y, fontSize: size, width: width, height: size / 1080 * 1.6, alignment: align, weight: weight)
            object.animation = .rise
            return object
        }
        switch style {
        case "blank":
            return PresentationTheme(id: id, name: "Blank", elements: [])
        case "corner":
            var card = SlideObject(id: id + "-card", text: "", x: 0.86, y: 0.1, z: -1, color: "#101418", kind: .rectangle, width: 0.22, height: 0.1, opacity: 0.86)
            card.style = ObjectStyle(["corner_radius": .number(18)])
            card.animation = .fade
            return PresentationTheme(id: id, name: "Corner", elements: [card, label(text, x: 0.86, y: 0.1, size: 34, width: 0.2, align: .center)])
        case "fullscreen":
            var wash = SlideObject(id: id + "-wash", text: "", x: 0.5, y: 0.5, z: -1, color: "#05070A", kind: .rectangle, width: 1, height: 1, opacity: 0.72)
            wash.animation = .fade
            return PresentationTheme(id: id, name: "Title card", elements: [wash, label(text, x: 0.5, y: 0.5, size: 110, width: 0.85, align: .center, weight: .bold)])
        default:
            var band = SlideObject(id: id + "-band", text: "", x: 0.33, y: 0.84, z: -1, color: "#0D1117", kind: .rectangle, width: 0.6, height: 0.11, opacity: 0.9)
            band.style = ObjectStyle(["corner_radius": .number(14)])
            band.animation = .slide
            var accent = SlideObject(id: id + "-accent", text: "", x: 0.035, y: 0.84, z: 0, color: "#0A84FF", kind: .rectangle, width: 0.01, height: 0.08)
            accent.animation = .slide
            return PresentationTheme(id: id, name: "Banner", elements: [band, accent, label(text, x: 0.345, y: 0.84, size: 46, width: 0.56)])
        }
    }
}
