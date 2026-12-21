#if os(macOS)
import AppKit
#else
import UIKit
#endif
import SwiftUI

/// One page of Welcome to Screens, in the order Continue goes through them: the welcome, Screens Cloud, a short tour
/// of pictures, then the setup steps that matter before a first service.
enum WelcomePage: String, CaseIterable, Identifiable {
    case welcome, cloud, plan, run, see, control, screens, looks, permissions, ready

    var id: String { rawValue }

    var title: String {
        switch self {
        case .welcome: "Welcome"
        case .cloud: "Screens Cloud"
        case .plan: "Plan"
        case .run: "Run"
        case .see: "See"
        case .control: "Control"
        case .screens: "Screens"
        case .looks: "Looks"
        case .permissions: "Permissions"
        case .ready: "Ready"
        }
    }

    /// The pages of pictures that Skip tour passes over.
    var isTour: Bool { [.plan, .run, .see, .control].contains(self) }
    /// The steps that change a setting, shown with a progress bar.
    var isSetup: Bool { [.screens, .looks, .permissions, .ready].contains(self) }

    static let tour = allCases.filter(\.isTour)
    static let setup = allCases.filter(\.isSetup)

    var next: WelcomePage? { Self.allCases.firstIndex(of: self).flatMap { $0 + 1 < Self.allCases.count ? Self.allCases[$0 + 1] : nil } }
    var previous: WelcomePage? { Self.allCases.firstIndex(of: self).flatMap { $0 > 0 ? Self.allCases[$0 - 1] : nil } }
}

/// Welcome to Screens: the window that opens the first time Screens starts, and again from Help › Welcome to Screens.
/// Its buttons, the menu item and the welcome commands all change this one state.
@MainActor
final class WelcomeTour: NSObject, ObservableObject {
    static let shared = WelcomeTour()
    /// A title bar strip, the 578-point page and the footer.
    static let size = CGSize(width: 960, height: 674)
    static let titleBar: CGFloat = 34
    private static let finishedKey = "screens.welcome.finished"

    @Published private(set) var page: WelcomePage = .welcome
    /// The last command a button ran that failed, shown in the window's footer until the next one.
    @Published private(set) var issue: String?
    private(set) weak var store: StudioStore?
    #if os(macOS)
    private var window: NSWindow?

    var visible: Bool { window?.isVisible == true }
    var visibleWindow: NSWindow? { visible ? window : nil }
    #else
    /// Welcome to Screens on iPad and iPhone: a sheet over the operator's window, so the app shows behind it as it
    /// does behind the Mac's window.
    @Published fileprivate(set) var isOpen = false
    fileprivate weak var hostWindow: UIWindow?

    var visible: Bool { isOpen }
    var visibleWindow: UIWindow? { isOpen ? hostWindow : nil }
    #endif

    /// Whether the welcome has been finished or closed on this Mac, so it opens by itself only once.
    var finished: Bool {
        get { ScreensPreferences.current.bool(forKey: Self.finishedKey) }
        set { ScreensPreferences.current.set(newValue, forKey: Self.finishedKey); objectWillChange.send() }
    }

    /// Opens the welcome the first time Screens starts on this Mac, once the operator window is up.
    func start(_ store: StudioStore) {
        self.store = store
        guard !finished else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            if !finished { show() }
        }
    }

    #if os(iOS)
    func show(page: WelcomePage? = nil) {
        if let page { self.page = page }
        isOpen = true
    }

    func close() { closed() }

    /// The operator closed the sheet, which counts as finishing it, so it never opens by itself again.
    fileprivate func closed() {
        guard isOpen else { return }
        isOpen = false
        finished = true
        issue = nil
    }
    #else
    func show(page: WelcomePage? = nil) {
        if let page { self.page = page }
        let window = window ?? makeWindow()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        objectWillChange.send()
    }

    func close() {
        window?.performClose(nil)
    }
    #endif

    func go(to page: WelcomePage) {
        issue = nil
        withAnimation(Self.motion) { self.page = page }
    }

    /// Short and quiet, and none when the operator has turned motion off.
    static var motion: Animation? {
        #if os(macOS)
        OperatorAppearance.shared.motionEnabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .easeInOut(duration: 0.3) : nil
        #else
        OperatorAppearance.shared.motionEnabled && !UIAccessibility.isReduceMotionEnabled ? .easeInOut(duration: 0.3) : nil
        #endif
    }

    #if os(macOS)
    func windowWillClose(_ notification: Notification) {
        // Closing the window counts as finishing it, so it never opens by itself again.
        finished = true
        issue = nil
        objectWillChange.send()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Welcome to Screens"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        let host = NSHostingView(rootView: WelcomeView(welcome: self, store: store ?? ScreensSession.store))
        host.sizingOptions = []
        // The hosting view sits in a plain container so its layout never resizes the window.
        let container = NSView(frame: NSRect(origin: .zero, size: Self.size))
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        window.contentView = container
        // The content runs under the transparent title bar, so the frame and the content are the same size.
        window.setFrame(NSRect(origin: .zero, size: Self.size), display: false)
        window.delegate = self
        window.center()
        return window
    }
    #endif

    /// Runs a command for one of the window's controls, keeping any problem in the window it came from.
    func run(_ name: String, _ arguments: JSONRecord = [:]) {
        issue = nil
        let store = self.store ?? ScreensSession.store
        store.dispatch(name, arguments) { [weak self] error in self?.issue = error.localizedDescription }
    }

    // MARK: - Commands

    func register(in store: StudioStore) {
        self.store = store
        let pages = WelcomePage.allCases.map(\.rawValue)
        let state = CommandField.structure([
            CommandField("visible", "boolean", "Welcome to Screens is open."),
            CommandField("page", "string", "The page showing, or the one it opens on.", choices: pages),
            CommandField("pages", "array", "Every page in Continue order, with whether it is part of the tour that Skip tour passes over or a setup step.", items: CommandField.structure([
                CommandField("id", "string", "Page ID for show_welcome."),
                CommandField("title", "string", "The page's name."),
                CommandField("tour", "boolean", "A page of the picture tour."),
                CommandField("setup", "boolean", "A setup step, shown with the progress bar.")
            ])),
            CommandField("finished", "boolean", "The welcome has been finished or closed on this Mac, so it no longer opens by itself when Screens starts."),
            CommandField("signed_in", "boolean", "This Mac is signed in to Screens Cloud, as the Screens Cloud page shows."),
            CommandField("issue", "string", "The problem shown in the window's footer, if a button's command failed.", required: false)
        ])
        store.registerNativeTool(name: "get_welcome", description: "Read Welcome to Screens: whether it is open, the page it shows, every page in order and whether it has been finished on this Mac.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { [unowned self] _ in snapshot() }
        store.registerNativeTool(
            name: "show_welcome",
            description: "Open or close Welcome to Screens, as Help › Welcome to Screens and its close button do, and go to a page, as its dots, Back and Continue do. Closing it marks it finished on this Mac.",
            inputs: CommandField.structure([
                CommandField("visible", "boolean", "Open (true, the default) or close (false) the window.", required: false),
                CommandField("page", "string", "Go to this page. Omit to keep the current one.", required: false, choices: pages)
            ]),
            outputSchema: state
        ) { [unowned self] args in
            guard args["visible"] as? Bool ?? true else {
                close()
                return snapshot()
            }
            let requested = try (args["page"] as? String).map { name in
                guard let page = WelcomePage(rawValue: name) else { throw StudioError("Choose a welcome page from get_welcome.") }
                return page
            }
            if visible, let requested { go(to: requested) } else { show(page: requested) }
            return snapshot()
        }
        store.registerNativeTool(
            name: "step_welcome",
            description: "Move through Welcome to Screens as its buttons do: next is Continue, back is Back, and skip_tour is Skip tour, which goes from any tour page to the first setup step.",
            inputs: CommandField.structure([CommandField("action", "string", "The button.", choices: ["next", "back", "skip_tour"])]),
            outputSchema: state
        ) { [unowned self] args in
            guard visible else { throw StudioError("Open Welcome to Screens first.") }
            switch args["action"] as? String {
            case "next":
                guard let next = page.next else { throw StudioError("This is the last page. Use finish_welcome to start using Screens.") }
                go(to: next)
            case "back":
                guard let previous = page.previous else { throw StudioError("This is the first page.") }
                go(to: previous)
            case "skip_tour":
                guard page.isTour || page == .cloud || page == .welcome else { throw StudioError("Skip tour works before the setup steps.") }
                go(to: WelcomePage.setup[0])
            default: throw StudioError("Choose next, back or skip_tour.")
            }
            return snapshot()
        }
        store.registerNativeTool(name: "finish_welcome", description: "Close Welcome to Screens and mark it finished on this computer, as Get started on its last page and Skip setup during the setup steps do. It opens again from Help › Welcome to Screens.",
                                 inputs: CommandField.structure([]), outputSchema: state) { [unowned self] _ in
            finished = true
            close()
            return snapshot()
        }
    }

    private func snapshot() -> JSONRecord {
        var result: JSONRecord = [
            "visible": visible, "page": page.rawValue, "finished": finished, "signed_in": CloudAccount.shared.isSignedIn,
            "pages": WelcomePage.allCases.map { ["id": $0.rawValue, "title": $0.title, "tour": $0.isTour, "setup": $0.isSetup] }
        ]
        if let issue { result["issue"] = issue }
        return result
    }
}

#if os(macOS)
extension WelcomeTour: NSWindowDelegate {}
#else
/// Welcome to Screens as a sheet over the operator's window on iPad and iPhone: the same pages, at the Mac's size
/// where the screen has room and scaled down to fit where it hasn't.
struct WelcomeSheet: ViewModifier {
    @ObservedObject private var welcome = WelcomeTour.shared

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { welcome.isOpen }, set: { if !$0 { welcome.run("show_welcome", ["visible": false]) } })) {
            card.presentationBackground(Color(white: 0.08))
        }
    }

    @ViewBuilder private var card: some View {
        let size = WelcomeTour.size
        let room = OperatorInterface.activeWindow?.bounds.size ?? size
        let scale = min(1, (room.width - 40) / size.width, (room.height - 60) / size.height)
        let page = WelcomeView(welcome: welcome, store: welcome.store ?? ScreensSession.store)
            .overlay(alignment: .topLeading) { closeButton }
            .scaleEffect(scale)
            .frame(width: size.width * scale, height: size.height * scale)
            .background { WindowAnchor { WelcomeTour.shared.hostWindow = $0 } }
        if #available(iOS 18, *) {
            page.presentationSizing(.fitted)
        } else {
            page.presentationDetents([.large])
        }
    }

    /// The card's close button, where the Mac's window has its own.
    private var closeButton: some View {
        WindowCloseButton { welcome.run("show_welcome", ["visible": false]) }
            .padding(.leading, 10).frame(height: WelcomeTour.titleBar)
    }
}
#endif
