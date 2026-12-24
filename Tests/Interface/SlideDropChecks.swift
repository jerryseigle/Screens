import AppKit
import SwiftUI
@testable import Screens

/// A file dragged from Finder, as AppKit describes it to the window under the pointer.
final class FileDrag: NSObject, NSDraggingInfo {
    let window: NSWindow, board: NSPasteboard
    var place: NSPoint
    init(_ file: URL, over window: NSWindow) {
        self.window = window
        board = NSPasteboard(name: .init("screens-drop-check"))
        board.clearContents()
        board.writeObjects([file as NSURL])
        place = .zero
    }
    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { place }
    var draggedImageLocation: NSPoint { place }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { board }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 7 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

/// Checks that a file dropped anywhere on the slides page lands at the nearest place between slides.
/// Run with Scripts/check-slide-drops.sh.
@main
@MainActor
struct SlideDropChecks {
    static func main() async throws {
        // Previews draw from the app's own session. Without this flag that is the church's real library and its services.
        guard CommandLine.arguments.contains("--screens-ui-test") else { throw StudioError("Run this check with its script, which keeps it away from the real library.") }
        _ = NSApplication.shared
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("screens-drop-check.png")
        try Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var failures = 0
        for list in [false, true] {
            // Points are from the top left of a 1000 × 800 page with one slide.
            for (name, x, y, wanted) in [("far below the slides", 700.0, 600.0, 1), ("beside the slide", 900.0, 230.0, 1), ("the bottom left", 60.0, 620.0, 1),
                                         ("the title", 40.0, 30.0, 0), ("over the bottom bar", 500.0, 775.0, 1)] {
                let count = try await drop(file, x: x, y: y, slides: 1, list: list)
                let right = count.count == 2 && count.index == (list && name == "beside the slide" ? count.index : wanted)
                print(right ? "ok" : "FAILED", list ? "list," : "grid,", name, count)
                if !right { failures += 1 }
            }
            let among = try await drop(file, x: list ? 500 : 345, y: 300, slides: 9, list: list)
            print(among.count == 10 ? "ok" : "FAILED", list ? "list," : "grid,", "among nine slides", among)
            if among.count != 10 { failures += 1 }
            for (name, slides) in [("an empty presentation", 0), ("after three slides", 3)] {
                let count = try await drop(file, x: 500, y: 650, slides: slides, list: list)
                let right = count.count == slides + 1 && count.index == slides
                print(right ? "ok" : "FAILED", list ? "list," : "grid,", name, count)
                if !right { failures += 1 }
            }
        }
        // Only the slide that was put somewhere new plays its landing, and choosing another presentation plays none.
        for (name, item, before, after, carried, wanted) in [
            ("a slide moved one place", "a", ["1", "2", "3"], ["2", "1", "3"], "1", Set(["1"])),
            ("the other way", "a", ["1", "2", "3"], ["2", "1", "3"], "2", ["2"]),
            ("a new slide", "a", ["1", "2"], ["1", "new", "2"], nil, ["new"]),
            ("a deleted slide", "a", ["1", "2"], ["1"], nil, []),
            ("another presentation", "b", ["1", "2"], ["8", "9"], nil, []),
        ] as [(String, String, [String], [String], String?, Set<String>)] {
            let preview = SlideDropPreview()
            preview.carried = carried
            preview.settle(from: SlideOrder(itemID: "a", slideIDs: before), to: SlideOrder(itemID: item, slideIDs: after))
            let right = Set(preview.landings.keys) == wanted && preview.landed == wanted && preview.shownItemID == item
            print(right ? "ok" : "FAILED", "landing,", name)
            if !right { failures += 1 }
        }
        // A slide picked up but not moved yet shows no place to drop, and every other place still does.
        SlideDropPreview.dragged = "2"
        for (index, position, own) in [(0, SlideDropPosition.before, false), (0, .after, true), (1, .before, true), (1, .after, true),
                                       (2, .before, true), (2, .after, false)] {
            let right = SlideDropPreview.isOwnPlace(index: index, position: position, in: ["1", "2", "3"]) == own
            print(right ? "ok" : "FAILED", "own place,", position, "slide", index + 1)
            if !right { failures += 1 }
        }
        if SlideDropPreview.isOwnPlace(index: 0, position: .before, in: ["8", "9"]) { print("FAILED own place, another presentation"); failures += 1 }
        guard failures == 0 else { exit(1) }
        print("Verified that files dropped anywhere on the slides page are added at the nearest place.")
    }

    static func drop(_ file: URL, x: Double, y: Double, slides: Int, list: Bool) async throws -> (count: Int, index: Int?) {
        let store = StudioStore(storageURL: nil)
        SlideViewSettings.shared.register(in: store)
        let old = (0..<slides).map { StudioSlide(id: "old-\($0)", label: "Slide", theme: .ink, objects: [], triggersTheme: false) }
        let item = ServiceItem(title: "Drop check", section: "Check", kind: .message, slides: old)
        try store.edit("Check") { $0.appendPresentation(item) }
        try store.perform("set_slide_view", ["layout": list ? "list" : "grid"])
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 1000, height: 800), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: SlideDesk(store: store, showTransparency: .constant(false), run: { _, _ in }, show: { _ in }).frame(width: 1000, height: 800))
        window.contentView = host
        window.orderFrontRegardless()
        try await Task.sleep(nanoseconds: 400_000_000)
        let drag = FileDrag(file, over: window)
        drag.place = NSPoint(x: x, y: 800 - y)
        // The front view under the pointer that takes dropped files gets the drag.
        func front(_ view: NSView) -> NSView? {
            for child in view.subviews.reversed() { if let found = front(child) { return found } }
            return !view.registeredDraggedTypes.isEmpty && view.convert(view.bounds, to: nil).contains(drag.place) ? view : nil
        }
        let target = front(host)
        if let target {
            _ = target.draggingEntered(drag)
            _ = target.draggingUpdated(drag)
            try await Task.sleep(nanoseconds: 50_000_000)
            // PICTURES=folder keeps a picture of the slides pushed apart.
            if let folder = ProcessInfo.processInfo.environment["PICTURES"], slides > 3 {
                _ = target.draggingUpdated(drag)
                try await Task.sleep(nanoseconds: 20_000_000)
                if let picture = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: picture)
                    try picture.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(list ? "list.png" : "grid.png"))
                }
            }
            if target.draggingUpdated(drag) != [], target.prepareForDragOperation(drag) { _ = target.performDragOperation(drag); target.concludeDragOperation(drag) }
        } else { print("nothing takes the drop here") }
        try await Task.sleep(nanoseconds: 500_000_000)
        window.orderOut(nil)
        let now = store.service.items.first { $0.id == item.id }!.slides
        return (now.count, now.firstIndex { !$0.id.hasPrefix("old-") })
    }
}
