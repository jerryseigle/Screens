#if os(macOS)
import AppKit

/// The width of the service sidebar in a wide Mac window. The operator drags its edge to resize it; these read and
/// set the same width, so a drag and set_service_sidebar_width agree.
@MainActor
enum ServiceSidebarWidth {
    /// The narrowest and widest the sidebar can be, matching the limits on its column in the workspace.
    static let range: ClosedRange<Double> = 220...340

    /// The split view macOS draws the sidebar with.
    private static func splitView() -> NSSplitView? {
        guard let root = OperatorInterface.activeWindow?.contentView else { return nil }
        var queue: [NSView] = [root]
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let split = view as? NSSplitView, split.isVertical, split.arrangedSubviews.count > 1 { return split }
            queue.append(contentsOf: view.subviews)
        }
        return nil
    }

    /// The open sidebar's width in points, or nil when the window shows no sidebar.
    static func current() -> Double? {
        guard let split = splitView(), let sidebar = split.arrangedSubviews.first,
              !sidebar.isHidden, !split.isSubviewCollapsed(sidebar), sidebar.frame.width > 1 else { return nil }
        return Double(sidebar.frame.width.rounded())
    }

    /// Moves the sidebar's edge as dragging it does, within the sidebar's limits, and returns the width macOS gave it.
    @discardableResult
    static func set(_ width: Double) throws -> Double {
        guard let split = splitView() else {
            throw StudioError("Open the Screens window first.")
        }
        guard current() != nil else { throw StudioError("Open the service sidebar first, with View › Show Sidebar.") }
        split.setPosition(CGFloat(min(max(width, range.lowerBound), range.upperBound)), ofDividerAt: 0)
        split.layoutSubtreeIfNeeded()
        return current() ?? width
    }
}
#else
import SwiftUI

/// The width of the service sidebar on iPad. iPadOS draws the sidebar's column itself, so the width
/// chosen here becomes the column's width, as dragging the edge does on Mac.
@MainActor
final class ServiceSidebarWidth: ObservableObject {
    static let shared = ServiceSidebarWidth()
    static let range: ClosedRange<Double> = 220...340
    /// The width chosen with set_service_sidebar_width, or nil for the width that follows the appearance setting.
    @Published private(set) var chosen: Double?
    /// The width the sidebar was last drawn at.
    var drawn: Double?

    static func current() -> Double? {
        guard !DeskNavigation.shared.sidebarHidden else { return nil }
        return shared.chosen ?? shared.drawn
    }

    @discardableResult
    static func set(_ width: Double) throws -> Double {
        guard !DeskNavigation.shared.sidebarHidden else { throw StudioError("Open the service sidebar first, with View › Show Sidebar.") }
        let width = min(max(width, range.lowerBound), range.upperBound)
        shared.chosen = width
        return width
    }
}
#endif
