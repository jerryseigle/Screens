#if os(macOS)
import AppKit
import CoreGraphics

extension OutputRouter {
    var mainDisplayOutputID: String? {
        let destination = Self.destinationID(CGMainDisplayID())
        return routes.first { $0.value == destination }?.key
    }
}

@MainActor
final class MainDisplayEscape {
    private static let command = "close_main_display_output"
    private var monitor: Any?

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    func register(in store: StudioStore, router: OutputRouter) {
        store.registerNativeTool(
            name: Self.command,
            description: "Release the physical output on the Mac’s main display, as pressing Escape in Screens does. Find the main display in list_output_destinations.",
            inputs: CommandField.structure([]),
            outputSchema: CommandField.structure([
                CommandField("output_id", "string", "The output released from the main display.")
            ])
        ) { [weak router] _ in
            guard let router, let id = router.mainDisplayOutputID else {
                throw StudioError("The Mac’s main display has no audience output to close.")
            }
            router.close(id)
            return ["output_id": id]
        }

        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak store, weak router] event in
            guard event.charactersIgnoringModifiers == "\u{1B}", !event.isARepeat,
                  event.modifierFlags.isDisjoint(with: [.shift, .control, .option, .command]),
                  let store, router?.mainDisplayOutputID != nil else { return event }
            do {
                _ = try store.perform(Self.command)
                return nil
            } catch {
                return event
            }
        }
    }
}
#endif
