import Foundation
@testable import Screens

@main
struct LiveObjectChecks {
    @MainActor static func main() throws {
        let store = StudioStore(storageURL: nil)
        LiveInformation.register(in: store)
        VideoInputs.shared.register(in: store)
        WebPages.shared.register(in: store)
        let slide = "amazing-grace-1"
        let tool = store.tools.first { $0["name"] as? String == "get_output_objects" }!
        let schema = tool["outputSchema"] as! JSONRecord

        func objects(_ output: String) throws -> [JSONRecord] {
            let result = try store.perform("get_output_objects", ["output_id": output])
            try CommandValidation.validate(result, schema: schema, key: "get_output_objects")
            return result["objects"] as! [JSONRecord]
        }
        func add(fill: String, options: JSONRecord = [:]) throws -> String {
            var args: JSONRecord = ["slide_id": slide, "kind": "rectangle", "fill_style": fill]
            args.merge(options) { _, value in value }
            return try store.perform("insert_slide_object", args)["object_id"] as! String
        }
        let current = try add(fill: "current_slide", options: ["visibility": ["conditions": [["type": "display", "state": "is", "output_ids": ["main"]]]]])
        let next = try add(fill: "next_slide")
        let chords = try add(fill: "chord_chart")
        let preview = try add(fill: "screen_preview", options: ["fill_output_id": "stage"])
        let status = try add(fill: "broadcast_status")
        try store.perform("set_slide_notes", ["slide_id": slide, "chords": "D  G  A"])
        try store.perform("take_service_slide", ["slide_id": slide])
        try store.perform("show_output_slide_channel", ["output_id": "main", "slide_id": "welcome-1", "channel": "announcement"])
        let main = try objects("main")
        let stage = try objects("stage")
        func object(_ id: String, in entries: [JSONRecord]) -> JSONRecord { entries.first { $0["object_id"] as? String == id }! }
        func fill(_ id: String, in entries: [JSONRecord]) -> JSONRecord { object(id, in: entries)["live_fill"] as! JSONRecord }
        precondition(object(current, in: main)["passes_visibility"] as? Bool == true)
        precondition(object(current, in: stage)["passes_visibility"] as? Bool == false)
        precondition(fill(current, in: main)["slide_id"] as? String == slide)
        precondition(fill(next, in: main)["slide_id"] as? String == "amazing-grace-2")
        precondition(fill(chords, in: main)["text"] as? String == "D  G  A")
        precondition(fill(preview, in: main)["output_id"] as? String == "stage")
        precondition(fill(preview, in: stage)["output_id"] == nil)
        precondition(fill(status, in: main)["active"] as? Bool == false)
        precondition(main.contains { $0["layer"] as? String == "announcement" && $0["slide_id"] as? String == "welcome-1" })

        try store.perform("edit_slide_object", ["object_id": current, "hidden": true])
        let beforeTake = try objects("main")
        precondition(object(current, in: beforeTake)["passes_visibility"] as? Bool == true)
        try store.perform("take_service_slide", ["slide_id": slide])
        let afterTake = try objects("main")
        precondition(object(current, in: afterTake)["passes_visibility"] as? Bool == false)
        try store.perform("set_output_look", ["output_id": "main", "visible_layers": ["media"]])
        let masked = try objects("main")
        precondition(masked.isEmpty)
        do {
            _ = try objects("missing")
            preconditionFailure("Unknown display accepted.")
        } catch is StudioError {}

        let label = store.service.items.first { $0.id == "amazing-grace" }!.slides[1].objects[0]
        try store.perform("edit_slide_object", ["object_id": label.id, "text": "", "fill_style": "chord_chart"])
        try store.perform("show_slide", ["output_id": "stage", "slide_id": "amazing-grace-2"])
        let filledBox = try objects("stage")
        precondition(fill(label.id, in: filledBox)["kind"] as? String == "chord_chart")

        let url = URL(string: "https://example.invalid")!
        let manual = WebPages.Key(url: url, width: 1280, height: 720, zoom: 1, refreshInterval: 0)
        let auto = WebPages.Key(url: url, width: 1280, height: 720, zoom: 1, refreshInterval: 10)
        let pages = try store.perform("list_web_pages")["pages"] as! [JSONRecord]
        precondition(manual != auto && pages.isEmpty)
        let camera = try store.perform("insert_slide_object", ["slide_id": slide, "kind": "video_input",
                                                              "video_input_id": "fixture-camera", "video_input_mirror": true])["object_id"] as! String
        let draft = store.service.items.first { $0.id == "amazing-grace" }!.slides[0]
        let cameraStyle = draft.objects.first { $0.id == camera }!.styling
        precondition(cameraStyle.text("video_input_id") == "fixture-camera" && cameraStyle.flag("video_input_mirror"))
        precondition(store.hasCommand("list_video_inputs") && store.hasCommand("request_video_input_access"))

        let theme = try store.perform("create_presentation_theme", ["name": "Source checks"])["theme_id"] as! String
        let web = try store.perform("add_theme_element", ["theme_id": theme, "kind": "web", "web_url": "example.invalid"])["element_id"] as! String
        try store.perform("edit_theme_element", ["theme_id": theme, "element_id": web, "web_zoom": 1.25, "web_refresh": 15])
        let layout = try store.perform("get_presentation_theme", ["theme_id": theme])["elements"] as! [JSONRecord]
        let webStyle = layout.first { $0["id"] as? String == web }!["style"] as! JSONRecord
        precondition(webStyle["web_url"] as? String == url.absoluteString && webStyle["web_zoom"] as? Double == 1.25 && webStyle["web_refresh"] as? Int == 15)
        print("Effective output objects, visibility, live fills, draft isolation, mask rules, camera settings and web controls passed.")
    }
}
