# Screens

These instructions apply throughout the Screens repository. Keep this file current as Jerry Seigle makes project decisions.

## Product and brand

- **Screens** is the church presentation app from **Create It for Church**. ProPresenter is the baseline for the capabilities a church team should have in Screens. Keep the Screens interface and brand original, and follow Jerry’s choices about how volunteers perform those tasks.
- Before building or changing a ProPresenter workflow, inspect it in the installed app. Check how an operator reaches it, its defaults and overrides, and what the audience sees. Record the version and findings in the [inspection notes](docs/propresenter-inspection.md). Track what works in Screens and what still needs implementation, an account or equipment in the [feature comparison](docs/propresenter-capabilities.md).
- Make every operator task available through manual controls, from setting up displays and preparing a service to running it live. A volunteer can use Screens from start to finish with no AI account or connection. Build plain-language AI control as a core feature so volunteers can use either path or switch between them during the same service.
- Make the app easy for volunteers to learn and dependable during a live service. Where an operator controls a separate audience display, make it clear what is live and what is being prepared. Verify both views when changing how live output works.
- The logo and brand typography are still open. Use original placeholder branding when a prototype needs it. Treat it as provisional until Jerry chooses the final identity.
- The operator interface should look and feel like premium professional software. On Mac, use native materials and controls, including Liquid Glass where macOS provides it. The Service, Display and Media panels and the control bars float as glass above the slide workspace. Grouped settings sit on cards in the content beneath. Keep an opaque alternative for earlier systems and for operators who choose it. Build new screens from the shared styles in [WorkspaceStyle.swift](Apple/Workspace/WorkspaceStyle.swift) so every workspace keeps the same headings, cards, buttons and status pills.

## Display controls

- Put a **Display** panel on the right side of the desktop operator window. Give each configured output one preview card showing its name or number and what it is displaying. Keep the selected slide highlighted in the slide workspace.
- In Mac display setup, list the monitor hosting the operator window once as **Preview window**. Offer **Fill this screen** in its options and list additional monitors by name.
- On Mac, keep each physical audience output above ordinary app windows and keep the pointer on the operator display when available. Preserve macOS screenshot shortcuts on the operator display. Escape releases only the output on the display designated as the main display in macOS. Determine this from the physical destination even when the operator has a different output selected. Release other displays through their output controls.
- Keep the target display visible beside the transport. Put the display's name, its Slide, Media, Overlays, Messages, Announcements, Stage and Audio buttons, and Clear All in one bar on Mac, iPhone and iPad. On Mac, keep that bar and the playback bar only as wide as their controls. Each active button is red and clears its own layer in one click. An inactive button is gray and disabled. Clear All follows the last layer button after a divider and turns solid red when anything is active, because it clears every layer, including audio, on that display. Place content preparation in the Display panel.
- Keep Run, Edit, Bible, Media and Themes within reach using native controls appropriate to the window size. Edit a slide in the center of the workspace, with a slide strip, editable objects and stage notes. Show chords for songs. Media opens on demand. Provide direct controls and accessible alternatives to dragging.
- Use the operating system’s toolbar. On Mac, center the bold SCREENS title and logo vertically beside Run, Edit, Bible, Media and Themes. Use ChurchBuilt Screens in the macOS app menu and About window. Put Broadcast, Ask AI and More on the right, followed by a divider and the clock. Adapt placement to the available space. Keep playback and layer controls together in the live strip below it.
- Run defaults to following the service. A slide click or transport step advances all following displays together. Keep a shared service position so a direct send to one display cannot move the others’ next cue. Keep single-display playback and independent displays available. In Edit the operator can select a slide without changing the live display. Show Live and Next in the service list.
- A Look assigns playback, visible layers and an optional theme to each display. Allow a different theme for individual content types and preserve the unstyled source. Preview assignments before use and let the operator save and recall an arrangement. Use the same effective output for the Display preview, physical screen and broadcast.
- Organize reusable theme layouts in named galleries. An operator opens a gallery and chooses a layout when editing themes, formatting slides or configuring a display. Keep each layout’s ID stable when galleries are renamed, reordered or removed so existing Look assignments survive.
- A **Themes** button beside Run, Edit, Bible and Media opens a pop-up, as ProPresenter’s Theme button does. It lists galleries, then a gallery’s layouts, applies a layout to the selected slide or presentation, and opens the theme editor from its pencil. The theme editor is reached only from there and from a slide’s Themes menu. Deleting a layout or gallery always asks first, and deleting a gallery names how many layouts go with it.
- The slide editor and the theme editor share one set of object style options, defined once in [ObjectStyle.swift](Apple/Core/ObjectStyle.swift). Each option's name, range and choices drive its command input, its validation and the saved file. Add a new styling option there, render it in [ObjectArtwork.swift](Apple/Rendering/ObjectArtwork.swift) and give it a control in [ObjectStyleControls.swift](Apple/Editor/ObjectStyleControls.swift). Keep the slide editor's layout as it is when adding editing features.
- Media is the lowest operator-controlled picture on each display. Playing from the bin or taking a cue with assigned media changes it. A cue without assigned media leaves the current media playing. Never infer live media from a preceding slide that was skipped.

## Direct AI control

- **Strict rule — full command coverage.** Every new or changed Screens feature or UI control must have a discoverable command that performs its action or changes its setting. Add or update that command in the same change, however small, even when Jerry only asks for a visual adjustment and never mentions AI. For a read-only element, expose the state it displays.
- If the platform provides no supported way to open or operate a native menu, window, or dialog by command, the exception applies only to that native UI interaction. Every Screens action and setting offered inside it must still be directly callable with the same options, precision, and result. For example, a chatbot must be able to choose a dissolve, set its duration to 0.5 seconds, and read back both settings with the transition menu closed.
- Give every action a command that performs it, and expose the state behind each control so a chatbot can discover its available choices, current value, valid range, units, and target where applicable. A chatbot must be able to open or close the Media bin, change its search, or move the slide-grid size slider to an exact position and read the resulting column count. Labels, indicators, and previews expose what they represent. Give the underlying content or setting a write command wherever a person can change it. Controls that do the same thing can share a command.
- Include the operator interface itself. Give each adjustable appearance setting a readable value and a command to change or reset it, including colors, sizing, spacing and the transparency pattern. When a design request introduces a new styling choice, connect it to the shared appearance settings and expose it to the command layer.
- Consider the feature complete only when the native control and the corresponding MCP tool use the same behavior and show the same result. Check the actual screen, menu, keyboard shortcut, or gesture for coverage. A generated list alone cannot reveal a control that bypasses the command layer. Keep OS permission decisions and external account consent with the operator. Expose the request and its status when the platform permits.
- Route every operator action through a shared command layer. Native controls call it directly. A Model Context Protocol (MCP) server lets compatible chatbots discover and call the same commands and read the current state of Screens. The server works independently of any AI provider account or API key.
- Define each command once in code alongside its implementation. Its registration supplies its name, purpose, accepted inputs and result. When a chatbot asks what it can do, the MCP server generates the list from the registrations available to that operator. Contributors manage all command descriptions in those registrations.
- Give commands the full precision of the native editor, including each text object's position, color and animation settings. Verify that manual controls and MCP apply the same permissions, validation, undo behavior and visible results. Compare generated command lists across revisions to catch accidental removals and breaking changes. Follow the [implementation plan](docs/command-layer.md).
- Target three seconds from submitting a live AI request to seeing the changes on the affected displays when the content is already available in Screens. Include the AI tool's response time when measuring the target. Use the Bible passage and background example as a test that updates two displays from one request.
- Apply commands promptly and report what changed or why the command failed. Support related edits in one request, such as building a service playlist. Keep manual controls available when an AI tool is disconnected.

## Native platform development

Build for macOS, iPhone, iPad, Windows, Android, Chromebook, and Linux. Use each platform's native development tools, interface conventions, and system features. Keep React Native and other cross-platform app frameworks out of the app architecture. Share file format specifications, example presentation files, and expected behavior across platforms where useful. Give each app clear ownership of its windows, input, displays, and media playback.

| Platform | Development direction |
| --- | --- |
| macOS | Use Swift. Evaluate SwiftUI for the interface and AppKit where it better serves Mac windows, menus, or external displays. [Apple's interface guide](https://developer.apple.com/documentation/technologyoverviews/interface-fundamentals) |
| iPhone and iPad | Use Swift with Apple's native tools and adapt the layout and controls to each device. SwiftUI and UIKit are candidates. [Apple's interface guide](https://developer.apple.com/documentation/technologyoverviews/interface-fundamentals) |
| Windows | Use native Windows tools. Start by evaluating C# and WinUI 3, Microsoft's desktop interface toolkit. [Microsoft's WinUI guide](https://learn.microsoft.com/en-us/windows/apps/winui) |
| Android | Use native Android tools. Start by evaluating Kotlin and Jetpack Compose, Android's interface toolkit. [Google's Compose guide](https://developer.android.com/compose) |
| Chromebook | Treat ChromeOS as its own support target. Evaluate adapting the Android app for compatible Chromebooks. Test keyboard and trackpad use, window resizing, and external display behavior on a Chromebook before committing to this route. [Google's ChromeOS guide](https://developer.android.com/develop/devices/chromeos/learn) |
| Linux | Build a native desktop app. The language, interface toolkit, and first supported Linux distributions are open. Evaluate display handling, media playback, and installation before settling on the tools. |

The first implementation targets macOS, iPhone and iPad. They share Swift presentation models, commands and rendering, with native window and display handling for each operating system. Use the shared Screens scheme and the [build and verification instructions](README.md) when working on these apps. Describe platform support based on what has been verified on each platform.

## Service planning integrations

- Support **Planning Center Services** so churches can bring their service plans into Screens. The recommended starting point is a one-way import. A volunteer chooses a service and brings its order, including songs and other service items, into a draft presentation for review. Use Planning Center's official integration tools. Automatic updates, changes sent back to Planning Center, and the timing of the integration are open decisions. [Planning Center Services](https://www.planningcenter.com/services) · [Planning Center developer guide](https://api.planningcenteronline.com/docs/overview/getting-started)
- Create It for Church also plans a separate church planning product. It aims to support the planning workflows churches rely on and add new capabilities. Its name, feature list, and release order are open. Design Screens so this product can supply service plans alongside Planning Center.
- Keep the service plan that Screens uses separate from the way each planning product sends it. Build the connection to each product separately so adding a source leaves the presentation editor and live controls independent of that source. A failed import should leave a prepared presentation usable.
- Keep planning accounts in Connections. Local and imported plans belong in the same schedule. Switching the service being prepared must preserve the version already live on each display.

## Song imports and copyright

- Screens must support importing songs and their copyright information from CCLI’s SongSelect and accommodate other tools churches use for licensed music. Use each provider’s supported integration or export format. Direct account access for Screens still needs confirmation from each provider.
- Preserve song sections, titles, writers, publishers, copyright notices and source identifiers when supplied. The CCLI song number identifies the work. The church’s license number belongs to the church. Let the operator review the imported slides and credits before saving them.
- Plan for churches that use Planning Center or another tool to report song use. Keep importing a song, displaying its credits and reporting its use as distinct actions. Manual exports and optional automatic reporting are proposals to validate with Jerry and the providers. [Song imports and reporting](docs/song-imports-and-reporting.md)

## Code organization and quality

- Organize code so a new contributor can find a feature, understand its behavior, and change it safely. Keep platform code easy to locate. Keep interface code, presentation rules, file handling, and display output distinct where that gives each part a clear responsibility.
- Use names that describe the work, follow the conventions of each language and platform, and keep each change focused. Prefer direct code and established patterns. Use comments to explain decisions and constraints that the code alone cannot show.
- Check changes through the normal app workflow on the affected platform. For display changes, test on the relevant hardware when available and report what still needs a physical device or display. Keep build and verification instructions with each app as it is added.
- Group related edits before testing. During development, run the focused checks for the behavior that changed. Reserve the full suite for a release milestone or a change that puts several workflows at risk.

## Source release and licensing

Screens is public under the [Screens Source-Available License 1.0](LICENSE). Preserve the same-license source-sharing and no-resale terms. Any change to the license or grant of separate licensing terms requires Jerry's explicit authorization. Preserve the original terms and notices for third-party dependencies and bundled resources.

Before publishing, check that the files exclude credentials, private account or service data, build output, and third-party reference screenshots that the project has not cleared for redistribution.

## Outside contributions and AI

Jerry has authorized AI assistance for the project's own development. The policy for outside contributors is still open. The recommendation is to allow AI assistance and require contributors to explain their changes, personally review and verify the code, and disclose substantial AI-generated code in the pull request. Hold all contributions to the same standards for readability, correctness, and fit with the existing project.

Record the final policy in the README before inviting outside contributions. Include the expectations for proposing features, describing code changes, and reporting what was tested.
