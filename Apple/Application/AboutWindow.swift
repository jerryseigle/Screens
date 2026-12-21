#if os(macOS)
import AppKit
import QuartzCore
#else
import UIKit
#endif
import SwiftUI

/// About ChurchPolished Screens: a compact card that expands downward to show the license or the acknowledgments.
/// The app menu item, the window's buttons and the about commands all change this one state.
@MainActor
final class AboutWindow: NSObject, ObservableObject {
    static let shared = AboutWindow()
    static let width: CGFloat = 420
    static let documentHeight: CGFloat = 300
    static let bottomInset: CGFloat = 22

    @Published private(set) var section: AboutSection?
    /// The document on screen. It trails `section` while collapsing, so the window closes over the text instead of an empty gap.
    @Published private(set) var shownSection: AboutSection?
    @Published private(set) var versionCopied = false
    private var copyReset: Task<Void, Never>?
    private weak var commandStore: StudioStore?
    #if os(macOS)
    private var window: NSWindow?
    private var collapsedHeight: CGFloat = 0

    var visible: Bool { window?.isVisible == true }
    var visibleWindow: NSWindow? { visible ? window : nil }
    #else
    /// The About window on iPad, a window of its own as on Mac.
    static let windowID = "about"
    @Published fileprivate(set) var isOpen = false
    fileprivate weak var hostWindow: UIWindow?

    var visible: Bool { isOpen }
    var visibleWindow: UIWindow? { isOpen ? hostWindow : nil }

    func show() {
        AppWindows.open(Self.windowID)
        isOpen = true
    }

    func close() { AppWindows.dismiss(Self.windowID) }

    /// The operator closed the window: the next opening starts compact.
    fileprivate func closed() {
        isOpen = false
        section = nil
        shownSection = nil
    }

    func setSection(_ choice: AboutSection?) {
        guard choice != section else { return }
        section = choice
        shownSection = choice
    }
    #endif

    #if os(macOS)
    func show() {
        let window = window ?? makeWindow()
        self.window = window
        // Ordering the window front without activating Screens leaves another app the operator is using in front.
        window.makeKeyAndOrderFront(nil)
        objectWillChange.send()
    }

    func close() {
        window?.performClose(nil)
    }

    func setSection(_ choice: AboutSection?) {
        guard choice != section else { return }
        let resizes = (section == nil) != (choice == nil)
        section = choice
        if choice != nil { shownSection = choice }
        guard resizes else { return }
        resize(animated: true) { [weak self] in
            if self?.section == nil { self?.shownSection = nil }
        }
    }

    #endif

    @discardableResult
    func copyVersion() -> String {
        let text = AboutScreens.versionReport
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
        versionCopied = true
        copyReset?.cancel()
        copyReset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            self?.versionCopied = false
        }
        return text
    }

    #if os(macOS)
    func windowWillClose(_ notification: Notification) {
        // The next opening starts compact.
        section = nil
        shownSection = nil
        resize(animated: false)
        objectWillChange.send()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 400),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "About \(AboutScreens.name)"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        // The hosting view sits in a plain container so its layout never resizes the window;
        // the window alone animates between the compact and expanded heights.
        let host = NSHostingView(rootView: AboutView(about: self))
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        let container = NSView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 400))
        host.frame = container.bounds
        container.addSubview(host)
        window.contentView = container
        window.delegate = self
        // The compact height is whatever the credits need at this width; the document adds a fixed height below.
        let measure = NSHostingView(rootView: AboutIdentity(about: self).frame(width: Self.width).preferredColorScheme(.dark))
        collapsedHeight = ceil(measure.fittingSize.height)
        // The content runs under the transparent title bar, so the frame and the content are the same size.
        window.setFrame(NSRect(x: 0, y: 0, width: Self.width, height: collapsedHeight), display: false)
        window.center()
        return window
    }

    private func resize(animated: Bool, completion: @escaping @MainActor () -> Void = {}) {
        guard let window else { return completion() }
        let height = collapsedHeight + (section == nil ? 0 : Self.documentHeight + Self.bottomInset)
        // Grow downward from the top edge, then keep the whole window on its monitor.
        var frame = NSRect(x: window.frame.minX, y: window.frame.maxY - height, width: Self.width, height: height)
        if let area = (window.screen ?? NSScreen.main)?.visibleFrame {
            if frame.minY < area.minY { frame.origin.y = area.minY }
            if frame.maxY > area.maxY { frame.origin.y = area.maxY - frame.height }
        }
        guard animated, window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.setFrame(frame, display: true)
            return completion()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.24
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(frame, display: true)
        } completionHandler: {
            MainActor.assumeIsolated { completion() }
        }
    }
    #endif

    // MARK: - Commands

    func register(in store: StudioStore) {
        let sectionChoices = ["none"] + AboutSection.allCases.map(\.rawValue)
        let coordinates = [
            CommandField("x", "number", "Left edge in global Mac desktop points."),
            CommandField("y", "number", "Bottom edge in global Mac desktop points.")
        ]
        let state = CommandField.structure([
            CommandField("visible", "boolean", "About ChurchPolished Screens is open."),
            CommandField("frame", schema: CommandField.structure(coordinates + [
                CommandField("width", "number", "Window width in points."), CommandField("height", "number", "Window height in points.")
            ]), required: false),
            CommandField("section", "string", "The document expanded below the credits, or none for the compact window.", choices: sectionChoices),
            CommandField("sections", "array", "Documents the window can expand to show, in button order.", items: CommandField.structure([
                CommandField("id", "string", "Section ID for show_about_window."),
                CommandField("title", "string", "The button label.")
            ])),
            CommandField("app_name", "string", "The application name shown under the icon."),
            CommandField("version", "string", "The marketing version."),
            CommandField("build", "string", "The build number."),
            CommandField("version_line", "string", "The version exactly as the window shows it."),
            CommandField("summary", "string", "The one-line description under the version."),
            CommandField("detail", "string", "The sentence that follows the summary."),
            CommandField("created_by", "string", "The Created by row."),
            CommandField("copyright", "string", "The Copyright row."),
            CommandField("license_name", "string", "The License row."),
            CommandField("notice", "string", "The notice under the credits."),
            CommandField("version_copied", "boolean", "The version was just copied and the window shows a checkmark beside it.")
        ])
        store.registerNativeTool(name: "get_about_window", description: "Read About ChurchPolished Screens: whether it is open, which document is expanded, and every line of its credits.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { [unowned self] _ in snapshot() }
        store.registerNativeTool(
            name: "show_about_window",
            description: "Open or close About ChurchPolished Screens, as its app menu item and close button do, and expand the License or Acknowledgments text below the credits or collapse it with none. Opening it does not bring Screens in front of another app.",
            inputs: CommandField.structure([
                CommandField("visible", "boolean", "Open (true, the default) or close (false) the window.", required: false),
                CommandField("section", "string", "Expand this document, or none to collapse. Omit to keep the current one.", required: false, choices: sectionChoices)
            ]),
            outputSchema: state
        ) { [unowned self, weak store] args in
            let requested = (args["section"] as? String).map { AboutSection(rawValue: $0) }
            guard args["visible"] as? Bool ?? true else {
                if let requested, requested != nil { throw StudioError("Open the About window to expand a section.") }
                close()
                return snapshot()
            }
            commandStore = store
            show()
            if let requested { setSection(requested) }
            return snapshot()
        }
        store.registerNativeTool(name: "move_about_window", description: "Move the open About window as dragging its background does. Reads back the frame accepted by macOS. Use get_operator_window for monitor frames.",
                                 inputs: CommandField.structure(coordinates), outputSchema: state) { [unowned self] args in
            #if os(iOS)
            guard visibleWindow != nil else { throw StudioError("Open the About window first.") }
            throw StudioError("iPadOS places its windows itself. Drag the window by its top edge to move it.")
            #else
            guard let window = visibleWindow else { throw StudioError("Open the About window first.") }
            let values = CommandValues(raw: args)
            let origin = CGPoint(x: values.number("x", default: window.frame.minX), y: values.number("y", default: window.frame.minY))
            let requested = CGRect(origin: origin, size: window.frame.size)
            guard let screen = OperatorWindowCommands.screen(overlapping: requested) else {
                throw StudioError("Choose a position on a connected screen.")
            }
            window.setFrameOrigin(window.constrainFrameRect(requested, to: screen).origin)
            return snapshot()
            #endif
        }
        store.registerNativeTool(name: "copy_app_version", description: "Copy the app name, version and build to the clipboard, as clicking the version in About ChurchPolished Screens does.",
                                 inputs: CommandField.structure([]),
                                 outputSchema: CommandField.structure([CommandField("text", "string", "The text placed on the clipboard.")])) { [unowned self] _ in
            ["text": copyVersion()]
        }
        store.registerNativeTool(name: "get_app_acknowledgments", description: "Read the third-party notices shown under Acknowledgments in About ChurchPolished Screens.",
                                 inputs: CommandField.structure([]),
                                 outputSchema: CommandField.structure([CommandField("text", "string", "The full notices text.")]), readOnly: true) { _ in
            ["text": try AboutSection.acknowledgments.text()]
        }
    }

    fileprivate func perform(_ name: String, _ arguments: JSONRecord = [:]) {
        do { _ = try commandStore?.perform(name, arguments) }
        catch { ServiceFiles.shared.issue = error.localizedDescription }
    }

    private func snapshot() -> JSONRecord {
        var result: JSONRecord = ["visible": visible, "section": section?.rawValue ?? "none",
         "sections": AboutSection.allCases.map { ["id": $0.rawValue, "title": $0.title] },
         "app_name": AboutScreens.name, "version": AboutScreens.version, "build": AboutScreens.build,
         "version_line": AboutScreens.versionLine, "summary": AboutScreens.summary, "detail": AboutScreens.detail,
         "created_by": AboutScreens.creator, "copyright": AboutScreens.copyright, "license_name": AboutScreens.licenseName,
         "notice": AboutScreens.notice, "version_copied": versionCopied]
        if let frame = visibleWindow?.frame {
            result["frame"] = ["x": frame.minX, "y": frame.minY, "width": frame.width, "height": frame.height]
        }
        return result
    }
}

// MARK: - Views

private struct AboutView: View {
    @ObservedObject var about: AboutWindow

    var body: some View {
        VStack(spacing: 0) {
            AboutIdentity(about: about)
            if let section = about.shownSection {
                AboutDocument(section: section)
                    .frame(height: AboutWindow.documentHeight)
                    .padding(.horizontal, 22)
                    .padding(.bottom, AboutWindow.bottomInset)
            }
        }
        .frame(width: AboutWindow.width)
        // Keep the natural height while the window animates, so growing reveals the document instead of squeezing the credits.
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: .infinity, alignment: .top)
        .background { AboutBackdrop() }
        .clipped()
        .ignoresSafeArea()
        .foregroundStyle(Desk.primary)
        .tint(Desk.accent)
        // The window's resize is the animation. A SwiftUI layout animation on top of it would make the credits drift.
        .preferredColorScheme(.dark)
    }
}

/// The icon, name, version, description, credits and section buttons: everything the compact window shows.
private struct AboutIdentity: View {
    @ObservedObject var about: AboutWindow

    var body: some View {
        VStack(spacing: 0) {
            ScreensAppIcon.image
                .resizable().interpolation(.high)
                .frame(width: 92, height: 92)
                .shadow(color: Desk.accent.opacity(0.35), radius: 18, y: 6)
                .accessibilityHidden(true)
                .padding(.top, 40)
            Text(AboutScreens.name)
                .font(Desk.font(size: 21, weight: .bold))
                .padding(.top, 12)
            versionButton.padding(.top, 7)
            VStack(spacing: 4) {
                Text(AboutScreens.summary).font(Desk.font(size: 13, weight: .semibold))
                Text(AboutScreens.detail).font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 330)
            .padding(.top, 16)
            credits.padding(.horizontal, 22).padding(.top, 20)
            Text(AboutScreens.notice)
                .font(Desk.font(size: 10.5)).foregroundStyle(Desk.quiet)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 30).padding(.top, 10)
            HStack(spacing: 8) {
                ForEach(AboutSection.allCases) { sectionButton($0) }
            }
            .padding(.top, 16)
            .padding(.bottom, AboutWindow.bottomInset)
        }
        .frame(maxWidth: .infinity)
    }

    private var versionButton: some View {
        Button { about.perform("copy_app_version") } label: {
            HStack(spacing: 6) {
                Text(AboutScreens.versionLine).monospacedDigit()
                Image(systemName: about.versionCopied ? "checkmark" : "doc.on.doc")
                    .font(Desk.font(size: 9.5, weight: .semibold))
                    .foregroundStyle(about.versionCopied ? Desk.next : Desk.quiet)
                    .contentTransition(.symbolEffect(.replace))
            }
            .font(Desk.font(size: 11.5, weight: .medium))
            .foregroundStyle(Desk.secondary)
            .padding(.horizontal, 10).frame(height: 22)
            .background(.white.opacity(0.06), in: Capsule())
            .overlay { Capsule().strokeBorder(Desk.edge.opacity(0.6), lineWidth: 1) }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Copy the version for a support request")
        .accessibilityLabel(about.versionCopied ? "Version copied" : "Copy version")
        .accessibilityValue(AboutScreens.versionLine)
        .accessibilityIdentifier("about-copy-version")
    }

    private var credits: some View {
        VStack(spacing: 0) {
            creditRow("Created by", AboutScreens.creator)
            DeskRule().padding(.leading, 14)
            creditRow("Copyright", AboutScreens.copyright)
            DeskRule().padding(.leading, 14)
            creditRow("License", AboutScreens.licenseName)
        }
        .deskCard(padding: 0)
    }

    private func creditRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(Desk.font(size: 11.5, weight: .medium)).foregroundStyle(Desk.quiet)
                .frame(width: 70, alignment: .leading)
            Text(value)
                .font(Desk.font(size: 12, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    private func sectionButton(_ choice: AboutSection) -> some View {
        let open = about.section == choice
        return Button { about.perform("show_about_window", ["section": open ? "none" : choice.rawValue]) } label: {
            HStack(spacing: 6) {
                Image(systemName: choice.symbol)
                Text(choice.title)
                Image(systemName: "chevron.down")
                    .font(Desk.font(size: 8.5, weight: .bold))
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
        }
        .buttonStyle(DeskControl(primary: open))
        .accessibilityIdentifier("about-section-" + choice.rawValue)
        .accessibilityValue(open ? "Shown" : "Hidden")
        .help(open ? "Hide the \(choice.title.lowercased())" : "Show the \(choice.title.lowercased())")
    }
}

/// The expanded license or notices, rewrapped into readable paragraphs and selectable for copying.
private struct AboutDocument: View {
    let section: AboutSection
    @State private var paragraphs: [AboutParagraph] = []
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(paragraphs) { paragraph in
                    Text(paragraph.text)
                        .font(paragraph.isHeading ? Desk.font(size: 12.5, weight: .semibold) : Desk.font(size: 11.5))
                        .foregroundStyle(paragraph.isHeading ? Desk.primary : Desk.secondary)
                        .lineSpacing(1.5)
                        .padding(.top, paragraph.isHeading && paragraph.id > 0 ? 6 : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let problem {
                    Text(problem).font(Desk.font(size: 11.5)).foregroundStyle(Desk.live)
                }
            }
            .textSelection(.enabled)
            .padding(16)
        }
        .id(section)
        .background(.black.opacity(0.24), in: Desk.cardShape)
        .overlay { Desk.cardShape.strokeBorder(Desk.edge.opacity(0.75), lineWidth: 1).allowsHitTesting(false) }
        .accessibilityIdentifier("about-document-" + section.rawValue)
        .task(id: section) {
            do {
                paragraphs = AboutParagraph.reflow(try section.text())
                problem = nil
            } catch {
                paragraphs = []
                problem = error.localizedDescription
            }
        }
    }
}

/// A quiet canvas with the accent glowing behind the icon.
private struct AboutBackdrop: View {
    var body: some View {
        ZStack {
            Desk.canvas
            RadialGradient(colors: [Desk.accent.opacity(0.26), .clear], center: UnitPoint(x: 0.5, y: 0.1),
                           startRadius: 0, endRadius: 260)
        }
        .accessibilityHidden(true)
    }
}

#if os(macOS)
extension AboutWindow: NSWindowDelegate {}
#else
/// About ChurchPolished Screens in its own iPad window.
struct AboutWindowScene: View {
    @ObservedObject private var about = AboutWindow.shared

    var body: some View {
        ScrollView {
            AboutView(about: about).animation(.easeInOut(duration: 0.24), value: about.shownSection)
        }
        .background { AboutBackdrop() }
        .overlay(alignment: .topLeading) {
            WindowCloseButton { _ = try? ScreensSession.store.perform("show_about_window", ["visible": false]) }.padding(14)
        }
        .background { WindowAnchor { AboutWindow.shared.hostWindow = $0; AppWindows.remember(AboutWindow.windowID, $0) } }
        .onAppear { about.isOpen = true }
        .onDisappear { about.closed() }
    }
}

#endif

/// The app's icon, as the Dock or Home Screen shows it.
enum ScreensAppIcon {
    static var image: Image {
        #if os(macOS)
        Image(nsImage: NSApp.applicationIconImage)
        #else
        return Image(uiImage: Bundle.main.iconFile.flatMap { UIImage(named: $0) } ?? UIImage())
        #endif
    }
}

#if os(iOS)
extension Bundle {
    /// The app icon's file, as the Home Screen shows it.
    var iconFile: String? {
        let icons = object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        return (primary?["CFBundleIconFiles"] as? [String])?.last
    }
}
#endif
