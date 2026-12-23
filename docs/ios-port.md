# Screens for iPhone and iPad

Screens for iPhone and iPad is the full app, built from the same code as Screens Mac (Jerry, December 2026). This page says how every file serves each platform, and what iPadOS doesn't allow, with what Screens says instead. Keep it current when a file is added or a platform difference changes.

## How it is built

- One target, **Screens**, with Mac, iPad and iPhone as destinations (`SDKROOT = auto`). iOS-only build settings use `[sdk=iphone*]`. The iPad and iPhone apps need iOS 17 or later.
- The Mac code is the source. A file that needs something only one system has keeps both halves in `#if os(macOS) … #else … #endif`, Mac first. When a Mac-only block uses nothing Mac-specific, the block is removed so the iPad runs the Mac's own code.
- The Mac app stays exactly as it is. A change made for iPad never changes what the Mac shows or does.
- iPad has one layout, the Mac's, at every window size. iPhone has its own over the same app, in [Apple/Workspace/Phone](../Apple/Workspace/Phone/PhoneLayout.swift), chosen by the kind of device (Jerry, December 2026). The older phone and narrow-window layouts were removed. On iPad, iOS would show one column at a time where space is short, so the operator window is told it has regular width ([IOSOperatorInterface.swift](../Apple/Workspace/Inspection/IOSOperatorInterface.swift)).
- Every command exists on both systems: 728 registrations on each, found by reading what each build registers. Where iPadOS can't do something, the command is still there and answers with a plain reason, listed below.
- Welcome to Screens opens as a sheet over the operator's window, a card with a close button and the app showing behind it, scaled down to fit on iPhone ([WelcomeTour.swift](../Apple/Application/WelcomeTour.swift)).
- Windows: Settings, Stream Chat, About and a display's Preview each open as an iPadOS window, as they do on Mac ([ScreensApp.swift](../Apple/Application/ScreensApp.swift), `AppWindows` in [AudienceScreens.swift](../Apple/Output/AudienceScreens.swift)). A second screen opens as an audience display through the external display scene.

## Files with a counterpart

These Mac files are built on AppKit, so the iPad has its own file doing the same job.

| Mac | iPad | What it does |
|---|---|---|
| [MacWorkspaceToolbar.swift](../Apple/Workspace/MacWorkspaceToolbar.swift) | [IOSWorkspaceToolbar.swift](../Apple/Workspace/IOSWorkspaceToolbar.swift) | The toolbar: SCREENS, Run, Edit, Bible, Media, Themes, playback, layers, Live and Ask AI, with Customize Toolbar |
| [MacOperatorInterface.swift](../Apple/Workspace/Inspection/MacOperatorInterface.swift) | [IOSOperatorInterface.swift](../Apple/Workspace/Inspection/IOSOperatorInterface.swift) | Finding the operator window and what has the keyboard |
| [AudienceWindow.swift](../Apple/Output/AudienceWindow.swift) | [AudienceScreens.swift](../Apple/Output/AudienceScreens.swift) | Audience displays on other screens, and the Preview window |

## Mac only, with the reason

| File or feature | Why | What iPad does instead |
|---|---|---|
| [LocalAssistantSocket.swift](../Apple/Assistant/LocalAssistantSocket.swift): chatbots on the same computer | Chatbot apps connect to a program on the same computer, and no chatbot app on iPad can | Ask AI opens the chat app; turning direct control on says why it can't (`AssistantBridge.unavailableHere`) |
| [AudiencePointerGuard.swift](../Apple/Output/AudiencePointerGuard.swift): keeping the pointer on the operator screen | iPadOS keeps the pointer on the iPad's own screen itself | Nothing needed |
| The output guardian, a helper program that keeps audience windows up ([OutputGuardian.swift](../Apple/Application/OutputGuardian.swift)) | iPadOS runs no second program | iPadOS manages the external display scene |
| Blackmagic DeckLink SDI output ([SDIOutputs.swift](../Apple/Output/SDIOutputs.swift)) | Blackmagic's Desktop Video driver is made for Mac only | `list_sdi_devices` says so |
| Other apps' windows as a video input ([LiveSources.swift](../Apple/Live/LiveSources.swift)) | iPadOS doesn't let apps show other apps' windows | `list_live_sources` notes it; `request_screen_recording_access` explains |
| Placing the chat app's window beside Screens | iPadOS places apps side by side itself | `set_chat_app` with arrange explains how to drag it beside Screens |
| Quitting and hiding Screens | iPadOS closes and hides apps itself | `quit_screens` and `set_app_visibility` explain; reopening still works |
| Moving, sizing and minimizing windows | iPadOS places and sizes its windows | `set_operator_window`, `set_app_window` and `move_about_window` explain; reading them works |
| Choosing a sound device by its Mac device ID, and a video's own output device | iPadOS chooses the route (built-in, headphones, USB, AirPlay) | Sound plays on the iPad's current route; inputs come from the audio session's inputs |
| Screen recording and accessibility permissions | iPadOS has neither for apps | They are left off the Permissions page |
| Moving the library from an earlier app name ([BundleMigration.swift](../Apple/Application/BundleMigration.swift)) | Only the Mac ever had the earlier names | Nothing needed |

## Done differently on iPad

- **Keys:** Settings › Key Mappings records keys from the iPad's keyboard. Macro and overlay keys and slide hot keys are keyboard shortcuts of the operator window (`ShowKeyShortcuts`, `SlideHotKeyShortcuts`). Command-C and Command-V copy and paste a slide on iPadOS 27 and later.
- **Text:** the slide editor's text box and the Flow Editor use the iPad's text view, with the Mac's keys: Command-B, I and U, Shift-Return to split, Delete at the start to join, and the arrows to move between slides.
- **Files:** file panels are the iPad's document picker ([FileChooser.swift](../Apple/Files/FileChooser.swift)). Show in Finder is Show in Files, which opens the folder in the Files app. Screens unpacks zip, Keynote and Pages files itself, and reads Word and OpenDocument files from their XML.
- **Hidden web pages** (live video between computers, web objects) sit faint and untouchable behind the operator window, because iPadOS runs a page only while it is in a window (`HiddenWebHost` in [LiveVideoLink.swift](../Apple/Cloud/LiveVideoLink.swift)).
- **Live video between computers** works on iPad as on Mac ([OtherMacVideo.swift](../Apple/Cloud/OtherMacVideo.swift)).
- **Sound inputs** are captured with the iPad's audio engine in place of Core Audio, with the same meters and routing ([AudioRing.swift](../Apple/Live/AudioRing.swift)).
- **Held keys on the canvas** (Command, Shift, Option while dragging) and Shift-click on the Bible page are read from the iPad's keyboard.

## Still to do

- **NDI:** Screens on iPad looks for NDI linked into the app ([NDI.swift](../Apple/Live/NDI.swift)). The script that links the NDI library into the iPad build is still to be written, so NDI isn't available on iPad yet.
- Try every page on an iPad beside the Mac and fix what differs, and try the iPhone layout on a real iPhone.
- Scrolling the list near its edges while dragging a display in Settings › Displays works on Mac only so far.

## Every file

**Shared as is** (213 files, no platform code):

- **Application**: AboutContent, WelcomeViews
- **Assistant**: AssistantProtocol, Graphics
- **Broadcast**: BroadcastDesk, BroadcastMicrophone, CaptureTransition, FeedCapture, RTMPPublisher, StreamDetailFields, StreamSheet, StreamSound
- **Broadcast/Destinations**: StreamConnection, StreamDestinationViews, StreamDestinations, StreamServices, StreamStart
- **Broadcast/YouTube**: YouTubeAPI, YouTubeLive
- **Cloud**: CloudCommands, CloudMedia, CloudMediaTransfer, InternetConnection, LiveVideoAddOn, LiveVideoGrid, MacDisplays, MacVisitors, OtherMac, OtherMacReport, OtherMacVideo, RecentlyDeleted, WorkspaceRecords, WorkspaceSync, Workspaces
- **Control**: ControlInbox, MIDIControl, NetworkControl, OSC, Outbound
- **Core**: CanvasAlignment, CommandDefinition, CueTransitions, DisplayCommands, DisplayLookCommands, DisplayLooks, EditorArrangement, EditorCommands, ElsewhereShow, MediaCommands, MediaDeletion, MediaRemoval, ObjectPath, ObjectStyle, ObjectVisibility, OutputChannels, PlaceMediaCommands, PlacedGuides, PresentationCommands, PresentationModels, PresentationTheme, PresentationThemeCommands, PresentationThemeGallery, SampleService, ServiceChannelCommands, ServiceCommands, ServiceLibraryCommands, ServicePlayback, SlideCommands, SlideCopyCommands, SlideDestination, SlideFonts, SlideGroupCommands, SlideHotKey, SlideTimerPlayback, SlideTiming, SongImportCommands, StudioStore, StyleCommands, ThemeGalleryCommands, TransitionOverrideCommands
- **Editor**: EditorBar, EditorCanvasOptions, EditorInspector, EditorWorkspaceState, ObjectStyleControls, PenTool, SlideEditorWorkspace, StageDesigner, ThemeEditorWorkspace, ThemeSelection
- **Files**: ServiceExchange, ServiceFiles
- **Integrations**: ProPresenterLinkService
- **Integrations/Import**: ImportCommands, SongFormats
- **Integrations/Lyrics**: LyricsImportView
- **Integrations/PlanningCenter**: PlanningCenterClient, PlanningCenterConnection, PlanningCenterDraft, PlanningCenterImportView, PlanningCenterLive, PlanningCenterOAuth, PlanningCenterSequence
- **Integrations/Scripture**: BibleBookPicker, BibleLibrary, ScriptureBrowser, ScriptureLibrary, ScriptureText
- **Live**: ChangesCommands, InputAudio, LiveComposerDraft, LiveControls, LiveInformationFill, LiveProgramView, MusicPlayer, OutputAudio, ShowAutomation, ShowServices, TickerFeeds, TimelinePlayer
- **Output**: AudienceView, OutputSurface
- **Rendering**: MediaBackdrop, ObjectArtwork, SlideCanvas, SoftLoops, TransitionBlend, TransitionDirectionGeometry, TransitionMask, VideoSound
- **ServiceLibrary**: ServiceBrowserState, ServiceConnectionsView, ServiceDeskForms, ServiceLibraryBrowser, SidebarFileDrop
- **Settings**: AudioSettingsPage, InputSoundRows, InputsSettingsPage, PermissionsSettingsPage, RemoteControlSettingsPage, SectionsLabelsSettingsPage, SettingsControls, StreamingSettingsPage, TimecodeSettingsPage
- **Show**: Actions, AudioRouting, BandAndLibrary, BibleSetup, ChangeSummary, ControlSetup, FlowEdits, InputSetup, MediaAndSound, MessagesAndOverlays, OutputSetup, SectionsAndLabels, ShowSetup, SongPosition, SongTimeline, Songs, StageScreens, StreamPictures, StreamSetups, Timecode, Timers
- **Workspace**: ArrangementBar, CloudControls, DeskNavigation, DisplayLooksDesk, DisplayThemeChooser, FlowEditorState, OperatorAppearance, OperatorFeedback, OperatorFormDraft, OperatorRemoval, OtherMacViews, PhotoImportButton, PlaybackButton, ServicePanel, SlideDesk, SlideMenu, SlideSectionMenus, SlideTimingMenu, SlideViewSettings, SoundControls, ThemeBrowser, TimelineBar, TimelineBarState, TransitionDesk, TransitionDirectionPicker, TransitionFooterControls, TransitionGallery, TransitionOptions, TransitionOverrideEditor, TransitionWorkspace, WorkspaceEditors, WorkspaceMenu, WorkspacePreferences, WorkspacePrompt
- **Workspace/Media**: MediaBrowserState, MediaLibraryItem
- **Workspace/Show**: ControlDesk, ControlsDrawer, DisplayExtras, LibraryDesk, MusicDrawer, ScreenChoices, ShowModeDesk, ShowParts, ShowWorkspace, SongDesk, StageDrawer, VideoDrawer

**Shared, with a Mac half and an iPad half** (68 files):

- **Application**: AboutWindow, AppCommands, BundleMigration, Keychain, LibraryManager, OperatorRoot, OutputGuardian, Permissions, ScreensApp, WelcomeTour
- **Assistant**: AssistantBridge, AssistantSettingsView, ChatAppCommands, DocumentReader
- **Band**: BandFollowing
- **Broadcast**: BroadcastCommands, BroadcastCoordinator, RecordingSharePresenter
- **Broadcast/Twitch**: TwitchAccount
- **Broadcast/YouTube**: StreamChat, YouTubeAccount
- **Cloud**: CloudAccount, KnownScreens, LiveVideoLink
- **Control**: HTTPControl
- **Editor**: EditorClipboard, EditorRichText, MenuPictures, StudioArtboard
- **Files**: FileChooser
- **Integrations/Import**: FileFormats
- **Integrations/PraiseCharts**: PraiseChartsConnection
- **Integrations/Scripture**: BibleSlides, ScriptureLibraryView
- **Live**: AudioDevices, AudioRing, LiveSources, MediaFolders, NDI, ScreensAudio, TimecodeInput, VideoInputs, WebPages
- **Output**: AudienceSwitch, DisplayIdentifier, MainDisplayEscape, OperatorScreenCover, OutputRouter, SDIOutputs
- **Rendering**: MovieBackdrop
- **Settings**: CloudSettingsPage, KeyMappingsSettingsPage, SettingsWindow
- **Workspace**: DisplayPanel, DisplayReorder, DisplaySetupDesk, FlowEditor, KeyMappings, ServiceSidebarWidth, SlideHotKeys, ThemeMenus, ToolbarLayout, WorkspaceStyle, WorkspaceView
- **Workspace/Inspection**: OperatorInterface, OperatorWindowCommands
- **Workspace/Media**: MediaBrowser, MediaDrop

**A counterpart on the other system** (6 files): the three pairs in the table above.

**iPhone only** (7 files), in Workspace/Phone: PhoneLayout, PhoneWorkspace, PhoneSlides, PhoneBible, PhoneControls, PhoneControlPicker, PhoneSheets.

**Mac only** (2 files): LocalAssistantSocket and AudiencePointerGuard, for the reasons above.
- The ••• menu is the Mac's menu bar: File, Edit, View, Presentation, Displays and Help from the same views as the Mac (Apple/Application/MenuBarItems.swift), then Settings.
- NDI is built into the iPhone and iPad app from Vendor/NDI (Config/Screens.xcconfig, Apple/Live/NDILinked.c), on devices only; the simulator has none.
