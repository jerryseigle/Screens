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

    /// Over the operator's own screen, the window takes the mouse so it can show the X. Anywhere else it ignores it.
    func setExit(_ exit: (() -> Void)?) {
        let cover = contentView?.subviews.first { $0 is OperatorScreenCover }
        ignoresMouseEvents = exit == nil
        if let exit, cover == nil, let content = contentView { content.addSubview(OperatorScreenCover(frame: content.bounds, exit: exit)) }
        else if exit == nil { cover?.removeFromSuperview() }
    }
}
#endif
