import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Compile this executable with the sources in Apple/Core.
@main
struct CommandChecks {
    static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw StudioError(message) }
    }

    static func expectFailure(_ body: () throws -> Void) throws {
        do { try body() } catch { return }
        throw StudioError("An invalid command unexpectedly succeeded.")
    }

    static func photo(_ type: UTType) throws -> Data {
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.setFillColor(CGColor(red: 0, green: 0.7, blue: 0.4, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let bytes = NSMutableData()
        guard let image = context?.makeImage(),
              let encoder = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil) else {
            throw StudioError("Photo test fixture could not be created.")
        }
        CGImageDestinationAddImage(encoder, image, nil)
        guard CGImageDestinationFinalize(encoder) else { throw StudioError("Photo fixture encoding failed.") }
        return bytes as Data
    }

    @MainActor static func main() throws {
        try checkForegroundStatus()
        try checkMediaTriggers()
        try checkTransitionOverrides()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ScreensChecks-\(UUID().uuidString)")
        let url = directory.appendingPathComponent("service.json")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = StudioStore(storageURL: url)
        let start = store.service

        try expect(start.items.count == 7 && store.outputs.count == 2, "Missing sample service.")
        let names = store.tools.compactMap { $0["name"] as? String }
        try expect(Set(names).count == names.count, "Tool names are duplicated.")
        try expect(names.contains("route_outputs") && names.contains("get_service"), "Missing live or read tools.")

        let made = try store.perform("create_presentation", ["title": "Sunday Test", "section": "Word", "kind": "scripture"])
        let item = made["item_id"] as! String
        let added = try store.perform("add_slide", ["item_id": item, "label": "Verse", "text": "Still waters"])
        let slide = added["slide_id"] as! String
        let object = store.selectedSlide!.objects[0].id
        let edited = TextObject(id: object, text: "John 3:16", x: 0.25, y: 0.61, z: 3, color: "#F4BA4D",
                                fontSize: 92.5, animation: .rise, duration: 0.75)
        let objectJSON = try StudioJSON.dictionary(edited)
        try store.perform("update_slide", ["slide_id": slide, "label": "Verse", "theme": "ocean", "objects": [objectJSON]])
        try expect(store.selectedSlide!.objects == [edited], "Inspector and command values differ.")

        let stage = "psalm-23-1"
        try store.perform("route_outputs", ["assignments": [
            ["output_id": "main", "slide_id": slide], ["output_id": "stage", "slide_id": stage, "background_only": true]
        ]])
        let live = store.outputs
        try expect(live[0].live?.slide.objects == [edited] && live[1].live?.backgroundOnly == true, "Two-display routing failed.")
        try expect(live[1].live?.slide.id == stage, "The background display received the wrong cue.")
        try expectFailure {
            try store.perform("route_outputs", ["assignments": [
                ["output_id": "main", "slide_id": stage], ["output_id": "missing", "slide_id": slide]
            ]])
        }
        try expect(store.outputs == live, "A failed grouped take partially changed a display.")

        try store.perform("edit_text", ["object_id": object, "text": "Edited after taking"])
        try expect(store.outputs == live, "A draft edit leaked into live output.")
        try store.perform("undo")
        try expect(store.service.items.first { $0.id == item }!.slides.first!.objects == [edited], "Undo failed to restore the draft.")
        try expect(store.outputs == live, "Undo changed a live display.")
        try store.perform("redo")
        try expect(store.service.items.first { $0.id == item }!.slides.first!.text == "Edited after taking", "Redo failed.")
        try store.perform("undo")

        let draft = store.service
        try expectFailure { try store.perform("edit_text", ["object_id": object, "x": 2]) }
        try expectFailure { try store.perform("edit_text", ["object_id": object, "x": true]) }
        try expectFailure { try store.perform("edit_text", ["object_id": object, "color": "gold"]) }
        try expectFailure { try store.perform("update_slide", ["slide_id": slide, "label": "X", "theme": "dusk", "objects": [objectJSON, objectJSON]]) }
        try expect(store.service == draft && store.outputs == live, "A rejected edit changed state.")
        try store.perform("show_slide", ["output_id": "main", "slide_id": slide])
        try expect(store.outputs[0].live?.takeID != live[0].live?.takeID, "Taking a slide again should replay its entrance.")
        try store.perform("clear_output", ["output_id": "main"])
        try expect(store.outputs[0].live == nil && store.outputs[1] == live[1], "Clearing one output changed another.")

        let exported = try store.perform("export_service")
        let imported = StudioStore(storageURL: nil)
        var olderFile = exported["document"] as! JSONRecord
        olderFile.removeValue(forKey: "media")
        try imported.perform("import_service", ["document": olderFile])
        try expect(imported.service == draft, "A version 1 service without a media library could not be imported.")
        try imported.perform("undo")
        try imported.perform("import_service", exported)
        try expect(imported.service == draft, "Import/export lost IDs, positions, styles or cues.")
        let reopened = StudioStore(storageURL: url)
        try expect(reopened.service == draft && reopened.outputs.allSatisfy { $0.live == nil }, "Autosave reload failed.")
        try expect(reopened.recoveryMessage == nil, "Valid data erroneously triggered recovery.")
        try imported.perform("undo")
        try expect(imported.service == start, "Import could not be undone.")
        try imported.perform("move_presentation", ["item_id": "vision", "to_index": 0])
        try expect(imported.service.items.first?.id == "vision", "Reordering the service lost its target.")
        try imported.perform("move_slide", ["slide_id": "vision-2", "to_index": 0])
        try expect(imported.service.items.first?.slides.first?.id == "vision-2", "Reordering slides lost its target.")
        try imported.perform("remove_output", ["output_id": "main"])
        try expect(imported.selectedOutput?.id == "stage", "Removing a selected output did not repair selection.")
        try expectFailure { try imported.perform("remove_output", ["output_id": "stage"]) }

        let image = try photo(.png)
        let photoArgs: JSONRecord = ["name": "Cross", "mime_type": "image/png", "data": image.base64EncodedString()]
        let imageID = try store.perform("import_media", photoArgs)["media_id"] as! String
        try expect(try store.perform("import_media", photoArgs)["media_id"] as? String == imageID && store.service.media.count == 1, "Photo deduplication failed.")
        try store.perform("import_media", ["name": "Mountain", "mime_type": "image/jpeg", "data": try photo(.jpeg).base64EncodedString()])
        try expectFailure { try store.perform("import_media", ["name": "Broken", "mime_type": "image/png", "data": Data("not a photo".utf8).base64EncodedString()]) }
        try expectFailure { try store.perform("import_media", ["name": "Wrong type", "mime_type": "image/jpeg", "data": image.base64EncodedString()]) }
        try expectFailure { try store.perform("set_slide_media", ["slide_id": slide, "media_id": "missing-photo"]) }
        try store.perform("set_slide_media", ["slide_id": slide, "media_id": imageID])
        try store.perform("set_slide_media", ["slide_id": stage, "media_id": imageID])
        let persistedAt = Date(timeIntervalSince1970: 1_000_000_000)
        try FileManager.default.setAttributes([.modificationDate: persistedAt], ofItemAtPath: url.path)
        try store.perform("select_slide", ["slide_id": stage])
        try store.perform("show_slide", ["output_id": "stage", "slide_id": stage, "background_only": true])
        let livePhoto = store.outputs[1].live!
        try expect(livePhoto.backgroundMedia?.data == image, "The live background did not capture its photo.")
        let timestamp = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        try expect(timestamp == persistedAt, "Selecting or taking a slide wrote the photo library again.")
        for (command, args) in [("get_service", [:]), ("list_media", [:]), ("list_outputs", [:]), ("get_output_state", ["output_id": "stage"])] {
            let payload = try JSONSerialization.data(withJSONObject: store.perform(command, args))
            let normalized = String(decoding: payload, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
            try expect(!normalized.contains(image.base64EncodedString()), "\(command) returned large image bytes during ordinary discovery.")
        }
        let withPhotos = store.service
        let encodedDoc = try store.perform("export_service")
        let encodedBytes = try JSONSerialization.data(withJSONObject: encodedDoc)
        let docText = String(decoding: encodedBytes, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
        try expect(docText.components(separatedBy: image.base64EncodedString()).count == 2, "Export encoded one photo more than once.")
        try imported.perform("import_service", encodedDoc)
        try expect(imported.service == withPhotos, "Photo assets or references did not survive file interchange.")
        var damagedDoc = encodedDoc["document"] as! JSONRecord
        var damagedPhotos = damagedDoc["media"] as! [JSONRecord]
        damagedPhotos[0]["data"] = damagedPhotos[1]["data"]
        damagedPhotos[0]["mimeType"] = damagedPhotos[1]["mimeType"]
        damagedDoc["media"] = damagedPhotos
        try expectFailure { try imported.perform("import_service", ["document": damagedDoc]) }
        try expect(imported.service == withPhotos, "A damaged photo import changed the existing service.")
        try store.perform("new_service", ["title": "Evening Worship"])
        try expect(store.service.items.isEmpty && store.service.media.isEmpty && store.outputs[1].live == livePhoto, "Replacing a service erased the live photo.")
        try store.perform("undo")
        try expect(store.service == withPhotos, "Undoing a new service did not restore the photo library.")
        let reloadedPhotos = StudioStore(storageURL: url)
        try expect(reloadedPhotos.service == withPhotos && reloadedPhotos.outputs[1].live == nil, "Saved photos did not reopen correctly.")

        try store.perform("select_slide", ["slide_id": "amazing-grace-2"])
        try store.perform("next_slide", ["output_id": "main"])
        try expect(store.outputs[0].live?.slide.id == "amazing-grace-2", "Blank output skipped the prepared slide.")
        try store.perform("next_slide", ["output_id": "main"])
        try expect(store.outputs[0].live?.slide.id == "amazing-grace-3", "Advance failed.")
        try store.perform("previous_slide", ["output_id": "main"])
        try expect(store.outputs[0].live?.slide.id == "amazing-grace-2", "Previous failed.")

        let badData = Data("uncertain old data".utf8)
        try badData.write(to: url)
        let recovery = StudioStore(storageURL: url)
        try expect(recovery.recoveryMessage != nil, "Corrupt autosave had no recovery notice.")
        try recovery.perform("rename_service", ["title": "Recovered"])
        let backup = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("recovery-") }
        try expect(try backup.map { try Data(contentsOf: $0) == badData } == true, "Recovery backup did not preserve the bytes.")

        print("Passed shared command checks for \(names.count) tools, editing, output isolation, atomic routing, undo, JPEG/PNG interchange and recovery.")
    }

    @MainActor private static func checkForegroundStatus() throws {
        let studio = StudioStore(storageURL: nil)
        let item = studio.selectedItem!.id
        try studio.perform("add_slide", ["item_id": item, "text": " ", "theme": "ink"])
        let slide = studio.selectedSlide!
        let object = slide.objects[0].id
        let target: JSONRecord = ["output_id": "main", "slide_id": slide.id]
        func check(_ active: [String]) throws {
            let state = try studio.perform("show_slide", target)["output"] as! JSONRecord
            let channels = state["channels"] as! JSONRecord
            try expect(channels["active"] as? [String] == active, "The live indicators do not match the slide contents.")
        }
        try check(["media"])
        try studio.perform("edit_slide_object", ["object_id": object, "text": "Verse", "hidden": true])
        try check(["media"])
        try studio.perform("edit_slide_object", ["object_id": object, "hidden": false, "opacity": 0])
        try check(["media"])
        try studio.perform("edit_slide_object", ["object_id": object, "opacity": 1])
        try check(["slide", "media"])
    }

    @MainActor private static func checkTransitionOverrides() throws {
        let store = StudioStore(storageURL: nil)
        let item = store.selectedItem!
        let first = item.slides[0].id
        let third = item.slides[2].id
        let bytes = try photo(.png).base64EncodedString()
        let asset = try store.perform("import_media", ["name": "Mountain", "mime_type": "image/png", "data": bytes])["media_id"] as! String
        try store.perform("set_slide_media", ["slide_id": first, "media_id": asset])
        let fade = TransitionSpec(kind: .fade, duration: 2.5)
        let push = TransitionSpec(kind: .push, duration: 1.25, direction: .bottom)
        let wipe = TransitionSpec(kind: .wipe, duration: 3, direction: .topRight)

        func change(_ scope: String, _ id: String, _ channel: String, _ spec: TransitionSpec?) throws {
            var args: JSONRecord = ["scope": scope, "target_id": id, "channel": channel]
            if let spec { args.merge(spec.record) { _, value in value } } else { args["inherit"] = true }
            let result = try store.perform("set_transition_override", args)
            try expect(result["inherits"] as? Bool == (spec == nil), "Transition override response misreported inheritance.")
        }
        func take(_ slideID: String) throws {
            try store.perform("show_slide", ["output_id": "main", "slide_id": slideID])
        }
        try take(first)
        try expect(store.outputs[0].live?.transitionOverrides == nil, "A legacy cue must inherit global effects.")
        try change("presentation", item.id, "slide", fade)
        try change("presentation", item.id, "media", push)
        try take(first)
        try expect(store.outputs[0].live?.transitionOverrides == CueTransitionOverrides(slide: fade, media: push), "The cue did not inherit its presentation.")
        try change("asset", asset, "media", fade)
        try change("slide", first, "slide", push)
        try change("slide", first, "media", wipe)
        try take(first)
        let taken = store.outputs[0].visibleMedia
        try expect(taken?.transitionOverrides == CueTransitionOverrides(slide: push, media: wipe), "The slide or assigned media override lost to its presentation.")
        try change("slide", third, "media", push)
        try take(third)
        try expect(store.outputs[0].live?.transitionOverrides?.slide == fade && store.outputs[0].visibleMedia == taken,
                   "An unassigned cue restarted Media or changed its saved transition.")
        let state = store.outputs[0].channelRecord
        try expect((state["media_transition"] as? JSONRecord)?["kind"] as? String == "wipe" &&
                   (state["slide_transition"] as? JSONRecord)?["kind"] as? String == "fade",
                   "The live readout returned an untriggered cue's media transition.")
        let query: JSONRecord = ["scope": "slide", "target_id": first, "channel": "media"]
        let value = try store.perform("get_transition_override", query)
        try expect((value["override"] as? JSONRecord)?["kind"] as? String == "wipe" &&
                   (value["inherited"] as? JSONRecord)?["kind"] as? String == "fade", "Read command did not distinguish this cue from its inherited asset.")
        let imported = StudioStore(storageURL: nil)
        let exported = try store.perform("export_service")
        try imported.perform("import_service", exported)
        try expect(imported.service == store.service, "Portable service lost presentation, slide, or media transitions.")
        for name in ["get_service", "export_service", "list_media", "list_outputs", "get_transition_override"] {
            let def = PresentationCommands.named[name]!
            try CommandValidation.validate(store.perform(name, name == "get_transition_override" ? query : [:]), schema: def.result, key: name)
        }
        try store.perform("show_media", ["output_id": "stage", "media_id": asset])
        try expect(store.outputs[1].visibleMedia?.transitionOverrides?.media == fade, "The media bin ignored its asset's effect.")
        try change("slide", first, "media", nil)
        try change("slide", first, "slide", nil)
        try take(first)
        try expect(store.outputs[0].live?.transitionOverrides == CueTransitionOverrides(slide: fade, media: fade), "Clearing cue overrides did not restore inheritance.")
        try change("asset", asset, "media", nil)
        try take(first)
        try expect(store.outputs[0].live?.transitionOverrides?.media == push, "Clearing the asset choice did not restore the presentation Media effect.")
        try change("presentation", item.id, "slide", nil)
        try change("presentation", item.id, "media", nil)
        try take(first)
        try expect(store.outputs[0].live?.transitionOverrides == nil && store.outputs[1].visibleMedia?.transitionOverrides?.media == fade,
                   "Clearing presentation defaults failed to inherit the app setting or rewrote a live snapshot.")
        try store.perform("undo")
        try take(first)
        try expect(store.outputs[0].live?.transitionOverrides?.media == push, "Undo failed to restore the presentation's transition.")
        let before = store.service
        let outputs = store.outputs
        try expectFailure { try change("asset", asset, "slide", push) }
        try expectFailure { try change("slide", first, "media", TransitionSpec(kind: .fade, duration: 6)) }
        try expectFailure { try change("slide", first, "media", TransitionSpec(kind: .fade, duration: 1, direction: .left)) }
        try expectFailure { try store.perform("set_transition_override", query.merging(["inherit": true, "kind": "cut"]) { _, v in v }) }
        try expectFailure { try store.perform("set_transition_override", query.merging(["kind": "cut"]) { _, v in v }) }
        var malformed = store.service
        malformed.media[0].transition = TransitionSpec(kind: .push, duration: -1)
        try expectFailure { try malformed.validate() }
        try expectFailure { try store.perform("import_service", ["document": try StudioJSON.dictionary(malformed)]) }
        try expect(store.service == before && store.outputs == outputs, "A failed transition edit or import changed the service or outputs.")
    }

    @MainActor private static func checkMediaTriggers() throws {
        let store = StudioStore(storageURL: nil)
        let item = store.selectedItem!
        let first = item.slides[0].id
        let third = item.slides[2].id
        try expect(item.slides[0].hasAssignedMedia && item.slides.dropFirst().allSatisfy { !$0.hasAssignedMedia },
                   "The sample must attach its media only to the opening cue.")
        func take(_ slideID: String) throws {
            try store.perform("show_slide", ["output_id": "main", "slide_id": slideID])
        }
        try take(third)
        try expect(store.outputs[0].visibleMedia == nil && store.outputs[0].isActive(.slide),
                   "Jumping directly to a lyric incorrectly triggered an earlier cue.")
        try store.perform("select_slide", ["slide_id": first])
        try expect(store.outputs[0].visibleMedia == nil, "Selecting a draft cue activated its media.")
        try take(first)
        let opening = store.outputs[0].visibleMedia!
        try take(third)
        try expect(store.outputs[0].visibleMedia == opening, "A lyric replaced or restarted the currently playing media.")
        try store.perform("previous_slide", ["output_id": "main"])
        try expect(store.outputs[0].visibleMedia == opening, "Previous looked backward for a media trigger.")
        try store.perform("clear_output_channel", ["output_id": "main", "channel": "media"])
        try take(third)
        try expect(store.outputs[0].visibleMedia == nil, "A cleared cue came back on an unassigned slide.")
        let foreground = store.outputs[0].live
        let draft = store.service
        let selected = store.selectedSlide?.id
        try store.perform("show_media", ["output_id": "main", "theme": "forest"])
        let library = store.outputs[0].visibleMedia!
        try expect(store.outputs[0].live?.takeID == foreground?.takeID && store.service == draft && store.selectedSlide?.id == selected,
                   "Playing library media changed the foreground or the draft.")
        try expect(store.outputs[0].channelRecord["media_slide_id"] == nil && store.outputs[0].channelRecord["media_theme"] as? String == "forest",
                   "Direct library media incorrectly identified itself as a slide.")
        try expectFailure { try store.perform("show_media", ["output_id": "main", "media_id": "missing"]) }
        try expectFailure { try store.perform("show_media", ["output_id": "main", "theme": "forest", "media_id": "unused"]) }
        try take(third)
        try expect(store.outputs[0].visibleMedia == library && store.outputs[1].visibleMedia == nil,
                   "The library media lost its playback or reached a second screen.")
        let bytes = try photo(.png).base64EncodedString()
        let asset = try store.perform("import_media", ["name": "Test image", "mime_type": "image/png", "data": bytes])["media_id"] as! String
        try store.perform("set_slide_media", ["slide_id": first, "media_id": asset])
        try expect(store.outputs[0].visibleMedia == library, "Assigning media to a draft changed the live output.")
        try store.perform("show_media", ["output_id": "stage", "media_id": asset])
        let stageMedia = store.outputs[1].visibleMedia
        try take(first)
        let mainMedia = store.outputs[0].visibleMedia
        try expect(mainMedia?.backgroundMedia?.id == asset && stageMedia?.backgroundMedia?.id == asset && mainMedia?.takeID != stageMedia?.takeID,
                   "Explicitly triggered media needs independent playback on each display.")
        try store.perform("clear_slide_media", ["slide_id": first])
        try take(first)
        try expect(store.outputs[0].visibleMedia == mainMedia && store.outputs[0].channelRecord["media_id"] as? String == asset,
                   "Removing a draft assignment restarted or cleared the live media.")
        try store.perform("clear_output", ["output_id": "main"])
        try take(first)
        try expect(store.outputs[0].visibleMedia == nil && store.outputs[1].visibleMedia == stageMedia,
                   "Clear All or draft media removal crossed output boundaries.")

        var oldItem = try StudioJSON.dictionary(item)
        var oldSlides = oldItem["slides"] as! [JSONRecord]
        for i in oldSlides.indices { oldSlides[i].removeValue(forKey: "triggersTheme") }
        oldSlides[2]["backgroundMediaID"] = asset
        oldSlides[4]["theme"] = "forest"
        oldSlides[5]["theme"] = "forest"
        oldItem["slides"] = oldSlides
        let migrated = try StudioJSON.decode(ServiceItem.self, from: oldItem)
        try expect(migrated.slides.prefix(7).map(\.hasAssignedMedia) == [true, false, true, false, true, false, true],
                   "A legacy repeated theme, distinct design or explicit photo was migrated incorrectly.")
        oldSlides[0]["triggersTheme"] = false
        oldSlides[1]["triggersTheme"] = true
        oldSlides[3]["backgroundMediaID"] = asset
        oldSlides[5]["triggersTheme"] = true
        oldItem["slides"] = oldSlides
        let mixed = try StudioJSON.decode(ServiceItem.self, from: oldItem)
        try expect(mixed.slides.prefix(7).map(\.hasAssignedMedia) == [false, true, true, true, true, true, true],
                   "Migration changed an explicit unassigned cue, repeated media file, or repeated chosen design.")
        try expect(try StudioJSON.decode(ServiceItem.self, from: StudioJSON.dictionary(mixed)) == mixed, "Migrating the same service twice changed its assignments.")

        var clip = try store.perform("export_slide_clip", ["slide_id": third])["clip"] as! JSONRecord
        var copied = clip["slide"] as! JSONRecord
        copied.removeValue(forKey: "triggersTheme")
        clip["slide"] = copied
        try store.perform("paste_slide_clip", ["item_id": item.id, "after_slide_id": third, "clip": clip])
        try expect(store.selectedSlide?.triggersTheme == true, "A legacy pasted slide failed to keep its standalone theme assignment.")
        try store.perform("edit_slide", ["slide_id": third, "theme": "aurora"])
        let imported = StudioStore(storageURL: nil)
        try imported.perform("import_service", store.perform("export_service"))
        try expect(imported.service == store.service, "Portable explicit and unassigned media triggers did not round-trip.")
        try store.perform("new_service", ["title": "Empty Sunday"])
        try store.perform("clear_output", ["output_id": "main"])
        try store.perform("show_media", ["output_id": "main", "theme": "ocean"])
        try expect(store.selectedSlide == nil && store.outputs[0].live == nil && store.outputs[0].visibleMedia?.slide.theme == .ocean,
                   "Library playback must work before a slide or presentation exists.")
    }
}
