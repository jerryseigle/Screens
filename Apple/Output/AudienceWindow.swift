#if os(macOS)
import AppKit
import CoreGraphics

/// A physical output owns its Quartz display until the window closes.
@MainActor
final class AudienceWindow: NSPanel {
    private var capturedDisplay: CGDirectDisplayID?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen, displayID: CGDirectDisplayID) throws {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        let result = CGDisplayCapture(displayID)
        guard result == .success else {
            throw StudioError("Screens could not reserve \(screen.localizedName) (macOS error \(result.rawValue)).")
        }
        capturedDisplay = displayID
        // Quartz covers a captured display with a shield. Put the audience picture above it.
        level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isExcludedFromWindowsMenu = true
        ignoresMouseEvents = true
        setFrame(screen.frame, display: false)
    }

    required init?(coder: NSCoder) { nil }

    override func close() {
        super.close()
        if let id = capturedDisplay {
            capturedDisplay = nil
            CGDisplayRelease(id)
        }
    }
}
#endif
