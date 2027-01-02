@testable import Screens
import Foundation

/// A second copy of Screens can't have the chatbot connection the first one holds. That must not turn the setting off,
/// because both copies read it. Run with a folder of its own and --screens-ui-test, so an
/// open Screens is left alone.
@main
@MainActor
enum SecondCopyChecks {
    static func main() {
        let setting = "screens.allowLocalAssistants"
        let preferences = ScreensPreferences.current
        precondition(preferences !== UserDefaults.standard, "Run with --screens-ui-test.")
        let folder = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("connection", isDirectory: true)
        preferences.set(true, forKey: setting)
        let firstStore = StudioStore(storageURL: nil), secondStore = StudioStore(storageURL: nil)
        let first = AssistantBridge(directory: folder), second = AssistantBridge(directory: folder)
        first.start(store: firstStore)
        precondition(first.isEnabled, "The first copy connects: \(first.problem ?? "")")
        second.start(store: secondStore)
        precondition(!second.isEnabled && second.problem != nil, "The second copy says why it can't connect.")
        precondition(preferences.bool(forKey: setting), "The second copy left the setting on.")
        first.setEnabled(false)
        precondition(!preferences.bool(forKey: setting), "Turning it off is still saved.")
        second.setEnabled(true)
        precondition(second.isEnabled && preferences.bool(forKey: setting), "It works again once the first copy lets go.")
        second.setEnabled(false)
        print("Verified that a second copy of Screens leaves chatbot control as the operator set it.")
    }
}
