import SwiftUI

/// The pages of Welcome to Screens. The tour's pictures are one drawing of the Screens window filled with a sample
/// song (the WelcomeTour image, 1431 × 840 points), cropped for each page, with labels that point at its parts.
struct WelcomeView: View {
    @ObservedObject var welcome: WelcomeTour
    @ObservedObject var store: StudioStore

    var body: some View {
        VStack(spacing: 0) {
            Text("Welcome to Screens").font(Desk.font(size: 12.5)).foregroundStyle(Desk.secondary)
                .frame(maxWidth: .infinity).frame(height: WelcomeTour.titleBar)
                .background(Color(white: 0.115))
                .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.07)).frame(height: 0.5) }
                .accessibilityHidden(true)
            page
                .frame(width: WelcomeTour.size.width, height: WelcomeTour.size.height - WelcomeTour.titleBar - WelcomeFooter.height)
                .clipped()
                .id(welcome.page)
                .transition(.opacity)
            WelcomeFooter(welcome: welcome)
        }
        .frame(width: WelcomeTour.size.width, height: WelcomeTour.size.height)
        .background(Color(white: 0.08))
        // The window's own title bar is transparent over the strip at the top.
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var page: some View {
        switch welcome.page {
        case .welcome: WelcomeStage(look: .welcome) { WelcomeHero() }
        case .cloud: WelcomeStage(look: .cloud) { WelcomeCloudStep(welcome: welcome) }
        case .plan, .run, .see, .control: WelcomeTourPage(spec: .spec(for: welcome.page))
        case .screens: WelcomeStage(look: .screens) { WelcomeScreensStep(welcome: welcome, store: store) }
        case .looks: WelcomeStage(look: .looks) { WelcomeLooksStep(welcome: welcome, store: store) }
        case .permissions: WelcomeStage(look: .permissions) { WelcomePermissionsStep(welcome: welcome) }
        case .ready: WelcomeStage(look: .ready) { WelcomeReadyStep() }
        }
    }
}

// MARK: - Look of each page

/// A page's headline, its colors and the lines beside it. The welcome window is the one place outside slides that
/// uses colors of its own (design system 3.1): each page has a color so the tour reads like a set of posters.
struct WelcomeLook {
    let headline: String
    let subhead: String
    let colors: [Color]
    var bullets: [String] = []

    var accent: Color { colors[0] }

    static let blue = [Color(red: 0.36, green: 0.69, blue: 1), Color(red: 0.37, green: 0.88, blue: 0.82)]
    static let red = [Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.7, blue: 0.36)]
    static let green = [Color(red: 0.31, green: 0.84, blue: 0.63), Color(red: 0.37, green: 0.88, blue: 0.82)]
    static let violet = [Color(red: 0.75, green: 0.55, blue: 1), Color(red: 1, green: 0.44, blue: 0.68)]
    static let gold = [Color(red: 1, green: 0.77, blue: 0.24), Color(red: 1, green: 0.55, blue: 0.36)]

    static let welcome = WelcomeLook(headline: "Welcome to Screens", subhead: "Church presentation for every screen in your building",
                                     colors: [Color(red: 0.36, green: 0.69, blue: 1), Color(red: 0.61, green: 0.48, blue: 1), Color(red: 1, green: 0.44, blue: 0.68)])
    static let cloud = WelcomeLook(headline: "Screens Cloud", subhead: "your services on every computer", colors: blue,
                                   bullets: ["Prepare at home, run it at church", "Your organization’s Bibles on every Mac", "Optional: everything works without it"])
    static let screens = WelcomeLook(headline: "Screens", subhead: "where each display goes", colors: blue,
                                     bullets: ["Choose the screen for each display", "Stage screens show the band what’s next", "Change it any time in Settings › Displays"])
    static let looks = WelcomeLook(headline: "Looks", subhead: "what each display shows", colors: green,
                                   bullets: ["Full lyrics on the big screens", "Lower thirds on the stream", "Change it any time with Displays › Edit Looks…"])
    static let permissions = WelcomeLook(headline: "Permissions", subhead: "only what you use", colors: violet,
                                         bullets: ["Cameras and mixers need your OK", "macOS asks once, and you decide", "They stay in Settings › General › Permissions"])
    static let ready = WelcomeLook(headline: "You’re ready", subhead: "for your first service", colors: gold)
}

/// The background, headline and bullets every page shares, with the page's own content below.
struct WelcomeStage<Content: View>: View {
    let look: WelcomeLook
    @ViewBuilder var content: Content

    var body: some View {
        ZStack(alignment: .topLeading) {
            WelcomeGlow(color: look.accent)
            WelcomeHeadline(look: look)
            content
        }
    }
}

struct WelcomeGlow: View {
    let color: Color

    var body: some View {
        ZStack {
            Color(white: 0.08)
            RadialGradient(colors: [color.opacity(0.2), .clear], center: UnitPoint(x: 0.85, y: 0), startRadius: 0, endRadius: 520)
            RadialGradient(colors: [color.opacity(0.08), .clear], center: UnitPoint(x: 0, y: 1), startRadius: 0, endRadius: 420)
        }
    }
}

struct WelcomeHeadline: View {
    let look: WelcomeLook

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 4) {
                Text(look.headline)
                    .font(Desk.font(size: 56, weight: .heavy)).tracking(-1.8)
                    .foregroundStyle(LinearGradient(colors: look.colors, startPoint: .leading, endPoint: .trailing))
                    .fixedSize()
                Text(look.subhead).font(Desk.font(size: 25, weight: .light)).foregroundStyle(Desk.primary)
            }
            .padding(.leading, 44).padding(.top, 30)
            .accessibilityElement(children: .combine)
            if !look.bullets.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(look.bullets, id: \.self) { line in
                        HStack(spacing: 10) {
                            Circle().fill(look.accent).frame(width: 6, height: 6)
                            Text(line).font(Desk.font(size: 14)).foregroundStyle(Color(white: 0.8))
                        }
                    }
                }
                .frame(width: 330, alignment: .leading)
                .padding(.top, 44)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 44)
            }
        }
    }
}

// MARK: - Picture of Screens

/// Part of the drawing of the Screens window, cropped to `crop` (in the drawing's points) and shown `width` wide.
struct WelcomePicture: View {
    let crop: CGRect
    let width: CGFloat

    static let size = CGSize(width: 1431, height: 840)
    var scale: CGFloat { width / crop.width }
    var height: CGFloat { crop.height * scale }

    var body: some View {
        Image("WelcomeTour").resizable()
            .frame(width: Self.size.width * scale, height: Self.size.height * scale)
            .offset(x: -crop.minX * scale, y: -crop.minY * scale)
            .frame(width: width, height: height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.55), radius: 26, y: 18)
            .accessibilityHidden(true)
    }
}

struct WelcomeHero: View {
    var body: some View {
        WelcomePicture(crop: CGRect(origin: .zero, size: WelcomePicture.size), width: 660)
            .offset(x: 150, y: 160)
    }
}

/// One tour page: headline, bullets, a crop of the picture and labels with lines pointing at what they name.
struct WelcomeTourPage: View {
    let spec: WelcomeTourSpec

    var body: some View {
        let picture = WelcomePicture(crop: spec.crop, width: spec.width)
        ZStack(alignment: .topLeading) {
            WelcomeGlow(color: spec.look.accent)
            WelcomeHeadline(look: spec.look)
            picture.offset(x: spec.origin.x, y: spec.origin.y)
            Canvas { context, _ in
                for callout in spec.callouts {
                    let point = CGPoint(x: spec.origin.x + (callout.point.x - spec.crop.minX) * picture.scale,
                                        y: spec.origin.y + (callout.point.y - spec.crop.minY) * picture.scale)
                    var line = Path()
                    switch callout.side {
                    case .left:
                        let start = CGPoint(x: callout.at.x + callout.width + 8, y: callout.at.y + 9)
                        line.move(to: start); line.addLine(to: CGPoint(x: start.x + 14, y: start.y))
                    case .right:
                        let start = CGPoint(x: callout.at.x - 8, y: callout.at.y + 9)
                        line.move(to: start); line.addLine(to: CGPoint(x: start.x - 14, y: start.y))
                    case .below:
                        line.move(to: CGPoint(x: callout.at.x + 12, y: callout.at.y - 6))
                    }
                    line.addLine(to: point)
                    context.stroke(line, with: .color(spec.look.accent), lineWidth: 1.3)
                    context.fill(Path(ellipseIn: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)), with: .color(spec.look.accent))
                    context.stroke(Path(ellipseIn: CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18)),
                                   with: .color(spec.look.accent.opacity(0.45)), lineWidth: 1)
                }
            }
            .allowsHitTesting(false)
            ForEach(spec.callouts) { callout in
                VStack(alignment: callout.side == .left ? .trailing : .leading, spacing: 2) {
                    Text(callout.title).font(Desk.font(size: 13.5, weight: .semibold)).foregroundStyle(spec.look.accent)
                    Text(callout.detail).font(Desk.font(size: 12.5)).foregroundStyle(Desk.secondary)
                        .multilineTextAlignment(callout.side == .left ? .trailing : .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: callout.width, alignment: callout.side == .left ? .trailing : .leading)
                .offset(x: callout.at.x, y: callout.at.y)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// What one tour page says and where its labels point, in the window's points and the picture's points.
struct WelcomeTourSpec {
    struct Callout: Identifiable {
        enum Side { case left, right, below }
        let title: String
        let detail: String
        let at: CGPoint
        let width: CGFloat
        let side: Side
        let point: CGPoint
        var id: String { title }
    }

    let look: WelcomeLook
    let crop: CGRect
    let origin: CGPoint
    let width: CGFloat
    let callouts: [Callout]

    private static func c(_ title: String, _ detail: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ side: Callout.Side,
                          _ px: CGFloat, _ py: CGFloat) -> Callout {
        Callout(title: title, detail: detail, at: CGPoint(x: x, y: y), width: width, side: side, point: CGPoint(x: px, y: py))
    }

    static func spec(for page: WelcomePage) -> WelcomeTourSpec {
        switch page {
        case .run:
            WelcomeTourSpec(look: WelcomeLook(headline: "Run", subhead: "every screen with one click", colors: WelcomeLook.red,
                                              bullets: ["Click a slide and every screen follows", "Red is live, green is next", "Clear one layer, or Clear All at once"]),
                            crop: CGRect(x: 220, y: 0, width: 930, height: 560), origin: CGPoint(x: 200, y: 195), width: 570, callouts: [
                                c("Prev, Next, Fwd", "Step through the whole service.", 20, 205, 165, .left, 620, 30),
                                c("Clear All", "Takes everything off that display.", 20, 300, 165, .left, 781, 30),
                                c("Live slide", "Red always means it’s on screen.", 20, 420, 165, .left, 700, 250),
                                c("Layer buttons", "Red ones are showing. Click to clear just one.", 805, 205, 140, .right, 888, 30),
                                c("Next slide", "Green shows what comes next.", 805, 380, 140, .right, 1000, 250)
                            ])
        case .see:
            WelcomeTourSpec(look: WelcomeLook(headline: "See", subhead: "exactly what each screen shows", colors: WelcomeLook.green,
                                              bullets: ["One live preview for every screen", "Each screen has its own Look", "Lyrics on the wall, lower thirds on the stream"]),
                            crop: CGRect(x: 1152, y: 70, width: 272, height: 762), origin: CGPoint(x: 405, y: 150), width: 150, callouts: [
                                c("Main Auditorium", "Full lyrics on the big screens.", 170, 190, 200, .left, 1290, 200),
                                c("Livestream", "The same song as a lower third.", 170, 320, 200, .left, 1290, 410),
                                c("Looks", "Choose what each screen shows.", 610, 230, 200, .right, 1345, 90),
                                c("Stage", "Current and next lines, the clock and a note for the band.", 610, 400, 200, .right, 1290, 620)
                            ])
        case .control:
            WelcomeTourSpec(look: WelcomeLook(headline: "Control", subhead: "everything around the slides", colors: WelcomeLook.violet,
                                              bullets: ["Macros run a whole moment in one click", "Timers, messages and stage notes", "Overlays, music and cameras"]),
                            crop: CGRect(x: 220, y: 556, width: 924, height: 276), origin: CGPoint(x: 170, y: 200), width: 620, callouts: [
                                c("Drawer tabs", "Everything you run besides slides.", 24, 200, 130, .left, 420, 580),
                                c("Macros", "Change the Look, lights and music at once.", 24, 300, 130, .left, 300, 680),
                                c("Timers", "Countdowns you can see at a glance.", 240, 430, 220, .below, 400, 780),
                                c("Stage message", "A private note only the stage sees.", 520, 430, 220, .below, 750, 780)
                            ])
        default:
            WelcomeTourSpec(look: WelcomeLook(headline: "Plan", subhead: "your whole service in one place", colors: WelcomeLook.blue,
                                              bullets: ["Bring in this week’s plan from Planning Center", "Songs, Scripture, media and announcements", "Sections and arrangements for every song"]),
                            crop: CGRect(x: 0, y: 60, width: 1150, height: 560), origin: CGPoint(x: 200, y: 195), width: 580, callouts: [
                                c("Planning Center", "This week’s plan, one click away.", 20, 215, 165, .left, 80, 146),
                                c("Service order", "Grouped into sections, top to bottom.", 20, 380, 165, .left, 90, 520),
                                c("Song sections", "Verse, Chorus and Bridge, each its own color.", 805, 215, 140, .right, 480, 145),
                                c("Slides", "Words over media, ready to show.", 805, 390, 140, .right, 1000, 400)
                            ])
        }
    }
}

// MARK: - Footer

/// Back, the page dots or the setup progress, Skip tour and Continue.
struct WelcomeFooter: View {
    static let height: CGFloat = 62
    @ObservedObject var welcome: WelcomeTour

    var body: some View {
        let page = welcome.page
        ZStack(alignment: .top) {
            HStack(spacing: 10) {
                Button { welcome.run("step_welcome", ["action": "back"]) } label: {
                    Label(page.previous.map { $0.isTour || $0.isSetup ? "Back" : $0.title } ?? "Back", systemImage: "chevron.left")
                }
                .buttonStyle(WelcomeButton()).frame(width: 150)
                .opacity(page.previous == nil ? 0 : 1).disabled(page.previous == nil)
                Spacer()
                if let issue = welcome.issue {
                    Text(issue).font(Desk.font(size: 11.5)).foregroundStyle(Desk.warning).lineLimit(2).frame(maxWidth: 380)
                }
                Spacer()
                if !page.isSetup {
                    Button("Skip tour") { welcome.run("step_welcome", ["action": "skip_tour"]) }.buttonStyle(WelcomeButton()).frame(width: 150)
                } else if page != .ready {
                    // Someone who only wants to get into Screens can leave the setup for later, in Settings.
                    Button("Skip setup") { welcome.run("finish_welcome") }.buttonStyle(WelcomeButton()).frame(width: 150)
                }
                if page == .ready {
                    Button("Get started") { welcome.run("finish_welcome") }.buttonStyle(WelcomeButton(primary: true)).frame(width: 150)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Continue") { welcome.run("step_welcome", ["action": "next"]) }.buttonStyle(WelcomeButton(primary: true)).frame(width: 150)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 22)
            .frame(height: Self.height)
            if page.isTour || page == .welcome || page == .cloud {
                HStack(spacing: 9) {
                    ForEach(WelcomePage.allCases.filter { !$0.isSetup }) { dot in
                        Button { welcome.run("show_welcome", ["page": dot.rawValue]) } label: {
                            Circle().fill(dot == page ? Desk.primary : Color(white: 0.3)).frame(width: 7, height: 7).padding(3)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(dot.title)
                    }
                }
                .frame(height: Self.height)
            }
            if page.isSetup, let place = WelcomePage.setup.firstIndex(of: page) {
                GeometryReader { frame in
                    Capsule().fill(WelcomeLook.gold[0])
                        .frame(width: frame.size.width * CGFloat(place + 1) / CGFloat(WelcomePage.setup.count), height: 3)
                }
                .frame(height: 3)
                .offset(y: -3)
                .accessibilityLabel("Step \(place + 1) of \(WelcomePage.setup.count)")
            }
        }
        .frame(height: Self.height)
        .background(Color(white: 0.115))
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.07)).frame(height: 0.5) }
    }
}

/// The window's two button looks: gray, and blue for Continue.
struct WelcomeButton: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Desk.font(size: 13, weight: primary ? .semibold : .regular))
            .foregroundStyle(primary ? Desk.label(on: .accent) : Desk.primary)
            .frame(maxWidth: .infinity).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(primary ? Desk.accent : Color(white: 0.19)))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Rectangle())
    }
}

// MARK: - Steps

/// A dark card on the welcome's background, for a step's rows.
struct WelcomeCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 18).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
    }
}

/// The steps' content sits in one column under the headline.
private struct WelcomeStepColumn<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .frame(width: 872, alignment: .topLeading)
            .padding(.leading, 44).padding(.top, 196)
    }
}

struct WelcomeCloudStep: View {
    @ObservedObject var welcome: WelcomeTour
    @ObservedObject private var account = CloudAccount.shared

    var body: some View {
        WelcomeStepColumn {
            WelcomeCard {
                HStack(spacing: 16) {
                    Image(systemName: account.isSignedIn ? "checkmark.icloud" : "cloud")
                        .font(Desk.font(size: 30, weight: .light)).foregroundStyle(WelcomeLook.blue[0]).frame(width: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(account.isSignedIn ? "This Mac is signed in" : "Sign in to Screens Cloud")
                            .font(Desk.font(size: 16, weight: .semibold))
                        Text(account.isSignedIn
                             ? "Services prepared on any computer in \(account.settings.churchName.isEmpty ? "your organization" : account.settings.churchName) come here."
                             : "Signing in happens in your browser, and Screens never sees your password. You can do it later in Settings › Cloud.")
                            .font(Desk.font(size: 12.5)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    if account.isSignedIn {
                        DeskPill(text: "Signed in", color: Desk.next)
                    } else if account.signingIn {
                        ProgressView().controlSize(.small)
                        Button("Cancel") { welcome.run("cancel_cloud_sign_in") }.buttonStyle(WelcomeButton()).frame(width: 100)
                    } else {
                        Button("Create Account") { welcome.run("sign_in_to_cloud", ["create_account": true]) }.buttonStyle(WelcomeButton()).frame(width: 140)
                        Button("Sign In") { welcome.run("sign_in_to_cloud") }.buttonStyle(WelcomeButton(primary: true)).frame(width: 110)
                    }
                }
                .padding(.vertical, 14)
            }
            if !account.isSignedIn {
                Text("Not now? Press Continue. Everything in Screens works without an account.")
                    .font(Desk.font(size: 12.5)).foregroundStyle(Desk.secondary)
            }
        }
    }
}

struct WelcomeScreensStep: View {
    @ObservedObject var welcome: WelcomeTour
    @ObservedObject var store: StudioStore
    @ObservedObject private var router = OutputRouter.shared

    var body: some View {
        WelcomeStepColumn {
            WelcomeCard {
                ForEach(Array(store.ownOutputs.enumerated()), id: \.element.id) { index, output in
                    if index > 0 { Rectangle().fill(.white.opacity(0.07)).frame(height: 0.5) }
                    row(output, number: index + 1)
                }
            }
            HStack(spacing: 12) {
                Button("Identify Displays") { welcome.run("identify_displays") }.buttonStyle(WelcomeButton()).frame(width: 160)
                Text("Puts each display’s number and name on its screen for a few seconds.")
                    .font(Desk.font(size: 12.5)).foregroundStyle(Desk.secondary)
            }
        }
    }

    private func row(_ output: StudioOutput, number: Int) -> some View {
        let route = router.routes[output.id]
        let current = router.destinations.first { $0.contains(route: route) }
        return HStack(spacing: 12) {
            Text("\(number)").font(Desk.font(size: 12, weight: .heavy)).foregroundStyle(Desk.label(on: .accent))
                .frame(width: 22, height: 22).background(RoundedRectangle(cornerRadius: 6).fill(Desk.accent))
            Text(output.name).font(Desk.font(size: 14, weight: .semibold)).frame(width: 190, alignment: .leading).lineLimit(1)
            Picker("Used for", selection: Binding(get: { output.isStageScreen ? "stage" : "audience" },
                                                  set: { welcome.run("set_display_role", ["output_id": output.id, "role": $0]) })) {
                Text("Audience").tag("audience")
                Text("Stage").tag("stage")
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 170)
            Spacer(minLength: 12)
            Text("Shows on").font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
            Menu {
                Toggle("Not on a screen yet", isOn: Binding(get: { current == nil }, set: { if $0 { welcome.run("close_output", ["output_id": output.id]) } }))
                Divider()
                ForEach(router.destinations) { destination in
                    Toggle(destination.name, isOn: Binding(get: { current?.id == destination.id },
                                                           set: { if $0 { welcome.run("open_output", ["output_id": output.id, "destination_id": destination.id]) } }))
                }
            } label: {
                Text(current?.name ?? "Not on a screen yet").font(Desk.font(size: 12.5, weight: .medium))
            }
            .fixedSize()
        }
        .padding(.vertical, 12)
    }
}

struct WelcomeLooksStep: View {
    @ObservedObject var welcome: WelcomeTour
    @ObservedObject var store: StudioStore

    var body: some View {
        WelcomeStepColumn {
            WelcomeCard {
                ForEach(Array(store.ownOutputs.enumerated()), id: \.element.id) { index, output in
                    if index > 0 { Rectangle().fill(.white.opacity(0.07)).frame(height: 0.5) }
                    row(output, number: index + 1)
                }
            }
            HStack(spacing: 12) {
                Button("Edit Looks…") { welcome.run("open_workspace_view", ["view": "looks"]) }.buttonStyle(WelcomeButton()).frame(width: 160)
                Text("Choose layers, themes by content and saved Looks beside your slides.")
                    .font(Desk.font(size: 12.5)).foregroundStyle(Desk.secondary)
            }
        }
    }

    private func row(_ output: StudioOutput, number: Int) -> some View {
        HStack(spacing: 12) {
            Text("\(number)").font(Desk.font(size: 12, weight: .heavy)).foregroundStyle(Desk.label(on: .next))
                .frame(width: 22, height: 22).background(RoundedRectangle(cornerRadius: 6).fill(Desk.next))
            VStack(alignment: .leading, spacing: 2) {
                Text(output.name).font(Desk.font(size: 14, weight: .semibold)).lineLimit(1)
                Text(output.isStageScreen ? "Stage screen" : "Audience").font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary)
            }
            .frame(width: 210, alignment: .leading)
            Spacer(minLength: 12)
            Text("Shows").font(Desk.font(size: 12)).foregroundStyle(Desk.secondary)
            if output.isStageScreen { stageMenu(output) } else { themeMenu(output) }
        }
        .padding(.vertical, 12)
    }

    private func themeMenu(_ output: StudioOutput) -> some View {
        let themeID = output.displayLook.themeID
        let name = themeID.flatMap { id in store.presentationThemes.first { $0.id == id }?.name } ?? "Each slide’s own design"
        return Menu {
            Toggle("Each slide’s own design", isOn: Binding(get: { themeID == nil }, set: { if $0 { welcome.run("set_output_look", ["output_id": output.id, "use_slide_design": true]) } }))
            ForEach(store.presentationThemeGalleries) { gallery in
                Section(gallery.name) {
                    ForEach(store.presentationThemes(in: gallery.id)) { theme in
                        Toggle(theme.name, isOn: Binding(get: { themeID == theme.id },
                                                         set: { if $0 { welcome.run("set_output_look", ["output_id": output.id, "theme_id": theme.id]) } }))
                    }
                }
            }
        } label: { Text(name).font(Desk.font(size: 12.5, weight: .medium)) }
        .fixedSize()
    }

    private func stageMenu(_ output: StudioOutput) -> some View {
        let layouts = store.presentationThemes(in: ShowGalleries.stage.id)
        let layoutID = output.displayLook.stageLayoutID
        return Menu {
            ForEach(layouts) { layout in
                Toggle(layout.name, isOn: Binding(get: { layoutID == layout.id },
                                                  set: { if $0 { welcome.run("set_output_stage_layout", ["output_id": output.id, "layout_id": layout.id]) } }))
            }
        } label: {
            Text(layouts.first { $0.id == layoutID }?.name ?? "Choose a layout").font(Desk.font(size: 12.5, weight: .medium))
        }
        .fixedSize()
    }
}

struct WelcomePermissionsStep: View {
    @ObservedObject var welcome: WelcomeTour
    @ObservedObject private var permissions = Permissions.shared

    private let shown: [SystemPermission] = [.camera, .microphone, .localNetwork, .screenRecording]

    var body: some View {
        WelcomeStepColumn {
            WelcomeCard {
                ForEach(Array(shown.enumerated()), id: \.element) { index, permission in
                    if index > 0 { Rectangle().fill(.white.opacity(0.07)).frame(height: 0.5) }
                    row(permission)
                }
            }
            Text("Allow only what your church uses. Nothing here is needed to run slides.")
                .font(Desk.font(size: 12.5)).foregroundStyle(Desk.secondary)
        }
        .onAppear { permissions.refresh() }
    }

    private func row(_ permission: SystemPermission) -> some View {
        let status = permissions.status(permission)
        return HStack(spacing: 14) {
            Image(systemName: permission.symbol).font(Desk.font(size: 15)).foregroundStyle(WelcomeLook.violet[0]).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title).font(Desk.font(size: 14, weight: .semibold))
                Text(permission.purpose).font(Desk.font(size: 11.5)).foregroundStyle(Desk.secondary).lineLimit(1)
            }
            Spacer(minLength: 12)
            if permissions.asking == permission {
                ProgressView().controlSize(.small)
            } else {
                switch status {
                case .authorized: DeskPill(text: "Allowed", color: Desk.next)
                case .notDetermined:
                    Button("Allow…") { welcome.run("request_permission", ["kind": permission.rawValue]) }
                        .buttonStyle(WelcomeButton()).frame(width: 110).disabled(permissions.asking != nil)
                case .denied, .restricted:
                    Button("Open Privacy Settings") { welcome.run("open_privacy_settings", ["kind": permission.rawValue]) }
                        .buttonStyle(WelcomeButton()).frame(width: 180)
                }
            }
        }
        .padding(.vertical, 11)
    }
}

struct WelcomeReadyStep: View {
    var body: some View {
        WelcomeStepColumn {
            HStack(spacing: 14) {
                tip("questionmark.circle", "See this again", "Help › Welcome to Screens")
                tip("gearshape", "Set up once", "Settings… (Command-comma) holds every setting")
                tip("sparkles", "Ask AI, or don’t", "Everything works by hand, and Ask AI can do it too")
            }
        }
    }

    private func tip(_ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol).font(Desk.font(size: 20)).foregroundStyle(WelcomeLook.gold[0])
            Text(title).font(Desk.font(size: 15, weight: .semibold))
            Text(detail).font(Desk.font(size: 12.5)).foregroundStyle(Desk.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(width: 280, height: 150, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.5))
    }
}
