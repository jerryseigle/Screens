# ProPresenter 21.4 for Mac — menus and controls

This is a feature inventory for the Screens team. It records what shipped in the Mac app's interface resources on November 27, 2026. A **menu** entry below comes from the compiled main-menu hierarchy. A **panel** finding comes from a bundled interface file, an English control label, or both. These establish that an interface was packaged. Availability can depend on the current editing mode, operating system, connected hardware, account or service.

## Coverage

The system-wide and per-user installations identify themselves as **21.4, build 352583705**. All 86 top-level compiled Mac interface files, six more in the base-language directory, and the three English string tables under the app's main Resources directory matched byte for byte between copies. The counts below refer to one build.

The main menu contained **11 user-facing top-level menus**, **167 named leaf entries**, and **20 nested submenu entries**. The count follows the menu tree, excludes dividers and an internal placeholder branch, and includes entries that can start hidden. A leaf is an entry with no stored submenu. This is a count of stored entries, including repeated operations in different contexts. The Screens menu, for example, is an empty container in the compiled menu, with corresponding commands in the English catalog. ProPresenter builds parts of the menu at runtime.

The ProPresenter English catalog contained 5,523 entries, including 229 beginning with `MAIN_MENU_` and 737 beginning with `SETTINGS_`. Some text is for Windows, a preview, an unavailable service, or an earlier implementation. The separate ProScoreboard catalog was excluded from the feature list.

## Mac menu inventory

| Menu | Stored leaves | What the operator can find there |
| --- | ---: | --- |
| ProPresenter | 7 | Application information, settings, keyboard assignments, update check, and Mac application/window visibility. Mac Services and settings also have submenu containers. |
| File | 19 | Create a presentation, playlist or library. Import a file, library, media, clipboard text, MultiTracks material, SongSelect songs, or PowerPoint. Export a presentation, portable bundle, plain text, slide pictures, playlist or themes. Print. |
| Edit | 23 | Undo and redo, copy or paste text style separately from content, match surrounding style, duplicate, find, select, change case, check spelling and use Mac speech commands. |
| Presentation | 17 | Create or step through slides, step through backgrounds independently, clear individual layers, switch to the logo, define a group of layers to clear together, locate a live item in its library and send a slide to the stage only. |
| Editor | 54 | Insert content, format text, set character spacing and baseline, align text inside a box or align objects to each other, change stacking order, flip or lock objects, use guides and rulers, zoom to a slide or to the entire editing area. This menu is context-sensitive. |
| Reflow | 6 | Adjust emphasis and type size while reorganizing text into slides. The compiled reflow panel provides the editing surface. |
| Screens | 0 | Populated at runtime. Supporting labels describe screen configuration, independent audience and stage enables, audience looks, stage layouts and editing the selected layout. |
| Calendar | 2 | Enable scheduled operation and add an event. Event actions and recurrence controls appear in the calendar panel. |
| View | 25 | Switch among live operation, slide editing, text reflow and Bibles. Choose grid, simplified or table views. Open audio, media, stage, timers, messages, props, macros, timecode, Planning Center, calendar, actions, test patterns, content downloads, remote control and preview. There is a continuous playlist view. |
| Window | 5 | Arrange windows, reopen the welcome screen, or create a separate window displaying an output. |
| Help | 9 | Open support, documentation, tutorials, sample material, issue reporting, feedback, version news and pointer-finding tools. Some entries start hidden. |

## Controls beyond the menu bar

| Area | Evidence in the installed interface |
| --- | --- |
| Service preparation | Library and playlist panels distinguish saved presentations from their positions in a service. Playlists have folders, headers, unfilled item slots, reusable templates, arrangements and separate presentation/announcement destinations. Individual items can be hidden. Search can open, link, import or add an item. Local workspaces can be created, duplicated, renamed and switched. |
| Song arrangement and slide editing | A song can have a master sequence and named arrangements built from groups such as verses and choruses. Slides have labels, colors, shortcuts, notes, chord charts, themes, transitions and enabled/disabled states. Editing controls cover resizing, layers, text fitting, scrolling text, fills, borders, shadows, custom shapes, guides and distributing objects evenly. Build controls specify when parts of a slide appear or disappear, including clicks and timed sequences. |
| External documents and exports | Text import can split by line or paragraph and choose a theme, size, library and playlist. The packaged PowerPoint menu has three paths: slide images, editable objects and text, and a newer presentation import marked beta in the compiled menu. The latter has labels for media, transitions and builds. PowerPoint fidelity needs sample-file testing. Image export has JPEG/PNG choices and an option to include media actions. Print controls support outlines or thumbnails, notes, labels, slide numbers and disabled slides. |
| Scriptures | Search controls address books, chapters and verses. Passage controls can send verses to a selected presentation, a new presentation or a playlist. Formatting includes verse breaks, verse numbers, reference placement, translation credit and theme. The Bible management panel distinguishes free, purchased, installed and uninstalled translations. |
| SongSelect and copyright | The File menu and quick search both include CCLI SongSelect. Panels cover account sign-in, song searches, lyric preview, missing lyrics, import and license information. A presentation can store title, writer, publisher, year, copyright line and CCLI song number. General settings separately store the church's CCLI license number. Credit layout can use tokens and appear on the first, last, first and last, or all slides. |
| Usage reporting | The settings distinguish manual and automatic CCLI reporting. The report contains song title, author, publisher, copyright, song number, date used and report status. There are labels for pending, processing, offline, already reported and unreported uses. The export can include or exclude uses already reported automatically. Clearing history has a confirmation control. The exact event that creates a reportable use requires provider documentation or an authorized account test. |
| MultiTracks and ProContent | MultiTracks has its own search, song identity, key, lyric/chord import and formatting controls. Labels distinguish lyric, chord and automation availability and handle missing lyrics, expired rights, account mismatch and a potential charge against a download allowance. ProContent has a separate media browser, favorites, resolution choices, download progress and stills, backgrounds and countdowns. These are separate service relationships. |
| Planning Center | The local controls cover selecting and refreshing a plan, historical plans, automatic update checks, matching existing library presentations, building arrangements from song sequences, and uploading or downloading presentations and media. A linked plan can be converted into an editable standard playlist. The installed interface also contains attachment-management and Planning Center Live panels. |
| Live operation | The operator can control slides, announcements, media, props (reusable overlays), messages and sound independently. Clear groups select several layers or a timeline to stop together. Service cues can trigger macros, timers, audience looks, stage layouts, media, input changes, capture and external devices. Operators can edit or disable an action on one cue. Messages can have fill-in fields, a clock or timer, dismissal rules, and web request handling. |
| Stage and audience | Audience looks are saved choices about which layers appear on each output. Controls cover masks, presets and applying a look live. Stage controls include messages and layout objects that can display the current or next slide, notes, text with chords, a screen preview, the playlist item, a clock, a countdown, playback markers or capture status. Conditional visibility can respond to slide text, timers, media playback, video inputs and capture. |
| Timing and automation | Timer panels offer elapsed time, countdown by duration, countdown to a time of day, overrun and group controls. Timelines have cue timing, audio tracks, recording of cues, playback, rewind and looping. Timecode has a source, channel, format and offset. Calendar items can repeat and trigger playlists, macros or capture. Keyboard assignments include conflict detection and importing/exporting assignments. |
| Media and sound | A cue is an item an operator can trigger. Its inspector includes trim points, playback speed, timed or counted loops, transition, crop, position, rotation, transparency mode, thumbnail, effects presets, volume and channel routing. End-of-video options include holding the last frame, clearing, fading or advancing. Audio controls cover multiple channels, delays, routing, separate monitoring and interaction between foreground media and music. Missing files can be relinked. |
| Display setup and diagnostics | Controls cover system displays, Blackmagic hardware, NDI network video, Syphon video between Mac apps, and placeholders for disconnected outputs. They include resolution, frame rate, SDR/HDR choices, color, alpha output for compositing, grouped outputs, edge blending and corner placement. Test patterns can identify individual screens, help align projectors and measure sound/picture delay. Each combination needs testing on the corresponding equipment. |
| Recording, streaming and control | Capture panels list recording to disk, streaming to an RTMP server, a local stream copy, and Resi streaming with its own encoder and account. Options include encoding, bitrate, channel routing, presets and frame rate. Status messages cover dropped frames, loss of connection, reconnection, low disk space and interrupted capture. Network settings identify remote controller/observer roles, a stage app and links between ProPresenter machines. Device mapping includes MIDI commands for cues and timers, and DMX/Art-Net for lighting control. |
| Operations and portability | The installed resources identify migration of older libraries, playlists, media bins and settings. File sync controls cover a chosen repository and selected content types, direction and replacement behavior. Local and cloud workspace controls are distinct. The catalog contains both cloud collaboration controls and advance-access messaging, so the catalog alone cannot establish availability for this installation. Account, subscription, seat allocation, updates, diagnostics and support forms also have controls. |

## How to trace a finding

The main menu is stored in `Contents/Resources/MainMenu.nib`. A nib is a compiled Mac interface file that describes controls and how they are grouped. The inventory above follows the stored order and submenu references within that file. The main English catalog is `Contents/Resources/Localization_Localization.bundle/Contents/Resources/en.lproj/ProPresenter.strings`.

Useful landmarks include the base-language interface files for MultiTracks, text import, Bible options, reflow and theme export. The main Resources directory also has interface files for SongSelect quick search, CCLI formatting, planning attachments, live planning, PowerPoint options, timeline editing and group clearing. The catalog's `SETTINGS_GENERAL_COPYRIGHT_`, `SETTINGS_SONGSELECT_`, `SETTINGS_PLANNING_`, `ACTION_TYPE_` and `SCREEN_CONFIGURATION_` groups provide supporting evidence for those workflows.

## Operator checklist for all 167 stored entries

Read each row from left to right. The numbers follow the compiled menu order, including nested menus and context-specific entries. They also make the count checkable when several variants share a description. The live inspection in the main report covers menus built at runtime, including Screens and Settings.

| Menu or submenu | Entry numbers | Operations in stored order |
| --- | ---: | --- |
| ProPresenter | 1–7 | Open app information (1). After the empty Settings container, open keyboard assignments and check for updates (2). After the Mac Services container, hide this app, hide the others, show all apps or quit (4). |
| File | 8–10 | Create a presentation, playlist or library (3). |
| File › Import | 11–19 | Import a file, library, media or clipboard text (4). Import from MultiTracks or SongSelect (2). Bring in PowerPoint as a presentation, slide images, or editable objects and text (3). |
| File › Export | 20–25 | Export a presentation, a bundle with assets, text, slide images, a playlist or themes (6). |
| File | 26 | Print (1). |
| Edit | 27–29 | Undo, redo or cut (3). |
| Edit › Copy and Paste | 30–34 | Copy content or text style (2). Paste content, match the destination style, or apply a copied text style (3). |
| Edit | 35–39 | Duplicate, delete, select everything, deselect everything or search (5). |
| Edit › Spelling and Grammar | 40–44 | Open the spelling panel, check the document now, check as you type, include grammar or autocorrect spelling (5). |
| Edit › Transformations and Speech | 45–49 | Change text to upper case, lower case or capitalized words (3). Start or stop spoken playback (2). |
| Presentation | 50–54 | Add a slide (1). Move forward or back through slides (2), then forward or back through backgrounds (2). |
| Presentation › Clear Groups and direct clears | 55–62 | Configure a group of layers to clear together (1). Clear the slide, media, props, audio, messages or announcements independently (6). Clear to the logo (1). |
| Presentation | 63–66 | Locate the triggered presentation or announcement (2), reveal the selection in its library (1), or display a slide on stage only (1). |
| Editor | 67–68 | Create a slide or invoke the insertion control (2). The stored insertion entry can gain choices at runtime. |
| Editor › Text | 69–76 | Apply the text style across the slides, choose a font, toggle bold, italic, underline or strikethrough, or increase or decrease type size (8). |
| Editor › Text › Character Spacing and Ligature | 77–81 | Use default, tighter or looser letter spacing (3). Use default ligatures or disable them (2). |
| Editor › Text › Baseline | 82–86 | Restore the default baseline, make superscript or subscript, or raise or lower the baseline (5). |
| Editor › Text › Capitalization | 87–91 | Preserve the original case or apply all capitals, small capitals, title case or start case (5). |
| Editor › Text › Alignment | 92–98 | Align text left, center, right or justified (4). Position text at the top, bottom or middle (3). |
| Editor › Arrangement | 99–102 | Bring an object one layer forward, bring it fully forward, send it one layer backward or send it fully back (4). |
| Editor › Arrangement › Align Objects | 103–108 | Align objects to the left, horizontal center, right, top, vertical middle or bottom (6). |
| Editor › Arrangement | 109–112 | Flip vertically or horizontally (2), then lock the selection or unlock everything (2). |
| Editor | 113–115 | Show rulers, template guides or slide guides (3). |
| Editor › Zoom | 116–120 | Zoom in, zoom out, use actual size, fit the slide or fit the canvas (5). |
| Reflow | 121–126 | Toggle bold, italic, underline or strikethrough (4), or increase or decrease type size (2). These six entries belong to the text reflow editor. |
| Screens | — | Runtime menu container (0 stored leaves). |
| Calendar | 127–128 | Enable the calendar or create an event (2). |
| View and View › Slide View | 129–136 | Open live operation, the presentation editor, the text reflow editor or Bibles (4). Toggle continuous playlist viewing (1). Choose grid, simplified or table slide display (3). |
| View | 137–142 | Open audio, stage, timers, messages, props or macros (6). |
| View | 143–148 | Open timecode, Planning Center, media, the calendar, available cue actions or display test patterns (6). |
| View | 149–153 | Open the media catalog, ProPresenter Control, downloads or preview, or enter full screen (5). |
| Window | 154–158 | Minimize, zoom, bring windows forward, open the welcome window or create a window displaying an output (5). |
| Help | 159–167 | Open support, the knowledge base, tutorials or sample downloads (4). Report an issue or send feedback (2). Open the feature highlights or release notes (2). Locate the mouse pointer (1). |
