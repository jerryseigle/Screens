# Screens

Screens is native church presentation software from ChurchPolished. It runs on Mac, and on iPhone and iPad from the same code, which has so far been tried only in the simulator. It opens with a sample Sunday service so an operator can try the workflow immediately.

## Run the Apple app

1. Open `Screens.xcodeproj` in Xcode and choose the **Screens** scheme.
2. Select **My Mac** and choose **Product → Run**.

The deployment target is macOS 14 or later. A build from the command line on Mac is also available.

```sh
xcodebuild -project Screens.xcodeproj -scheme Screens -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath build/mac build
open build/mac/Build/Products/Debug/Screens.app
```

Screens keeps sign-ins and keys in the Mac's data protection keychain, which needs the app signed with a developer team. Release builds take that from `Config/macOS.entitlements`. A Debug build from the command above keeps them in the login keychain instead, where macOS may ask for the Mac's password after a rebuild. With your own team, add this to the command to avoid that:

```sh
DEVELOPMENT_TEAM=YOURTEAMID CODE_SIGN_ENTITLEMENTS=Config/macOS.entitlements -allowProvisioningUpdates
```

`TEAM=YOURTEAMID Scripts/build-mac.sh` does this and checks the result. Use it on a Mac that also has Screens installed: a copy signed without it can't read the saved sign-in and signs that Mac out of Screens Cloud, which takes its Bibles away.

## Run a service

Open **Service** to work through the current order. The arrows next to the service date move between plans. Use the plus at the top of the sidebar to schedule a service and **Add service item** to add a song or presentation to it. **Library** holds saved presentations and services. You can drag a presentation into the service and reorder its items.

In **Run**, the destination beside **Next** tells you which displays will advance when you click a slide or press **Next**. **All Displays** means every configured display follows the service. **Following Displays (2 of 3)** means two follow it and one runs independently. **No Following Displays** means all are independent. Each display uses its own Look.

To operate one display directly, open the destination menu and choose its name under **Send only to**. Its name now appears beside **Next**. Choose the first option in the menu to return to service playback. The arrow on **Next** assigns another action, including restarting the item or taking the next service item. The right-hand **Display** panel previews each output.

On Mac, choosing a physical display fills it with the audience output and keeps it above ordinary app windows. You can use macOS screenshot shortcuts on the operator display during a presentation. To get back to the desktop when presenting on the Mac’s main display, press **Escape** while Screens is active. The main display is the one designated in **System Settings → Displays**. A name like “Main Auditorium” can refer to any display. To release a secondary display, choose **Close audience window** in its output menu. **Displays → Close Physical Outputs** or **Control–Shift–Command–D** releases all physical displays. The **Audience** button at the foot of the Display panel turns the audience screens on and off at once. On a Mac with one screen it fills that screen: move the mouse and click the X, or press Escape, to come back.

macOS controls the green camera and orange microphone indicators. Apple provides a system setting for their visibility on secondary displays during full-screen presentations. [Apple’s guide to external display privacy indicators](https://support.apple.com/en-us/118449)

The row beside **Next** shows which layers are active on the named display. Red means you can click once to clear that layer. Gray means the layer is empty and its button is disabled. Clearing **Slide** takes the lyrics down while the media and church logo continue. **Clear All** clears every layer on the selected display, including audio. To prepare a message, logo, audio clip or other content, open the content menu beneath that display’s preview and choose **Prepare content**.

Set up cameras, capture cards, NDI sources and windows in **Settings › Inputs › Video**, then put one on a display's **Video** layer, beneath media, from the **Video** tab of the Controls drawer. Its tiles show each input's name; turn on **Live Preview** there to see the moving pictures. Mixers and audio interfaces go under **Settings › Inputs › Audio**. Like ProPresenter's audio inputs they are on no layer, so **Clear All** never silences them: choose Off, On, Auto Off (fades out while a video with sound plays, and where a new one starts) or Auto On (plays while a linked camera is on screen). **Settings › Audio** chooses the main output device, its level, delay and channel routing, with mute, solo and a test tone for each channel, plus Listen for headphones at the desk and sound for SDI and NDI outputs.

## Play announcements and time slides

To run announcements alongside a song, open the menu beside the presentation title and choose **Announcements**. To make an exception for one slide, right-click it, then choose **Play as Announcement**. In Run, taking a marked slide sends it to the Announcements layer. Clearing **Announcements** brings the underlying slide and media back into view.

The timer button above the slides sets **Slide timing**. Choose a hold time for the selected slide or for every slide in the presentation. **Custom** accepts fractional seconds. Choose **Loop after last slide** for a repeating sequence, then take the first slide to start. For a lobby loop, send the announcements to the lobby display and continue running the main service. Choosing **Off** returns the selected timing scope to manual advance.

## Assign looks and themes

Open **Looks** in the Display panel. Each screen has a preview and its own playback, layer and theme settings. Choose **Follow service** for screens that advance with slide clicks and **Independent** for a screen that runs its own content. The display card’s content menu can also send a slide to just that screen. A following display rejoins on the next service cue.

For example, leave all layers on in the auditorium. On the livestream, choose **Everything except Media** and assign **Lower third** for songs under **Themes by content**. On the lobby display, choose **Independent** and send its announcement directly. **Save current Look** saves those choices together so a volunteer can recall them for the next service.

Choose **Themes** beside Run, Edit, Bible and Media to see your galleries. Open a gallery to see its layouts. Choose **This slide** or **All slides** at the bottom, then choose a layout to format the selected slide or every slide in the selected presentation. Applying formatting supports Undo. Use **+** to create a gallery, and the **…** button in a gallery to add a layout or delete the gallery.

Choose the pencil in a gallery to open the **Theme Editor**. Its left column lists the gallery’s layouts and the objects in the selected one. Add text slots, shapes and images from the bar above the canvas, drag them into place, and set their position, size, font, color and entrance in the inspector. Switch the canvas to **Preview** to see the layout on your selected slide. Your existing layouts start in **General**. You can move a layout between galleries and keep its assignments on displays and in saved Looks.

Select an object to style it. Both editors offer the same settings: align it to the slide; fill it with a color or gradient; add an outline, shadow, rounded corners or soft edges; flip or lock it; and set case, scaling, spacing, margins, outlines, highlights, lists, scrolling or linked text such as the time or the song's credits. **Build** delays an entrance or makes an object leave after a set time. **Copy Style** and **Paste Style** move formatting between slide and layout objects. A slide or layout can also have a background color, and a layout can start Media when you apply it while the photo switch in the Themes pop-up is on. In either editor, **Edit → Show Grid** and **Snap to Grid** help line things up.

Drag a handle around a selected object to resize it. Most objects have eight handles. A line has one at each end. The opposite side or corner stays put. Hold Shift while resizing to keep the proportions, or Option to resize from the center. Hold Shift while moving an object to keep it on one axis. Yellow alignment guides appear while you move or resize an object. They show when its center reaches the slide's center, or when its edges or center line up with another object's. The object snaps into line when it comes close. Hold Command while dragging to place it freely. Choose **Line Up Centers** or **Line Up Edges** in the Edit menu or from the theme editor's guide button, and change the guide color in **More → Appearance**.

Both editors add the same objects as ProPresenter's editor. **Video** places a video from the Media bin, with its fit (fill, fit or stretch), loop or stop, speed, start and end points and optional sound. **Live video** shows a camera or capture device; the editor draws a striped placeholder, and displays and the broadcast show the feed once the operator allows camera access. **Web** shows a page at an address, with zoom and automatic reload. Any shape or text box can also be filled with media, live video or a web page from its Fill choice. **Pen** draws a shape point by point: click for a corner, drag for a curve, and click the first point to close it. Double-click a drawn shape, or choose **Edit Points**, to drag its points and curve handles; right-click a point to change or remove it.

The canvas has pixel rulers and zoom (⌘= and ⌘- step, ⌘0 shows actual size, ⌥⌘0 fits the slide; pinch also zooms). Drag out of a ruler to place a guide line: slide guides belong to the presentation and theme guides to the layout, and objects snap to both. Pink marks appear when a moved object's gap matches another gap and when a resized object matches another object's width or height. In the slide editor, Shift-click or drag across empty canvas to select several objects; they move together, and **Edit → Arrange** lines up their edges or centers, changes the stacking order, flips, locks and unlocks. While you edit slides or themes, the bar of display layers becomes the editor bar: a pill showing the selected display with a red dot while something is on screen and **Clear All**, then the tools, led by the name of the presentation or layout you are editing, then Undo, Redo, the panel button and **Done**. The Display panel also steps aside; the panel button beside **Done** brings it back. The theme editor selects several objects the same way.

An object can be set to show only when conditions are met, as in ProPresenter: when another object on the slide has text or is empty, while the broadcast is on or off, while the display is playing media, while a camera is connected, or only on chosen displays. Turn it on under **Visibility** in the object's settings. The editor always shows the object so it can be edited; displays, previews and the broadcast check the conditions. Shapes can also be filled with live information: the slide a display is showing, the next slide in the service, another display's picture, the current slide's chords, or a dot that turns red while the broadcast runs.

A video plays its own sound when it is by itself, like a movie or a testimony, and a mixer on Auto Off fades out for it. Behind words its sound stays off, and clearing the words doesn't start it; play the video again to hear it. To choose for one video, right-click it in the Media bin and open **Sound**: on when it plays by itself, always on, or off, and its volume. The choice is saved with the video in that service (`set_media_adjustments` sound and volume). A video by itself also stops when it ends, holding its last frame, and a video behind words loops. To always loop one, such as a countdown or lobby video, click the Loop button on its card in the Media bin, or right-click the card or its slide and choose **Loop**. It is one setting for that video everywhere.

To remove an image or video from the media library, right-click it in the Media bin and choose **Remove from Library**. If slides still use it, the confirmation says where, and removing it takes it out of them too.

The `set_pen_tool`, `add_canvas_guide`, `arrange_editor_object`, `arrange_theme_elements`, `set_editor_canvas`, `remove_media` and related commands give a chatbot the same controls, and each object's `visibility` option sets its conditions.

A chatbot can read an object's dimensions and handles with `get_editor_object_geometry`. Both `drag_editor_object` and `resize_editor_object` accept `preview_only: true` to report where the object and its guides would land before saving the edit.

Deleting asks first. Deleting a gallery that holds layouts says how many layouts it will delete and offers to keep them in **General** instead. A layout used by a display or saved Look can’t be deleted until you choose another theme there.

In **Looks**, open the display’s theme chooser, browse a gallery, preview a layout with your selected slide and choose **Use theme**. A slide or presentation’s context menu also has a **Themes** menu, which can create a layout from that slide.

Use the grid or list button to change how you see the cues. A desktop-sized slide pane starts with three previews across. Drag the thumbnail slider to the right to enlarge the previews and their contents. A wide pane gives five, four, three and two columns a quarter of the slider each. A narrower pane splits the slider evenly among the column counts that fit. The largest size shows two previews across. Choose **Reset thumbnail size** in **Slide view options** to return to the starting size.

The footer has independent **Slide** and **Media** transition controls. Choose a cut for an immediate change or a dissolve for a blend. Open the gallery to choose from 21 effects, set the duration, and choose a direction for effects that move across the screen. Use **Preview** to play the change or drag across the picture to inspect a particular moment. Star and name a favorite to recall its exact settings.

The presentation header opens its own transition settings. Right-click a slide for **Slide transitions**. Leave **Use default** selected to follow the parent settings. Clearing **Media** by itself plays its transition out. **Clear All** cuts immediately, including during a media fade.

## Design slides and place media

**Edit** opens the slide canvas in the center of the workspace. Select a slide from the thumbnail strip below it. Add text, images and shapes, move them on the canvas, set their exact position and size, arrange or group them, and set entrance animation. The inspector includes stage notes and adds chords for songs. Editing a slide preserves the version the audience is seeing until you send the edit live.

Open **Media** and click an image or movie to play it on the current playback destination. The center of a slide accepts media for that cue. A line between thumbnails marks where media will create a new slide or where a moved slide will be inserted. You can also use a media item's menu to insert after the selection or add a slide at the end. If slide 1 holds a movie and slides 2–5 hold only text, clicking slide 3 first leaves the display’s current media alone. Clicking slide 1 starts the movie. Taking slide 3 after that keeps the same movie playing. Clearing **Media** removes it until the operator triggers media again.

Screens embeds JPEG and PNG images up to 12 MiB and MOV and MP4 clips up to 64 MiB in the portable `.screens` service. Media clips play silently. Choose **Audio** under **Prepare content** to play a separate audio clip. Older service files stored a built-in color or design on every slide. When opening those files, Screens treats the first of consecutive matching designs within a presentation as the media cue and keeps explicitly attached files.

Drafts save automatically. Use the workspace menu to export a service to another Apple device, or drop a `.screens` file into the sidebar to open it.

## Bring in service content

- **Bible** shows a whole chapter as slides from a Bible downloaded from Screens Cloud, starting with the free King James Version, and works without the internet once it is on the Mac.
- **Import lyrics** accepts pasted lyrics or a plain-text lyric sheet, including SongSelect text exports. Review the slides and supplied credits before adding them. The import preserves the song's CCLI number and the church's license number separately, and can add an editable credits slide.
- **Connections** offers browser sign-in to Planning Center Services. Screens' own public Planning Center application (redirect address `com.churchpolished.screens://planning-center/authorized`) is built in through `SCREENS_PLANNING_CENTER_CLIENT_ID`, so a church operator signs in, reviews a plan and imports it. Matching items retain their prepared slides on reimport. A build with that setting empty asks for a client ID in Connections and can also connect with a personal access token. The browser sign-in stays saved in the Keychain until Disconnect; a personal token lasts for the session. MultiTracks and Loop Community are planned sources. [Planning Center authentication](https://api.planningcenteronline.com/docs/overview/authentication)

## Show controls, songs and stage

The **Controls** button in the live bar opens a drawer under the slides with these tabs:

- **Macros** are buttons that run several steps in order. Any Screens command can be a step, with waits between steps. A macro marked as a moment of the service, such as Worship, stays lit. In Show mode, number keys 1 to 9 run macros.
- **Timers** count down, count down to a time of day or to the next service time, or count up. A timer can run steps at a moment, such as putting up a slide with one minute left. Show a timer in any text box with Linked text › Timer, or type `{timer:Name}`.
- **Messages** have blanks filled in at show time, such as `{Name}, please come to the kids check-in`.
- **Stage** sends the stage message, a private note such as "Two minutes" that only stage screens show. Type it or click a quick phrase, and turn on Flash to catch the eye. It stays up through Clear All and Clear to Logo until you press Hide. The tab also lists each stage screen with its picture and layout.
- **Overlays** are designs made in the theme editor. They can clear themselves after a set time, and an exclusive overlay takes down the others in its group.
- **Music** plays walk-in and offering playlists with crossfades, shuffle, a fade out and a level meter.

Other new tools:

- **Slide actions.** Set the steps a slide runs when it goes live in **Song and slide tools** (More menu). The same page handles song sections, arrangements with repeated sections, the chart and playing keys with Nashville numbers, builds that reveal one line per Next press, and formatting for chosen words.
- **Formatting words.** In the slide editor's Format inspector, select words in the Text field with the mouse. The bar beneath it sets bold, italic, underline, strikethrough, color, highlight, size and font. The Format menu (Command-B, I and U) does the same.
- **Mac folders in the Media bin.** The Media bin's title is a menu that switches between the service's media and folders on this Mac. New files appear by themselves. Click a file to play it; a picture or video joins the service the first time it is used. Videos from a folder, and any video over 64 MB, play from where they are on the Mac instead of being copied into the service. The Library page can copy them into the library's Videos folder.
- **Show mode.** More › Show mode is a locked view for volunteers. It shows the slides, every display with a red edge while it is live, and the macro buttons. The Show mode profile decides what stays open, and an exit code can guard leaving it. The **Coming up** strip in the live bar lists what will happen on its own, with a way to cancel each item.
- **Stage screens and layouts.** Mark a display as a stage screen in Settings › Displays (Used for). It shows a stage layout instead of the service. Design layouts in the stage designer (Displays › Stage Layouts…, or Design layouts in the Stage tab): every theme editor object plus a Stage menu of live information, such as the current and next slide's words, labels and notes, slide count and slides left, the current and next song section and its place in the arrangement, the song key, the current and next presentation and service section, clocks, timecode, timers, video and music times, recording and stream time, a ticker from an RSS feed or text file, and Planning Center Live's current item and its time. New layouts start from Band, Speaker, Lyrics, Multiview, Basic, Blank or a copy. **Layout size** in the designer's inspector fits a stage screen that is not 16:9: pick 16:10, 4:3, ultrawide, square or portrait, match a display's own screen, or type exact pixels. Write **Presentation notes** for a whole presentation in the slide editor's Notes tab, and give a slide's text box a **Name** (such as Translation) so a stage box set to Current slide box by name shows its words.
- **Display setup.** Each display's Used for row makes it an audience display or a stage screen. Its More display settings covers test patterns, screen shape (shown region, soft edges, rounded corners, a mask picture and flips), its own transitions, NDI, and SDI. Canvases spread media across several displays.
- **Control and MIDI** (More menu). Set up MIDI mappings with Learn, the MIDI note map (in ProPresenter's published layout), TCP, UDP, OSC, HTTP and RossTalk commands, the ProPresenter-compatible API, Lightkey, and following ProPresenter. Other computers are refused unless allowed.
- **Find Scripture.** The microphone on the Bible page finds a passage a volunteer missed, from what was said in the last minute, from the words being read, or from its subject.
- **Ask AI.** A panel beside the Display panel, or in its own window, that does what is typed or said with Screens' own commands, using a ChatGPT plan, an API key, a model on the network or the computer's own (Settings › AI).
- **Library** (More menu). This page has the Changes list, **Move from ProPresenter** (one button in Settings › Import that brings the whole library, playlists, media, music, themes, timers and more), imports of ProPresenter 7 and 6 files, Keynote, OpenLyrics, ChordPro, pictures, PDFs and sermon notes, PraiseCharts, graphics (on the Mac, or OpenAI, Gemini, Grok and Meta Muse Image with your own key), media folders, sound routing, backups, the library folder and crash protection.

NDI is built into Screens on Mac, iPhone and iPad, so a church installs nothing extra. Put the NDI SDK for Apple's `libndi.dylib`, `libndi_ios.a`, `libndi_licenses.txt` and license agreement in `Vendor/NDI`, which is never committed, with a `link.xcconfig` that links `libndi_ios.a` for devices (see `Config/Screens.xcconfig`). The `Embed NDI` build step copies the Mac library into Screens.app and NDI's notices into both apps. NDI's iPhone and iPad library has no slice for Apple silicon simulators, so the simulator runs without NDI; try NDI on a real iPad. SDI output needs Blackmagic's Desktop Video SDK; see [the progress list](docs/additional-features.md).

## Stream or record a display

Set up streaming once in **Settings › Streaming**. **Add Destination…** lists the services Screens can stream to. Sign in to YouTube, or add any service with its stream key, which stays in this Mac's Keychain. The stream goes to every destination that is on. Set the usual title and details there too, with the display, 720p, 1080p or 4K, frame rate, bitrate and sound.

Open **Live** in the toolbar to start and end a stream or recording. With YouTube, Start stream opens with the usual title and details filled in, a broadcast can be scheduled for later, and the chat shows on the page. When a recording ends, Show in Finder and Share recording appear beside its name. Streams and recordings carry Screens' mix in stereo: its music and videos with every input that is on. The [streaming guide](docs/streaming.md) explains the sound, keeping a mixer from looping, and setting up YouTube sign-in for a build.

The indicator turns green when Screens is sending frames and bytes, yellow while connecting or warning, and red on failure or during reconnection. Stopping the stream returns it to gray. The page shows the send rate, encoded frames per second, local capture drops and retry count. Automatic reconnection retries an interrupted stream. MP4 recordings are saved in **Movies/Screens Recordings**.

## Connect a chatbot

On Mac, use the assistant control in the workspace to choose an installed chat app. Screens can launch it and arrange the two windows side by side when macOS Accessibility permission is granted.

For direct control, open **Settings › AI**, enable the local connection, and copy the displayed configuration into a chatbot that supports local MCP servers. Keep Screens open. The connection works through a private socket on the Mac, using the operator's account. The chatbot discovers commands directly from Screens. It can read the service, prepare slides and route content to individual displays. Its own account and usage rules apply.

You can also ask it to operate the workspace. For example, “Open Media and search for mountains,” “Move the thumbnail slider to 65%,” or “Make the transparency squares bigger.” Open **Settings › Appearance** to change the same colors, sizing, and typeface by hand. **Panels and controls** switches between Liquid Glass and solid panels. Liquid Glass needs macOS 26 or later, and earlier systems show solid panels. The same page sets the corner radius of panels, cards and slide previews, the space around the floating panels, and the strength of the glow behind the workspace. These settings belong to the operator's device.

A chatbot can also run Screens from anywhere, even from a phone. Sign in to Screens Cloud, turn on **Let AI run this Mac from the cloud** in **Settings › AI**, and add the address shown there to Claude, ChatGPT or another chatbot as a custom connector. It does everything the local connection does while Screens is open, on a Mac, an iPad or an iPhone, and with every computer off it can still set up a cloud workspace ([Screens Cloud](docs/cloud-sync.md#chatbots-from-anywhere)).

The assistant launcher opens the chosen chat service. The local control connection runs on the Mac.

## Sync with Screens Cloud

Screens Cloud keeps workspaces and their media the same on every computer. In **Settings › Cloud**, press **Create Account** or **Sign In**, finish in your browser, and make a workspace or keep one you have in the cloud. Add people on the website by their email address. Open a workspace from the switcher at the top of the Service panel or **File › Open Workspace**. In **Settings › Displays**, each output can be assigned to a display on any of the church's computers. **Screens Web**, a light version of Screens in a browser, prepares services from anywhere and runs them while a Mac with **Let others run this Mac** turned on in **Settings › Remote Control** has the workspace open. With the same switch, someone can run that Mac from Screens on their own Mac: choose it at the top of the Display panel. Turn on **Show them live video** to let them see its cameras too. See [Screens Cloud](docs/cloud-sync.md) for what syncs and what is still open.

## Design and code guide

Every change follows [the design system](docs/design-system.md): where things go in the app, its colors, type and components, how it is written, how commands are named and how the code is organized. Project rules are in [AGENTS.md](AGENTS.md). AI coding tools find both through `AGENTS.md`, `CLAUDE.md`, `GEMINI.md`, `.github/copilot-instructions.md` and `.cursor/rules`.

## Verify a change

To test by hand or with another assistant, follow [the test plan](docs/testing/additional-features-test-plan.md). `python3 Tests/Manual/screens.py <command> '<json>'` calls any Screens command from a terminal while Screens is open.

Run the **Screens** scheme tests in Xcode on a simulator to exercise the live controls. Focused native checks under `Tests/` cover command registration, live and draft separation, storage, media, imports and the local MCP transport.

After a change to the Display panel or how pictures are drawn, run `sh Scripts/check-display-clicks.sh`, which clicks the display cards while a tall picture is up.

After a change to the slide or theme editor's canvas, run `sh Scripts/check-canvas-keyboard.sh`, which types, clicks, drags and presses the editor keys in each editor. Its window comes to the front for about a minute.

After a change to updates, run `bash Scripts/check-updates.sh`, which updates a test copy of Screens for real from a list on your Mac. Development builds never look for updates by themselves.

To put out a version, write what's new in `Apple/Resources/WhatsNew.txt`, then run `Scripts/release-mac.sh build <version>`. It raises the version, has Apple notarize the app and signs the update, and nobody gets it yet. Try it, commit and push, then run `Scripts/release-mac.sh publish <version>`. The signing key and the accounts it needs belong to ChurchPolished.

After a change to workspaces or syncing, run `sh Scripts/check-cloud-records.sh`, `sh Scripts/check-media-arrival.sh` (previews show media as it downloads), and `sh Scripts/check-cloud-account.sh` and `sh Scripts/check-mac-to-mac.sh` (running one Mac from another) with the address of a copy of Screens Cloud running on your Mac.

On Mac, run `python3 Tests/Live/verify.py` to exercise recording. With FFmpeg installed, this also streams into a local receiver and tests recovery after a forced interruption.

To check a change to the Mac command catalog, capture it from each build being compared. The output is generated using the same registrations that the operator session uses.

```sh
build/mac/Build/Products/Debug/Screens.app/Contents/MacOS/Screens --list-commands > /tmp/screens-after.json
python3 Scripts/compare-commands.py /tmp/screens-before.json /tmp/screens-after.json --native-sources Apple
```

Live SongSelect sign-in, automatic copyright reporting, additional platform implementations and advanced production hardware workflows remain future work. The [ProPresenter feature comparison](docs/propresenter-capabilities.md) tracks the broader scope.

## License

Screens is free to use and its source is public under the [Screens Source-Available License 1.0](LICENSE). You may study and modify the app. If you distribute it, offer network access to it, or put a modified version or software incorporating covered Screens code into use, publish the corresponding source under the same license. The license prohibits resale and charging for access to Screens or covered versions. Third-party components retain their own terms. See the [third-party notices](Apple/Resources/ThirdPartyNotices.txt).

On Mac, **ChurchPolished Screens → About ChurchPolished Screens** shows the version and credits. **License** and **Acknowledgments** expand the window to show the full license and the third-party notices. Click the version to copy it for a support request. The window's words are kept in [AboutContent.swift](Apple/Application/AboutContent.swift).
