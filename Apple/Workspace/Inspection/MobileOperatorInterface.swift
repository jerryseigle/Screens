#if os(iOS)
import SwiftUI
import UIKit
import WebKit

struct OperatorWindowAnchor: UIViewRepresentable {
    let layout: WorkspaceLayout
    final class Anchor: UIView {
        var layoutClass: WorkspaceLayout? { didSet { recordLayout() } }
        func recordLayout() {
            if let window, let layoutClass { OperatorInterface.record(layoutClass, for: window) }
        }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            recordLayout()
        }
    }
    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ view: Anchor, context: Context) { view.layoutClass = layout }
}

extension OperatorInterface {
    static var activeWindow: UIWindow? {
        let active = windows.allObjects.filter { !$0.isHidden && $0.windowScene?.activationState == .foregroundActive }
        return active.first(where: \.isKeyWindow) ?? active.first
    }

    static func contentSize(_ window: UIWindow) -> CGSize { window.bounds.size }
    static func modalActive(_ window: UIWindow) -> Bool { window.rootViewController?.presentedViewController != nil }

    static func visibleControls(_ window: UIWindow) -> [Control] {
        var controls: [Control] = []
        var visited = Set<ObjectIdentifier>()
        func appendMenu(_ menu: UIMenu, on button: UIButton, path: String, enabled: Bool) {
            for child in menu.children {
                let label = path + " › " + child.title
                if let submenu = child as? UIMenu {
                    appendMenu(submenu, on: button, path: label, enabled: enabled)
                } else if let action = child as? UIAction, !action.attributes.contains(.hidden) {
                    let available = enabled && !action.attributes.contains(.disabled)
                    let fields: JSONRecord = ["role": "menuItem", "label": label, "enabled": available, "selected": action.state == .on]
                    if available {
                        controls.append(Control(fields, owner: action, operation: "select_menu_item") {
                            guard button.window === window, button.isEnabled else { return false }
                            button.sendAction(action)
                            return true
                        })
                    } else { controls.append(Control(fields)) }
                }
            }
        }
        func inspect(_ node: NSObject, within clip: CGRect) {
            guard visited.insert(ObjectIdentifier(node)).inserted, !node.accessibilityElementsHidden else { return }
            let view = node as? UIView
            if let view, view.isHidden || view.alpha == 0 || view is WKWebView || view.window !== window { return }
            let frame: CGRect
            if let view { frame = view.convert(view.bounds, to: window) }
            else { frame = window.convert(node.accessibilityFrame, from: window.screen.coordinateSpace) }
            if !frame.isEmpty && !frame.intersects(clip) { return }
            let traits = node.accessibilityTraits
            // SwiftUI text controls can vend accessibility elements independent of their backing text view.
            if node is UITextInput || node is UISearchBar || node.accessibilityTextualContext != nil {
                controls.append(Control(["role": "textEntry", "enabled": !traits.contains(.notEnabled)]))
                return
            }
            let nextClip = view?.clipsToBounds == true && !frame.isEmpty ? clip.intersection(frame) : clip
            if node.isAccessibilityElement {
                let role: String
                if traits.contains(.button) { role = "button" }
                else if traits.contains(.adjustable) { role = "adjustable" }
                else if traits.contains(.staticText) { role = "text" }
                else if traits.contains(.image) { role = "image" }
                else if traits.contains(.header) { role = "heading" }
                else { role = "element" }
                var record: JSONRecord = ["role": role, "enabled": !traits.contains(.notEnabled), "selected": traits.contains(.selected)]
                // Only known non-editable native control roles may supply labels/values.
                if role != "element" {
                    record["label"] = displayText(node.accessibilityLabel)
                    record["value"] = displayText(node.accessibilityValue)
                }
                record["identifier"] = (node as? UIAccessibilityIdentification)?.accessibilityIdentifier
                if let button = node as? UIButton, let menu = button.menu, button.showsMenuAsPrimaryAction {
                    if button.isEnabled, !traits.contains(.notEnabled) {
                        controls.append(Control(record, owner: node, operation: "open_menu") {
                            if #available(iOS 17.4, *) { button.performPrimaryAction(); return true }
                            return button.accessibilityActivate()
                        })
                    } else { controls.append(Control(record)) }
                    appendMenu(menu, on: button, path: button.accessibilityLabel ?? "Menu", enabled: button.isEnabled && !traits.contains(.notEnabled))
                } else if traits.contains(.button), !traits.contains(.notEnabled), isNavigationButton(record["label"] as? String) {
                    controls.append(Control(record, owner: node, operation: "activate") { node.accessibilityActivate() })
                } else { controls.append(Control(record)) }
                return
            }
            if let children = node.accessibilityElements, !children.isEmpty {
                for case let child as NSObject in children { inspect(child, within: nextClip) }
            } else {
                let count = node.accessibilityElementCount()
                if count > 0 && count != NSNotFound {
                    for index in 0..<count {
                        if let child = node.accessibilityElement(at: index) as? NSObject { inspect(child, within: nextClip) }
                    }
                } else if let view {
                    for child in view.subviews { inspect(child, within: nextClip) }
                }
            }
        }
        if let root = window.rootViewController?.view { inspect(root, within: window.bounds) }
        return controls
    }

    static func scrollAreas(_ window: UIWindow) -> [ScrollArea] {
        var result: [ScrollArea] = []
        func visit(_ view: UIView, within clip: CGRect) {
            guard !view.isHidden, view.alpha > 0, !(view is WKWebView), !(view is UITextInput), !(view is UISearchBar) else { return }
            let rect = view.convert(view.bounds, to: window)
            let visible = rect.intersection(clip)
            if visible.isEmpty { return }
            if let scroll = view as? UIScrollView, scroll.isScrollEnabled {
                let inset = scroll.adjustedContentInset
                let range = CGSize(width: max(0, scroll.contentSize.width + inset.left + inset.right - scroll.bounds.width),
                                   height: max(0, scroll.contentSize.height + inset.top + inset.bottom - scroll.bounds.height))
                if range.width > 0.5 || range.height > 0.5 {
                    let position = CGPoint(x: normalized(scroll.contentOffset.x + inset.left, in: range.width),
                                           y: normalized(scroll.contentOffset.y + inset.top, in: range.height))
                    result.append(ScrollArea(view: scroll, position: position, range: range, frame: visible))
                }
            }
            for child in view.subviews { visit(child, within: view.clipsToBounds ? visible : clip) }
        }
        if let root = window.rootViewController?.view { visit(root, within: window.bounds) }
        return result
    }

    static func move(_ area: ScrollArea, to position: CGPoint) {
        let scroll = area.view
        let inset = scroll.adjustedContentInset
        scroll.setContentOffset(CGPoint(x: position.x * area.range.width - inset.left,
                                        y: position.y * area.range.height - inset.top), animated: false)
        scroll.layoutIfNeeded()
    }
}
#endif
