#if os(macOS)
import AppKit
import CoreGraphics

extension OutputRouter {
    var mainDisplayOutputID: String? {
        let destination = Self.destinationID(CGMainDisplayID())
        return routes.first { $0.value == destination }?.key
    }

    /// What Escape releases: the output covering the operator's window, or else the one on the main display.
    var escapableOutputID: String? { operatorCoverID ?? mainDisplayOutputID }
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
            description: "Release the output covering the operator's own screen, or else the one on the Mac’s main display, as pressing Escape or the X does. Find both in list_output_destinations.",
            inputs: CommandField.structure([]),
            outputSchema: CommandField.structure([
                CommandField("output_id", "string", "The output released.")
            ])
        ) { [weak router] _ in
            guard let router, let id = router.escapableOutputID else {
                throw StudioError("The Mac’s main display has no audience output to close.")
            }
            router.close(id)
            return ["output_id": id]
        }

        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak store, weak router] event in
            guard event.charactersIgnoringModifiers == "\u{1B}", !event.isARepeat,
                  event.modifierFlags.isDisjoint(with: [.shift, .control, .option, .command]),
                  let store, router?.escapableOutputID != nil else { return event }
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
