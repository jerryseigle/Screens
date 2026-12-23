#if os(iOS)
import SwiftUI
import UIKit
import WebKit

/// The iPad and iPhone half of OperatorInterface, as MacOperatorInterface is the Mac's: it reads the operator window's
/// controls through UIKit's accessibility, so get_operator_interface, activate_operator_control and
/// scroll_operator_area work the same on every device.
struct OperatorWindowAnchor: UIViewRepresentable {
    final class Anchor: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { return }
            OperatorInterface.windows.add(window)
            // iPadOS shows only one column at a time in a narrow window. Telling it the
            // window has regular width keeps the Mac's layout, with the service, slides and displays side by side.
            // An iPhone has a layout of its own (PhoneWorkspace).
            if !PhoneLayout.isPhone { window.traitOverrides.horizontalSizeClass = .regular }
        }
    }
    func makeUIView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.isUserInteractionEnabled = false
        anchor.isAccessibilityElement = false
        return anchor
    }
    func updateUIView(_ view: Anchor, context: Context) {}
}

extension OperatorInterface {
    static var activeWindow: UIWindow? {
        let visible = windows.allObjects.filter { !$0.isHidden && $0.windowScene?.activationState != .background }
        return visible.first(where: \.isKeyWindow)
            ?? visible.first { $0.windowScene?.activationState == .foregroundActive } ?? visible.first
    }

    /// Brings the operator window to the front, for a button in another window, such as Settings, that opens a page there.
    /// It may be behind another window filling the screen, such as Settings.
    static func bringForward() {
        // On iPhone what is in front is a page over the same window.
        if PhoneLayout.isPhone { return PhoneLayout.shared.show(nil) }
        let behind = windows.allObjects.first { $0.windowScene.map { $0.activationState != .unattached } ?? false }
        if let session = (activeWindow ?? behind)?.windowScene?.session {
            UIApplication.shared.requestSceneSessionActivation(session, userActivity: nil, options: nil)
            return
        }
        // iPadOS can reopen Settings by itself after Screens starts, before the operator's window is back. Bring back
        // the operator's saved window then, or open a new one.
        let others = AppWindows.singleWindowSessions
        let saved = UIApplication.shared.openSessions.first { session in
            session.role == .windowApplication && !others.contains(session)
        }
        UIApplication.shared.requestSceneSessionActivation(saved, userActivity: nil, options: nil)
    }

    static func contentSize(_ window: UIWindow) -> CGSize { window.bounds.size }

    /// A sheet, alert or pop-up is over the window.
    static func modalActive(_ window: UIWindow) -> Bool { window.rootViewController?.presentedViewController != nil }

    static func visibleControls(_ window: UIWindow) -> [Control] {
        var controls: [Control] = []
        var visited = Set<ObjectIdentifier>()
        let clip = window.convert(window.bounds, to: window.screen.coordinateSpace)
        func inspect(_ raw: Any, within clip: CGRect) {
            guard let object = raw as? NSObject, visited.insert(ObjectIdentifier(object)).inserted else { return }
            let view = raw as? UIView
            if let view, view.isHidden || view.alpha < 0.01 || view is WKWebView { return }
            if object.accessibilityElementsHidden { return }
            let frame = object.accessibilityFrame
            if !frame.isEmpty && !frame.intersects(clip) { return }
            let traits = object.accessibilityTraits
            if raw is UITextInput || traits.contains(.searchField) {
                controls.append(Control(["role": traits.contains(.searchField) ? "search field" : "text field", "enabled": !traits.contains(.notEnabled)]))
                return
            }
            if object.isAccessibilityElement {
                var record: JSONRecord = ["role": role(traits)]
                record["identifier"] = (object as? UIAccessibilityIdentification)?.accessibilityIdentifier.flatMap { $0.isEmpty ? nil : $0 }
                record["label"] = displayText(object.accessibilityLabel)
                record["value"] = displayText(object.accessibilityValue)
                record["enabled"] = !traits.contains(.notEnabled)
                if traits.contains(.selected) { record["selected"] = true }
                let navigation = traits.contains(.button) && isNavigationButton(record["label"] as? String)
                if navigation, !traits.contains(.notEnabled) {
                    controls.append(Control(record, owner: object, operation: "activate") { object.accessibilityActivate() })
                } else { controls.append(Control(record)) }
                return
            }
            let next: CGRect = raw is UIScrollView && !frame.isEmpty ? clip.intersection(frame) : clip
            let children: [Any] = object.accessibilityElements ?? view?.subviews ?? []
            for child in children { inspect(child, within: next) }
        }
        inspect(window, within: clip)
        return controls
    }

    private static func role(_ traits: UIAccessibilityTraits) -> String {
        if traits.contains(.header) { return "heading" }
        if traits.contains(.link) { return "link" }
        if traits.contains(.adjustable) { return "slider" }
        if traits.contains(.button) { return "button" }
        if traits.contains(.image) { return "image" }
        if traits.contains(.tabBar) { return "tab bar" }
        return "static text"
    }

    static func scrollAreas(_ window: UIWindow) -> [ScrollArea] {
        var result: [ScrollArea] = []
        func visit(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01, !(view is WKWebView), !(view is UITextInput) else { return }
            if let scroll = view as? UIScrollView {
                let inset = scroll.adjustedContentInset
                let range = CGSize(width: max(0, scroll.contentSize.width + inset.left + inset.right - scroll.bounds.width),
                                   height: max(0, scroll.contentSize.height + inset.top + inset.bottom - scroll.bounds.height))
                if range.width > 0.5 || range.height > 0.5 {
                    let x = normalized(scroll.contentOffset.x + inset.left, in: range.width)
                    let y = normalized(scroll.contentOffset.y + inset.top, in: range.height)
                    let rect = scroll.convert(scroll.bounds, to: window)
                    result.append(ScrollArea(view: scroll, position: CGPoint(x: x, y: y), range: range, frame: rect))
                }
            }
            for child in view.subviews { visit(child) }
        }
        visit(window)
        return result
    }

    static func move(_ area: ScrollArea, to position: CGPoint) {
        let scroll = area.view
        let inset = scroll.adjustedContentInset
        scroll.setContentOffset(CGPoint(x: position.x * area.range.width - inset.left, y: position.y * area.range.height - inset.top), animated: false)
    }
}
#endif
