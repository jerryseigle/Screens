import Foundation
@testable import Screens

/// Run against the macOS debug module. Uses an in-memory service and a private broadcast preset.
@main
struct WorkspaceCommandChecks {
    @MainActor static func main() throws {
        let store = StudioStore(storageURL: nil)
        var currentLayout: WorkspaceLayout?
        DeskNavigation.shared.register(in: store, currentLayout: { currentLayout })
        let suite = "screens-workspace-fixture-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        PlaybackButtonSettings(defaults: defaults).register(in: store)
        let transitionSettings = TransitionSettings(defaults: defaults)
        transitionSettings.register(in: store)
        TransitionWorkspace(settings: transitionSettings).register(in: store)
        let broadcast = BroadcastCoordinator(defaults: defaults)
        broadcast.register(in: store)
        EditorCanvasOptions.shared.register(in: store)
        PenTool.shared.register(in: store)
        ThemeSelection.shared.register(in: store)
        SettingsWindowState.shared.register(in: store)
        ScreenChoices.shared.register(in: store)
        let catalog = Dictionary(uniqueKeysWithValues: store.tools.map { ($0["name"] as! String, $0) })
        @discardableResult
        func checked(_ name: String, _ args: JSONRecord = [:]) throws -> JSONRecord {
            let schema = catalog[name]!["outputSchema"] as! JSONRecord
            let result = try store.perform(name, args)
            try CommandValidation.validate(result, schema: schema, key: name)
            return result
        }
        func expectError(_ name: String, _ args: JSONRecord) {
            do { try checked(name, args); fatalError("Expected rejection from " + name) } catch {}
        }

        let beforeClock = OperatorClock.text(at: .now)
        let clock = try checked("get_workspace_view")["clock"] as? String
        precondition(clock == beforeClock || clock == OperatorClock.text(at: .now))
        currentLayout = .wide
        let wide = try checked("get_workspace_view")
        precondition(wide["visible_panels"] as? [String] == ["service", "slides", "displays"])
        currentLayout = .compact
        let compact = try checked("set_workspace_panel", ["panel": "service"])
        precondition(compact["visible_panels"] as? [String] == ["service"])
        currentLayout = .medium
        let medium = try checked("get_workspace_view")
        precondition(medium["visible_panels"] as? [String] == ["service", "slides"])
        currentLayout = .wide

        try checked("open_service_form", ["form": "new_service"])
        try checked("set_operator_form_draft", ["location": "sidebar", "title": "Fixture"])
        let form = try checked("get_operator_form_draft", ["location": "sidebar"])
        precondition(form["title"] as? String == "Fixture" && store.service.title != "Fixture")
        try checked("set_service_sidebar", ["tab": "library", "scope": "presentations", "query": "Grace"])
        expectError("get_operator_form_draft", ["location": "sidebar"])
        let rows = try checked("get_service_browser")["rows"] as! [JSONRecord]
        precondition(!rows.isEmpty && rows.allSatisfy { ($0["title"] as? String)?.localizedCaseInsensitiveContains("Grace") == true })
        try checked("set_workspace_panel", ["panel": "displays"])
        precondition(DeskNavigation.shared.page == .displays)
        try checked("open_workspace_form", ["form": "rename_output", "output_id": "main"])
        precondition(ScreenChoices.shared.displaysPage.renamingOutputID == "main")
        try checked("set_displays_page", ["name": "Fixture display"])
        let displaysPage = try checked("get_screen_choices")["displays_page"] as? JSONRecord
        precondition(displaysPage?["name"] as? String == "Fixture display")
        try checked("rename_output", ["output_id": "main", "name": ScreenChoices.shared.displaysPage.name])
        try checked("set_displays_page", ["renaming_output_id": ""])
        precondition(ScreenChoices.shared.displaysPage.renamingOutputID == nil)
        precondition(store.outputs.first(where: { $0.id == "main" })?.name == "Fixture display")
        let originalCanvas = try checked("get_editor_canvas")
        try checkOffscreenTextResize()
        let canvas = try checked("set_editor_canvas", ["show_grid": true, "snap": true, "grid_size": 120])
        precondition(canvas["show_grid"] as? Bool == true && canvas["grid_size"] as? Double == 120)
        precondition(EditorCanvasOptions.shared.snapped(0.503, along: 1920) == 0.5 && EditorCanvasOptions.shared.snapped(0.124, along: 1920) == 0.125)
        let draggedSlide = store.selectedSlide!, draggedObject = draggedSlide.objects[0]
        let snapped = try checked("drag_editor_object", ["slide_id": draggedSlide.id, "object_id": draggedObject.id,
                                                          "dx": 0.124 - draggedObject.x, "dy": 0.503 - draggedObject.y])
        precondition(snapped["x"] as? Double == 0.125 && store.selectedSlide!.objects[0].y == 0.5)
        try checked("undo")
        let dragLayout = store.presentationThemes[0], dragSlot = dragLayout.elements[0]
        let snappedLayout = try checked("drag_editor_object", ["theme_id": dragLayout.id, "object_id": dragSlot.id,
                                                                "dx": 0.124 - dragSlot.x, "dy": 0])
        precondition(snappedLayout["x"] as? Double == 0.125 && store.presentationThemes[0].elements[0].x == 0.125)
        try checked("edit_theme_element", ["theme_id": dragLayout.id, "element_id": dragSlot.id, "x": dragSlot.x, "y": dragSlot.y])
        expectError("drag_editor_object", ["slide_id": draggedSlide.id, "theme_id": dragLayout.id, "object_id": draggedObject.id, "dx": 0, "dy": 0])
        expectError("set_editor_canvas", ["grid_size": 2])
        let guideSettings = try checked("set_editor_canvas", ["show_guides": true, "center_guides": false, "edge_guides": true, "snap": false])
        let guideOptions = EditorCanvasOptions.shared.guideOptions()
        precondition(guideSettings["center_guides"] as? Bool == false && guideSettings["edge_guides"] as? Bool == true
                     && !guideOptions.centers && guideOptions.edges && guideOptions.spacing == EditorCanvasOptions.shared.spacingGuides)
        try checked("set_editor_canvas", ["center_guides": true])

        // Placed guides, the pen tool and the stacking order go through the shared commands.
        let guideItem = store.selectedItem!.id
        let placedGuide = try checked("add_canvas_guide", ["item_id": guideItem, "orientation": "vertical", "position": 400])["guide_id"] as! String
        let listedGuides = try checked("list_canvas_guides", ["item_id": guideItem])["guides"] as? [JSONRecord]
        precondition(listedGuides?.count == 1)
        expectError("add_canvas_guide", ["item_id": guideItem, "orientation": "horizontal", "position": 1200])
        try checked("remove_canvas_guide", ["item_id": guideItem, "guide_id": placedGuide])
        try checked("set_pen_tool", ["active": true])
        try checked("add_pen_point", ["x": 0.1, "y": 0.1])
        try checked("add_pen_point", ["x": 0.3, "y": 0.1, "out_x": 0.35, "out_y": 0.2])
        try checked("add_pen_point", ["x": 0.2, "y": 0.3])
        let drawnPath = try checked("finish_pen_path", ["closed": true])["object_id"] as! String
        precondition(store.selectedSlide!.objects.first { $0.id == drawnPath }?.pathPoints?.count == 3)
        try checked("arrange_editor_object", ["slide_id": draggedSlide.id, "object_id": drawnPath, "order": "back"])
        precondition(store.selectedSlide!.objects.min { $0.z < $1.z }?.id == drawnPath)
        try checked("delete_slide_object", ["object_id": drawnPath])

        // Media still in use is kept unless its uses are cleared too.
        let pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
        let pixelID = try checked("import_media", ["name": "Pixel", "mime_type": "image/png", "data": pixel])["media_id"] as! String
        let pictured = try checked("insert_slide_object", ["slide_id": draggedSlide.id, "kind": "image", "media_id": pixelID])["object_id"] as! String
        let pixelUses = try checked("get_media_uses", ["media_id": pixelID])
        precondition(pixelUses["objects"] as? Int == 1)
        expectError("remove_media", ["media_id": pixelID])
        try checked("remove_media", ["media_id": pixelID, "clear_uses": true])
        precondition(!store.service.media.contains { $0.id == pixelID } && !store.selectedSlide!.objects.contains { $0.id == pictured })

        // The theme inspector, group selection, and arrangement all refer to the active layout.
        let arranged = store.presentationThemes.first { $0.elements.count >= 2 }!
        let pair = Array(arranged.elements.prefix(2).map(\.id))
        let chosen = try checked("set_theme_editor_selection", ["theme_id": arranged.id, "element_ids": pair, "primary_element_id": pair[1]])
        precondition((chosen["element_ids"] as? [String])?.count == 2 && store.selectedThemeElement?.id == pair[1])
        try checked("arrange_theme_elements", ["theme_id": arranged.id, "element_ids": pair, "mode": "align_left"])
        let lefts = store.selectedPresentationTheme!.elements.prefix(2).map { $0.x - $0.boxWidth / 2 }
        precondition(abs(lefts[0] - lefts[1]) < 1e-9)
        try checked("undo")
        precondition(store.selectedPresentationTheme == arranged)
        let cleared = try checked("set_theme_editor_selection", ["theme_id": arranged.id, "element_ids": [String]()])
        precondition(cleared["primary_element_id"] == nil && store.selectedThemeElement == nil)
        let otherLayoutID = store.presentationThemes.first { $0.id != arranged.id }!.id
        try checked("select_presentation_theme", ["theme_id": otherLayoutID])
        let otherSelection = try checked("get_theme_editor_selection")
        precondition(otherSelection["theme_id"] as? String == otherLayoutID && otherSelection["element_ids"] as? [String] == [])

        // A handle resize keeps the opposite side, on slides and layouts, and reports the guides it reached.
        let box = try checked("insert_slide_object", ["slide_id": draggedSlide.id, "kind": "rectangle", "x": 0.3, "y": 0.4, "width": 0.2, "height": 0.2])["object_id"] as! String
        let widened = try checked("resize_editor_object", ["slide_id": draggedSlide.id, "object_id": box, "handle": "right", "dx": 0.05, "dy": 0.3, "snap": false])
        let resizedBox = store.selectedSlide!.objects.first { $0.id == box }!
        precondition(abs(resizedBox.boxWidth - 0.25) < 1e-9 && abs((resizedBox.x - resizedBox.boxWidth / 2) - 0.2) < 1e-9 && resizedBox.boxHeight == 0.2)
        precondition(widened["width"] as? Double == resizedBox.boxWidth && (widened["guides"] as? [JSONRecord])?.isEmpty == true)
        try checked("resize_editor_object", ["slide_id": draggedSlide.id, "object_id": box, "handle": "top_left", "dx": -0.05, "dy": 0, "keep_proportions": true, "snap": false])
        let grown = store.selectedSlide!.objects.first { $0.id == box }!
        precondition(abs((grown.x + grown.boxWidth / 2) - 0.45) < 1e-9 && abs((grown.y + grown.boxHeight / 2) - 0.5) < 1e-9
                      && abs(grown.boxWidth * 1920 / (grown.boxHeight * 1080) - 0.25 * 1920 / (0.2 * 1080)) < 1e-6)
        // The left edge snaps to the slide's center line when it comes within reach.
        let toCenter = try checked("resize_editor_object", ["slide_id": draggedSlide.id, "object_id": box, "handle": "right",
                                                            "dx": 0.5 - (grown.x + grown.boxWidth / 2) - 0.004, "dy": 0])
        let centeredEdge = store.selectedSlide!.objects.first { $0.id == box }!
        precondition(abs((centeredEdge.x + centeredEdge.boxWidth / 2) - 0.5) < 1e-9)
        precondition((toCenter["guides"] as! [JSONRecord]).contains { $0["orientation"] as? String == "vertical" && $0["slide"] as? Bool == true })
        try checked("edit_slide_object", ["object_id": box, "locked": true])
        expectError("resize_editor_object", ["slide_id": draggedSlide.id, "object_id": box, "handle": "left", "dx": 0.1, "dy": 0])
        expectError("resize_editor_object", ["slide_id": draggedSlide.id, "object_id": box, "handle": "middle", "dx": 0.1, "dy": 0])
        try checked("delete_slide_object", ["object_id": box])
        let band = store.presentationThemes.first { $0.id == "theme-lower-third" }!.elements.first { $0.id == "lower-third-band" }!
        try checked("resize_editor_object", ["theme_id": "theme-lower-third", "object_id": band.id, "handle": "top", "dx": 0, "dy": -0.04, "snap": false])
        let taller = store.presentationThemes.first { $0.id == "theme-lower-third" }!.elements.first { $0.id == band.id }!
        precondition(abs(taller.boxHeight - 0.28) < 1e-9 && abs((taller.y + taller.boxHeight / 2) - (band.y + band.boxHeight / 2)) < 1e-9)
        try checked("edit_theme_element", ["theme_id": "theme-lower-third", "element_id": band.id, "x": band.x, "y": band.y, "width": band.boxWidth, "height": band.boxHeight])
        let freeDrag = try checked("drag_editor_object", ["slide_id": draggedSlide.id, "object_id": draggedObject.id, "dx": 0.001, "dy": 0, "snap": false])
        precondition(abs((freeDrag["x"] as! Double) - (draggedObject.x + 0.001)) < 1e-9 && (freeDrag["guides"] as? [JSONRecord])?.isEmpty == true)
        try checked("undo")
        try checked("set_editor_canvas", originalCanvas)
        let layout = store.presentationThemes.first { $0.id == "theme-lower-third" }!
        let beforeApply = store.selectedItem!
        let beforeOutputs = store.outputs
        let selected = store.selectedSlide!
        expectError("apply_theme_browser_layout", ["theme_id": layout.id])
        let browser = try checked("show_theme_browser", ["visible": true, "gallery_id": PresentationThemeGallery.defaultID, "scope": "presentation"])
        precondition(browser["theme_browser_open"] as? Bool == true && browser["theme_browser_scope"] as? String == "presentation"
                     && browser["theme_browser_gallery_id"] as? String == PresentationThemeGallery.defaultID)
        precondition(browser["theme_browser_target_id"] as? String == beforeApply.id && browser["theme_browser_status"] as? String == beforeApply.title)
        let appliedSlide = try checked("apply_theme_browser_layout", ["theme_id": layout.id, "scope": "slide"])
        precondition(appliedSlide["theme_browser_scope"] as? String == "presentation" && appliedSlide["theme_browser_status"] as? String == "Applied " + layout.name)
        precondition(store.selectedSlide != selected && store.selectedItem!.slides.filter { $0.id != selected.id } == beforeApply.slides.filter { $0.id != selected.id })
        try checked("apply_theme_browser_layout", ["theme_id": layout.id])
        precondition(store.selectedItem!.slides.last != beforeApply.slides.last && store.outputs == beforeOutputs)
        let scoped = try checked("show_theme_browser", ["visible": true, "scope": "slide"])
        precondition(scoped["theme_browser_target_id"] as? String == selected.id && scoped["theme_browser_status"] as? String == selected.label)
        expectError("show_theme_browser", ["visible": true, "gallery_id": "missing-gallery"])
        let galleries = try checked("show_theme_browser", ["visible": true, "gallery_id": ""])
        precondition(galleries["theme_browser_gallery_id"] == nil)
        let editor = try checked("open_workspace_view", ["view": "themes"])
        precondition(editor["theme_browser_open"] as? Bool == false && store.editedThemeGalleryID == PresentationThemeGallery.defaultID)
        // The Display panel steps aside in the editors unless the operator keeps it.
        let keepsDisplays = DeskNavigation.shared.editorDisplaysVisible
        precondition(editor["visible_panels"] as? [String] == (keepsDisplays ? ["slides", "displays"] : ["slides"]) && editor["theme_browser_status"] == nil)
        let withDisplays = try checked("set_editor_display_panel", ["visible": true])
        precondition(withDisplays["visible_panels"] as? [String] == ["slides", "displays"] && withDisplays["editor_display_panel_visible"] as? Bool == true)
        try checked("set_editor_display_panel", ["visible": keepsDisplays])
        currentLayout = .compact
        let phoneDisplays = try checked("set_editor_display_panel", ["visible": true])
        precondition(phoneDisplays["visible_panels"] as? [String] == ["displays"] && phoneDisplays["top_bar_visible"] as? Bool == false)
        let phoneEditor = try checked("set_editor_display_panel", ["visible": false])
        precondition(phoneEditor["visible_panels"] as? [String] == ["slides"] && phoneEditor["top_bar_visible"] as? Bool == true)
        currentLayout = nil
        try checked("show_theme_browser", ["visible": false, "scope": "slide"])
        let initialTarget = store.selectedOutput?.id
        let lookView = try checked("open_workspace_view", ["view": "looks", "look_output_id": "stage"])
        precondition(lookView["look_output_id"] as? String == "stage" && store.selectedOutput?.id == initialTarget)
        let expanded = try checked("set_look_theme_overrides_expanded", ["output_id": "stage", "expanded": true])
        precondition(expanded["expanded_look_theme_outputs"] as? [String] == ["stage"])
        try checked("set_look_theme_overrides_expanded", ["output_id": "stage", "expanded": false])
        try checked("show_slide", ["output_id": "stage", "slide_id": store.selectedSlide!.id])
        let beforeBrowsing = store.outputs
        let chooserOverview = try checked("open_display_theme_chooser", ["output_id": "stage"])
        precondition(chooserOverview["gallery_id"] == nil && chooserOverview["can_apply"] as? Bool == true)
        let starterGallery = store.presentationThemes.first { $0.id == "theme-lower-third" }!.resolvedGalleryID
        let openedGallery = try checked("browse_display_theme_gallery", ["output_id": "stage", "gallery_id": starterGallery])
        precondition(openedGallery["gallery_id"] as? String == starterGallery && openedGallery["theme_id"] == nil)
        expectError("browse_display_theme_gallery", ["output_id": "stage", "gallery_id": "missing-gallery"])
        expectError("browse_display_theme_gallery", ["output_id": "main", "gallery_id": starterGallery])
        let highlighted = try checked("preview_display_theme_choice", ["output_id": "stage", "theme_id": "theme-lower-third"])
        precondition(highlighted["theme_id"] as? String == "theme-lower-third" && highlighted["gallery_id"] as? String == starterGallery)
        let returned = try checked("browse_display_theme_gallery", ["output_id": "stage"])
        precondition(returned["gallery_id"] == nil && returned["theme_id"] as? String == "theme-lower-third" && store.outputs == beforeBrowsing)
        expectError("apply_display_theme_choice", ["output_id": "main"])
        try checked("close_display_theme_chooser", ["output_id": "stage"])
        precondition(store.outputs == beforeBrowsing)
        try checked("open_display_theme_chooser", ["output_id": "stage"])
        try checked("preview_display_theme_choice", ["output_id": "stage", "theme_id": "theme-lower-third"])
        let appliedChoice = try checked("apply_display_theme_choice", ["output_id": "stage"])
        precondition(appliedChoice["open"] as? Bool == false)
        precondition(store.outputs.first { $0.id == "stage" }?.displayLook.themeID == "theme-lower-third")
        precondition(store.outputs.first { $0.id == "main" }?.displayLook.themeID == nil)
        try checked("open_display_theme_chooser", ["output_id": "stage"])
        try checked("preview_display_theme_choice", ["output_id": "stage"])
        try checked("apply_display_theme_choice", ["output_id": "stage"])
        precondition(store.outputs == beforeBrowsing)
        try checked("open_display_theme_chooser", ["output_id": "stage"])
        try checked("set_output_look", ["output_id": "stage", "visible_layers": []])
        let hidden = try checked("get_display_theme_chooser")
        precondition(hidden["notice"] as? String == "The Slide layer is hidden on this display.")
        try checked("close_display_theme_chooser", ["output_id": "stage"])
        try checked("reset_output_look", ["output_id": "stage"])
        expectError("open_workspace_view", ["view": "looks", "look_output_id": "missing"])
        try checked("open_workspace_form", ["form": "save_look_preset"])
        try checked("set_operator_form_draft", ["location": "workspace", "name": "Sunday morning"])
        try checked("submit_operator_form", ["location": "workspace"])
        let lookID = store.lookPresets.first { $0.name == "Sunday morning" }!.id
        try checked("open_workspace_form", ["form": "rename_look_preset", "preset_id": lookID])
        let lookForm = try checked("get_operator_form_draft", ["location": "workspace"])
        precondition(lookForm["preset_id"] as? String == lookID)
        try checked("set_operator_form_draft", ["location": "workspace", "name": "Morning worship"])
        try checked("submit_operator_form", ["location": "workspace"])
        precondition(store.lookPresets.first { $0.id == lookID }?.name == "Morning worship")
        precondition(DeskNavigation.shared.destination == .looks)
        let item = store.service.items.first!
        try checked("request_operator_removal", ["kind": "presentation", "target_id": item.id])
        expectError("resolve_operator_removal", ["target_id": "wrong", "confirm": true])
        try checked("resolve_operator_removal", ["target_id": item.id, "confirm": false])
        precondition(store.service.items.contains { $0.id == item.id })
        let temporaryGallery = try checked("create_theme_gallery", ["name": "Retiring gallery"])["gallery_id"] as! String
        try checked("request_operator_removal", ["kind": "theme_gallery", "target_id": temporaryGallery])
        let lateLayout = try checked("create_presentation_theme", ["name": "Added after confirmation", "gallery_id": temporaryGallery])["theme_id"] as! String
        expectError("resolve_operator_removal", ["target_id": temporaryGallery, "confirm": true])
        precondition(store.presentationThemes(in: temporaryGallery).contains { $0.id == lateLayout })
        try checked("request_operator_removal", ["kind": "theme_gallery", "target_id": temporaryGallery])
        try checked("resolve_operator_removal", ["target_id": temporaryGallery, "confirm": true, "keep_layouts": true])
        precondition(store.presentationThemes(in: PresentationThemeGallery.defaultID).contains { $0.id == lateLayout })

        try checked("open_live_controls", ["channel": "message", "output_id": "main"])
        try checked("set_live_draft", ["text": "Fixture announcement"])
        let draft = try checked("get_live_draft")
        precondition(draft["ready"] as? Bool == true && store.selectedOutput?.hasContent == false)
        expectError("send_live_draft", ["output_id": "stage"])
        try checked("send_live_draft", ["output_id": "main"])
        precondition(store.selectedOutput?.isActive(.message) == true)
        try checked("open_live_controls", ["channel": "audio"])
        try checked("set_live_audio_picker", ["open": true])
        try checked("set_live_audio_picker", ["open": false])
        try checked("set_live_draft", ["volume": 0.4])
        expectError("set_live_draft", ["text": "Not an audio field"])

        try checked("open_transition_controls", ["scope": "presentation", "target_id": item.id, "channel": "slide"])
        try checked("set_transition_override", ["scope": "presentation", "target_id": item.id, "channel": "slide", "kind": "wipe", "duration": 0.75])
        try checked("edit_transition_duration_field", ["action": "edit", "text": "1.25"])
        try checked("edit_transition_duration_field", ["action": "commit"])
        let transition = try checked("get_transition_override", ["scope": "presentation", "target_id": item.id, "channel": "slide"])
        precondition((transition["override"] as? JSONRecord)?["duration"] as? Double == 1.25)
        try checked("set_transition_browser", ["filter": "all", "query": "wipe", "panel": "gallery"])
        let matches = try checked("list_visible_transition_effects")["effects"] as! [JSONRecord]
        precondition(!matches.isEmpty && matches.allSatisfy { ($0["title"] as? String)?.localizedCaseInsensitiveContains("wipe") == true })
        try checked("set_transition_favorite", ["kind": "wipe", "duration": 1.25, "favorite": true])
        try checked("edit_transition_favorite_name", ["action": "open"])
        try checked("edit_transition_favorite_name", ["action": "edit", "name": "Fixture wipe"])
        let naming = try checked("get_transition_view")
        precondition(naming["favorite_name"] as? String == "Fixture wipe")
        try checked("edit_transition_favorite_name", ["action": "save"])
        precondition(transitionSettings.savedFavorites.first?.name == "Fixture wipe")
        let preview = try checked("preview_transition", ["progress": 0.65])
        precondition(preview["progress"] as? Double == 0.65 && preview["playing"] as? Bool == false)
        try checked("close_transition_controls")

        expectError("set_broadcast_settings", ["fps": 25])
        try checked("set_broadcast_settings", ["fps": 24])
        let streamSettings = try checked("get_broadcast_settings")
        precondition(streamSettings["fps"] as? Int == 24 && !broadcast.busy)
        expectError("add_stream_destination", ["service": "custom", "server": "still typing", "key": "fixture-secret"])
        let added = try checked("add_stream_destination", ["service": "custom", "server": "rtmps://example.invalid/live", "key": "fixture-secret"])
        precondition(!String(describing: added).contains("fixture-secret"))
        let place = StreamDestinations.shared.all[0]
        precondition(place.hasKey)
        // A key never follows to another server.
        expectError("update_stream_destination", ["destination_id": place.id, "server": "rtmps://elsewhere.invalid/live"])
        try checked("remove_stream_destination", ["destination_id": place.id])
        precondition(!place.hasKey && StreamDestinations.shared.all.isEmpty)
        expectError("set_recording_share_picker", ["open": true])
        expectError("show_recording_in_finder", [:])

        func expectDestination(_ result: JSONRecord, _ scope: String, _ label: String, _ outputIDs: [String]) {
            precondition(result["scope"] as? String == scope)
            precondition(result["label"] as? String == label)
            precondition(result["output_ids"] as? [String] == outputIDs)
        }
        expectDestination(try checked("get_playback_scope"), "service", "All Displays", ["main", "stage"])
        try checked("set_output_look", ["output_id": "stage", "follows_service": false])
        let balconyID = try checked("add_output", ["name": "Balcony"])["output_id"] as! String
        let order = store.ownOutputs.map(\.id)
        try checked("move_output", ["output_id": balconyID, "to_index": 0])
        precondition(store.ownOutputs.map(\.id) == [balconyID] + order.filter { $0 != balconyID })
        expectError("move_output", ["output_id": balconyID, "to_index": order.count])
        try checked("move_output", ["output_id": balconyID, "to_index": order.count - 1])
        precondition(store.ownOutputs.map(\.id) == order)
        let fresh = try checked("new_display")["output_id"] as! String
        precondition(ScreenChoices.shared.displaysPage.renamingOutputID == fresh && SettingsWindowState.shared.page == .displays)
        try checked("set_displays_page", ["renaming_output_id": ""])
        try checked("remove_output", ["output_id": fresh])
        try checked("select_output", ["output_id": balconyID])
        let followers = ["main", balconyID]
        expectDestination(try checked("get_playback_scope"), "service", "Following Displays (2 of 3)", followers)
        let recipients = try checked("take_service_slide", ["slide_id": "vision-1"])["output_ids"] as? [String]
        precondition(recipients == followers)
        try checked("remove_output", ["output_id": balconyID])
        expectDestination(try checked("get_playback_scope"), "service", "Following Displays (1 of 2)", ["main"])
        try checked("set_output_look", ["output_id": "main", "follows_service": false])
        expectDestination(try checked("get_playback_scope"), "service", "No Following Displays", [])
        expectError("step_workspace_playback", ["action": "next_slide"])

        try checked("select_output", ["output_id": "stage"])
        expectDestination(try checked("set_playback_scope", ["scope": "selected_output"]), "selected_output", "Stage Display", ["stage"])
        try checked("rename_output", ["output_id": "stage", "name": "Choir Monitor"])
        expectDestination(try checked("get_playback_scope"), "selected_output", "Choir Monitor", ["stage"])
        try checked("show_slide", ["output_id": "stage", "slide_id": "vision-1"])
        try checked("step_workspace_playback", ["action": "next_slide"])
        precondition(store.selectedOutput?.live?.slide.id == "vision-2" && store.servicePlaybackSlideID == "vision-1")
        expectDestination(try checked("set_playback_scope", ["scope": "service"]), "service", "No Following Displays", [])
        try checkCanvasPointEditing()
        print("Operator form, removal, panel, live draft, transition, broadcast, picker and playback destination checks passed.")
    }

    @MainActor private static func checkCanvasPointEditing() throws {
        let store = StudioStore(storageURL: nil)
        DeskNavigation.shared.register(in: store, currentLayout: { .wide })
        EditorWorkspaceState.shared.register(in: store)
        EditorCanvasOptions.shared.register(in: store)
        PenTool.shared.register(in: store)
        ThemeSelection.shared.register(in: store)
        let slideID = store.selectedSlide!.id
        let added = try store.perform("insert_slide_object", ["slide_id": slideID, "kind": "path",
            "path_points": [["x": 0.2, "y": 0.2], ["x": 0.5, "y": 0.6], ["x": 0.8, "y": 0.1]]])
        let pathID = added["object_id"] as! String
        let target: JSONRecord = ["slide_id": slideID, "object_id": pathID, "index": 1]
        func edit(_ action: String, _ args: JSONRecord = [:]) throws -> JSONRecord {
            var values = target.merging(args) { _, new in new }
            values["action"] = action
            let result = try store.perform("edit_path_point", values)
            let tool = store.tools.first { $0["name"] as? String == "edit_path_point" }!
            try CommandValidation.validate(result, schema: tool["outputSchema"] as! JSONRecord, key: "edit_path_point")
            return result
        }
        func object() -> SlideObject { store.selectedSlide!.objects.first { $0.id == pathID }! }
        let original = object()
        let preview = try edit("make_curve", ["preview_only": true])
        precondition(object() == original)
        let saved = try edit("make_curve")
        precondition(NSDictionary(dictionary: saved).isEqual(to: preview) && object().pathPoints![1].isCurve)
        _ = try edit("move_outgoing", ["dx": 0.05, "dy": 0.02])
        let point = object().pathPoints![1]
        precondition(abs(point.x * 2 - point.outX! - point.inX!) < 1e-8 && abs(point.y * 2 - point.outY! - point.inY!) < 1e-8)
        _ = try edit("insert_after")
        precondition(object().pathPoints!.count == 4)
        try store.perform("undo")
        precondition(object().pathPoints!.count == 3)
        _ = try edit("make_corner")
        precondition((try? edit("move_incoming", ["dx": 0, "dy": 0.01])) == nil)
        let bounds: JSONRecord = ["slide_id": slideID, "x": 0, "y": 0, "width": 1920, "height": 1080]
        let hit = try store.perform("select_editor_region", bounds)
        let selected = try store.perform("get_slide_editor")
        precondition((hit["object_ids"] as! [String]).contains(pathID) && (selected["object_ids"] as! [String]).contains(pathID))
        try store.perform("edit_slide_object", ["object_id": pathID, "locked": true, "hidden": true])
        precondition((try? edit("delete")) == nil)
        let hidden = try store.perform("select_editor_region", bounds)
        precondition(!(hidden["object_ids"] as! [String]).contains(pathID))
        let before = try store.perform("get_editor_canvas")
        let grid = before["show_grid"] as! Bool
        let invalid = try? store.perform("set_editor_canvas", ["show_grid": !grid, "zoom": 50, "zoom_step": "in"])
        let after = try store.perform("get_editor_canvas")
        precondition(invalid == nil && after["show_grid"] as? Bool == grid)
    }

    /// A captured theme reuses its source object's ID, but replaces the words with a short slot label.
    @MainActor private static func checkOffscreenTextResize() throws {
        let store = StudioStore(storageURL: nil)
        EditorCanvasOptions.shared.register(in: store)
        let slide = store.selectedSlide!
        let words = "One line\nTwo lines\nThree lines\nFour lines"
        let added = try store.perform("insert_slide_object", ["slide_id": slide.id, "kind": "text", "text": words, "font_size": 56])
        let id = added["object_id"] as! String
        let layout = try store.perform("create_presentation_theme", ["name": "Text bounds", "source_slide_id": slide.id])
        let resize: JSONRecord = ["object_id": id, "handle": "bottom", "dx": 0, "dy": 0.05, "snap": false]
        let slideSize = try store.perform("resize_editor_object", resize.merging(["slide_id": slide.id]) { _, new in new })
        let themeSize = try store.perform("resize_editor_object", resize.merging(["theme_id": layout["theme_id"]!]) { _, new in new })
        let slideHeight = slideSize["height"] as! Double
        let themeHeight = themeSize["height"] as! Double
        precondition(slideHeight > themeHeight + 0.09, "Natural text should resize from its rendered height even before opening an editor.")
        var linked = SlideObject(id: id, text: "One line", fontSize: 56, width: 0.8)
        var style = ObjectStyle()
        style.set("linked_text", .text("slide_label"))
        linked.style = style
        let canvas = EditorCanvasOptions.shared
        let first = canvas.naturalHeight(of: linked, in: slide.id, source: LinkedTextSource(slideLabel: "Short"))!
        let second = canvas.naturalHeight(of: linked, in: slide.id, source: LinkedTextSource(slideLabel: words))!
        precondition(second > first * 2, "Changing linked text should refresh the measured height of the same object.")
        try store.perform("edit_slide_object", ["object_id": id, "height": 0.85, "scaling": "container"])
        let side = try store.perform("resize_editor_object", ["slide_id": slide.id, "object_id": id, "handle": "right",
                                                              "dx": -0.05, "dy": 0, "snap": false])
        precondition(side["width"] != nil && store.selectedSlide?.objects.first(where: { $0.id == id })?.styling.text("scaling") == "container")
        let fixed = try store.perform("resize_editor_object", resize.merging(["slide_id": slide.id]) { _, new in new })
        precondition(abs((fixed["height"] as! Double) - slideHeight) < 0.01)
        precondition(store.selectedSlide?.objects.first(where: { $0.id == id })?.styling.text("scaling") == "none")
    }
}
