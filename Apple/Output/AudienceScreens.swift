#if os(iOS)
import SwiftUI
import UIKit

/// The screens an iPad or iPhone puts displays on, as AudienceWindow does on Mac. Each display plugged in, or reached
/// by AirPlay, is a screen of its own, held by an external display scene. The device's own screen is covered by
/// OperatorScreenCover (Fill this screen), and the Preview window is a window of its own.
@MainActor
final class AudienceScreens: ObservableObject {
    static let shared = AudienceScreens()
    /// The device's own screen, as a destination: Fill this screen.
    static let builtInID = "screen-this-device"
    static let builtInKey = "this-device"
    /// Posted when a display connects or disconnects.
    static let changed = Notification.Name("screens.audience-screens.changed")

    /// One connected display.
    final class Screen {
        let id: String
        let key: String
        let name: String
        let window: UIWindow
        fileprivate var shown: UIHostingController<AnyView>?
        fileprivate var identify: UIView?

        fileprivate init(number: Int, window: UIWindow) {
            key = "external-\(number)"
            id = "screen-\(key)"
            name = number == 1 ? "Connected display" : "Connected display \(number)"
            self.window = window
        }

        /// The display's own pixels.
        var pixelSize: CGSize { window.screen.nativeBounds.size }

        /// Puts a picture on the display, or black.
        func show<Content: View>(_ content: Content?) {
            shown?.view.removeFromSuperview()
            shown = nil
            guard let content else { return }
            let host = UIHostingController(rootView: AnyView(content.ignoresSafeArea()))
            host.view.backgroundColor = .black
            host.view.frame = window.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            window.rootViewController?.view.insertSubview(host.view, at: 0)
            shown = host
        }
    }

    @Published private(set) var screens: [Screen] = []
    /// The display filling the device's own screen over the operator's window, as Fill this screen does on Mac.
    @Published var cover: String?
    /// The displays open in a Preview window of their own.
    @Published private(set) var previews: Set<String> = []
    /// The identify card shown over the operator's window, while Identify Displays is up.
    @Published var identifyCard: DisplayIdentifier.ScreenCard?

    func screen(_ id: String?) -> Screen? { screens.first { $0.id == id } }

    /// The device's own screen, where the operator's window is.
    var operatorScreen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.session.role == .windowApplication }?.screen
    }

    // MARK: Connected displays

    /// An external display connected: it gets a black window until a display goes on it.
    func connect(_ scene: UIWindowScene) -> UIWindow {
        let window = UIWindow(windowScene: scene)
        let root = UIViewController()
        root.view.backgroundColor = .black
        window.rootViewController = root
        window.isHidden = false
        let used = Set(screens.compactMap { Int($0.key.replacingOccurrences(of: "external-", with: "")) })
        let number = (1...).first { !used.contains($0) } ?? screens.count + 1
        screens.append(Screen(number: number, window: window))
        NotificationCenter.default.post(name: Self.changed, object: nil)
        return window
    }

    func disconnect(_ scene: UIScene) {
        screens.removeAll { $0.window.windowScene === scene }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    // MARK: Preview windows

    func openPreview(_ outputID: String) {
        previews.insert(outputID)
        AppWindows.open(Self.previewWindowID, value: outputID)
    }

    func closePreview(_ outputID: String) {
        previews.remove(outputID)
        AppWindows.dismiss(Self.previewWindowID, value: outputID)
    }

    /// The operator closed a Preview window itself.
    func previewClosed(_ outputID: String) {
        guard previews.contains(outputID) else { return }
        previews.remove(outputID)
        if OutputRouter.shared.routes[outputID] == "preview" { OutputRouter.shared.close(outputID) }
    }

    static let previewWindowID = "audience-preview"

    // MARK: Identify Displays

    func showIdentify<Card: View>(_ card: Card, on screen: Screen) {
        screen.identify?.removeFromSuperview()
        let host = UIHostingController(rootView: card)
        host.view.backgroundColor = .clear
        host.view.frame = screen.window.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.isUserInteractionEnabled = false
        screen.window.rootViewController?.view.addSubview(host.view)
        screen.identify = host.view
    }

    func hideIdentify() {
        for screen in screens {
            screen.identify?.removeFromSuperview()
            screen.identify = nil
        }
        identifyCard = nil
    }
}

/// Holds one external display for AudienceScreens. Declared in Config/iOS.plist for the external display role.
final class AudienceSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        window = AudienceScreens.shared.connect(scene)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        AudienceScreens.shared.disconnect(scene)
        window = nil
    }
}

/// A Preview window on iPad: one display, as the Mac's Preview window shows it.
struct AudiencePreviewWindow: View {
    @ObservedObject var store: StudioStore
    let outputID: String?

    var body: some View {
        ZStack {
            Color.black
            if let outputID { AudienceView(store: store, outputID: outputID).aspectRatio(16 / 9, contentMode: .fit) }
        }
        .ignoresSafeArea()
        .navigationTitle(store.ownOutputs.first { $0.id == outputID }.map { "Screens • " + $0.name } ?? "Screens")
        .onDisappear { if let outputID { AudienceScreens.shared.previewClosed(outputID) } }
    }
}

/// Opens and closes the app's other windows on iPad (Settings, About, Welcome, Stream Chat, Preview), as the Mac opens
/// windows of its own. SwiftUI hands the actions to views, so the operator window gives them to the rest of the app.
@MainActor
enum AppWindows {
    fileprivate static var openWindow: OpenWindowAction?
    fileprivate static var dismissWindow: DismissWindowAction?
    private struct Shown { weak var window: UIWindow? }
    /// The Settings, Stream Chat and About windows that are open, so opening one again brings it forward rather than
    /// making another, as on the Mac.
    private static var shown: [String: Shown] = [:]

    /// Notes the window a single window such as Settings is drawn in.
    static func remember(_ id: String, _ window: UIWindow?) { shown[id] = Shown(window: window) }

    /// The scenes of the Settings, Stream Chat and About windows, which are never the operator's window.
    static var singleWindowSessions: [UISceneSession] { shown.values.compactMap { $0.window?.windowScene?.session } }

    private static func scene(_ id: String) -> UIWindowScene? {
        guard let scene = shown[id]?.window?.windowScene, scene.activationState != .unattached else { return nil }
        return scene
    }

    static func open(_ id: String) {
        // iPhone has one window, so these open as pages over it.
        if PhoneLayout.isPhone, let page = PhoneLayout.Sheet(window: id) { return PhoneLayout.shared.show(page) }
        if let scene = scene(id) {
            UIApplication.shared.requestSceneSessionActivation(scene.session, userActivity: nil, options: nil)
        } else {
            openWindow?(id: id)
        }
    }
    static func open<Value: Codable & Hashable>(_ id: String, value: Value) { openWindow?(id: id, value: value) }
    static func dismiss(_ id: String) {
        if PhoneLayout.isPhone, let page = PhoneLayout.Sheet(window: id) { return PhoneLayout.shared.close(page) }
        if let scene = scene(id) {
            // Back to the main window, rather than the Home Screen, when this one filled the screen.
            OperatorInterface.bringForward()
            UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil)
        } else {
            dismissWindow?(id: id)
        }
    }
    static func dismiss<Value: Codable & Hashable>(_ id: String, value: Value) { dismissWindow?(id: id, value: value) }
}

/// The close button of a window or card on iPad and iPhone, where the Mac's window has its own.
struct WindowCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Desk.secondary)
                .frame(width: 22, height: 22).background(.white.opacity(0.1), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }
}

/// Tells a window's owner which UIWindow it is drawn in, so commands can read its frame as on Mac.
struct WindowAnchor: UIViewRepresentable {
    let found: @MainActor (UIWindow?) -> Void

    final class Anchor: UIView {
        var found: (@MainActor (UIWindow?) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            found?(window)
        }
    }

    func makeUIView(context: Context) -> Anchor {
        let view = Anchor()
        view.found = found
        return view
    }

    func updateUIView(_ view: Anchor, context: Context) { view.found = found }
}

/// Gives AppWindows the operator window's way to open and close windows.
struct AudienceWindowOpener: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    func body(content: Content) -> some View {
        content.onAppear {
            AppWindows.openWindow = openWindow
            AppWindows.dismissWindow = dismissWindow
        }
    }
}
#endif
