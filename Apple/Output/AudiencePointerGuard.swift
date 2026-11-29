#if os(macOS)
import AppKit
import CoreGraphics

/// Keeps the operator's pointer on the usable desktop while physical outputs are open.
@MainActor
final class AudiencePointerGuard: NSObject {
    private var audienceFrames: [CGRect] = []
    private var operatorFrames: [CGRect] = []
    private var desktopTop: CGFloat = 0
    private var timer: Timer?
    private var hidCursor = false

    override init() {
        super.init()
        let notifications = NotificationCenter.default
        notifications.addObserver(self, selector: #selector(resume),
                                  name: NSApplication.didBecomeActiveNotification, object: nil)
        notifications.addObserver(self, selector: #selector(suspend),
                                  name: NSApplication.willResignActiveNotification, object: nil)
        notifications.addObserver(self, selector: #selector(suspend),
                                  name: NSApplication.willTerminateNotification, object: nil)
    }

    func update(audienceScreenIDs: Set<String>) {
        let screens = NSScreen.screens
        desktopTop = screens.first?.frame.maxY ?? 0
        audienceFrames.removeAll()
        operatorFrames.removeAll()
        for screen in screens {
            if let id = OutputRouter.screenID(screen), audienceScreenIDs.contains(id) {
                audienceFrames.append(screen.frame)
            } else {
                operatorFrames.append(screen.frame)
            }
        }
        resume()
    }

    @objc private func resume() {
        guard !audienceFrames.isEmpty, NSApp?.isActive == true else { suspend(); return }
        if timer == nil {
            // Passive windows do not reliably receive movement events during menus and drags.
            let watch = Timer(timeInterval: 1.0 / 60, target: self, selector: #selector(updatePointer), userInfo: nil, repeats: true)
            timer = watch
            RunLoop.main.add(watch, forMode: .common)
        }
        updatePointer()
    }

    @objc private func suspend() {
        timer?.invalidate()
        timer = nil
        showCursor()
    }

    @objc private func updatePointer() {
        let pointer = NSEvent.mouseLocation
        guard audienceFrames.contains(where: { $0.contains(pointer) }) else { showCursor(); return }

        // Quartz takes top-left desktop coordinates. AppKit measures up from the bottom.
        if let safe = Self.nearestAllowedPoint(to: pointer, in: operatorFrames),
           CGWarpMouseCursorPosition(CGPoint(x: safe.x, y: desktopTop - safe.y)) == .success {
            showCursor()
        } else if !hidCursor {
            // When every monitor carries an output, there is no operator screen to move to.
            NSCursor.hide()
            hidCursor = true
        }
    }

    private func showCursor() {
        guard hidCursor else { return }
        NSCursor.unhide()
        hidCursor = false
    }

    static func nearestAllowedPoint(to pointer: CGPoint, in frames: [CGRect]) -> CGPoint? {
        frames.map { frame in
            let interior = frame.insetBy(dx: 6, dy: 6)
            return CGPoint(x: min(interior.maxX, max(interior.minX, pointer.x)),
                           y: min(interior.maxY, max(interior.minY, pointer.y)))
        }.min {
            hypot($0.x - pointer.x, $0.y - pointer.y) < hypot($1.x - pointer.x, $1.y - pointer.y)
        }
    }
}
#endif
