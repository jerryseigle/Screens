#if os(macOS)
import AppKit
import CoreGraphics
#else
import SwiftUI
#endif

#if os(macOS)
extension OutputRouter {
    var mainDisplayOutputID: String? {
        let destination = Self.destinationID(CGMainDisplayID())
        return routes.first { $0.value == destination }?.key
    }

    /// What Escape releases: the output covering the operator's window, or else the one on the main display.
    var escapableOutputID: String? { operatorCoverID ?? mainDisplayOutputID }
}
#else
extension OutputRouter {
    /// What Escape and the X release: the display filling the device's own screen. A connected display is the
    /// iPad's only other screen, and it never covers the operator's window.
    var escapableOutputID: String? { operatorCoverID }
}
#endif

@MainActor
final class MainDisplayEscape {
    private static let command = "close_main_display_output"
    #if os(macOS)
    private var monitor: Any?
    private static let description = "Release the output covering the operator's own screen, or else the one on the Mac’s main display, as pressing Escape or the X does. Find both in list_output_destinations."
    private static let nothing = "The Mac’s main display has no audience output to close."

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
    #else
    private static let description = "Release the display filling this device's own screen, as pressing Escape or the X does. Find it in list_output_destinations (operator_covered_by)."
    private static let nothing = "No display is filling this screen."
    #endif

    func register(in store: StudioStore, router: OutputRouter) {
        store.registerNativeTool(
            name: Self.command,
            description: Self.description,
            inputs: CommandField.structure([]),
            outputSchema: CommandField.structure([
                CommandField("output_id", "string", "The output released.")
            ])
        ) { [weak router] _ in
            guard let router, let id = router.escapableOutputID else {
                throw StudioError(Self.nothing)
            }
            router.close(id)
            return ["output_id": id]
        }

        #if os(macOS)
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
        #endif
    }
}
