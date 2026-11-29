#if os(macOS)
import AppKit

/// Covers a routed monitor while keeping system shortcuts available on the operator desktop.
@MainActor
final class AudienceWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        // A Quartz display capture also excludes macOS services such as interactive screenshots.
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isExcludedFromWindowsMenu = true
        ignoresMouseEvents = true
        setFrame(screen.frame, display: false)
    }

    required init?(coder: NSCoder) { nil }
}
#endif
