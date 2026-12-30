import SwiftUI

struct DisplayPanel: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var router = OutputRouter.shared
    @ObservedObject private var broadcast = BroadcastCoordinator.shared
    @ObservedObject private var other = OtherMac.shared
    @ObservedObject private var panel = DisplayPanelWindow.shared
    let run: DeskRun
    let show: ShowDeskSheet
    let prepare: (StudioOutput, LiveChannel) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                HStack(spacing: 7) {
                    Text("Display").font(Desk.font(size: 14, weight: .semibold)).lineLimit(1).fixedSize()
                    // The attach button takes the count's room in a window of its own.
                    if !panel.detached {
                        Text("\(store.outputs.count)")
                            .font(Desk.font(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(Desk.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(.white.opacity(0.08), in: Capsule())
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 26)
                .overlay { DisplayPanelHandle() }
                .help(panel.detached ? "Drag this window back to the right side of the main window to attach it." : "Drag to put the Display panel in its own window.")
                if panel.detached {
                    Button { run("attach_display_panel", [:]) } label: { Image(systemName: "sidebar.trailing") }
                        .buttonStyle(DeskIconButton(size: 26)).deskIcon("Attach to the main window").accessibilityIdentifier("attach-display-panel")
                }
                Button { run("open_workspace_view", ["view": "looks"]) } label: {
                    Label("Looks", systemImage: "rectangle.3.group")
                        .font(Desk.font(size: 11.5, weight: .semibold)).foregroundStyle(Desk.accent)
                        .fixedSize().padding(.horizontal, 7).frame(height: 26)
                }
                .buttonStyle(DeskRowButton(radius: 7))
                .accessibilityLabel("Configure display Looks")
                .accessibilityIdentifier("display-looks")
                Button { run("new_display", [:]) } label: { Image(systemName: "plus") }
                    .buttonStyle(DeskIconButton(size: 26)).deskIcon("Add display")
            }.padding(.leading, 14).padding(.trailing, 8).padding(.top, 10).padding(.bottom, 6)
            MacStrips(run: run)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(store.outputs.enumerated()), id: \.element.id) { index, output in
                        outputCard(output, index: index + 1)
                    }
                }.padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 10)
            }
            // Where slide clicks and the transport send, pinned under the display cards as the Service panel
            // pins Add service item.
            DeskRule().padding(.horizontal, 12)
            // The microphones are at the Mac they are connected to.
            if other.mac == nil, DirectorSetup.isOnScreen { DirectorStrip(store: store, run: run); DeskRule().padding(.horizontal, 12) }
            foot
        }

    }

    /// Send to, then Ask AI when it is out of the toolbar, then the Audience button. A narrow panel keeps all of them by
    /// showing buttons as icons, and then puts the buttons on a row of their own.
    @ViewBuilder private var foot: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { sendTo; Spacer(minLength: 0); footButtons(icons: false) }.frame(height: 32)
            HStack(spacing: 2) { sendTo; Spacer(minLength: 0); footButtons(icons: true) }.frame(height: 32)
            VStack(spacing: 2) {
                sendTo.frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                HStack(spacing: 6) { footButtons(icons: false); Spacer(minLength: 0) }.padding(.leading, -8)
            }
        }
        .padding(.leading, 15).padding(.trailing, 4).padding(6)
    }

    private var sendTo: some View { PlaybackScopePicker(store: store, nameWidth: .infinity, run: run) }

    @ViewBuilder private func footButtons(icons: Bool) -> some View {
        FootAskAIButton(store: store, icon: icons, run: run)
        // Screens are opened at the Mac they are connected to.
        if other.mac == nil { AudienceButton(store: store, icon: icons, run: run) }
    }

    /// Everything about one display, from its card: send to it, then what it shows (its Look, or a stage screen's
    /// layout) and its settings, so the operator can start from the display they are looking at.
    @ViewBuilder private func displayMenu(_ output: StudioOutput) -> some View {
        if let slide = store.selectedSlide {
            Button("Send selected slide to this display") { run("show_slide", ["slide_id": slide.id, "output_id": output.id]) }
            Button("Play selected slide’s media") {
                run("show_output_slide_channel", ["slide_id": slide.id, "output_id": output.id, "channel": "media"])
            }.disabled(!slide.hasAssignedMedia)
        }
        Menu("Prepare content…") {
            ForEach(LiveChannel.allCases) { channel in
                Button { prepare(output, channel) } label: { Label(channel.title, systemImage: channel.symbol) }
            }
        }
        Divider()
        if output.isStageScreen {
            Menu {
                ForEach(store.session.stageLayouts) { layout in
                    MenuCheckChoice(title: layout.name, checked: layout.id == output.look?.stageLayoutID) {
                        run("set_output_stage_layout", ["output_id": output.id, "layout_id": layout.id])
                    }
                }
                if !store.session.stageLayouts.isEmpty { Divider() }
                Button { run("open_stage_designer", output.look?.stageLayoutID.map { ["layout_id": $0] } ?? [:]) } label: {
                    MenuPictureLabel("Open stage designer…", systemImage: "paintbrush.pointed")
                }
            } label: { MenuPictureLabel("Stage layout", systemImage: "person.wave.2") }
        } else {
            Button { run("open_workspace_view", ["view": "looks", "look_output_id": output.id]) } label: {
                MenuPictureLabel("Look…", systemImage: "rectangle.3.group")
            }.accessibilityIdentifier("output-look-" + output.id)
        }
        Button { run("open_workspace_view", ["view": "displays"]) } label: {
            MenuPictureLabel("Display settings…", systemImage: "gearshape")
        }
        // While another Mac is run its sound isn't here to show.
        if other.mac == nil { DisplayMetersMenu(run: run) }
        Divider()
        Button("Rename display…") { run("open_workspace_form", ["form": "rename_output", "output_id": output.id]) }
        Button("Remove display", role: .destructive) { run("request_operator_removal", ["kind": "display", "target_id": output.id]) }
            .disabled(store.ownOutputs.count <= 1)
    }

    private func outputCard(_ output: StudioOutput, index: Int) -> some View {
        let isSelected = store.selectedOutput?.id == output.id
        let route = other.route(output.id)
        let status = OutputCardStatus(output: output, route: route, broadcastOutputID: other.onAirOutputID)
        let onAir = status == .live
        let cueColor = onAir ? Desk.live : status == .clear ? Desk.quiet : Desk.accent
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Button { run("select_output", ["output_id": output.id]) } label: {
                    HStack(spacing: 7) {
                        Text("\(index)").font(Desk.font(size: 10.5, weight: .bold)).monospacedDigit()
                            .foregroundStyle(isSelected ? Desk.onAccent : Desk.secondary)
                            .frame(width: 18, height: 18)
                            .background(isSelected ? Desk.accent : .white.opacity(0.09), in: Desk.rounded(5.5))
                            .operatorFeedback(for: isSelected)
                        Text(output.name).font(Desk.font(size: 12.5, weight: .semibold)).lineLimit(1)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).deskIcon("Target \(output.name)")
                    .accessibilityIdentifier("target-output-" + output.id)
                Spacer(minLength: 2)
                if output.liveSlideWasEdited(in: store.service) {
                    // Edited since it went live, here or on another computer. The audience sees the edit at the next cue.
                    DeskPill(text: "Updated", color: Desk.secondary).help("This slide changed after it went live. Take it again to show the change.")
                }
                DeskPill(text: status.rawValue, color: cueColor, filled: onAir, label: Desk.label(on: .live))
                    .operatorFeedback(for: status)
            }
            ZStack {
                Color.black.aspectRatio(16.0 / 9, contentMode: .fit)
                    .overlay {
                        OutputSurface(output: output)
                        if !output.hasContent && output.channels?.clearingMedia == nil {
                            VStack(spacing: 6) {
                                Image(systemName: "display").font(Desk.font(size: 17, weight: .light))
                                Text("Output clear").font(Desk.font(size: 10, weight: .medium))
                            }.foregroundStyle(Desk.quiet.opacity(0.7))
                        }
                    }
                    // The sound is the same for every display, so only the selected one has the meters.
                    .overlay { if isSelected { DisplayMeterOverlay() } }
            }
            .accessibilityLabel(output.hasContent ? output.contentSummary : "Output clear")
            .deskPreviewFrame(ring: onAir ? Desk.live : nil, emphasized: onAir)
            // The picture selects its display, as its name does.
            .contentShape(Rectangle())
            .onTapGesture { run("select_output", ["output_id": output.id]) }
            .contextMenu { displayMenu(output) }
            HStack(spacing: 2) {
                Menu {
                    displayMenu(output)
                } label: {
                    // A Mac pull-down draws its label in the tint color, so it sets none of its own.
                    Text(output.contentSummary)
                        .font(Desk.font(size: 11, weight: .medium)).lineLimit(1)
                }.macMenuStyle().fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("output-content-" + output.id)
                Spacer(minLength: 0)
                Button {
                    if let slide = store.selectedSlide { run("show_slide", ["slide_id": slide.id, "output_id": output.id]) }
                } label: {
                    Image(systemName: "paperplane")
                }
                .buttonStyle(DeskIconButton(size: 24)).disabled(store.selectedSlide == nil)
                .deskIcon("Send selected slide to " + output.name + " only")
                .accessibilityIdentifier("direct-slide-" + output.id)
                if output.hasContent {
                    Button { run("clear_output", ["output_id": output.id]) } label: {
                        Image(systemName: "rectangle.slash")
                    }.buttonStyle(DeskIconButton(size: 24, tint: Desk.live)).deskIcon("Clear \(output.name)")
                }
                // Screens are opened at the Mac they are connected to.
                if other.mac == nil, output.id != store.standInOutputID {
                    OutputWindowButton(outputID: output.id, store: store)
                        .controlSize(.small)
                }
            }
            if let label = other.routeLabel(output.id) {
                Label(label, systemImage: route == "preview" ? "macwindow" : "cable.connector")
                    .font(Desk.font(size: 10)).foregroundStyle(Desk.quiet).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if route == nil || route == "preview", let note = MacDisplays.shared.note(for: output) {
                Button { run("open_workspace_view", ["view": "displays"]) } label: {
                    Label(note.text, systemImage: "display")
                        .font(Desk.font(size: 10)).foregroundStyle(note.needsScreen ? Desk.accent : Desk.quiet).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!note.needsScreen)
                .help(note.needsScreen ? "Choose its Mac and screen in Settings › Displays." : "")
            }
        }
        .padding(9)
        .background(isSelected ? Desk.selected.opacity(0.55) : .white.opacity(0.04), in: Desk.cardShape)
        .overlay {
            Desk.cardShape.strokeBorder(isSelected ? Desk.accent.opacity(0.55) : Desk.edge.opacity(0.6), lineWidth: 1)
                .operatorFeedback(for: isSelected).allowsHitTesting(false)
        }
    }

}

/// Puts the audience displays on their screens, or takes them off, in one click. Green while on and red while off, as
/// Jerry chose, like the Macs in the menu at the top of this panel.
private struct AudienceButton: View {
    @ObservedObject var store: StudioStore
    let icon: Bool
    let run: DeskRun
    @ObservedObject private var router = OutputRouter.shared

    var body: some View {
        let on = !AudienceSwitch.shared.showing(store, router).isEmpty
        Button { run("set_audience_screens", ["on": !on]) } label: {
            HStack(spacing: 5) {
                Image(systemName: "power").font(Desk.font(size: 11, weight: .bold)).foregroundStyle(on ? Desk.next : Desk.live)
                if !icon { Text("Audience").font(Desk.font(size: 12, weight: .medium)).foregroundStyle(Desk.primary).lineLimit(1) }
            }
            .fixedSize().padding(.horizontal, 8).frame(height: 26)
        }
        .buttonStyle(DeskRowButton(radius: 7))
        .help(on ? "The audience screens are on. Click to turn them off." : "The audience screens are off. Click to turn them on.")
        .accessibilityLabel("Audience screens").accessibilityValue(on ? "On" : "Off").accessibilityIdentifier("audience-screens")
    }
}

/// Ask AI at the foot of the Display panel, shown only while it is out of the toolbar, so it keeps one home. It opens
/// the chat app exactly as the toolbar button does. Command-drag it onto the toolbar, or choose Move to toolbar from its
/// right-click menu, to put it back.
private struct FootAskAIButton: View {
    let store: StudioStore
    let icon: Bool
    let run: DeskRun
    @ObservedObject private var presence = ToolbarPresence.shared
    @ObservedObject private var chat = ChatAppSettings.shared

    var body: some View {
        if !presence.askAIInToolbar {
            Button { chat.launchFromToolbar(store: store) } label: {
                Group { if icon { label.labelStyle(.iconOnly) } else { label } }.padding(.horizontal, 8).frame(height: 26)
            }
                .buttonStyle(DeskRowButton(radius: 7)).fixedSize()
                #if os(macOS)
                .overlay {
                    ToolbarDragSource(picture: dragPicture) { position in
                        run("add_toolbar_button", ["item": "ask_ai", "position": position])
                    }
                }
                #endif
                .contextMenu {
                    Button { run("add_toolbar_button", ["item": "ask_ai"]) } label: {
                        MenuPictureLabel("Move to toolbar", systemImage: "menubar.arrow.up.rectangle")
                    }
                }
                .help(chat.toolbarHelp).accessibilityIdentifier("workspace-chat")
        }
    }

    private var label: some View {
        Label(ChatAppSettings.toolbarTitle, systemImage: "sparkles")
            .font(Desk.font(size: 12, weight: .medium)).foregroundStyle(Desk.primary).lineLimit(1)
    }

    #if os(macOS)
    /// What follows the pointer while the button is dragged: the button as a pill, as toolbar buttons look.
    @MainActor private func dragPicture() -> NSImage? {
        let pill = label.padding(.horizontal, 12).frame(height: 30)
            .background(Capsule().fill(Desk.header))
            .overlay(Capsule().strokeBorder(Desk.edge))
        let renderer = ImageRenderer(content: pill)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        return renderer.nsImage
    }
    #endif
}
