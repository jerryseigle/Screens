import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The Settings window: everything a church sets up once or rarely, in the style of macOS System Settings. A
/// searchable sidebar of grouped pages with colored icons, the page on the right, back and forward beside the title.
/// The main window keeps the live controls. Every page reuses the same controls and commands as before.
enum SettingsPage: String, CaseIterable, Identifiable {
    case about, general, appearance, sectionsLabels = "sections_labels", keyMappings = "key_mappings"
    case displays, inputs, audio, streaming, network, devices
    case media, imports, integrations, cloud, remoteControl = "remote_control", sync
    case ai, showMode = "show_mode", library
    /// Pages opened from a row on another page, with Back to return, as System Settings opens its own.
    case ndiDiscovery = "ndi_discovery", timecode, soundEngine = "sound_engine", aiEngine = "ai_engine", playbackTiming = "playback_timing", permissions, organizations = "cloud_organizations"
    /// Planning Center's steps inside Integrations: its service types, a service type's plans, and one plan to import.
    case planningCenter = "planning_center", planningPlans = "planning_plans", planningPlan = "planning_plan"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .about: "About Screens"
        case .general: "General"
        case .appearance: "Appearance"
        case .sectionsLabels: "Sections & Labels"
        case .keyMappings: "Key Mappings"
        case .displays: "Displays"
        case .inputs: "Inputs"
        case .audio: "Audio"
        case .streaming: "Streaming"
        case .network: "Network"
        case .devices: "Devices"
        case .media: "Media"
        case .imports: "Import"
        case .integrations: "Integrations"
        case .cloud: "Cloud"
        case .remoteControl: "Remote Control"
        case .sync: "Director"
        case .ai: "AI"
        case .showMode: "Show Mode"
        case .library: "Library & Backups"
        case .ndiDiscovery: "NDI Input Discovery"
        case .timecode: "Timecode"
        case .soundEngine: "Sound Engine"
        case .aiEngine: "AI Engine"
        case .playbackTiming: "Playback Apps & Timing"
        case .permissions: "Permissions"
        case .organizations: "Switch Organization"
        case .planningCenter: "Planning Center"
        case .planningPlans: "Plans"
        case .planningPlan: "Plan"
        }
    }

    var symbol: String {
        switch self {
        case .about: "info.circle"
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .sectionsLabels: "rectangle.3.group"
        case .keyMappings: "keyboard"
        case .displays: "rectangle.on.rectangle"
        case .inputs: "camera.on.rectangle"
        case .audio: "waveform"
        case .streaming: "dot.radiowaves.left.and.right"
        case .network: "network"
        case .devices: "pianokeys"
        case .media: "photo.on.rectangle"
        case .imports: "square.and.arrow.down"
        case .integrations: "link"
        case .cloud: "cloud"
        case .remoteControl: "av.remote"
        case .sync: "arrow.triangle.2.circlepath"
        case .ai: "sparkles"
        case .showMode: "lock.display"
        case .library: "externaldrive"
        case .ndiDiscovery: "magnifyingglass"
        case .timecode: "clock.arrow.2.circlepath"
        case .soundEngine: "waveform.and.mic"
        case .aiEngine: "sparkles"
        case .playbackTiming: "metronome"
        case .permissions: "hand.raised"
        case .organizations: "arrow.left.arrow.right"
        case .planningCenter, .planningPlans: "calendar"
        case .planningPlan: "list.bullet.rectangle"
        }
    }

    /// The tile color, as System Settings colors its sidebar.
    var tint: Color {
        switch self {
        case .about, .general: Color(red: 0.55, green: 0.56, blue: 0.60)
        case .appearance: Color(red: 0.25, green: 0.47, blue: 0.96)
        case .sectionsLabels: Color(red: 0.91, green: 0.33, blue: 0.50)
        case .keyMappings: Color(red: 0.45, green: 0.47, blue: 0.53)
        case .displays: Color(red: 0.96, green: 0.36, blue: 0.29)
        case .inputs: Color(red: 0.93, green: 0.66, blue: 0.13)
        case .audio: Color(red: 0.96, green: 0.42, blue: 0.24)
        case .streaming: Color(red: 0.90, green: 0.24, blue: 0.42)
        case .network: Color(red: 0.24, green: 0.48, blue: 0.97)
        case .devices: Color(red: 0.42, green: 0.36, blue: 0.95)
        case .media: Color(red: 0.24, green: 0.72, blue: 0.47)
        case .imports: Color(red: 0.20, green: 0.68, blue: 0.62)
        case .integrations, .planningCenter, .planningPlans, .planningPlan: Color(red: 0.60, green: 0.38, blue: 0.93)
        case .cloud: Color(red: 0.20, green: 0.62, blue: 0.95)
        case .remoteControl: Color(red: 0.95, green: 0.58, blue: 0.20)
        case .sync: Color(red: 0.69, green: 0.36, blue: 0.90)
        case .ai: Color(red: 0.86, green: 0.33, blue: 0.67)
        case .showMode: Color(red: 0.17, green: 0.60, blue: 0.80)
        case .library: Color(red: 0.30, green: 0.58, blue: 0.95)
        case .ndiDiscovery: Color(red: 0.55, green: 0.56, blue: 0.60)
        case .timecode: Color(red: 0.93, green: 0.66, blue: 0.13)
        case .soundEngine: Color(red: 0.69, green: 0.36, blue: 0.90)
        case .aiEngine: Color(red: 0.86, green: 0.33, blue: 0.67)
        case .playbackTiming: Color(red: 0.24, green: 0.48, blue: 0.97)
        case .permissions: Color(red: 0.25, green: 0.47, blue: 0.96)
        case .organizations: Color(red: 0.20, green: 0.62, blue: 0.95)
        }
    }

    /// Words a search matches besides the title.
    var keywords: String {
        switch self {
        case .about: "version license acknowledgments churchpolished"
        case .general: "service times crash protection guardian logo permissions privacy allow update updates version new"
        case .appearance: "glass solid colors corners spacing glow typeface theme operator"
        case .sectionsLabels: "groups slide labels song parts verse chorus bridge tag point colors hot keys shortcuts go to section instrumental spoken word blank repeat"
        case .keyMappings: "keyboard shortcuts hot keys hotkeys keys key equivalents menu commands macros overlays props clear function keys f1 export import reset conflicts customized"
        case .displays: "outputs screens projectors monitors canvas ndi sdi decklink test pattern screen shape edge blend"
        case .inputs: "cameras capture cards video inputs ndi sources discovery groups audio inputs mixer interface microphone feed auto on off fade sound channels"
        case .audio: "sound output device levels music video clips main duck routing channels delay mute solo test tone listen headphones monitor ndi sdi"
        case .streaming: "youtube twitch facebook instagram live stream record recording broadcast rtmp server stream key channel sign in destination title description picture thumbnail schedule usual details bitrate resolution frame rate sound level delay reconnect"
        case .network: "tcp udp osc http rosstalk ports remote companion stream deck propresenter api follow propresenter"
        case .devices: "midi controller note map mappings learn lightkey lighting"
        case .media: "folders media bin pictures videos"
        case .imports: "move from propresenter library playlists media switch keynote openlyrics chordpro songselect pdf pictures sermon notes praisecharts"
        case .integrations: "planning center connections accounts"
        case .cloud: "account sign in sign out create account workspaces sync church people computers storage billing website media images videos audio"
        case .remoteControl: "screens web browser phone tablet mobile remote control run take slides step clear layers show hide display"
        case .sync: "premium subscription hours sync auto follow voice follow director preacher singer vocal microphone channels hand signs gestures camera sound engine ai engine band playback app tracks guide track midi markers timing"
        case .ai: "assistant chatbot claude chatgpt mcp connection cloud remote image openai gemini grok meta keys graphics"
        case .showMode: "volunteer locked exit code multiview"
        case .library: "backups restore library folder changes undo crash media check collect"
        case .ndiDiscovery: "ndi sources network groups local machine search addresses ip"
        case .timecode: "timecode ltc smpte mtc midi time code frame rate offset timeline playback rig follow chase"
        case .soundEngine: "sound engine speech recognition listening engine apple dictation director voice install language"
        case .aiEngine: "ai engine director super fast autonomous rules understand chatgpt claude openai gemini grok apple intelligence local model"
        case .playbackTiming: "playback app tracks midi section markers guide track timing recording band ableton multitracks"
        case .permissions: "permissions privacy security allow camera microphone screen recording speech recognition local network accessibility files folders"
        case .organizations: "switch organization organizations church churches account change move"
        case .planningCenter, .planningPlans, .planningPlan: ""
        }
    }

    /// The sidebar page a subpage belongs to, which stays highlighted while it is open.
    var parent: SettingsPage? {
        switch self {
        case .ndiDiscovery, .timecode: .inputs
        case .permissions: .general
        case .soundEngine, .aiEngine, .playbackTiming: .sync
        case .organizations: .cloud
        case .planningCenter, .planningPlans, .planningPlan: .integrations
        default: nil
        }
    }

    /// Whether the sidebar and its search show it. Director's pages still open by command while Director isn't on screen.
    var isListed: Bool { DirectorSetup.isOnScreen || self != .sync && parent != .sync }

    /// The sidebar's groups, separated as System Settings separates its own.
    static let groups: [[SettingsPage]] = [
        [.general, .appearance, .sectionsLabels, .keyMappings],
        [.displays, .inputs, .audio, .streaming, .network, .devices],
        [.media, .imports, .integrations, .cloud, .remoteControl, .sync],
        [.ai, .showMode, .library]
    ]

    /// The workspace pages that moved into Settings, so opening one by command lands on its page.
    static func page(for destination: DeskDestination) -> SettingsPage? {
        switch destination {
        case .displays: .displays
        case .appearance: .appearance
        case .control: .devices
        case .band: .sync
        case .library: .library
        case .connections: .integrations
        case .assistant: .ai
        default: nil
        }
    }

    func matches(_ query: String) -> Bool {
        let words = query.trimmingCharacters(in: .whitespaces)
        return words.isEmpty || title.localizedCaseInsensitiveContains(words) || keywords.localizedCaseInsensitiveContains(words)
    }

    @MainActor
    func access(in store: StudioStore) -> ShowModeProfile.PartState {
        // Premium takes the place of both engines, and what was chosen on their pages is there again when it is off.
        if [.soundEngine, .aiEngine].contains(self), store.showSetup.director.premium { return .hidden }
        guard ShowWorkspace.shared.showModeActive else { return .open }
        let part: ShowModeProfile.Part = switch self {
        case .displays: .displays
        case .ai: .assistant
        default: .settings
        }
        return store.showSetup.showMode.state(part)
    }
}

/// Which page Settings shows, its search and its back and forward history. Commands read and change all of it.
@MainActor
final class SettingsWindowState: ObservableObject {
    static let shared = SettingsWindowState()

    @Published private(set) var page = SettingsPage.general
    @Published private(set) var search = ""
    @Published private(set) var isOpen = false
    /// On iPhone, Settings shows its list of pages, then one page over it. Mac and iPad show both side by side.
    @Published private(set) var showsList = true
    private var back: [SettingsPage] = []
    private var forward: [SettingsPage] = []
    /// Set by the operator window, which can open other windows.
    var opener: (() -> Void)?
    /// Set by the Settings window, which can close itself.
    var closer: (() -> Void)?

    func canGoBack(in store: StudioStore) -> Bool { back.contains { $0.access(in: store) == .open } }
    func canGoForward(in store: StudioStore) -> Bool { forward.contains { $0.access(in: store) == .open } }
    func matches(in store: StudioStore) -> [SettingsPage] {
        // Planning Center's steps need a connected account, so search leads to Integrations instead.
        SettingsPage.allCases.filter { $0 != .about && $0.isListed && $0.parent != .integrations && $0.access(in: store) != .hidden && $0.matches(search) }
    }

    func show(_ next: SettingsPage) {
        if next != page { back.append(page); forward.removeAll(); page = next }
    }

    func windowAppeared(_ open: Bool) { isOpen = open }

    /// The pages open over iPhone's list: the one showing, after the pages it is reached from.
    var trail: [SettingsPage] {
        if showsList { return [] }
        return switch page {
        case .planningPlans: [.integrations, .planningCenter, page]
        case .planningPlan: [.integrations, .planningCenter, .planningPlans, page]
        default: (page.parent.map { [$0] } ?? []) + [page]
        }
    }

    // MARK: Planning Center's steps

    /// The service type and plan last shown, so the arrows can show them again after Planning Center's pages moved on.
    private var planningType: String?
    private var planningPlan: String?

    private static func page(for step: PlanningCenterConnection.BrowserPage) -> SettingsPage {
        switch step {
        case .connection: .integrations
        case .serviceTypes: .planningCenter
        case .plans: .planningPlans
        case .preview: .planningPlan
        }
    }

    /// Planning Center moved to another step while Integrations is showing, so Settings shows it as its own page, with
    /// its name in the title and the window's back arrow to return, as NDI Input Discovery opens from Inputs.
    func follow(_ browser: PlanningCenterConnection.Browser) {
        if let id = browser.selectedType?.id { planningType = id }
        if let id = browser.planID { planningPlan = id }
        guard page == .integrations || page.parent == .integrations else { return }
        show(Self.page(for: browser.page))
    }

    /// What set_planning_browser needs to show a page the arrows went to, or nil when Planning Center already shows it.
    func planningStep(for next: SettingsPage, showing step: PlanningCenterConnection.BrowserPage) -> JSONRecord? {
        guard next == .integrations || next.parent == .integrations, Self.page(for: step) != next else { return nil }
        switch next {
        case .planningCenter: return ["page": "service_types"]
        case .planningPlans: return ["page": "plans", "service_type_id": planningType ?? ""]
        case .planningPlan: return ["page": "preview", "plan_id": planningPlan ?? ""]
        default: return ["page": "connection"]
        }
    }

    /// The title of Planning Center's steps names what they show.
    func title(of page: SettingsPage, browser: PlanningCenterConnection.Browser) -> String {
        switch page {
        case .planningPlans: browser.selectedType?.name ?? page.title
        case .planningPlan: browser.preview?.title ?? page.title
        default: page.title
        }
    }

    func register(in store: StudioStore) {
        let pages = SettingsPage.allCases.map(\.rawValue)
        let state = CommandField.structure([
            CommandField("open", "boolean", "The Settings window is open."),
            CommandField("page", "string", "The page Settings shows.", choices: pages),
            CommandField("shows_list", "boolean", "On iPhone, the list of pages is showing rather than a page. Always false on Mac and iPad, which show both."),
            CommandField("search", "string", "The sidebar search."),
            CommandField("matching_pages", "array", "Pages the search matches, in sidebar order.", items: ["type": "string"]),
            CommandField("can_go_back", "boolean", "The back arrow is available."),
            CommandField("can_go_forward", "boolean", "The forward arrow is available."),
            CommandField("pages", "array", "Every page with its title, in sidebar order.", items: ["type": "object"])
        ])
        func snapshot(_ store: StudioStore?) -> JSONRecord {
            guard let store else { return [:] }
            return ["open": isOpen, "page": page.rawValue, "shows_list": PhoneLayout.isPhone && showsList, "search": search, "matching_pages": matches(in: store).map(\.rawValue),
                    "can_go_back": canGoBack(in: store), "can_go_forward": canGoForward(in: store),
                    "pages": SettingsPage.allCases.filter { $0.isListed && $0.access(in: store) != .hidden }
                        .map { ["id": $0.rawValue, "title": $0.title, "access": $0.access(in: store).rawValue] }]
        }
        store.registerNativeTool(name: "get_settings", description: "Read the Settings window: whether it is open, the page it shows, its search, which pages match and whether back and forward are available.",
                                 inputs: CommandField.structure([]), outputSchema: state, readOnly: true) { [weak store] _ in snapshot(store) }
        store.registerNativeTool(name: "open_settings", description: "Open the Settings window (app menu › Settings…, Command-comma), on a page if one is given: general (and its permissions page), appearance, sections and labels, key mappings, displays, inputs (and its ndi_discovery and timecode pages), audio, network, devices, media, import, integrations (and Planning Center's planning_center, planning_plans and planning_plan steps, which set_planning_browser also moves between), cloud (and its cloud_organizations page, Switch Organization), remote control, sync (Director, with its sound_engine, ai_engine and playback_timing pages, which aren't in the sidebar for now), ai, show mode or library and backups. Every setting on those pages has its own command too.",
                                 inputs: CommandField.structure([CommandField("page", "string", "Page to show.", required: false, choices: pages)]), outputSchema: state) { [self, weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            let available = SettingsPage.allCases.filter { $0.access(in: store) == .open }
            let requested = (args["page"] as? String).flatMap(SettingsPage.init(rawValue:))
            guard let next = requested ?? (available.contains(page) ? page : available.first),
                  available.contains(next) else {
                throw StudioError([.soundEngine, .aiEngine].contains(requested) && !ShowWorkspace.shared.showModeActive ? "Premium is on, so Director uses its own sound and AI. Turn it off in Settings › Director to choose them yourself." : "Leave Show mode to open these settings.")
            }
            show(next)
            showsList = requested == nil
            opener?()
            return snapshot(store)
        }
        store.registerNativeTool(name: "show_settings_list", description: "On iPhone, go back to the list of Settings pages, as the Back button on a page does. Mac and iPad always show the list beside the page.",
                                 inputs: CommandField.structure([]), outputSchema: state) { [self, weak store] _ in
            guard PhoneLayout.isPhone else { throw StudioError("The list of pages is always showing here.") }
            showsList = true
            return snapshot(store)
        }
        store.registerNativeTool(name: "close_settings", description: "Close the Settings window.", inputs: CommandField.structure([]), outputSchema: state) { [self, weak store] _ in
            closer?()
            return snapshot(store)
        }
        store.registerNativeTool(name: "set_settings_search", description: "Type into the Settings sidebar's search, which narrows the pages to those that match. An empty query shows every page.",
                                 inputs: CommandField.structure([CommandField("query", "string", "Words to look for.")]), outputSchema: state) { [self, weak store] args in
            search = args["query"] as? String ?? ""
            return snapshot(store)
        }
        store.registerNativeTool(name: "go_settings_history", description: "Go back to the page Settings showed before, or forward again, as its arrows do.",
                                 inputs: CommandField.structure([CommandField("direction", "string", "back or forward.", choices: ["back", "forward"])]), outputSchema: state) { [self, weak store] args in
            guard let store else { throw StudioError("Open Screens first.") }
            if args["direction"] as? String == "forward" {
                guard let index = forward.lastIndex(where: { $0.access(in: store) == .open }) else { throw StudioError("There is no page to go forward to.") }
                back.append(page); page = forward[index]
                forward.removeSubrange(index...)
            } else {
                guard let index = back.lastIndex(where: { $0.access(in: store) == .open }) else { throw StudioError("There is no page to go back to.") }
                forward.append(page); page = back[index]
                back.removeSubrange(index...)
            }
            return snapshot(store)
        }
    }
}

extension EnvironmentValues {
    /// Workspace pages drawn inside the Settings window take the System Settings look and leave out their own heading.
    @Entry var inSettingsWindow = false
    /// The Live page inside an iPhone tab leaves out its heading, since the tab names it.
    @Entry var hidesDeskHeading = false
}

/// The Screens app icon centered on a black 1920 × 1080 picture, used as the logo until the church chooses one.
enum AppIconLogo {
    #if os(iOS)
    static func make() -> MediaAsset? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1920, height: 1080), format: format)
        let icon = Bundle.main.iconFile.flatMap { UIImage(named: $0) }
        let data = renderer.pngData { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
            // iPadOS shows its icons with rounded corners; the logo does the same.
            UIBezierPath(roundedRect: CGRect(x: 660, y: 240, width: 600, height: 600), cornerRadius: 134).addClip()
            icon?.draw(in: CGRect(x: 660, y: 240, width: 600, height: 600))
        }
        return MediaAsset(id: MediaAsset.identifier(for: data), name: "Screens icon", mimeType: "image/png", data: data)
    }
    #else
    static func make() -> MediaAsset? {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1920, pixelsHigh: 1080, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.black.setFill()
        NSRect(x: 0, y: 0, width: 1920, height: 1080).fill()
        NSApp.applicationIconImage.draw(in: NSRect(x: 660, y: 240, width: 600, height: 600))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = bitmap.representation(using: .png, properties: [:]) else { return nil }
        return MediaAsset(id: MediaAsset.identifier(for: data), name: "Screens icon", mimeType: "image/png", data: data)
    }
    #endif
}

/// Lets the command layer open Settings: placed in the operator window, which can open other windows.
struct SettingsWindowBridge: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onAppear {
                #if os(iOS)
                // iPadOS brings the open window forward rather than making another.
                SettingsWindowState.shared.opener = { AppWindows.open("settings") }
                YouTubeLive.shared.openChatWindow = { AppWindows.open("stream-chat") }
                #else
                SettingsWindowState.shared.opener = { openWindow(id: "settings") }
                YouTubeLive.shared.openChatWindow = { openWindow(id: "stream-chat") }
                #endif
                if ShowSetup.defaultLogo == nil { ShowSetup.defaultLogo = AppIconLogo.make() }
            }
    }
}

struct SettingsWindowView: View {
    @ObservedObject var store: StudioStore
    @ObservedObject private var settings = SettingsWindowState.shared
    @ObservedObject private var show = ShowWorkspace.shared
    @ObservedObject private var files = ServiceFiles.shared
    @ObservedObject private var planning = PlanningCenterConnection.shared
    @Environment(\.dismissWindow) private var dismissWindow

    private func run(_ name: String, _ args: JSONRecord = [:]) {
        store.dispatch(name, args) { ServiceFiles.shared.report($0.localizedDescription, inSettings: true) }
    }

    /// Back and forward through the pages visited, before the page title as in System Settings.
    private var history: some View {
        ControlGroup {
            Button { run("go_settings_history", ["direction": "back"]) } label: { Image(systemName: "chevron.left") }
                .disabled(!settings.canGoBack(in: store)).help("Back")
            Button { run("go_settings_history", ["direction": "forward"]) } label: { Image(systemName: "chevron.right") }
                .disabled(!settings.canGoForward(in: store)).help("Forward")
        }
        .controlGroupStyle(.navigation)
    }

    @ViewBuilder private var layout: some View {
        #if os(iOS)
        if PhoneLayout.isPhone { phone } else { columns }
        #else
        columns
        #endif
    }

    #if os(iOS)
    /// iPhone shows the list, then the chosen page over it, with Done on both to go back to the service.
    private var phone: some View {
        NavigationStack(path: Binding(get: { settings.trail }, set: { trail in
            if let page = trail.last { run("open_settings", ["page": page.rawValue]) } else { run("show_settings_list") }
        })) {
            phoneList.navigationTitle("Settings").toolbar { done }
                .navigationDestination(for: SettingsPage.self) { page in
                    detail(page)
                        .buttonStyle(.bordered).tint(Desk.primary).toggleStyle(SwitchToggleStyle(tint: Color(uiColor: .systemBlue)))
                        .navigationTitle(settings.title(of: page, browser: planning.browser))
                        .navigationBarTitleDisplayMode(.inline).toolbar { done }
                }
        }
    }

    private var done: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) { Button("Done") { run("close_settings") }.fontWeight(.semibold) }
    }

    private var phoneList: some View {
        List {
            if settings.search.isEmpty && SettingsPage.about.access(in: store) != .hidden {
                NavigationLink(value: SettingsPage.about) { appRow }.disabled(SettingsPage.about.access(in: store) == .locked)
            }
            ForEach(Array(SettingsPage.groups.enumerated()), id: \.offset) { _, group in
                let shown = group.filter { $0.isListed && $0.matches(settings.search) && $0.access(in: store) != .hidden }
                if !shown.isEmpty {
                    Section { ForEach(shown) { page in NavigationLink(value: page) { row(page) }.disabled(page.access(in: store) == .locked) } }
                }
            }
            if settings.matches(in: store).isEmpty {
                Text("No settings match \u{201C}\(settings.search)\u{201D}").foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
    }
    #endif

    private var columns: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 280)
        } detail: {
            if settings.page.access(in: store) == .open {
                #if os(iOS)
                // The Mac's window has its own close button; on iPad, Done goes back to the main window.
                NavigationStack {
                    detail(settings.page).navigationTitle(settings.title(of: settings.page, browser: planning.browser))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            // Back and forward, then the page title beside them, as in the Mac's window.
                            ToolbarItem(placement: .topBarLeading) { history }
                            ToolbarItem(placement: .topBarLeading) {
                                Text(settings.title(of: settings.page, browser: planning.browser)).font(.headline).lineLimit(1).fixedSize()
                            }.iosToolbarOwnGlass()
                            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { run("close_settings") }.fontWeight(.semibold)
                            }
                        }
                }
                // The Mac's settings draw gray push buttons with a border and switches in the accent color.
                .buttonStyle(.bordered).tint(Desk.primary).toggleStyle(SwitchToggleStyle(tint: Color(uiColor: .systemBlue)))
                #else
                detail(settings.page).navigationTitle(settings.title(of: settings.page, browser: planning.browser))
                #endif
            }
        }
    }

    var body: some View {
        layout
        // Planning Center's steps and the window's pages move together, whichever moved first.
        .onChange(of: planning.browser.page) { _, _ in settings.follow(planning.browser) }
        .onChange(of: settings.page) { _, next in
            if let step = settings.planningStep(for: next, showing: planning.browser.page) { run("set_planning_browser", step) }
        }
        // Back and forward sit before the page title, as in System Settings.
        #if os(macOS)
        .toolbar { ToolbarItem(placement: .navigation) { history } }
        #endif
        .searchable(text: Binding(get: { settings.search }, set: { run("set_settings_search", ["query": $0]) }), placement: .sidebar, prompt: "Search")
        .preferredColorScheme(.dark)
        // Settings are this Mac's, even while the main window runs another one.
        .environment(\.showsThisMac, true)
        .frame(minWidth: PhoneLayout.isPhone ? nil : 820, minHeight: PhoneLayout.isPhone ? nil : 560)
        .modifier(OperatorRemovalDialog(store: store, inSettings: true))
        .alert("Screens", isPresented: Binding(get: { files.issue != nil && (files.issueInSettings || PhoneLayout.isPhone) }, set: { _ in })) {
            Button("OK") { run("dismiss_workspace_alert") }
        } message: { Text(files.issue ?? "") }
        .onAppear {
            settings.windowAppeared(true)
            #if os(iOS)
            settings.closer = { AppWindows.dismiss("settings") }
            #else
            settings.closer = { dismissWindow(id: "settings") }
            #endif
        }
        .onChange(of: SettingsPage.allCases.filter { $0.access(in: store) == .open }, initial: true) { _, allowed in
            if !allowed.contains(settings.page) {
                if let page = allowed.first { settings.show(page) }
                else { settings.closer?() }
            }
        }
        .onDisappear {
            settings.windowAppeared(false)
            // An alert still open here moves to the operator window rather than being lost.
            files.issueInSettings = false
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(selection: Binding(get: { settings.page.parent ?? settings.page }, set: { if let page = $0 { run("open_settings", ["page": page.rawValue]) } })) {
            if settings.search.isEmpty && SettingsPage.about.access(in: store) != .hidden {
                appRow.tag(SettingsPage.about)
                    .disabled(SettingsPage.about.access(in: store) == .locked)
                    .listRowSeparator(.hidden)
            }
            ForEach(Array(SettingsPage.groups.enumerated()), id: \.offset) { _, group in
                let shown = group.filter { $0.isListed && $0.matches(settings.search) && $0.access(in: store) != .hidden }
                if !shown.isEmpty {
                    Section {
                        ForEach(shown) { page in row(page).tag(page).disabled(page.access(in: store) == .locked) }
                    }
                }
            }
            if settings.matches(in: store).isEmpty {
                Text("No settings match \u{201C}\(settings.search)\u{201D}").font(.callout).foregroundStyle(.secondary)
            }
        }
        .listStyle(.sidebar)
    }

    /// The app at the top of the sidebar, where System Settings puts the account.
    private var appRow: some View {
        HStack(spacing: 10) {
            ScreensAppIcon.image.resizable().frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("Screens").font(.system(size: 13, weight: .semibold))
                Text("ChurchPolished").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .accessibilityLabel("About Screens")
    }

    private func row(_ page: SettingsPage) -> some View {
        Label {
            Text(page.title)
        } icon: {
            Image(systemName: page.symbol)
                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(page.tint.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .padding(.vertical, 1)
    }

    // MARK: Pages

    private func detail(_ page: SettingsPage) -> some View {
        Group {
            switch page {
            case .about: AboutSettingsPage(run: run)
            case .general: GeneralSettingsPage(store: store, run: run)
            case .appearance: AppearanceDesk(store: store, done: {})
            case .sectionsLabels: SectionsLabelsSettingsPage(store: store, run: run)
            case .keyMappings: KeyMappingsSettingsPage(store: store, run: run)
            case .displays: DisplaySetupDesk(store: store, run: run, done: {})
            case .inputs: InputsSettingsPage(store: store, run: run)
            case .audio: AudioSettingsPage(store: store, run: run)
            case .streaming: StreamingSettingsPage(store: store, run: run)
            case .network: ControlDesk(store: store, run: run, done: {}, parts: [.network, .propresenter])
            case .devices: ControlDesk(store: store, run: run, done: {}, parts: [.midi, .noteMap, .mappings, .lightkey])
            case .media: LibraryDesk(store: store, run: run, done: {}, parts: [.mediaFolders])
            case .imports: LibraryDesk(store: store, run: run, done: {}, parts: [.imports])
            case .integrations: ServiceConnectionsView(store: store, onFinish: {})
            case .cloud: CloudSettingsPage(store: store, run: run)
            case .remoteControl: RemoteControlSettingsPage(store: store, run: run)
            case .ndiDiscovery: NDIDiscoverySettingsPage(store: store, run: run)
            case .timecode: TimecodeSettingsPage(store: store, run: run)
            case .soundEngine: SoundEngineSettingsPage(run: run)
            case .aiEngine: AIEngineSettingsPage(run: run)
            case .playbackTiming: PlaybackTimingSettingsPage(store: store, run: run)
            case .permissions: PermissionsSettingsPage(run: run)
            case .organizations: CloudOrganizationsSettingsPage(store: store, run: run)
            case .planningCenter, .planningPlans, .planningPlan: PlanningCenterImportView(store: store, onFinish: {})
            case .sync: DirectorDesk(store: store, run: run, done: {})
            case .ai: AISettingsPage(store: store, run: run)
            case .showMode: ShowModeSettingsPage(store: store, run: run, showModeActive: show.showModeActive)
            case .library: LibraryDesk(store: store, run: run, done: {}, parts: [.changes, .backups, .safety])
            }
        }
        .environment(\.inSettingsWindow, true)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .id(page)
    }
}

// MARK: Pages built for Settings

private struct AboutSettingsPage: View {
    let run: (String, JSONRecord) -> Void

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    ScreensAppIcon.image.resizable().frame(width: 96, height: 96)
                    Text(AboutScreens.name).font(.system(size: 22, weight: .bold))
                    Text(AboutScreens.versionLine).foregroundStyle(.secondary)
                    Text("ChurchPolished").font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            Section {
                LabeledContent("About window") { Button("Show") { run("show_about_window", ["visible": true]) } }
                LabeledContent("License") { Button("Open") { run("open_app_license", [:]) } }
                LabeledContent("Version") { Button("Copy") { run("copy_app_version", [:]) } }
            }
        }
        .formStyle(.grouped)
    }
}

private struct GeneralSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var choices = ScreenChoices.shared
    #if os(macOS)
    @ObservedObject private var updates = AppUpdates.shared
    #endif

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { OutputGuardian.enabled }, set: { run("set_crash_protection", ["enabled": $0]) })) {
                    Text("Crash protection")
                    Text("If Screens quits unexpectedly, the displays keep their picture and Screens reopens where it was.")
                }
            } header: { Text("Reliability") }
            #if os(macOS)
            Section {
                Toggle(isOn: Binding(get: { updates.checksAutomatically }, set: { run("set_update_checks", ["enabled": $0]) })) {
                    Text("Check for updates")
                    Text("Look for a new version when Screens opens and once a day. Screens always asks before installing, and never during a service.")
                }
                LabeledContent {
                    Button("Check Now") { run("check_for_updates", [:]) }
                } label: {
                    Text("Version \(AboutScreens.version)")
                    if updates.waiting, let version = updates.newVersion { Text("Screens \(version) is out. You'll be asked about it when nothing is live.") }
                    else if let checked = updates.lastChecked { Text("Last checked \(checked.formatted(date: .abbreviated, time: .shortened))") }
                }
            } header: { Text("Updates") }
            #endif
            Section {
                LabeledContent {
                    Button("Edit…") { run("show_service_times", ["visible": true, "place": "settings"]) }
                } label: {
                    Text("Service times")
                    Text(store.showSetup.serviceTimes.isEmpty ? "None yet. Countdowns to the next service use these." : store.showSetup.serviceTimes.map(\.name).joined(separator: ", "))
                }
            } header: { Text("Services") }
            Section {
                LabeledContent {
                    HStack(spacing: 10) {
                        logoPreview
                        Menu("Choose…") {
                            Button("A Picture or Video on This Mac…") { run("open_file_chooser", ["purpose": "logo"]) }
                            let media = store.service.media
                            if !media.isEmpty {
                                Divider()
                                ForEach(media) { asset in
                                    Button { run("set_logo", ["media_id": asset.id]) } label: { MenuPictureLabel(asset.name, systemImage: asset.isMovie ? "film" : "photo") }
                                }
                            }
                        }
                        .fixedSize()
                        if store.showSetup.logo != nil { Button("Remove") { run("set_logo", ["media_id": ""]) } }
                    }
                } label: {
                    Text("Church logo")
                    Text(store.showSetup.logo.map { "\($0.name). Clear to Logo (F6) clears every layer and shows it." } ?? "The Screens icon, until you choose your church's logo. Clear to Logo (F6) clears every layer and shows it.")
                }
            } header: { Text("Logo") }
            Section { SettingsLinkRow(page: .permissions, run: run) }
        }
        .formStyle(.grouped)
        .sheet(isPresented: Binding(get: { choices.serviceTimesPlace == "settings" }, set: { if !$0 { close() } })) {
            ServiceTimesEditor(store: store, run: run, close: close)
                .frame(minWidth: PhoneLayout.isPhone ? nil : 560, minHeight: 360).padding()
        }
    }
}

extension GeneralSettingsPage {
    private func close() { run("show_service_times", ["visible": false]) }

    private var logoPreview: some View {
        ZStack {
            Color.black
            if let logo = store.showSetup.logo ?? ShowSetup.defaultLogo { MediaBackdrop(asset: logo, scaling: .fit) }
        }
        .frame(width: 112, height: 63)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1) }
        .accessibilityLabel(store.showSetup.logo.map { "Logo: " + $0.name } ?? "Logo: the Screens icon")
    }
}

private struct AISettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    @ObservedObject private var choices = ScreenChoices.shared

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: Binding(get: { choices.aiTab }, set: { run("set_ai_page", ["tab": $0]) })) {
                Text("Assistant").tag("assistant")
                Text("MCP").tag("mcp")
                Text("Pictures").tag("pictures")
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 320).padding(.top, 14).padding(.bottom, 4)
            if choices.aiTab == "assistant" { AssistantSettingsView(store: store) }
            else if choices.aiTab == "mcp" { MCPSettingsView(store: store) }
            else { LibraryDesk(store: store, run: run, done: {}, parts: [.graphics]) }
        }
    }
}

/// What Show mode keeps open, locked or hidden for volunteers, its exit code and the display wall.
private struct ShowModeSettingsPage: View {
    @ObservedObject var store: StudioStore
    let run: (String, JSONRecord) -> Void
    let showModeActive: Bool
    @State private var code = ""

    private var profile: ShowModeProfile { store.showSetup.showMode }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { profile.multiview }, set: { run("set_show_mode_profile", ["multiview": $0]) })) {
                    Text("Show every display")
                    Text("The displays down the side, with a red edge on any that are live.")
                }
                LabeledContent {
                    HStack {
                        SecureField(profile.exitCode.isEmpty ? "No code" : "Change code", text: $code).frame(width: 140)
                            .onSubmit { run("set_show_mode_profile", ["exit_code": code]); code = "" }
                        if !profile.exitCode.isEmpty { Button("Remove") { run("set_show_mode_profile", ["exit_code": ""]) } }
                    }
                    .disabled(showModeActive)
                } label: {
                    Text("Exit code")
                    Text(profile.exitCode.isEmpty ? "Anyone can leave Show mode." : "Leaving Show mode asks for the code.")
                }
            } header: { Text("Show mode") }
            Section {
                ForEach(ShowModeProfile.Part.allCases, id: \.self) { part in
                    Picker(part.title, selection: Binding(get: { profile.state(part).rawValue }, set: { run("set_show_mode_profile", ["parts": [part.rawValue: $0]]) })) {
                        Text("Open").tag("open")
                        Text("Locked").tag("locked")
                        Text("Hidden").tag("hidden")
                    }
                }
            } header: { Text("During a service") } footer: {
                HStack {
                    Text("Open can be used, Locked shows but cannot be changed, Hidden is out of sight.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Restore Defaults") { run("set_show_mode_profile", ["reset": true]) }
                }
            }
        }
        .formStyle(.grouped)
    }
}
