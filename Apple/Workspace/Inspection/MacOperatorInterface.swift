#if os(macOS)
import AppKit
import SwiftUI
import WebKit

struct OperatorWindowAnchor: NSViewRepresentable {
    let layout: WorkspaceLayout
    final class Anchor: NSView {
        var layoutClass: WorkspaceLayout? { didSet { recordLayout() } }
        func recordLayout() {
            if let window, let layoutClass { OperatorInterface.record(layoutClass, for: window) }
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            recordLayout()
        }
    }
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.layoutClass = layout }
}

/// Capture only a menu opened by an identified control on the operator window.
@MainActor
private final class OperatorPopupMenu: NSObject {
    static let shared = OperatorPopupMenu()
    weak var menu: NSMenu?
    weak var window: NSWindow?
    private var opening = false

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(began), name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(ended), name: NSMenu.didEndTrackingNotification, object: nil)
    }

    func open(on window: NSWindow, action: @escaping () -> Void) {
        // AppKit may run a tracking loop until the menu closes. Let the caller
        // receive its acknowledgement before asking AppKit to show the menu.
        DispatchQueue.main.async { [weak window] in
            guard let window, window.isVisible, !OperatorInterface.modalActive(window) else { return }
            self.window = window
            self.opening = true
            defer { self.opening = false }
            action()
        }
    }

    @objc private func began(_ notification: Notification) {
        if opening && menu == nil { menu = notification.object as? NSMenu }
    }

    @objc private func ended(_ notification: Notification) {
        if let ended = notification.object as? NSMenu, ended === menu { menu = nil }
    }
}

extension OperatorInterface {
    static var activeWindow: NSWindow? {
        let visible = windows.allObjects.filter { $0.isVisible && !$0.isMiniaturized }
        return visible.first(where: \.isKeyWindow) ?? visible.first(where: \.isMainWindow) ?? visible.first
    }

    /// Brings the operator window to the front, for a button in another window, such as Settings, that opens a page there.
    static func bringForward() { activeWindow?.makeKeyAndOrderFront(nil) }

    static func contentSize(_ window: NSWindow) -> CGSize { window.contentView?.bounds.size ?? .zero }
    static func modalActive(_ window: NSWindow) -> Bool { window.attachedSheet != nil || NSApp.modalWindow != nil }

    private static func popovers(of window: NSWindow) -> [NSWindow] {
        (window.childWindows ?? []).filter { $0.isVisible && $0.className.contains("Popover") }
    }

    static func visibleControls(_ window: NSWindow) -> [Control] {
        guard let root = window.contentView else { return [] }
        let bounds = window.convertToScreen(root.convert(root.visibleRect, to: nil))
        var controls: [Control] = []
        var visited = Set<ObjectIdentifier>()
        let privateRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
        func inspect(_ raw: Any, within clip: CGRect, in host: NSWindow) {
            guard let object = raw as? NSObject, visited.insert(ObjectIdentifier(object)).inserted else { return }
            // SwiftUI supplies virtual elements that implement the individual public
            // accessibility methods without conforming to the aggregate AppKit protocol.
            let node: AnyObject = object
            let view = raw as? NSView
            if let view, view.window !== host || view.isHiddenOrHasHiddenAncestor || view is WKWebView { return }
            let role = node.accessibilityRole?()?.rawValue ?? ""
            if role == "AXWebArea" || role == "AXSheet" || role == "AXWindow" || role == "AXMenuBar" { return }
            let frame = node.accessibilityFrame?() ?? .zero
            if !frame.isEmpty && !frame.intersects(clip) { return }
            if privateRoles.contains(role) || node.accessibilitySubrole?()?.rawValue == "AXSecureTextField" || raw is NSTextInputClient {
                controls.append(Control(["role": role.isEmpty ? "AXTextField" : role, "enabled": (node.isAccessibilityEnabled?() ?? false)]))
                return
            }
            var children: [Any] = node.accessibilityChildren?() ?? []
            // In a pop-up, SwiftUI can leave scrolling content out of the accessibility children
            // of the view that hosts it, so the walk continues through that view's subviews.
            if children.isEmpty, host !== window, let view, !(view is NSScroller) { children = view.subviews }
            if let scroll = view as? NSScrollView, let document = scroll.documentView {
                children.append(contentsOf: scroll.accessibilityContents() ?? [])
                children.append(document)
            }
            let container = ["AXGroup", "AXScrollArea", "AXList", "AXOutline", "AXSplitGroup", "AXTable", "AXLayoutArea", "AXUnknown", ""].contains(role)
            if !container || !children.isEmpty && role != "" {
                var record: JSONRecord = ["role": role]
                // SwiftUI can return attributed text even for AppKit getters declared to return a string.
                func text(_ selector: Selector) -> String? {
                    guard object.responds(to: selector) else { return nil }
                    return displayText(object.perform(selector)?.takeUnretainedValue())
                }
                record["identifier"] = text(#selector(NSAccessibilityProtocol.accessibilityIdentifier))
                // A container can synthesize a label from the text fields it contains.
                if !container {
                    record["label"] = text(#selector(NSAccessibilityProtocol.accessibilityLabel)) ?? text(#selector(NSAccessibilityProtocol.accessibilityTitle))
                    record["value"] = text(#selector(NSAccessibilityProtocol.accessibilityValue))
                    record["enabled"] = (node.isAccessibilityEnabled?() ?? false)
                    if (node.isAccessibilitySelected?() ?? false) { record["selected"] = true }
                }
                if !container || record["identifier"] != nil {
                    let menu = ["AXMenuButton", "AXPopUpButton"].contains(role)
                    let disclosure = role == "AXDisclosureTriangle"
                    let navigation = role == "AXButton" && isNavigationButton(record["label"] as? String)
                    if (node.isAccessibilityEnabled?() ?? false) && (menu || disclosure || navigation) {
                        let action = menu ? "open_menu" : (disclosure ? "toggle_disclosure" : "activate")
                        controls.append(Control(record, owner: node, operation: action) {
                            if menu {
                                OperatorPopupMenu.shared.open(on: window) {
                                    if node.accessibilityPerformShowMenu?() != true { _ = node.accessibilityPerformPress?() }
                                }
                                return true
                            }
                            return node.accessibilityPerformPress?() ?? false
                        })
                    } else { controls.append(Control(record)) }
                }
            }
            let nextClip = role == "AXScrollArea" && !frame.isEmpty ? clip.intersection(frame) : clip
            for child in children { inspect(child, within: nextClip, in: host) }
        }
        inspect(root, within: bounds, in: window)
        // The title toolbar is a sibling of the content view in the window's accessibility tree.
        if window.toolbar?.isVisible == true {
            for child in window.accessibilityChildren() ?? [] where (child as AnyObject).accessibilityRole?() == .toolbar {
                inspect(child, within: window.frame, in: window)
            }
            for accessory in window.titlebarAccessoryViewControllers {
                let view = accessory.view
                if ["workspace-title", "workspace-clock"].contains(view.accessibilityIdentifier()) {
                    inspect(view, within: window.frame, in: window)
                }
            }
        }
        // A pop-up such as Themes is drawn in its own small window attached to the operator window.
        for popover in popovers(of: window) {
            if let content = popover.contentView { inspect(content, within: popover.frame, in: popover) }
        }
        // These menus are defined by ScreensApp. The system's Services and recent-document menus are excluded.
        func appendMenu(_ menu: NSMenu, path: String, allowed: Set<String>? = nil, enabled: Bool = true) {
            for item in menu.items where !item.isHidden && !item.isSeparatorItem {
                if let allowed, !allowed.contains(item.title) { continue }
                let label = path + " › " + item.title
                let available = enabled && item.isEnabled
                let record: JSONRecord = ["role": "AXMenuItem", "label": label, "enabled": available, "selected": item.state == .on]
                if available, item.submenu == nil, item.action != nil {
                    controls.append(Control(record, owner: item, operation: "select_menu_item") {
                        guard item.isEnabled, let index = item.menu?.items.firstIndex(of: item) else { return false }
                        OperatorPopupMenu.shared.menu?.cancelTracking()
                        menu.performActionForItem(at: index)
                        return true
                    })
                } else { controls.append(Control(record)) }
                if let submenu = item.submenu { appendMenu(submenu, path: label, enabled: available) }
            }
        }
        if let menu = OperatorPopupMenu.shared.menu, OperatorPopupMenu.shared.window === window {
            controls.append(Control(["role": "AXMenu", "label": "Close menu", "enabled": true], owner: menu, operation: "close_menu") {
                menu.cancelTracking()
                return true
            })
            appendMenu(menu, path: "Open menu")
        }
        let editTitles = Set(["Undo edit", "Redo edit", "Copy Slide", "Paste Slide", "Duplicate Slide",
                             "Bold", "Italic", "Underline", "Strikethrough", "Clear Formatting"])
            .union(EditorSlideCommands.CanvasMenuTitle.allCases.map(\.rawValue))
        // View's own items are Screens' modes and panels; the system adds Enter Full Screen, which stays out.
        let viewTitles = Set(["Run", "Edit", "Bible", "Media Browser", "Themes…", "Show Sidebar", "Hide Sidebar", "Show Mode",
                              "Customize Toolbar…"])
        for item in NSApp.mainMenu?.items ?? [] {
            guard let menu = item.submenu else { continue }
            if ["Presentation", "Displays"].contains(item.title) { appendMenu(menu, path: item.title) }
            else if item.title == "Edit" { appendMenu(menu, path: item.title, allowed: editTitles) }
            else if item.title == "View" { appendMenu(menu, path: item.title, allowed: viewTitles) }
        }
        return controls
    }

    static func scrollAreas(_ window: NSWindow) -> [ScrollArea] {
        guard let root = window.contentView else { return [] }
        var result: [ScrollArea] = []
        func visit(_ view: NSView) {
            guard !view.isHidden, view.alphaValue > 0, !view.visibleRect.isEmpty, !(view is WKWebView),
                  !(view is NSTextInputClient), !(view is NSSecureTextField) else { return }
            if let scroll = view as? NSScrollView, let doc = scroll.documentView, !(doc is NSTextInputClient) {
                let visible = scroll.documentVisibleRect
                let range = CGSize(width: max(0, doc.bounds.width - visible.width), height: max(0, doc.bounds.height - visible.height))
                if range.width > 0.5 || range.height > 0.5 {
                    let x = normalized(visible.minX - doc.bounds.minX, in: range.width)
                    let y = normalized(doc.isFlipped ? visible.minY - doc.bounds.minY : doc.bounds.maxY - visible.maxY, in: range.height)
                    // Popovers have their own window coordinates. Report every area relative to the requested window.
                    guard let host = scroll.window else { return }
                    let global = host.convertToScreen(scroll.convert(scroll.visibleRect, to: nil))
                    let rect = root.convert(window.convertFromScreen(global), from: nil)
                    let top = root.isFlipped ? rect.minY - root.bounds.minY : root.bounds.maxY - rect.maxY
                    result.append(ScrollArea(view: scroll, position: CGPoint(x: x, y: y), range: range,
                                             frame: CGRect(x: rect.minX, y: top, width: rect.width, height: rect.height)))
                }
            }
            for child in view.subviews { visit(child) }
        }
        visit(root)
        for popup in popovers(of: window) {
            if let content = popup.contentView { visit(content) }
        }
        return result
    }

    static func move(_ area: ScrollArea, to position: CGPoint) {
        let scroll = area.view
        guard let doc = scroll.documentView else { return }
        var target = scroll.documentVisibleRect
        target.origin.x = doc.bounds.minX + position.x * area.range.width
        target.origin.y = doc.bounds.minY + (doc.isFlipped ? position.y : 1 - position.y) * area.range.height
        let clip = scroll.contentView
        clip.scroll(to: clip.constrainBoundsRect(clip.convert(target, from: doc)).origin)
        scroll.reflectScrolledClipView(clip)
    }
}
#endif
